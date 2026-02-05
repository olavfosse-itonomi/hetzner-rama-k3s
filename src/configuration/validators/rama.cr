require "../models/rama"
require "../../hetzner/instance_type"
require "../../hetzner/location"

class Configuration::Validators::Rama
  getter errors : Array(String)
  getter rama : Configuration::Models::Rama
  getter instance_types : Array(Hetzner::InstanceType)
  getter all_locations : Array(Hetzner::Location)
  getter private_network_enabled : Bool

  def initialize(@errors, @rama, @instance_types, @all_locations, @private_network_enabled)
  end

  def validate
    validate_private_network
    validate_version
    validate_zookeeper_count
    validate_supervisor_count
    validate_instance_types
    validate_location
  end

  private def validate_private_network
    return if private_network_enabled
    errors << "Rama requires a private network to be enabled"
  end

  private def validate_version
    return unless rama.version.blank?
    errors << "Rama version cannot be blank"
  end

  private def validate_zookeeper_count
    count = rama.zookeeper.count
    errors << "Rama ZooKeeper count must be at least 1" if count < 1
    errors << "Rama ZooKeeper count must be odd (got #{count})" if count.even?
  end

  private def validate_supervisor_count
    errors << "Rama supervisor count must be at least 1" if rama.supervisor.count < 1
  end

  private def validate_instance_types
    validate_instance_type("rama zookeeper", rama.zookeeper.instance_type)
    validate_instance_type("rama conductor", rama.conductor.instance_type)
    validate_instance_type("rama supervisor", rama.supervisor.instance_type)
  end

  private def validate_instance_type(pool_name, type_name)
    return if instance_types.any? { |it| it.name == type_name }
    errors << "#{pool_name} has an invalid instance type: #{type_name}"
  end

  private def validate_location
    return if all_locations.any? { |loc| loc.name == rama.location }
    errors << "Rama location '#{rama.location}' is not a valid Hetzner location"
  end
end
