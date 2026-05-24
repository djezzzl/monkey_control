# frozen_string_literal: true

module MonkeyControl
  module Bootstrap
    class Bundler
      def initialize(config:, app_root:)
        @config = config
        @app_root = app_root
      end

      def load!
        if defined?(::Bundler)
          begin
            ::Bundler.require
          rescue => e
            raise BootstrapError, "Bundler.require failed: #{e.class}: #{e.message}"
          end
        end

        @config.require_paths.each do |path|
          require path
        rescue LoadError => e
          raise BootstrapError, "Failed to require #{path.inspect}: #{e.message}"
        end
      end
    end
  end
end

