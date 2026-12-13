# frozen_string_literal: true

require_relative "bootstrap/bundler"
require_relative "bootstrap/rails"

module MonkeyControl
  # @api private; see docs/api.md for the public API.
  module Bootstrap
    def self.create_for(config, app_root:)
      case config.bootstrap
      when "rails"
        Rails.new(config: config, app_root: app_root)
      when "bundler"
        Bundler.new(config: config, app_root: app_root)
      else
        raise BootstrapError, "Unknown bootstrap strategy: #{config.bootstrap}"
      end
    end
  end
end
