# frozen_string_literal: true

require "test_helper"
require "fileutils"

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

  def test_normalizes_source_accessors_and_literal_spelling
    quoted = fingerprint('def sample; "value"; end')["fingerprint"]
    assert_equal quoted, fingerprint("def sample(); 'value'; end")["fingerprint"]
    integer = fingerprint("def sample; 1000; end")["fingerprint"]
    assert_equal integer, fingerprint("def sample(); 1_000; end")["fingerprint"]
  end

  def test_aliases_singletons_attributes_and_blocks
    original = fingerprint("def original; 1; end", name: :aliased)
    assert original["fingerprint"], original.inspect
    singleton = fingerprint("def self.sample; 1; end")
    assert singleton["fingerprint"], singleton.inspect
    reader = fingerprint("attr_reader :sample")
    assert reader["fingerprint"], reader.inspect
    assert_equal reader["fingerprint"], fingerprint("attr_reader :sample, :neighbor")["fingerprint"]
    assert_equal reader["fingerprint"], fingerprint('attr_reader "sample"')["fingerprint"]
    assert_equal reader["fingerprint"], fingerprint("attr :sample")["fingerprint"]
    writer = fingerprint("attr_writer :sample", name: :sample=)
    assert writer["fingerprint"], writer.inspect
    assert_equal writer["fingerprint"], fingerprint("attr_accessor :sample", name: :sample=)["fingerprint"]
    assert_equal writer["fingerprint"], fingerprint("attr :sample, true", name: :sample=)["fingerprint"]
    block = fingerprint("define_method(:sample) { |x| x + 1 }")
    assert block["fingerprint"], block.inspect
    refute_equal block["fingerprint"], fingerprint("define_method(:sample) { |x| x + 2 }")["fingerprint"]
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
