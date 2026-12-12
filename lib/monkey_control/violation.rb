# frozen_string_literal: true

module MonkeyControl
  # @api public: a finding; see docs/api.md.
  class Violation
    # ancestor: included/prepended; singleton_ancestor: extended.
    MIXIN_TYPES = %i[ancestor singleton_ancestor].freeze
    # A plain-Ruby method missing after boot: removed or undefined.
    REMOVAL_TYPES = %i[removed_instance_method removed_singleton_method].freeze
    VISIBILITY_TYPES = %i[instance_method singleton_method].flat_map do |type|
      %i[public protected private].map { |visibility| :"#{type}_visibility_#{visibility}" }
    end.freeze
    # Changes that leave no source location, so they are always unknown.
    UNTRACEABLE_TYPES = (REMOVAL_TYPES + VISIBILITY_TYPES).freeze
    VALID_TYPES = (%i[instance_method singleton_method] + MIXIN_TYPES + UNTRACEABLE_TYPES).freeze
    VALID_SEVERITIES = %i[violation warning].freeze

    attr_reader :class_name, :type, :name, :source_gem, :source_location, :severity,
      :status, :implementation, :previous_implementation

    def initialize(class_name:, type:, name:, source_gem:, source_location:, severity:,
      status: :unapproved, implementation: nil, previous_implementation: nil)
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
      @status = status
      @implementation = implementation
      @previous_implementation = previous_implementation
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
