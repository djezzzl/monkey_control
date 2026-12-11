# frozen_string_literal: true

require "prism"
require "digest"
require "json"

module MonkeyControl
  # Fingerprints only the definition at a runtime source location, never its
  # enclosing class/file. Ambiguity is a coverage limitation, not an approval.
  class Implementation
    # prism-ast-v1 fixes the grammar independently of Prism/Ruby defaults.
    GRAMMAR_VERSION = "3.3.0"
    METHOD_TYPES = %i[instance_method singleton_method].freeze
    ATTRIBUTE_GENERATORS = %i[attr attr_reader attr_writer attr_accessor].freeze
    SEMANTIC_FLAGS = %i[safe_navigation? attribute_write? ignore_visibility? variable_call? begin_modifier?
      exclude_end? ignore_case? extended? multi_line? once? ascii_8bit?
      euc_jp? utf_8? windows_31j? forced_binary_encoding? forced_us_ascii_encoding?
      forced_utf8_encoding? frozen? mutable? literal? experimental_copy? experimental_everything?].freeze

    def initialize(specs: Gem.loaded_specs)
      @specs = specs
      @files = {}
    end

    def self.validate!(metadata, path)
      valid = metadata.is_a?(Hash) &&
        (metadata.keys - %w[fingerprint version location unavailable]).empty? &&
        (metadata["version"].nil? || (metadata["version"].is_a?(String) && !metadata["version"].empty?)) &&
        (metadata["location"].nil? ||
          (metadata["location"].is_a?(Array) && metadata["location"].length == 2 &&
            metadata["location"][0].is_a?(String) && metadata["location"][1].is_a?(Integer)))
      if valid
        fingerprint = metadata["fingerprint"]
        unavailable = metadata["unavailable"]
        valid = if fingerprint
          fingerprint.is_a?(String) && /\A(prism-ast-v1|native-gem-v1):[0-9a-f]{64}\z/.match?(fingerprint) &&
            !metadata.key?("unavailable") &&
            (fingerprint.start_with?("native-") ? !!metadata["version"] && metadata["location"].nil? : !!metadata["location"])
        else
          !metadata.key?("fingerprint") && unavailable.is_a?(String) && !unavailable.empty?
        end
      end
      raise ConfigError, "Malformed implementation metadata in allowlist file #{path}." unless valid
    end

    def self.describe(metadata)
      return "not recorded" unless metadata

      location = metadata["location"]
      location = location.join(":") if location.is_a?(Array)
      "version=#{metadata["version"] || "not recorded"} " \
        "location=#{location || "native/not recorded"} " \
        "fingerprint=#{metadata["fingerprint"] || "unavailable: #{metadata["unavailable"] || "not recorded"}"}"
    end

    def capture(type:, name:, source:, location:)
      return unless METHOD_TYPES.include?(type)

      version = source.gem? ? @specs[source.key]&.version&.to_s : nil
      metadata = {"version" => version, "location" => location}
      if location.nil?
        return metadata.merge("fingerprint" => digest("native-gem-v1", version)) if version

        return metadata.merge("unavailable" => "native method has no attributable gem version")
      end

      path, line = location
      unless path && !path.start_with?("(", "<") && File.file?(path)
        return metadata.merge("unavailable" => "Ruby source is unreadable or eval-generated")
      end
      index = @files.fetch(path) { @files[path] = parse(path) }
      return metadata.merge("unavailable" => "Ruby source could not be parsed using Ruby #{GRAMMAR_VERSION} grammar") unless index

      candidates = definitions(index.fetch(line, []), name)
      unless candidates.length == 1
        return metadata.merge("unavailable" => "Ruby definition is missing or ambiguous at its source line")
      end
      metadata.merge("fingerprint" => digest("prism-ast-v1", normalize(candidates.first)))
    rescue SystemCallError, IOError, ArgumentError => e
      metadata.merge("unavailable" => "Ruby source unavailable (#{e.class})")
    end

    private

    def digest(algorithm, value)
      "#{algorithm}:#{Digest::SHA256.hexdigest(JSON.generate(value, max_nesting: false))}"
    end

    def parse(path)
      result = Prism.parse(File.binread(path), version: GRAMMAR_VERSION)
      return unless result.success?

      index = {}
      walk(result.value) { |node| (index[node.location.start_line] ||= []) << node }
      index
    end

    def definitions(nodes, name)
      defs = nodes.grep(Prism::DefNode)
      generators = nodes.select do |node|
        node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ||
          (node.is_a?(Prism::CallNode) && ATTRIBUTE_GENERATORS.include?(node.name))
      end
      unless defs.empty?
        # A runtime source location has no column; an alias can share a name
        # with another definition, including a generator inside the def.
        return [] if defs.length > 1 || !generators.empty?

        # Aliases retain the original definition's location/name.
        return defs
      end
      return [] if generators.length > 1

      attrs = nodes.grep(Prism::CallNode).filter_map do |node|
        next unless ATTRIBUTE_GENERATORS.include?(node.name)
        next unless node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)

        base = name.to_s.delete_suffix("=")
        names = node.arguments&.arguments || []
        next unless names.any? { |arg| (arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)) && arg.unescaped == base }
        writer = name.to_s.end_with?("=")
        next if (writer && node.name == :attr_reader) || (!writer && node.name == :attr_writer)
        next if writer && node.name == :attr && !names[1].is_a?(Prism::TrueNode)

        ["attribute", writer ? "writer" : "reader", base]
      end
      return attrs unless attrs.empty?

      generators.select { |node| node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) }
    end

    def walk(node, &block)
      yield node
      node.compact_child_nodes.each { |child| walk(child, &block) }
    end

    def normalize(value, defined_operand: false)
      case value
      when Prism::Node
        defined_operand = value.is_a?(Prism::DefinedNode) ||
          (defined_operand && (value.is_a?(Prism::ParenthesesNode) || value.is_a?(Prism::StatementsNode)))
        attributes = value.deconstruct_keys(nil)
        attributes[:encoding] = value.location.slice.encoding.name if value.is_a?(Prism::SourceEncodingNode)
        fields = attributes.reject do |key, item|
          key == :node_id || key == :location || key.to_s.end_with?("_loc") ||
            # Prism 2 adds raw source accessors alongside location fields.
            # Keep semantic names (Symbols), not their source-text spellings.
            (attributes.key?(:"#{key}_loc") && (item.nil? || item.is_a?(String))) ||
            (value.is_a?(Prism::SourceLineNode) && key == :value)
        end
        flags = SEMANTIC_FLAGS.select { |flag| value.respond_to?(flag) && value.public_send(flag) }
        if defined_operand && value.is_a?(Prism::ParenthesesNode) && value.multiple_statements?
          flags << :multiple_statements?
        end
        [value.type.to_s, flags.map(&:to_s),
          fields.map { |key, item| [key.to_s, normalize(item, defined_operand: defined_operand)] }]
      when Array then value.map { |item| normalize(item, defined_operand: defined_operand) }
      when Symbol then ["symbol", normalize(value.to_s)]
      when String then ["string", value.encoding.name, value.bytes]
      when Float then ["float", [value].pack("G").unpack1("H*")]
      when Rational then ["rational", value.numerator, value.denominator]
      when Complex then ["complex", normalize(value.real), normalize(value.imaginary)]
      else value
      end
    end
  end
end
