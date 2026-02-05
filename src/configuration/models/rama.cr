require "yaml"
require "./rama_config/zookeeper_pool"
require "./rama_config/conductor_pool"
require "./rama_config/supervisor_pool"

class Configuration::Models::Rama
  include YAML::Serializable

  getter version : String
  getter location : String = "fsn1"
  getter zookeeper : Configuration::Models::RamaConfig::ZookeeperPool = Configuration::Models::RamaConfig::ZookeeperPool.new
  getter conductor : Configuration::Models::RamaConfig::ConductorPool = Configuration::Models::RamaConfig::ConductorPool.new
  getter supervisor : Configuration::Models::RamaConfig::SupervisorPool = Configuration::Models::RamaConfig::SupervisorPool.new
end
