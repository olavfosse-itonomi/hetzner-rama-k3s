require "yaml"

class Configuration::Models::RamaConfig::ZookeeperPool
  include YAML::Serializable

  getter count : Int32 = 3
  getter instance_type : String = "cpx22"

  def initialize
  end
end
