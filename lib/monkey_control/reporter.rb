# frozen_string_literal: true

require "json"

module MonkeyControl
  # @api public: see docs/api.md.
  class Reporter
    FORMATS = %i[human json].freeze

    def initialize(io: $stdout, format: :human)
      raise ArgumentError, "format must be one of #{FORMATS}" unless FORMATS.include?(format)
      @io = io
      @format = format
    end

    def report(violations)
      case @format
      when :human then report_human(violations)
      when :json then report_json(violations)
      end
    end

    private

    def report_human(violations)
      if violations.empty?
        @io.puts "✓ No violations found."
        return
      end

      by_severity = violations.group_by(&:severity)
      violations_only = by_severity[:violation] || []
      warnings_only = by_severity[:warning] || []
      changes, warnings_only = warnings_only.partition { |v| v.status == :changed }
      stale, warnings_only = warnings_only.partition { |v| %i[stale_approval stale_todo].include?(v.status) }

      unless violations_only.empty?
        @io.puts "✗ #{violations_only.length} violation(s):"
        print_grouped(violations_only)
      end

      unless warnings_only.empty?
        @io.puts
        @io.puts "⚠ #{warnings_only.length} warning(s) (in todo.yml — debt to address):"
        print_grouped(warnings_only)
      end
      unless changes.empty?
        @io.puts
        @io.puts "⚠ #{changes.length} changed approval(s) (review implementation changes):"
        print_grouped(changes)
      end
      unless stale.empty?
        @io.puts
        @io.puts "⚠ #{stale.length} unused decision(s) (review --prune or init --force --preset <preset> --prune):"
        print_grouped(stale)
      end
    end

    def print_grouped(list)
      list.group_by(&:source_gem).sort_by { |gem, _| gem.to_s }.each do |gem, vs|
        @io.puts "  #{gem}:"
        vs.each do |v|
          @io.puts "    #{format_one(v)}"
          if v.status == :changed
            @io.puts "      previous: #{Implementation.describe(v.previous_implementation)}"
            @io.puts "      current: #{Implementation.describe(v.implementation)}"
          end
        end
      end
    end

    def format_one(v)
      label = case v.type
      when :instance_method then "#{v.class_name}##{v.name}"
      when :singleton_method then "#{v.class_name}.#{v.name}"
      when :ancestor then "#{v.class_name} <- #{v.name}"
      when :singleton_ancestor then "#{v.class_name}.singleton_class <- #{v.name}"
      when :removed_instance_method then "#{v.class_name}##{v.name} (removed)"
      when :removed_singleton_method then "#{v.class_name}.#{v.name} (removed)"
      when *Violation::VISIBILITY_TYPES
        separator = v.type.to_s.start_with?("instance_") ? "#" : "."
        "#{v.class_name}#{separator}#{v.name} (visibility: #{v.type.to_s.split("_").last})"
      end
      loc = v.source_location ? "  (#{v.source_location[0]}:#{v.source_location[1]})" : ""
      decision = case v.status
      when :stale_approval then " (unused approval)"
      when :stale_todo then " (unused todo)"
      else ""
      end
      "#{label}#{loc}#{decision}"
    end

    def report_json(violations)
      @io.puts JSON.pretty_generate(
        count: violations.length,
        violations: violations.map do |v|
          body = {
            "class" => v.class_name,
            "type" => v.type.to_s,
            "name" => v.name.to_s,
            "source_gem" => v.source_gem.to_s,
            "source_location" => v.source_location,
            "severity" => v.severity.to_s
          }
          body["status"] = v.status.to_s if v.status != :unapproved
          body["implementation"] = v.implementation if v.implementation
          body["previous_implementation"] = v.previous_implementation if v.previous_implementation
          body
        end
      )
    end
  end
end
