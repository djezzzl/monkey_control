# frozen_string_literal: true

module MonkeyControl
  # The party that wrote a piece of code: Ruby itself, a gem, the application...
  # Code living in a class is that class's own code when both share a Source;
  # anything else is a patch.
  # @api private; see docs/api.md for the public API.
  class Source
    KINDS = %i[core stdlib gem application native_extension unknown].freeze

    KEYS = {
      core: "ruby-core",
      stdlib: "ruby-stdlib",
      application: "application",
      native_extension: "native-extension",
      unknown: "unknown"
    }.freeze

    attr_reader :kind, :name

    def self.gem(name)
      new(:gem, name)
    end

    def initialize(kind, name = nil)
      raise ArgumentError, "kind must be one of #{KINDS.inspect}, got #{kind.inspect}" unless KINDS.include?(kind)
      raise ArgumentError, "a gem source needs a name" if kind == :gem && (name.nil? || name.empty?)

      @kind = kind
      @name = (kind == :gem) ? name.dup.freeze : nil
      freeze
    end

    CORE = new(:core)
    STDLIB = new(:stdlib)
    APPLICATION = new(:application)
    NATIVE_EXTENSION = new(:native_extension)
    UNKNOWN = new(:unknown)

    KINDS.each do |k|
      define_method(:"#{k}?") { kind == k }
    end

    # Identifier used for allowlist files (allowed/<key>.yml), todo entries and reports.
    def key
      gem? ? name : KEYS.fetch(kind)
    end
    alias_method :to_s, :key

    # Untraceable code can't vouch for anything, not even other untraceable code.
    def same_party?(other)
      !unknown? && self == other
    end

    def ==(other)
      other.is_a?(Source) && kind == other.kind && name == other.name
    end
    alias_method :eql?, :==

    def hash
      [kind, name].hash
    end

    def inspect
      "#<MonkeyControl::Source #{key}>"
    end
  end
end
