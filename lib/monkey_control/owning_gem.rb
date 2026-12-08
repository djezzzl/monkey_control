# frozen_string_literal: true

module MonkeyControl
  class OwningGem
    def initialize(snapshot, attribution)
      @snapshot = snapshot
      @attribution = attribution
      @cache = {}
    end

    def for(class_name)
      return @cache[class_name] if @cache.key?(class_name)
      @cache[class_name] = compute(class_name)
    end

    private

    def compute(class_name)
      entry = @snapshot.classes[class_name]
      return :unknown if entry.nil?

      counts = Hash.new(0)

      entry.instance_methods.each_value do |loc|
        counts[@attribution.gem_for(loc&.first)] += 1
      end
      entry.singleton_methods.each_value do |loc|
        counts[@attribution.gem_for(loc&.first)] += 1
      end

      return :unknown if counts.empty?

      # Pick the highest-count gem. On tie, deterministic: pick alphabetically
      # by stringified key (with :unknown / :application sorting after named gems).
      counts.max_by { |gem, n| [n, sort_key(gem)] }.first
    end

    def sort_key(gem)
      case gem
      when :unknown then "~~~unknown"
      when :application then "~~application"
      else gem.to_s
      end
    end
  end
end

