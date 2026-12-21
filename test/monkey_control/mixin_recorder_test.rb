# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require "rbconfig"

class MonkeyControl::MixinRecorderTest < Minitest::Test
  def test_records_mixin_and_method_actors_without_reporting_its_hooks
    script = <<~RUBY
      require "json"
      require "monkey_control/mixin_recorder"
      require "monkey_control/scanner"

      MonkeyControl::MixinRecorder.install

      module RecorderFixture
        module Included; end
        module Prepended; end
        module Extended; end

        class Target
          include Included
          prepend Prepended
          extend Extended

          define_method(:defined_by_method) {}
          alias_method :aliased_by_method, :defined_by_method
        end
      end

      snapshot = MonkeyControl::Scanner.new.call
      puts JSON.generate(
        mixins: snapshot.mixin_actors.keys,
        methods: snapshot.method_actors.keys,
        module_ancestors: snapshot.classes.fetch("Module").ancestors,
        kernel_ancestors: snapshot.classes.fetch("Kernel").ancestors
      )
    RUBY

    output, status = Open3.capture2(RbConfig.ruby, "-I", File.expand_path("../../lib", __dir__), "-e", script)
    assert status.success?, output

    result = JSON.parse(output)
    expected_class = "RecorderFixture::Target"
    assert_includes result.fetch("mixins"), [expected_class, "ancestor", "RecorderFixture::Included"]
    assert_includes result.fetch("mixins"), [expected_class, "ancestor", "RecorderFixture::Prepended"]
    assert_includes result.fetch("mixins"), [expected_class, "singleton_ancestor", "RecorderFixture::Extended"]
    assert_includes result.fetch("methods"), [expected_class, "instance_method", "defined_by_method"]
    assert_includes result.fetch("methods"), [expected_class, "instance_method", "aliased_by_method"]
    refute_includes result.fetch("module_ancestors"), "MonkeyControl::MixinRecorder::ModuleHooks"
    refute_includes result.fetch("kernel_ancestors"), "MonkeyControl::MixinRecorder::ModuleHooks"
  end
end
