# frozen_string_literal: true

module MonkeyControl
  class GemAttribution
    def self.from_bundler(app_root:)
      specs = Bundler.load.specs.to_a
      new(specs: specs, app_root: app_root)
    end

    def initialize(specs:, app_root:)
      @app_root = File.expand_path(app_root).freeze
      # Sort prefixes longest-first so deeper paths win on overlap.
      @prefixes = specs
        .map { |s| [File.expand_path(s.full_gem_path), s.name] }
        .sort_by { |path, _| -path.length }
        .freeze
      freeze
    end

    def gem_for(path)
      return :unknown if path.nil?
      return :unknown if path.start_with?("(") # (eval), (irb), etc.

      expanded = File.expand_path(path)

      return :application if expanded.start_with?(@app_root + File::SEPARATOR) ||
        expanded == @app_root

      @prefixes.each do |prefix, name|
        return name if expanded.start_with?(prefix + File::SEPARATOR) || expanded == prefix
      end

      :unknown
    end
  end
end

