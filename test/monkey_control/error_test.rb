# frozen_string_literal: true

require "test_helper"

class MonkeyControl::ErrorTest < Minitest::Test
  def test_error_is_standarderror
    assert_operator MonkeyControl::Error, :<, StandardError
  end

  def test_bootstrap_error_inherits_from_error
    assert_operator MonkeyControl::BootstrapError, :<, MonkeyControl::Error
  end

  def test_config_error_inherits_from_error
    assert_operator MonkeyControl::ConfigError, :<, MonkeyControl::Error
  end

  def test_baseline_not_found_error_inherits_from_error
    assert_operator MonkeyControl::BaselineNotFoundError, :<, MonkeyControl::Error
  end
end

