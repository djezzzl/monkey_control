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

    Root = Data.define(:path, :prefix, :source) do
      def include?(candidate)
        candidate == path || candidate.start_with?(prefix)
      end
    end
    private_constant :Root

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

      @app_root = source_root(app_root, Source::APPLICATION)
      # Longest-first so the deepest root wins on nested paths.
      @roots = roots
        .map { |path, source| source_root(path, source) }
        .sort_by { |root| -root.path.length }
        .freeze
      # A fixture app inside a gem checkout belongs to the app, not that gem.
      @app_roots = @roots
        .reject { |root| root.path != @app_root.path && root.include?(@app_root.path) }
        .freeze
      @sources = {}
      freeze
    end

    def source_for(path)
      @sources.fetch(path) { @sources[path] = compute_source(path) }
    end

    private

    def compute_source(path)
      return Source::UNKNOWN if path.nil?
      return Source::CORE if path.start_with?("<internal:")
      return source_for(Regexp.last_match(1)) if path =~ EVAL_CALLER
      return Source::UNKNOWN unless File.absolute_path?(path) # (eval), (irb), relative paths

      # Gems win over the app root: a gem vendored inside the app
      # (vendor/bundle) belongs to the gem, not to the application.
      root_source(path) ||
        installed_gem_source(path) ||
        (@app_root.include?(path) && Source::APPLICATION) ||
        Source::UNKNOWN
    end

    def source_root(path, source)
      path = File.expand_path(path).freeze
      Root.new(path: path, prefix: (path + File::SEPARATOR).freeze, source: source)
    end

    # Compiled extensions install outside full_gem_path (…/extensions/<platform>/…).
    def gem_roots(spec)
      dirs = [spec.full_gem_path]
      dirs << spec.extension_dir if spec.respond_to?(:extension_dir)
      dirs.compact.map { |dir| [dir, Source.gem(spec.name)] }
    end

    def root_source(path)
      roots = @app_root.include?(path) ? @app_roots : @roots
      roots.each do |root|
        return root.source if root.include?(path)
      end
      nil
    end

    def installed_gem_source(path)
      # Ignore an enclosing gem checkout, but still recognize gems vendored in the app.
      path = path.delete_prefix(@app_root.path) if @app_root.include?(path)
      match = INSTALLED_GEM_PATH.match(path)
      match && Source.gem(match[:name])
    end
  end
end
