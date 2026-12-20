# frozen_string_literal: true

require "rbconfig"
require_relative "source"

module MonkeyControl
  # Maps a source file path to the Source that owns it.
  # @api private; see docs/api.md for the public API.
  class SourceAttribution
    OWN_ROOT = File.expand_path("../..", __dir__)

    # RubyGems install layout: .../gems/<name>-<version>/...
    INSTALLED_GEM_PATH = %r{/gems/(?<name>[^/]+?)-\d[^/]*/}

    # Ruby 3.3+ labels code eval'd without a file as "(eval at <caller>:<line>)".
    EVAL_CALLER = /\A\(eval at (.+):\d+\)\z/

    Root = Data.define(:path, :prefix, :source) do
      def self.for(path, source = nil)
        path = File.expand_path(path).freeze
        new(path: path, prefix: (path + File::SEPARATOR).freeze, source: source)
      end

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

      @app_root = Root.for(app_root, Source::APPLICATION)
      # Longest-first so the deepest root wins on nested paths.
      @roots = roots
        .map { |path, source| Root.for(path, source) }
        .sort_by { |root| -root.path.length }
        .freeze
      # A fixture app inside a gem checkout belongs to the app, not that gem.
      @app_roots = @roots
        .reject { |root| root.path != @app_root.path && root.include?(@app_root.path) }
        .freeze
      @root_sources = @roots.each_with_object({}) { |root, index| index[root.path] ||= root.source }.freeze
      # Compatibility of two non-ASCII strings depends only on their encodings.
      @non_ascii_prefixes = @roots.map(&:prefix).reject(&:ascii_only?).uniq(&:encoding).freeze
      @dependencies = specs.to_h { |spec| [spec.name, runtime_dependency_names(spec)] }.freeze
      @sources = {}
      freeze
    end

    # Whether the gem source declares the other gem as a runtime dependency.
    def depends_on?(source, dependency)
      source.gem? && dependency.gem? && @dependencies.fetch(source.name, []).include?(dependency.name)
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

    # Compiled extensions install outside full_gem_path (…/extensions/<platform>/…).
    def runtime_dependency_names(spec)
      spec.respond_to?(:runtime_dependencies) ? spec.runtime_dependencies.map(&:name) : []
    end

    def gem_roots(spec)
      dirs = [spec.full_gem_path]
      dirs << spec.extension_dir if spec.respond_to?(:extension_dir)
      dirs.compact.map { |dir| [dir, Source.gem(spec.name)] }
    end

    def root_source(path)
      in_app = @app_root.include?(path)
      return scan_roots(in_app ? @app_roots : @roots, path) if encoding_sensitive?(path)

      walk_roots(path, in_app)
    end

    # Looks up the path itself, then each prefix ending before a separator,
    # deepest first, so the longest enclosing root wins (@root_sources keeps
    # the first of duplicate roots in longest-first order). For an app path
    # the walk stops at the app root: a gem checkout enclosing a fixture app
    # does not own it, while gems nested inside the app still do.
    def walk_roots(path, in_app)
      shortest = in_app ? @app_root.path.length : 1
      length = path.length
      while length && length >= shortest
        candidate = (length == path.length) ? path : path[0, length]
        source = @root_sources[candidate]
        return source if source

        length = path.rindex(File::SEPARATOR, length - 1)
      end
      nil
    end

    # Hash lookups never compare encodings, but prefix matching raises
    # Encoding::CompatibilityError for incompatible non-ASCII strings. Such
    # paths take the ordered scan so they fail exactly where matching would.
    def encoding_sensitive?(path)
      !path.ascii_only? && @non_ascii_prefixes.any? { |prefix| !Encoding.compatible?(path, prefix) }
    end

    def scan_roots(roots, path)
      roots.each { |root| return root.source if root.include?(path) }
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
