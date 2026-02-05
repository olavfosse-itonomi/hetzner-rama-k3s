require "yaml"

class Configuration::Models::RamaConfig::SupervisorPool
  include YAML::Serializable

  getter count : Int32 = 2
  getter instance_type : String = "cpx32"

  def initialize
  end
end
