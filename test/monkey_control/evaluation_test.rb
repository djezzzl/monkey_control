# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"
require "json"

class MonkeyControl::EvaluationTest < Minitest::Test
  LIB = File.expand_path("../../lib", __dir__)

  def setup
    @app = Dir.mktmpdir
    @outside = Dir.mktmpdir
    File.write(File.join(@app, ".monkey_control.yml"), "preset: none\nbootstrap: rails\n")
  end

  def teardown
    FileUtils.remove_entry(@app)
    FileUtils.remove_entry(@outside)
  end

  # Runs script in a fresh process at the app root and returns its JSON output.
  def evaluate(script)
    path = File.join(@app, "evaluate.rb")
    File.write(path, "require \"monkey_control\"\n#{script}")
    stdout, stderr, status = Open3.capture3("ruby", "-I", LIB, path, chdir: @app)
    assert status.success?, stderr
    JSON.parse(stdout)
  end

  def write(dir, relative, code)
    path = File.join(dir, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, code)
    path
  end

  def test_since_reports_only_findings_added_after_the_earlier_snapshot
    early = write(@app, "lib/early.rb", "class Array; def evaluation_early; end; end\n")
    late = write(@app, "lib/late.rb", "class Array; def evaluation_late; end; end\n")

    result = evaluate(<<~RUBY)
      require #{early.dump}
      evaluation = MonkeyControl::Evaluation.new(app_root: Dir.pwd)
      initial = MonkeyControl::Evaluation.capture_snapshot
      require #{late.dump}
      current = MonkeyControl::Evaluation.capture_snapshot
      full = evaluation.call(snapshot: current)
      delta = evaluation.call(snapshot: current, since: initial)
      names = ->(result) { result.violations.select { |v| v.class_name == "Array" }.map(&:name).sort }
      puts JSON.generate(full: names.(full), delta: names.(delta), delta_unused: delta.unused_decisions.length,
        failed: delta.failed?, not_strict: delta.failed?(strict: false))
    RUBY

    assert_equal %w[evaluation_early evaluation_late], result["full"]
    assert_equal %w[evaluation_late], result["delta"]
    assert_equal 0, result["delta_unused"]
    assert result["failed"]
    refute result["not_strict"]
  end

  # The helper container lives outside the application, as Rails' own do.
  def test_rails_wired_helpers_are_exempt_through_the_api
    application_helper = write(@app, "app/helpers/application_helper.rb", "module ApplicationHelper; end\n")
    other_helper = write(@app, "lib/other_helper.rb", "module OtherHelper; end\n")
    controller = write(@outside, "fake_controller.rb", <<~RUBY)
      module AbstractController; module Helpers; end; end
      class FakeController
        include AbstractController::Helpers
        module HelperMethods; include ApplicationHelper, OtherHelper; end
        def self._helpers = HelperMethods
        def self.helpers_path = [#{File.join(@app, "app/helpers").dump}]
      end
    RUBY

    result = evaluate(<<~RUBY)
      require #{application_helper.dump}
      require #{other_helper.dump}
      require #{controller.dump}
      result = MonkeyControl::Evaluation.new(app_root: Dir.pwd).call(snapshot: MonkeyControl::Evaluation.capture_snapshot)
      puts JSON.generate(result.violations.select { |v| v.class_name == "FakeController::HelperMethods" }.map(&:name))
    RUBY

    assert_equal %w[OtherHelper], result
  end

  def test_booting_requires_an_io_for_diagnostics
    File.write(File.join(@app, ".monkey_control.yml"), "preset: none\nbootstrap: bundler\n")

    result = evaluate(<<~RUBY)
      require "stringio"
      begin
        MonkeyControl::Evaluation.new(app_root: Dir.pwd, diagnostics: StringIO.new).call
      rescue ArgumentError => e
        puts JSON.generate([e.message])
      end
    RUBY

    assert_match(/diagnostics must be an IO/, result.first)
  end

  def finding(severity, status = :unapproved)
    MonkeyControl::Violation.new(class_name: "Array", type: :instance_method, name: "x",
      source_gem: "app", source_location: nil, severity: severity, status: status)
  end

  def result(findings, **config)
    MonkeyControl::Evaluation::Result.new(violations: findings, unused_decisions: [],
      config: MonkeyControl::Config.new(config.transform_keys(&:to_s)), stale_decisions: nil, rails_version: nil)
  end

  def test_failed_applies_the_check_gate_and_strict_override
    assert result([finding(:violation)]).failed?
    refute result([finding(:violation)], strict: false).failed?
    assert result([finding(:violation)], strict: false).failed?(strict: true)
    refute result([finding(:warning)]).failed?
    assert result([finding(:warning)], strict_todo: true).failed?
    refute result([finding(:warning, :changed)], strict_todo: true).failed?
    assert result([finding(:warning, :changed)], strict_changes: true).failed?
  end

  def test_findings_are_sorted_regardless_of_discovery_order
    found = ->(class_name, name, gem, location = nil, type: :instance_method, status: :unapproved) do
      MonkeyControl::Violation.new(class_name: class_name, type: type, name: name, source_gem: gem,
        source_location: location, severity: :violation, status: status)
    end
    violations = [
      found.("String", "b", "app"), found.("Array", "z", "app", ["/b.rb", 2]),
      found.("Array", "z", "app", ["/b.rb", 10]), found.("Array", "z", "app", ["/a.rb", 5]),
      found.("Array", "a", "gem"), found.("Array", "a", "app", type: :singleton_method), found.("Array", "a", "app")
    ]
    unused = [found.("Hash", "x", "app", status: :stale_todo), found.("Hash", "x", "app", status: :stale_approval)]
    expected = [
      ["Array", :instance_method, "a", "app", nil], ["Array", :instance_method, "a", "gem", nil],
      ["Array", :instance_method, "z", "app", ["/a.rb", 5]], ["Array", :instance_method, "z", "app", ["/b.rb", 2]],
      ["Array", :instance_method, "z", "app", ["/b.rb", 10]], ["Array", :singleton_method, "a", "app", nil],
      ["String", :instance_method, "b", "app", nil], ["Hash", :instance_method, "x", "app", nil],
      ["Hash", :instance_method, "x", "app", nil]
    ]

    [violations, violations.reverse, violations.shuffle(random: Random.new(1))].each do |order|
      findings = MonkeyControl::Evaluation::Result.new(violations: order, unused_decisions: unused.reverse,
        config: MonkeyControl::Config.new({}), stale_decisions: nil, rails_version: nil).findings
      assert_equal expected, findings.map { |f| [f.class_name, f.type, f.name, f.source_gem, f.source_location] }
      assert_equal %i[stale_approval stale_todo], findings.last(2).map(&:status)
    end
  end
end
