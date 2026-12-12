# frozen_string_literal: true

require "test_helper"
require "monkey_control/reporter"
require "monkey_control/violation"
require "stringio"
require "json"

class MonkeyControl::ReporterTest < Minitest::Test
  def make_violation(class_name, name, gem, severity: :violation, type: :instance_method)
    MonkeyControl::Violation.new(
      class_name: class_name, type: type, name: name,
      source_gem: gem, source_location: ["/x/y.rb", 1], severity: severity
    )
  end

  def test_human_format_groups_by_gem
    io = StringIO.new
    violations = [
      make_violation("String", :blank?, "activesupport"),
      make_violation("Array", :sum, "activesupport"),
      make_violation("ActiveRecord::Base", "Devise::Models", "devise", type: :ancestor)
    ]

    MonkeyControl::Reporter.new(io: io, format: :human).report(violations)

    output = io.string
    assert_match(/activesupport/, output)
    assert_match(/devise/, output)
    assert_match(/String#blank\?/, output)
    assert_match(/Array#sum/, output)
    assert_match(/ActiveRecord::Base.+Devise::Models/, output)
  end

  def test_human_format_labels_removed_methods
    io = StringIO.new
    violations = [
      make_violation("String", :squeeze, "unknown", type: :removed_instance_method),
      make_violation("File", :exist?, "unknown", type: :removed_singleton_method)
    ]

    MonkeyControl::Reporter.new(io: io, format: :human).report(violations)

    assert_match(/String#squeeze \(removed\)/, io.string)
    assert_match(/File\.exist\? \(removed\)/, io.string)
  end

  def test_human_format_separates_warnings_from_violations
    io = StringIO.new
    v = make_violation("String", :blank?, "activesupport")
    w = make_violation("String", :present?, "activesupport", severity: :warning)

    MonkeyControl::Reporter.new(io: io, format: :human).report([v, w])
    output = io.string

    assert_match(/violation/i, output)
    assert_match(/warning|todo/i, output)
  end

  def test_human_format_prints_summary_when_no_violations
    io = StringIO.new
    MonkeyControl::Reporter.new(io: io, format: :human).report([])
    assert_match(/no.+violations/i, io.string)
  end

  def test_json_format_produces_parseable_output
    io = StringIO.new
    violations = [make_violation("String", :blank?, "activesupport")]

    MonkeyControl::Reporter.new(io: io, format: :json).report(violations)
    parsed = JSON.parse(io.string)

    assert_equal 1, parsed["violations"].length
    assert_equal "String", parsed["violations"][0]["class"]
    assert_equal "blank?", parsed["violations"][0]["name"]
    assert_equal "activesupport", parsed["violations"][0]["source_gem"]
    assert_equal "violation", parsed["violations"][0]["severity"]
  end

  def test_json_format_includes_summary
    io = StringIO.new
    MonkeyControl::Reporter.new(io: io, format: :json).report([])
    parsed = JSON.parse(io.string)
    assert_equal 0, parsed["count"]
  end

  def test_unused_decisions_are_not_labeled_as_active_todo_debt
    io = StringIO.new
    warnings = %i[stale_approval stale_todo].map do |status|
      MonkeyControl::Violation.new(class_name: "String", type: :instance_method, name: :gone,
        source_gem: "application", source_location: nil, severity: :warning, status: status)
    end

    MonkeyControl::Reporter.new(io: io).report(warnings)

    assert_includes io.string, "2 unused decision(s)"
    assert_includes io.string, "unused approval"
    assert_includes io.string, "unused todo"
    refute_includes io.string, "debt to address"
  end
end
