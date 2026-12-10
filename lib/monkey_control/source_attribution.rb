# frozen_string_literal: true

require "rbconfig"
require_relative "source"

module MonkeyControl
  # Maps a source file path to the Source that owns it.
  class SourceAttribution
    OWN_ROOT = File.expand_path("../..", __dir__)

    # RubyGems install layout: .../gems/<name>-<version>/...
    INSTALLED_GEM_PATH = %r{/gems/(?<name>[^/]+?)-\d[^/]*/}

    # Ruby 3.3+ labels code eval'd without a file as "(eval at <caller>:<line>)".
    EVAL_CALLER = /\A\(eval at (.+):\d+\)\z/

    def self.from_bundler(app_root:)
      require "bundler"
      ::Bundler.ui = ::Bundler::UI::Silent.new # keep stdout for the report
      new(specs: Bundler.load.specs.to_a, app_root: app_root)
    end

    def self.stdlib_dirs
      RbConfig::CONFIG.values_at("rubylibdir", "rubyarchdir").compact.uniq
    end

    def initialize(specs:, app_root:, stdlib_dirs: self.class.stdlib_dirs)
      roots = specs.flat_map { |spec| gem_roots(spec) }
      roots << [OWN_ROOT, Source.gem("monkey_control")]
      roots += stdlib_dirs.map { |dir| [dir, Source::STDLIB] }

      # Longest-first so the deepest root wins on nested paths.
      @roots = roots
        .map { |path, source| [File.expand_path(path).freeze, source] }
        .sort_by { |path, _| -path.length }
        .freeze
      @app_root = File.expand_path(app_root).freeze
      freeze
    end

    def source_for(path)
      return Source::UNKNOWN if path.nil?
      return Source::CORE if path.start_with?("<internal:")
      return source_for(Regexp.last_match(1)) if path =~ EVAL_CALLER
      return Source::UNKNOWN unless File.absolute_path?(path) # (eval), (irb), relative paths

      # Gems win over the app root: a gem vendored inside the app
      # (vendor/bundle) belongs to the gem, not to the application.
      root_source(path) ||
        installed_gem_source(path) ||
        (inside?(path, @app_root) && Source::APPLICATION) ||
        Source::UNKNOWN
    end

    private

    # Compiled extensions install outside full_gem_path (…/extensions/<platform>/…).
    def gem_roots(spec)
      dirs = [spec.full_gem_path]
      dirs << spec.extension_dir if spec.respond_to?(:extension_dir)
      dirs.compact.map { |dir| [dir, Source.gem(spec.name)] }
    end

    def root_source(path)
      @roots.each do |root, source|
        # A fixture/example app can live inside a gem checkout. Only a gem
        # nested inside that app, not its enclosing checkout, takes precedence.
        next if root != @app_root && inside?(@app_root, root) && inside?(path, @app_root)

        return source if inside?(path, root)
      end
      nil
    end

    def inside?(path, root)
      path == root || path.start_with?(root + File::SEPARATOR)
    end

    def installed_gem_source(path)
      # Ignore an enclosing gem checkout, but still recognize gems vendored in the app.
      path = path.delete_prefix(@app_root) if inside?(path, @app_root)
      match = INSTALLED_GEM_PATH.match(path)
      match && Source.gem(match[:name])
    end
  end
end
