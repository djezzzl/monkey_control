# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "error"
require_relative "snapshot"

module MonkeyControl
  # What a plain `ruby` process looks like before Bundler, gems or the
  # application load anything. Classes, methods and mixins found here are the
  # natural state of Ruby itself, whatever file they happen to live in.
  class PristineRuby
    SCANNER_PATH = File.expand_path("scanner", __dir__)

    CAPTURE_SCRIPT = <<~RUBY
      require #{SCANNER_PATH.dump}
      classes = MonkeyControl::Scanner.new.call.classes.transform_values(&:to_h)
      $stdout.binmode
      $stdout.write(Marshal.dump(classes))
    RUBY

    # Keep the child free of the parent's Bundler setup.
    CLEAN_ENV = %w[RUBYOPT RUBYLIB RUBYGEMS_GEMDEPS BUNDLE_GEMFILE BUNDLE_LOCKFILE BUNDLE_BIN_PATH BUNDLER_SETUP BUNDLER_VERSION]
      .to_h { |var| [var, nil] }.freeze

    def self.capture
      output, status = Open3.capture2(CLEAN_ENV, RbConfig.ruby, "-e", CAPTURE_SCRIPT, binmode: true)
      raise Error, "Could not capture a pristine Ruby snapshot (exit #{status.exitstatus})" unless status.success?

      classes = Marshal.load(output).transform_values { |attrs| Snapshot::ClassEntry.new(**attrs) }
      new(Snapshot.new(classes: classes))
    end

    def initialize(snapshot)
      @classes = snapshot.classes
    end

    def defines?(class_name)
      @classes.key?(class_name)
    end

    # True when the method exists in plain Ruby with this exact location, i.e. it
    # was neither added nor redefined after boot.
    def method?(class_name, type, name, location)
      entry = @classes[class_name]
      return false if entry.nil?

      own = own_methods(entry, type)
      return true if own.key?(name) && own[name] == location

      # Plain Ruby mixes anonymous modules in too (syntax_suggest into SyntaxError).
      entry.anonymous_mixin_methods.fetch(type, []).include?([name, location])
    end

    def mixin?(class_name, type, module_name)
      entry = @classes[class_name]
      return false if entry.nil?

      mixins = (type == :singleton_ancestor) ? entry.singleton_ancestors : entry.ancestors
      mixins.include?(module_name)
    end

    # Methods the scanned class lost compared with plain Ruby: its own methods
    # since removed or undefined, and inherited plain-Ruby ones it newly
    # undefines. Hiding a method that only appeared during boot takes nothing
    # away from plain Ruby.
    def removed_methods(entry, type)
      pristine = @classes[entry.name]
      return [] if pristine.nil?

      lost = own_methods(pristine, type).keys - own_methods(entry, type).keys
      newly_undefined = entry.undefined_methods.fetch(type, {}).reject do |name, owners|
        pristine.undefined_methods.fetch(type, {}).key?(name) || owners.none? { |owner| defined_in_plain_ruby?(*owner, name) }
      end
      lost | newly_undefined.keys
    end

    # Locations (nil for native code) of every method the class has in plain Ruby.
    def method_locations(class_name)
      entry = @classes[class_name]
      return [] if entry.nil?

      entry.instance_methods.values + entry.singleton_methods.values
    end

    private

    def own_methods(entry, type)
      (type == :singleton_method) ? entry.singleton_methods : entry.instance_methods
    end

    def defined_in_plain_ruby?(class_name, type, name)
      entry = @classes[class_name]
      !entry.nil? && own_methods(entry, type).key?(name)
    end
  end
end
