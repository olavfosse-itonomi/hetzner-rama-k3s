require "../configuration/loader"
require "../hetzner/ssh_key/create"
require "../kubernetes/installer"
require "../util/ssh"
require "./firewall_manager"
require "./instance_builder"
require "./load_balancer_manager"
require "./network_manager"
require "../rama/instance_builder"
require "../rama/setup"

class Cluster::Create
  private getter configuration : Configuration::Loader
  private getter hetzner_client : Hetzner::Client { configuration.hetzner_client }
  private getter settings : Configuration::Main { configuration.settings }
  private getter autoscaling_worker_node_pools : Array(Configuration::Models::WorkerNodePool) { settings.worker_node_pools.select(&.autoscaling_enabled) }
  private getter ssh_client : Util::SSH { Util::SSH.new(settings.networking.ssh.private_key_path, settings.networking.ssh.public_key_path) }
  private getter network : Hetzner::Network?
  private getter ssh_key : Hetzner::SSHKey
  private getter load_balancer : Hetzner::LoadBalancer?
  private getter instances : Array(Hetzner::Instance) = [] of Hetzner::Instance
  private getter master_instances : Array(Hetzner::Instance::Create)
  private getter worker_instances : Array(Hetzner::Instance::Create)
  private getter rama_instances : Array(Hetzner::Instance::Create)
  private getter rama_instance_builder : Rama::InstanceBuilder?

  private property kubernetes_masters_installation_queue_channel do
    Channel(Hetzner::Instance).new(5)
  end
  private property kubernetes_workers_installation_queue_channel do
    Channel(Hetzner::Instance).new(10)
  end
  private property completed_channel : Channel(Nil) = Channel(Nil).new
  private property mutex : Mutex = Mutex.new

  private getter instance_builder : InstanceBuilder
  private getter network_manager : NetworkManager
  private getter load_balancer_manager : LoadBalancerManager
  private getter firewall_manager : FirewallManager

  def initialize(@configuration)
    @network_manager = NetworkManager.new(settings, hetzner_client)
    @load_balancer_manager = LoadBalancerManager.new(settings, hetzner_client)
    @firewall_manager = FirewallManager.new(settings, hetzner_client)

    @network = network_manager.find_or_create if settings.networking.private_network.enabled
    @ssh_key = create_ssh_key
    @instance_builder = InstanceBuilder.new(settings, hetzner_client, mutex, ssh_key, network)
    @master_instances = instance_builder.initialize_master_instances(masters_locations)

    static_worker_node_pools = settings.worker_node_pools.reject(&.autoscaling_enabled)
    @worker_instances = create_worker_instances(static_worker_node_pools)

    if (rama = settings.rama)
      @rama_instance_builder = Rama::InstanceBuilder.new(settings, rama, hetzner_client, mutex, ssh_key, network)
      @rama_instances = @rama_instance_builder.not_nil!.build_all_instances
    else
      @rama_instances = [] of Hetzner::Instance::Create
    end
  end

  def run
    create_instances_concurrently(master_instances, kubernetes_masters_installation_queue_channel, wait: true)

    @load_balancer = load_balancer_manager.handle(master_instances.size, network)

    firewall_manager.handle(master_created_instances)

    initiate_k3s_setup

    create_instances_concurrently(worker_instances, kubernetes_workers_installation_queue_channel)

    run_rama_deployment if settings.rama_enabled?

    completed_channel.receive

    warn_if_not_protected
  end

  private def create_ssh_key
    Hetzner::SSHKey::Create.new(hetzner_client, settings).run
  end

  private def warn_if_not_protected
    return if settings.protect_against_deletion

    puts
    puts "WARNING!!! The cluster is not protected against deletion. If you want to protect the cluster against deletion, set `protect_against_deletion: true` in the configuration file.".colorize(:yellow)
    puts
  end

  private def initiate_k3s_setup
    kubernetes_installer = Kubernetes::Installer.new(
      configuration,
      load_balancer,
      ssh_client,
      autoscaling_worker_node_pools
    )

    spawn do
      kubernetes_installer.run(
        masters_installation_queue_channel: kubernetes_masters_installation_queue_channel,
        workers_installation_queue_channel: kubernetes_workers_installation_queue_channel,
        completed_channel: completed_channel,
        master_count: master_instances.size,
        worker_count: worker_instances.size
      )
    end
  end

  # ## Instances

  private def masters_locations : Array(String)
    settings.masters_pool.locations
  end

  private def create_worker_instances(node_pools) : Array(Hetzner::Instance::Create)
    factories = Array(Hetzner::Instance::Create).new

    node_pools.each do |node_pool|
      node_pool.instance_count.times do |i|
        factories << instance_builder.create_worker_instance(i, node_pool)
      end
    end

    factories
  end

  private def handle_created_instance(created_instance, kubernetes_installation_queue_channel, wait_channel, instance_factory, wait)
    return unless created_instance

    wait_channel.send(instance_factory) if wait
    instances << created_instance
    kubernetes_installation_queue_channel.send(created_instance)
  end

  private def create_instances_concurrently(instance_factories, kubernetes_installation_queue_channel, wait = false)
    wait_channel = Channel(Hetzner::Instance::Create).new
    semaphore = Channel(Nil).new(10)

    instance_factories.each do |instance_factory|
      semaphore.send(nil)
      spawn do
        begin
          created_instance = instance_factory.run
          handle_created_instance(created_instance, kubernetes_installation_queue_channel, wait_channel, instance_factory, wait)
        rescue e : Exception
          puts "Error creating instance: #{e.message}"
        ensure
          semaphore.receive
        end
      end
    end

    instance_factories.size.times { wait_channel.receive } if wait
  end

  private def master_created_instances : Array(Hetzner::Instance)
    instances.select { |instance| master_instances.any? { |factory| factory.instance_name == instance.name } }
  end

  # ## Rama

  private def run_rama_deployment
    rama = settings.rama.not_nil!
    builder = rama_instance_builder.not_nil!

    # Create Rama VMs concurrently and wait for all to be ready
    rama_created = [] of Hetzner::Instance
    rama_wait_channel = Channel(Hetzner::Instance?).new
    semaphore = Channel(Nil).new(10)

    rama_instances.each do |instance_factory|
      semaphore.send(nil)
      spawn do
        begin
          created_instance = instance_factory.run
          rama_wait_channel.send(created_instance)
        rescue e : Exception
          puts "Error creating Rama instance: #{e.message}"
          rama_wait_channel.send(nil)
        ensure
          semaphore.receive
        end
      end
    end

    rama_instances.size.times do
      instance = rama_wait_channel.receive
      rama_created << instance if instance
    end

    # Partition created instances by role
    zk_names = builder.zk_instance_names
    conductor_name = builder.conductor_instance_name
    supervisor_names = builder.supervisor_instance_names

    zk_created = rama_created.select { |i| zk_names.includes?(i.name) }
    conductor_created = rama_created.find { |i| i.name == conductor_name }
    supervisor_created = rama_created.select { |i| supervisor_names.includes?(i.name) }

    unless conductor_created
      puts "ERROR: Rama conductor instance was not created".colorize(:red)
      return
    end

    if zk_created.size != zk_names.size
      puts "ERROR: Not all Rama ZooKeeper instances were created (#{zk_created.size}/#{zk_names.size})".colorize(:red)
      return
    end

    # Run Rama setup: ZK -> Conductor -> Supervisors
    Rama::Setup.new(
      settings: settings,
      rama: rama,
      ssh_client: ssh_client,
      zk_instances: zk_created,
      conductor_instance: conductor_created,
      supervisor_instances: supervisor_created
    ).run
  end
end
