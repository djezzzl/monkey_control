# frozen_string_literal: true

require "bundler/setup"
require_relative "../../monkey_control"
require_relative "../cli"

module MonkeyControl
  class BaselineGenerator
    class Worker
      def run(output, bootstrap, stock_libraries)
        # The Bundler boot must not auto-require application gems into Ruby baselines.
        config = Config.new("bootstrap" => bootstrap)
        bootstrapper = Bootstrap.create_for(config, app_root: Dir.pwd)
        # No MixinRecorder here: a baseline must also cover owner mixins that
        # an evaluation started after boot (Evaluation.capture_snapshot in a
        # loaded suite) has no evidence for. With recording, `check` exempts
        # them anyway, and unused preset entries are never reported.
        bootstrapper.load! if bootstrap == "rails"
        if stock_libraries == "true"
          require_relative "stock_libraries"
          StockLibraries.profile.fetch("requires").each { |library| require library }
        end
        attribution = SourceAttribution.from_bundler(app_root: Dir.pwd)
        snapshot = Scanner.new.call
        provenance = Provenance.new(snapshot: snapshot, pristine: PristineRuby.capture, attribution: attribution)
        violations = Policy.new(snapshot: snapshot, provenance: provenance, wired_mixins: bootstrapper.wired_mixins,
          allowlist: Allowlist.new, todolist: Todolist.new).violations
        entries = violations.filter_map do |patch|
          # Application code is never a curated approval. Users review it explicitly.
          next if patch.source_gem == "application"

          # Removals and visibility changes are never traceable, so the clean
          # boot itself curates them.
          if patch.source_gem == "unknown" && !Violation::UNTRACEABLE_TYPES.include?(patch.type)
            raise Error, "Uncurated #{patch.source_gem} patch: #{patch.class_name} #{patch.name}"
          end
          {
            "class" => patch.class_name, "type" => patch.type.to_s, "name" => patch.name.to_s,
            "source_gem" => patch.source_gem, "source_location" => portable_location(patch.source_location)
          }
        end.sort_by { |entry| entry.values_at("class", "type", "name", "source_gem") }
        File.write(output, {
          "version" => 1, "ruby" => RUBY_VERSION,
          "rails" => defined?(::Rails::VERSION::STRING) ? ::Rails::VERSION::STRING : nil,
          "gems" => Gem.loaded_specs.sort.to_h.transform_values { |spec| spec.version.to_s },
          "entries" => entries
        }.to_yaml)
      end

      private

      def portable_location(location)
        return nil unless location

        path, line = location
        if (caller = SourceAttribution::EVAL_CALLER.match(path))
          normalized, = portable_location([caller[1], line])
          return [path.sub(caller[1], normalized), line]
        end

        roots = Gem.loaded_specs.values.flat_map do |spec|
          [[spec.full_gem_path, "gems/#{spec.name}-#{spec.version}"],
            [spec.extension_dir, "extensions/#{spec.name}-#{spec.version}"]]
        end
        roots.concat(SourceAttribution.stdlib_dirs.map { |dir| [dir, "ruby-stdlib"] })
        root, replacement = roots.sort_by { |dir, _| -dir.length }.find do |dir, _|
          path.start_with?(dir + File::SEPARATOR)
        end
        return [replacement + path.delete_prefix(root), line] if root
        return [path, line] unless File.absolute_path?(path)

        raise Error, "Cannot normalize baseline source location #{path}"
      end
    end
  end
end

MonkeyControl::BaselineGenerator::Worker.new.run(*ARGV)
