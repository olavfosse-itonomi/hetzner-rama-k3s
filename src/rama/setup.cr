require "crinja"
require "../util"
require "../util/ssh"
require "../hetzner/instance"
require "../configuration/models/rama"

class Rama::Setup
  include Util

  ZK_SETUP_TEMPLATE = {{ read_file("#{__DIR__}/../../templates/rama_zookeeper_setup.sh") }}
  RAMA_SETUP_TEMPLATE = {{ read_file("#{__DIR__}/../../templates/rama_setup.sh") }}

  ZK_CLIENT_PORT = 2000

  private getter settings : Configuration::Main
  private getter rama : Configuration::Models::Rama
  private getter ssh_client : Util::SSH
  private getter zk_instances : Array(Hetzner::Instance)
  private getter conductor_instance : Hetzner::Instance
  private getter supervisor_instances : Array(Hetzner::Instance)

  def initialize(@settings, @rama, @ssh_client, @zk_instances, @conductor_instance, @supervisor_instances)
  end

  def run
    log_line "Setting up Rama cluster..."

    zk_private_ips = zk_instances.map { |inst| inst.private_ip_address.not_nil! }
    conductor_private_ip = conductor_instance.private_ip_address.not_nil!

    setup_zookeeper(zk_private_ips)
    setup_rama_node(conductor_instance, "conductor", zk_private_ips, conductor_private_ip)
    setup_supervisors(zk_private_ips, conductor_private_ip)

    log_line "Rama cluster setup complete"
  end

  private def setup_zookeeper(zk_private_ips : Array(String))
    log_line "Setting up ZooKeeper ensemble (#{zk_instances.size} nodes)..."

    zk_instances.each_with_index do |instance, index|
      script = render_zk_script(zk_private_ips, index + 1)
      run_script_on_instance(instance, script, "zookeeper-setup.sh")
    end

    log_line "ZooKeeper ensemble is running"
  end

  private def setup_supervisors(zk_private_ips : Array(String), conductor_host : String)
    log_line "Setting up #{supervisor_instances.size} Rama supervisor(s)..."

    supervisor_instances.each do |instance|
      setup_rama_node(instance, "supervisor", zk_private_ips, conductor_host)
    end

    log_line "All Rama supervisors are running"
  end

  private def setup_rama_node(instance : Hetzner::Instance, role : String, zk_private_ips : Array(String), conductor_host : String)
    log_line "Setting up Rama #{role} on #{instance.name}..."

    script = render_rama_script(role, zk_private_ips, conductor_host)
    run_script_on_instance(instance, script, "rama-setup.sh")

    log_line "Rama #{role} on #{instance.name} is running"
  end

  private def render_zk_script(zk_private_ips : Array(String), myid : Int32) : String
    Crinja.render(ZK_SETUP_TEMPLATE, {
      "zk_client_port" => ZK_CLIENT_PORT,
      "zk_servers"     => zk_private_ips,
      "zk_myid"        => myid,
    })
  end

  private def render_rama_script(role : String, zk_private_ips : Array(String), conductor_host : String) : String
    Crinja.render(RAMA_SETUP_TEMPLATE, {
      "rama_version"   => rama.version,
      "rama_role"      => role,
      "zk_servers"     => zk_private_ips,
      "conductor_host" => conductor_host,
    })
  end

  private def run_script_on_instance(instance : Hetzner::Instance, script : String, filename : String)
    ssh_port = settings.networking.ssh.port
    use_agent = settings.networking.ssh.use_agent

    # Upload script via SSH cat
    upload_command = "cat > /tmp/#{filename} << 'SCRIPT_EOF'\n#{script}\nSCRIPT_EOF\nchmod +x /tmp/#{filename}"
    ssh_client.run(instance, ssh_port, upload_command, use_agent, false)

    # Execute script
    ssh_client.run(instance, ssh_port, "/tmp/#{filename}", use_agent, false)
  end

  private def default_log_prefix
    "Rama"
  end
end
