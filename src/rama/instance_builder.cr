require "../hetzner/instance/create"
require "../configuration/models/rama"

class Rama::InstanceBuilder
  private getter settings : Configuration::Main
  private getter rama : Configuration::Models::Rama
  private getter hetzner_client : Hetzner::Client
  private getter mutex : Mutex
  private getter ssh_key : Hetzner::SSHKey
  private getter network : Hetzner::Network?

  def initialize(@settings, @rama, @hetzner_client, @mutex, @ssh_key, @network)
  end

  def build_all_instances : Array(Hetzner::Instance::Create)
    instances = [] of Hetzner::Instance::Create

    rama.zookeeper.count.times do |i|
      instances << build_instance("zookeeper#{i + 1}", rama.zookeeper.instance_type)
    end

    instances << build_instance("conductor", rama.conductor.instance_type)

    rama.supervisor.count.times do |i|
      instances << build_instance("supervisor#{i + 1}", rama.supervisor.instance_type)
    end

    instances
  end

  def zk_instance_names : Array(String)
    Array(String).new(rama.zookeeper.count) { |i| instance_name("zookeeper#{i + 1}") }
  end

  def conductor_instance_name : String
    instance_name("conductor")
  end

  def supervisor_instance_names : Array(String)
    Array(String).new(rama.supervisor.count) { |i| instance_name("supervisor#{i + 1}") }
  end

  def all_instance_names : Array(String)
    zk_instance_names + [conductor_instance_name] + supervisor_instance_names
  end

  private def instance_name(role_suffix : String) : String
    "#{settings.cluster_name}-rama-#{role_suffix}"
  end

  private def build_instance(role_suffix : String, instance_type : String) : Hetzner::Instance::Create
    name = instance_name(role_suffix)

    Hetzner::Instance::Create.new(
      settings: settings,
      hetzner_client: hetzner_client,
      mutex: mutex,
      legacy_instance_name: name,
      instance_name: name,
      instance_type: instance_type,
      image: "ubuntu-24.04",
      ssh_key: ssh_key,
      network: network,
      additional_packages: [] of String,
      additional_pre_k3s_commands: [] of String,
      additional_post_k3s_commands: [] of String,
      location: rama.location
    )
  end
end
