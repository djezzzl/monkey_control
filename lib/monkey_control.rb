# frozen_string_literal: true

# The scanner and its reports must see the same standard-library surface.
require "json"
require "psych"
require "date"
require "time"
require "bundler"

require_relative "monkey_control/version"
require_relative "monkey_control/error"
require_relative "monkey_control/snapshot"
require_relative "monkey_control/violation"
require_relative "monkey_control/scanner"
require_relative "monkey_control/source"
require_relative "monkey_control/implementation"
require_relative "monkey_control/source_attribution"
require_relative "monkey_control/pristine_ruby"
require_relative "monkey_control/provenance"
require_relative "monkey_control/allowlist"
require_relative "monkey_control/todolist"
require_relative "monkey_control/policy"
require_relative "monkey_control/stale_decisions"
require_relative "monkey_control/config"
require_relative "monkey_control/bootstrap"
require_relative "monkey_control/reporter"
require_relative "monkey_control/presets"

module MonkeyControl
end
