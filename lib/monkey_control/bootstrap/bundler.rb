# frozen_string_literal: true

module MonkeyControl
  module Bootstrap
    class Bundler
      def initialize(config:, app_root:)
        @config = config
        @app_root = app_root
      end

      def load!
        require_gemfile
        @config.require_paths.each do |path|
          require path
        rescue StandardError, ScriptError => e
          raise BootstrapError, "Failed to require #{path.inspect}: #{e.class}: #{e.message}"
        end
      end

      # Mixins the framework itself wires and that are therefore not patches.
      def wired_mixins
        []
      end

      private

      # Works under `bundle exec` and from a plain `ruby` alike.
      def require_gemfile
        require "bundler"
        ::Bundler.ui = ::Bundler::UI::Silent.new # keep stdout for the report
        ::Bundler.require
      rescue StandardError, ScriptError => e
        raise BootstrapError, "Could not require the Gemfile's gems: #{e.class}: #{e.message}"
      end
    end
  end
end
