# frozen_string_literal: true

module MonkeyControl
  class Violation
    # ancestor: included/prepended; singleton_ancestor: extended.
    MIXIN_TYPES = %i[ancestor singleton_ancestor].freeze
    VALID_TYPES = (%i[instance_method singleton_method] + MIXIN_TYPES).freeze
    VALID_SEVERITIES = %i[violation warning].freeze

    attr_reader :class_name, :type, :name, :source_gem, :source_location, :severity

    def initialize(class_name:, type:, name:, source_gem:, source_location:, severity:)
      unless VALID_TYPES.include?(type)
        raise ArgumentError, "type must be one of #{VALID_TYPES.inspect}, got #{type.inspect}"
      end
      unless VALID_SEVERITIES.include?(severity)
        raise ArgumentError, "severity must be one of #{VALID_SEVERITIES.inspect}, got #{severity.inspect}"
      end

      @class_name = class_name.freeze
      @type = type
      @name = name.freeze
      @source_gem = source_gem.freeze
      @source_location = source_location.freeze
      @severity = severity
      freeze
    end

    def ==(other)
      other.is_a?(Violation) &&
        class_name == other.class_name &&
        type == other.type &&
        name == other.name &&
        source_gem == other.source_gem
    end
    alias_method :eql?, :==

    def hash
      [class_name, type, name, source_gem].hash
    end
  end
end

