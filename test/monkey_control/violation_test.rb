# frozen_string_literal: true

require "test_helper"
require "monkey_control/violation"

class MonkeyControl::ViolationTest < Minitest::Test
  def test_builds_method_violation
    v = MonkeyControl::Violation.new(
      class_name: "String",
      type: :instance_method,
      name: :blank?,
      source_gem: "activesupport",
      source_location: ["/gems/activesupport-7.1/lib/blank.rb", 24],
      severity: :violation
    )

    assert_equal "String", v.class_name
    assert_equal :instance_method, v.type
    assert_equal :blank?, v.name
    assert_equal "activesupport", v.source_gem
    assert_equal :violation, v.severity
    assert_predicate v, :frozen?
  end

  def test_severity_must_be_violation_or_warning
    assert_raises(ArgumentError) do
      MonkeyControl::Violation.new(
        class_name: "X", type: :instance_method, name: :y,
        source_gem: "g", source_location: nil, severity: :nope
      )
    end
  end

  def test_type_must_be_one_of_three
    assert_raises(ArgumentError) do
      MonkeyControl::Violation.new(
        class_name: "X", type: :weird, name: :y,
        source_gem: "g", source_location: nil, severity: :violation
      )
    end
  end

  def test_ancestor_violation_uses_string_name
    v = MonkeyControl::Violation.new(
      class_name: "ActiveRecord::Base",
      type: :ancestor,
      name: "Devise::Models",
      source_gem: "devise",
      source_location: ["/gems/devise-4.9/lib/models.rb", 1],
      severity: :violation
    )

    assert_equal "Devise::Models", v.name
  end
end

