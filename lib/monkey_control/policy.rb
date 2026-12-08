# frozen_string_literal: true

require_relative "violation"

module MonkeyControl
  class Policy
    def initialize(snapshot:, allowlist:, todolist:, attribution:, owning_gem:)
      @snapshot = snapshot
      @allowlist = allowlist
      @todolist = todolist
      @attribution = attribution
      @owning_gem = owning_gem
    end

    def violations
      result = []
      @snapshot.classes.each do |class_name, entry|
        owner = @owning_gem.for(class_name)

        check_methods(class_name, entry.instance_methods, :instance_method, owner, result)
        check_methods(class_name, entry.singleton_methods, :singleton_method, owner, result)
        check_ancestors(class_name, entry.ancestors, owner, result)
      end
      result
    end

    private

    def check_methods(class_name, methods, type, owner, result)
      if class_name == "Array"
        p methods
      end
      methods.each do |name, location|
        path = location&.first
        source_gem = @attribution.gem_for(path)

        if name == :dummy_rails_app_sum_squares
          p "GGSS"
          p source_gem
          p owner
          p path
        end
        next if ignored?(source_gem, owner, path)

        if name == :dummy_rails_app_sum_squares
          p "AAASS"
          p path
          p source_gem
        end

        v = classify(class_name, type, name, source_gem, location)
        result << v if v
      end
    end

    def check_ancestors(class_name, ancestors, owner, result)
      ancestors.each do |ancestor_name|
        next if ancestor_name == class_name

        ancestor_entry = @snapshot.classes[ancestor_name]
        # Determine the source_gem of the ancestor module by majority vote on its own methods.
        # If we have no snapshot for it (rare), attribute via :unknown.
        source_gem = if ancestor_entry
          @owning_gem.for(ancestor_name)
        else
          :unknown
        end

        next if ignored?(source_gem, owner, nil)

        v = classify(class_name, :ancestor, ancestor_name, source_gem, nil)
        result << v if v
      end
    end

    def ignored?(source_gem, owner, path)
      # :unknown is never an "owner" — it means we couldn't attribute, not that the
      # class is owned by the unknown gem. Don't let two :unknowns suppress each other.
      return true if source_gem == owner && owner != :unknown
      return true if source_gem == :application
      # C-defined method on a core class: nil source_location, attribution :unknown,
      # owning gem also :unknown (core class). This is the natural state, not a patch.
      return true if source_gem == :unknown && owner == :unknown && path.nil?
      false
    end

    def classify(class_name, type, name, source_gem, location)
      gem_key = source_gem.is_a?(Symbol) ? source_gem.to_s : source_gem

      if @allowlist.allowed?(class_name, type, name, gem_key)
        nil
      elsif @todolist.present?(class_name, type, name, gem_key)
        Violation.new(
          class_name: class_name, type: type, name: name,
          source_gem: source_gem, source_location: location, severity: :warning
        )
      else
        Violation.new(
          class_name: class_name, type: type, name: name,
          source_gem: source_gem, source_location: location, severity: :violation
        )
      end
    end
  end
end


