require "yaml"

class Configuration::Models::RamaConfig::ConductorPool
  include YAML::Serializable

  getter instance_type : String = "cpx22"

  def initialize
  end

  def count : Int32
    1
  end
end
