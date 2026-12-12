# frozen_string_literal: true

module MonkeyControl
  # @api private, except .register_baselines_dir; see docs/api.md.
  class Presets
    DEFAULT_BASELINES_DIR = File.expand_path("baselines", __dir__)

    def self.register_baselines_dir(path)
      @registered_dirs ||= []
      directory = File.expand_path(path)
      @registered_dirs << directory unless @registered_dirs.include?(directory)
    end

    def self.baselines_dirs
      [*(@registered_dirs || []), DEFAULT_BASELINES_DIR].uniq
    end

    def initialize(baselines_dir: nil)
      @baselines_dirs = baselines_dir ? [baselines_dir] : self.class.baselines_dirs
    end

    def find(preset:, ruby:, rails:, required: true)
      candidates = case preset
      when "current", "none" then return nil
      when "ruby" then find_ruby_candidates
      when "rails" then find_rails_candidates
      else raise ConfigError, "Invalid preset #{preset.inspect}."
      end

      ruby_minor = minor_version(ruby)
      rails_minor = (preset == "rails" && rails) ? minor_version(rails) : nil

      candidate = best_candidate(candidates, ruby_minor: ruby_minor, rails_minor: rails_minor)
      if candidate.nil? && required
        raise BaselineNotFoundError, baseline_not_found_message(preset, ruby, rails)
      end

      candidate
    end

    # The rails preset also includes the Ruby baseline: a Rails app may load
    # reviewed standard libraries its default boot doesn't.
    def allowlist(preset:, ruby:, rails:, required: true)
      path = find(preset: preset, ruby: ruby, rails: rails, required: required)
      return required ? Allowlist.new : nil unless path

      paths = [path]
      paths << find(preset: "ruby", ruby: ruby, rails: nil, required: false) if preset == "rails"
      list = Allowlist.new
      paths.compact.each do |baseline|
        Schema.load_entries(baseline, kind: "baseline", required: %w[class type name source_gem]).each do |raw|
          type = raw.fetch("type").to_sym
          list.add(gem: raw.fetch("source_gem"), class_name: raw.fetch("class"), type: type,
            name: Allowlist.coerce_name(raw.fetch("name"), type), source_location: raw["source_location"])
        end
      end
      list
    end

    def available
      @baselines_dirs.flat_map { |dir| Dir.glob(File.join(dir, "*.yml")).sort }.uniq
    end

    private

    def minor_version(v)
      parts = v.to_s.split(".")
      "#{parts[0]}.#{parts[1] || "0"}"
    end

    def find_rails_candidates
      available.select { |p| File.basename(p).include?("-rails-") }
    end

    def find_ruby_candidates
      available.reject { |p| File.basename(p).include?("-rails-") }
    end

    def best_candidate(paths, ruby_minor:, rails_minor:)
      scored = paths.map do |p|
        scored_pair = parse_versions(p)
        next nil unless scored_pair
        path_ruby_minor, path_rails_minor = scored_pair
        score = score_match(path_ruby_minor, path_rails_minor, ruby_minor, rails_minor)
        [score, p]
      end.compact

      best = scored.max_by { |s, _| s }
      (best && best.first >= 0) ? best.last : nil
    end

    def parse_versions(path)
      base = File.basename(path, ".yml")
      if (m = base.match(/\Aruby-(\d+\.\d+)-rails-(\d+\.\d+)\z/))
        [m[1], m[2]]
      elsif (m = base.match(/\Aruby-(\d+\.\d+)\z/))
        [m[1], nil]
      end
    end

    def score_match(path_ruby_minor, path_rails_minor, target_ruby, target_rails)
      ruby_score = version_proximity(path_ruby_minor, target_ruby, exact: !target_rails.nil?)
      return -1 if ruby_score < 0

      if target_rails
        rails_score = path_rails_minor && version_proximity(path_rails_minor, target_rails, exact: true)
        return -1 if rails_score.nil? || rails_score < 0
        ruby_score * 1000 + rails_score
      else
        return -1 if path_rails_minor
        ruby_score
      end
    end

    # Rails baselines are observations of one exact Ruby and Rails series, so
    # only those series match; ruby falls back to an earlier Ruby minor.
    def version_proximity(path_v, target_v, exact: false)
      return (path_v == target_v) ? 100 : -1 if exact

      pa, pb = path_v.split(".").map(&:to_i)
      ta, tb = target_v.split(".").map(&:to_i)
      # Major must match. Path minor must be ≤ target minor.
      return -1 if pa != ta
      return -1 if pb > tb
      # Higher = closer
      100 - (tb - pb)
    end

    def baseline_not_found_message(preset, ruby, rails)
      if preset == "rails"
        supported = available.filter_map { |p| parse_versions(p) }.select(&:last)
          .map { |r, a| "Ruby #{r} with Rails #{a}" }.uniq
        return "No Rails baseline for Ruby #{ruby} with Rails #{rails || "(Rails not loaded)"}. " \
          "Supported: #{supported.empty? ? "(none)" : supported.join(", ")}. " \
          "Use `monkey_control init --preset current` to trust the observed state, " \
          "or `--preset none` to review everything."
      end

      available_list = available.map { |p| File.basename(p) }
      msg = "No baseline found for preset=#{preset}, ruby=#{ruby}, rails=#{rails.inspect}.\n"
      msg << "Available baselines: #{available_list.empty? ? "(none)" : available_list.join(", ")}\n"
      msg << "Try `monkey_control init --preset=current` to snapshot your existing state instead."
      msg
    end
  end
end
