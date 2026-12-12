# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "minitest/mock"
require "open3"

class MonkeyControl::ImplementationTest < Minitest::Test
  def setup
    @path = File.expand_path("../../.fingerprint-test-#{Process.pid}.rb", __dir__)
    @tracker = MonkeyControl::Implementation.new
  end

  def teardown
    FileUtils.rm_f(@path)
  end

  def fingerprint(code, name: :sample, line: 1)
    File.write(@path, code)
    @tracker = MonkeyControl::Implementation.new
    @tracker.capture(type: :instance_method, name: name,
      source: MonkeyControl::Source::APPLICATION, location: [@path, line])
  end

  def with_parser_default(version, &block)
    parse = Prism.method(:parse)
    parser = ->(source, **options) { parse.call(source, version: version, **options) }
    Prism.stub(:parse, parser, &block)
  end

  def test_normalizes_formatting_comments_and_positions_without_hashing_neighbors
    original = fingerprint("def sample(x); x + 1; end\n def neighbor; :one; end")
    formatted = fingerprint("# comment\n\ndef sample( x )\n  x + 1 # inline\nend\n def neighbor; :two; end", line: 3)
    assert original["fingerprint"], original.inspect
    assert_equal original["fingerprint"], formatted["fingerprint"]
    refute_equal original["fingerprint"], fingerprint("def sample(x); x + 2; end")["fingerprint"]
  end

  def test_literal_types_and_semantic_flags_are_significant
    values = ['"value"', ":value", "value", "value&.to_s", "value.to_s"].map do |body|
      fingerprint("def sample; #{body}; end")["fingerprint"]
    end
    assert_equal values.length, values.uniq.length
  end

  def test_loop_modifier_and_variable_call_semantics_are_significant
    [["while", "false"], ["until", "true"]].each do |keyword, condition|
      before = fingerprint("def sample; #{keyword} #{condition}; begin; return :ran; end; end; end")
      after = fingerprint("def sample; begin; return :ran; end #{keyword} #{condition}; end")
      assert before["fingerprint"], before.inspect
      assert after["fingerprint"], after.inspect
      refute_equal before["fingerprint"], after["fingerprint"]
    end
    bare = fingerprint("def sample; missing; end")
    explicit = fingerprint("def sample; missing(); end")
    refute_equal bare["fingerprint"], explicit["fingerprint"]
  end

  def test_defined_operand_preserves_semantically_significant_parentheses
    expression = fingerprint("def sample; defined?((nil)); end")
    statements = fingerprint("def sample; defined?((nil;)); end")
    assert expression["fingerprint"], expression.inspect
    assert statements["fingerprint"], statements.inspect
    refute_equal expression["fingerprint"], statements["fingerprint"]

    argument = fingerprint("def sample; defined?(foo((missing))); end")
    statements_argument = fingerprint("def sample; defined?(foo((missing;))); end")
    assert argument["fingerprint"], argument.inspect
    assert statements_argument["fingerprint"], statements_argument.inspect
    refute_equal argument["fingerprint"], statements_argument["fingerprint"]
  end

  def test_semantic_magic_comments_affect_fingerprints
    copying = fingerprint("# shareable_constant_value: experimental_copy\ndefine_method(:sample) { CONST = [] }", line: 2)
    sharing = fingerprint("# shareable_constant_value: experimental_everything\ndefine_method(:sample) { CONST = [] }", line: 2)
    assert copying["fingerprint"], copying.inspect
    assert sharing["fingerprint"], sharing.inspect
    refute_equal copying["fingerprint"], sharing["fingerprint"]

    default = fingerprint('def sample; "value"; end')
    mutable = fingerprint("# frozen_string_literal: false\ndef sample; \"value\"; end", line: 2)
    refute_equal default["fingerprint"], mutable["fingerprint"]
  end

  def test_normalizes_source_accessors_and_literal_spelling
    quoted = fingerprint('def sample; "value"; end')["fingerprint"]
    assert_equal quoted, fingerprint("def sample(); 'value'; end")["fingerprint"]
    integer = fingerprint("def sample; 1000; end")["fingerprint"]
    assert_equal integer, fingerprint("def sample(); 1_000; end")["fingerprint"]
  end

  def test_fingerprints_do_not_follow_parser_default_grammar_changes
    code = "def sample\n  [1].map { it }\nend"
    fingerprints = %w[3.3.0 3.4.0].map do |default|
      with_parser_default(default) { fingerprint(code).fetch("fingerprint") }
    end
    assert_equal fingerprints.first, fingerprints.last
  end

  def test_fixed_grammar_is_consistent_across_installed_parser_versions
    code = "def sample\n  [[1].map { it }, defined?((nil)), defined?((nil;))]\nend"
    expected = with_parser_default("3.3.0") { fingerprint(code).fetch("fingerprint") }
    env = MonkeyControl::PristineRuby::CLEAN_ENV
    stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-rjson", "-e", <<~RUBY)
      versions = Gem::Specification.find_all_by_name("prism", ">= 1.4", "< 3").map { |spec| spec.version.to_s }.uniq
      puts JSON.generate(versions)
    RUBY
    assert status.success?, stderr
    versions = JSON.parse(stdout)
    refute_empty versions
    versions.each do |version|
      stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-I", File.expand_path("../../lib", __dir__),
        "-e", <<~RUBY, version, @path)
          gem "prism", ARGV.shift
          require "monkey_control/source"
          require "monkey_control/implementation"
          metadata = MonkeyControl::Implementation.new.capture(type: :instance_method, name: :sample,
            source: MonkeyControl::Source::APPLICATION, location: [ARGV.shift, 1])
          puts JSON.generate(metadata)
        RUBY
      assert status.success?, "Prism #{version}: #{stderr}"
      assert_equal expected, JSON.parse(stdout).fetch("fingerprint"), "Prism #{version}"
    end
  end

  def test_source_rejected_by_fixed_grammar_has_unavailable_coverage
    result = fingerprint("def sample(value = value); value; end")
    assert_nil result["fingerprint"]
    assert_match(/3\.3\.0/, result["unavailable"])
  end

  def test_aliases_singletons_and_blocks
    original = fingerprint("def original; 1; end", name: :aliased)
    assert original["fingerprint"], original.inspect
    singleton = fingerprint("def self.sample; 1; end")
    assert singleton["fingerprint"], singleton.inspect
    block = fingerprint("define_method(:sample) { |x| x + 1 }")
    assert block["fingerprint"], block.inspect
    refute_equal block["fingerprint"], fingerprint("define_method(:sample) { |x| x + 2 }")["fingerprint"]
  end

  def test_attribute_generators_have_unavailable_coverage_even_with_matching_alias_names
    {
      "attr_reader :sample, :other" => "alias_method :sample, :other",
      "attr_accessor :sample" => "alias_method :sample, :sample="
    }.each do |generator, aliasing|
      locations = [generator, "#{generator}\n#{aliasing}"].map do |code|
        File.write(@path, code)
        klass = Class.new
        klass.class_eval(code, @path, 1) # standard:disable Style/EvalWithLocation
        location = klass.instance_method(:sample).source_location
        result = MonkeyControl::Implementation.new.capture(type: :instance_method, name: :sample,
          source: MonkeyControl::Source::APPLICATION, location: location)
        assert_nil result["fingerprint"]
        assert_match(/attribute-generated/, result["unavailable"])
        location
      end
      assert_equal locations.first, locations.last
    end
    ["attr :sample", "attr_reader :sample", "attr_writer :sample", "attr_accessor :sample"].each do |code|
      result = fingerprint(code)
      assert_nil result["fingerprint"]
      assert_match(/attribute-generated/, result["unavailable"])
    end
  end

  def test_same_line_definitions_do_not_hash_an_unrelated_method
    ["attr_reader :sample; def neighbor; :one; end",
      "define_method(:sample) { 1 }; def neighbor; :one; end",
      "def sample; 1; end; def neighbor; 2; end"].each do |code|
      result = fingerprint(code)
      assert_nil result["fingerprint"]
      assert_match(/ambiguous/, result["unavailable"])
    end
  end

  def test_same_line_generated_methods_never_hash_their_installer_definition
    ["define_method(:sample) { 1 }", "attr_reader :sample",
      "callback = proc { 1 }; define_method(:sample, callback)"].each do |generator|
      result = fingerprint("def self.install; #{generator}; unrelated_work; end")
      assert_nil result["fingerprint"], generator
      assert_match(/ambiguous/, result["unavailable"])
    end
  end

  def test_nonfinite_float_literals_are_supported
    result = fingerprint("def sample; 1e1000; end")
    assert result["fingerprint"], result.inspect
  end

  def test_binary_source_identifiers_are_encoded_without_losing_their_bytes
    code = "# encoding: ASCII-8BIT\ndef sample; \xE9; end".b
    original = fingerprint(code, line: 2)
    assert original["fingerprint"], original.inspect
    changed = fingerprint(code.sub("\xE9".b, "\xEA".b), line: 2)
    assert changed["fingerprint"], changed.inspect
    refute_equal original["fingerprint"], changed["fingerprint"]
  end

  def test_source_encoding_literal_tracks_the_file_encoding
    utf8 = fingerprint("# encoding: UTF-8\ndef sample; __ENCODING__; end", line: 2)
    ascii = fingerprint("# encoding: US-ASCII\ndef sample; __ENCODING__; end", line: 2)
    assert utf8["fingerprint"], utf8.inspect
    assert ascii["fingerprint"], ascii.inspect
    refute_equal utf8["fingerprint"], ascii["fingerprint"]
  end

  def test_deeply_nested_method_bodies_are_fingerprinted_without_truncation
    body = "[" * 30 + "1" + "]" * 30
    original = fingerprint("def sample; #{body}; end")
    assert original["fingerprint"], original.inspect
    changed = fingerprint("def sample; #{body.sub("1", "2")}; end")
    refute_equal original["fingerprint"], changed["fingerprint"]
  end

  def test_ambiguous_definitions_and_missing_sources_are_not_fingerprinted
    result = fingerprint("def sample; 1; end; def sample; 2; end")
    assert_nil result["fingerprint"]
    assert_match(/ambiguous/, result["unavailable"])
    result = @tracker.capture(type: :instance_method, name: :sample,
      source: MonkeyControl::Source.gem("rake"), location: ["(eval)", 1])
    assert_nil result["fingerprint"]
    assert result["unavailable"]
    result = @tracker.capture(type: :instance_method, name: :sample,
      source: MonkeyControl::Source.gem("rake"), location: [@path + ".missing", 1])
    assert_nil result["fingerprint"]
    assert result["unavailable"]
  end

  def test_native_methods_use_only_attributable_gem_versions
    tracker = MonkeyControl::Implementation.new(specs: {"example" => Struct.new(:version).new("2.0")})
    native = tracker.capture(type: :instance_method, name: :sample,
      source: MonkeyControl::Source.gem("example"), location: nil)
    assert_match(/\Anative-gem-v1:/, native["fingerprint"])
    assert_equal "2.0", native["version"]
    upgraded = MonkeyControl::Implementation.new(specs: {"example" => Struct.new(:version).new("3.0")})
      .capture(type: :instance_method, name: :sample, source: MonkeyControl::Source.gem("example"), location: nil)
    refute_equal native["fingerprint"], upgraded["fingerprint"]
    unknown = tracker.capture(type: :instance_method, name: :sample,
      source: MonkeyControl::Source::NATIVE_EXTENSION, location: nil)
    assert_nil unknown["fingerprint"]
    assert unknown["unavailable"]
    assert_nil tracker.capture(type: :ancestor, name: "Example",
      source: MonkeyControl::Source.gem("example"), location: nil)
  end
end
