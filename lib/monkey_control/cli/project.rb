# frozen_string_literal: true

require_relative "../../monkey_control"

module MonkeyControl
  class CLI
    class Project
      attr_reader :config_path, :allowed_dir, :todo_path

      def initialize(stderr)
        @stderr = stderr
        @root = Dir.pwd
        @config_path = File.join(@root, ".monkey_control.yml")
        @allowed_dir = File.join(@root, ".monkey_control/allowed")
        @todo_path = File.join(@root, ".monkey_control/todo.yml")
      end

      def violations(config, allowlist:, todolist:)
        boot(config)
        snapshot = Scanner.new.call
        provenance = Provenance.new(
          snapshot: snapshot, pristine: PristineRuby.capture,
          attribution: SourceAttribution.from_bundler(app_root: @root)
        )
        Policy.new(snapshot: snapshot, allowlist: allowlist, todolist: todolist,
          provenance: provenance, excluded_sources: config.exclude_gems).violations
      end

      def rails_version
        ::Rails.version.to_s if defined?(::Rails.version)
      end

      def with_writer_lock
        dir = File.dirname(@todo_path)
        FileUtils.mkdir_p(dir)
        # Keep the lock file: unlinking it would let writers lock different inodes.
        File.open(File.join(dir, "write.lock"), "a") do |lock|
          unless lock.flock(File::LOCK_EX | File::LOCK_NB)
            raise ConfigError, "Another monkey_control init or review is running. Retry after it finishes."
          end
          yield
        end
      end

      private

      def boot(config)
        original = $stdout
        $stdout = @stderr
        Bootstrap.create_for(config, app_root: @root).load!
      ensure
        $stdout = original
      end
    end
  end
end
