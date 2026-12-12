# frozen_string_literal: true

module MonkeyControl
  module Bootstrap
    class Rails
      # Application classes may redefine these for domain purposes.
      SUBMODULE = Module.instance_method(:<)
      NAME = Module.instance_method(:name)
      ANCESTORS = Module.instance_method(:ancestors)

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
          force_eager_load
          require env_path
          # Lazily loaded code (and on_load hooks it triggers) may patch too.
          ::Rails.application.eager_load! if defined?(::Rails.application) && ::Rails.application
        rescue StandardError, ScriptError => e
          raise BootstrapError, "Loading #{env_path} failed: #{e.class}: #{e.message}"
        end
      end

      # Rails gives controllers (and mailers) the helpers under their
      # `helpers_path` by mixing them into a helper container it generates for
      # each class (`_helpers`, e.g. ApplicationController::HelperMethods). With
      # the default `helper :all`, the application's ApplicationHelper lands in
      # Rails' own controllers' containers too. That is the documented helper
      # mechanism, not someone patching those classes: only these
      # [container, helper module] pairs are exempt. The same helper mixed in
      # anywhere else, or any other module added to a container, is reported.
      def wired_mixins
        return [] unless defined?(::AbstractController::Helpers)

        helpers = ::AbstractController::Helpers
        ObjectSpace.each_object(Class).select { |klass| SUBMODULE.bind_call(klass, helpers) }.flat_map do |klass|
          container = klass._helpers if klass.respond_to?(:_helpers)
          container_name = NAME.bind_call(container) if container.is_a?(Module)
          paths = klass.respond_to?(:helpers_path) ? Array(klass.helpers_path) : []
          next [] unless container_name && paths.any?

          prefixes = paths.map { |path| File.join(File.expand_path(path.to_s), "") }
          ANCESTORS.bind_call(container).filter_map do |helper|
            name = NAME.bind_call(helper)
            file = helper_file(name)
            [container_name, name] if file && prefixes.any? { |prefix| file.start_with?(prefix) }
          end
        end.uniq
      end

      private

      def helper_file(name)
        name && Object.const_source_location(name)&.first
      rescue NameError
        nil
      end

      # Rails' generated test environment eager loads only when CI is set, and
      # eager loading also loads framework namespaces and routes that
      # Application#eager_load! alone doesn't. Booting as production and CI do
      # makes every scan observe the same runtime wherever it runs.
      def force_eager_load
        application_path = File.join(@app_root, "config", "application.rb")
        return unless File.exist?(application_path)

        require application_path
        app = ::Rails.application if defined?(::Rails.application)
        return if app.nil? || app.initialized?

        # Right after config/environments/*.rb, exactly where CI=true sets it,
        # so every later initializer sees the same value. Explicit `after`
        # also stops Rails from depending on the app's own last initializer.
        app.class.initializer(:monkey_control_eager_load,
          after: :load_environment_config, before: :load_environment_hook) do |application|
          application.config.eager_load = true
        end
      end
    end
  end
end
