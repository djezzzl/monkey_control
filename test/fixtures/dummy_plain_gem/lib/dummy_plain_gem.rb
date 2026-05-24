# frozen_string_literal: true

module DummyPlainGem
  VERSION = "0.0.1"
end

# Intentionally monkey-patches String — this is the "violation" the fixture exists to demonstrate.
class String
  def dummy_plain_gem_helper
    upcase
  end
end

