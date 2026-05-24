# frozen_string_literal: true

module MonkeyControl
  class Error < StandardError; end
  class BootstrapError < Error; end
  class ConfigError < Error; end
  class BaselineNotFoundError < Error; end
end

