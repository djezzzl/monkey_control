# frozen_string_literal: true

module MonkeyControl
  module Bootstrap
    class Rails
      def initialize(config:, app_root:)
        @config = config
        @app_root = app_root
      end

      def load!
        env_path = File.join(@app_root, "config", "environment.rb")
        unless File.exist?(env_path)
          raise BootstrapError, "config/environment.rb not found at #{env_path}. " \
                                "Run from a Rails app root, or set bootstrap: bundler in .monkey_control.yml."
        end

        ENV["RAILS_ENV"] ||= "test"

        begin
          require env_path
          # Lazily loaded code (and on_load hooks it triggers) may patch too.
          ::Rails.application.eager_load! if defined?(::Rails.application) && ::Rails.application
        rescue StandardError, ScriptError => e
          raise BootstrapError, "Loading #{env_path} failed: #{e.class}: #{e.message}"
        end
      end
    end
  end
end

