# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "monkey_control"
require "minitest/autorun"

FIXTURES_DIR = File.expand_path("fixtures", __dir__)
