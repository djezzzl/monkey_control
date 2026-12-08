# frozen_string_literal: true

require_relative "boot"

module DummyRailsApp
  def self.boot
    # Simulate a gem patching ActiveRecord-like core
  end
end

# A class the application owns: its methods are never patches.
class FooClass
  def dummy_rails_app_foo
    :foo
  end
end

# Simulate a "patch" — adds an instance method to Array that didn't exist before.
class Array
  def dummy_rails_app_sum_squares
    map { |x| x * x }.sum
  end
end
