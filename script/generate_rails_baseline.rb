# frozen_string_literal: true

# Generates the curated Rails baseline for the running Ruby and one exact Rails
# version from that version's own `rails new` application:
#
#   ruby script/generate_rails_baseline.rb RAILS_VERSION [--update] [--tool PATH] [--out DIR] [--check]
#
# The baseline and the generating app's Gemfile and Gemfile.lock are written
# under DIR (default: this checkout; a temporary directory with --check) at lib/monkey_control/baselines/ and
# provenance/. Without --update the recorded lock is reused, so the result is
# reproducible. --check then fails unless the results equal this checkout's
# shipped files, and verifies the tool's shipped baseline on the app:
# `init --preset rails` leaves nothing to review, `check` passes with and
# without CI, and new application patches are still reported. The "Generate baselines" workflow is
# the authoritative runner.

require "fileutils"
require "open3"
require "optparse"
require "rbconfig"
require "tmpdir"
require "yaml"

# An installed Bundler newer than Ruby's own, as setup-ruby and many CI images
# provide. Update deliberately together with regenerated baselines.
INSTALLED_BUNDLER = "4.1.2"

root = File.expand_path("..", __dir__)
options = {tool: root, out: nil, update: false, check: false}
OptionParser.new do |parser|
  parser.on("--update") { options[:update] = true }
  parser.on("--check") { options[:check] = true }
  parser.on("--tool PATH") { |path| options[:tool] = File.expand_path(path) }
  parser.on("--out DIR") { |dir| options[:out] = File.expand_path(dir) }
end.parse!
rails = ARGV.fetch(0) { abort "Usage: ruby #{$PROGRAM_NAME} RAILS_VERSION [--update] [--tool PATH] [--out DIR] [--check]" }
abort "Pass an exact Rails version such as 8.1.4.1" unless rails.match?(/\A\d+\.\d+\.\d+(\.\d+)?\z/)
abort "#{options[:tool]} has no monkey_control.gemspec" unless File.file?(File.join(options[:tool], "monkey_control.gemspec"))

minor = ->(version) { version.split(".").first(2).join(".") }
name = "ruby-#{minor.call(RUBY_VERSION)}-rails-#{minor.call(rails)}"
recorded = File.join(root, "provenance", name)
recorded_lock = File.join(recorded, "Gemfile.lock")
locked = File.exist?(recorded_lock) && !options[:update]

# Never inherit the invoking bundle, Ruby preloads, or a CI-dependent setting.
clean_env = ENV.keys.grep(/\ABUNDLER?_/).to_h { |key| [key, nil] }
  .merge("RUBYOPT" => nil, "RUBYLIB" => nil, "RUBYGEMS_GEMDEPS" => nil, "RAILS_ENV" => "test", "CI" => nil)
run = lambda do |*command, chdir:, env: {}, exit_status: 0|
  log, status = Open3.capture2e(clean_env.merge(env), RbConfig.ruby, *command, chdir: chdir)
  abort "ruby #{command.join(" ")} exited #{status.exitstatus}, expected #{exit_status}:\n#{log}" unless status.exitstatus == exit_status
  log
end

default_bundler = Gem::Specification.find_all_by_name("bundler").find(&:default_gem?)&.version&.to_s
abort "Ruby #{RUBY_VERSION} has no default Bundler" unless default_bundler
abort "Bundler #{INSTALLED_BUNDLER} is Ruby's default; choose another" if default_bundler == INSTALLED_BUNDLER
if Gem::Specification.find_all_by_name("bundler", INSTALLED_BUNDLER).all?(&:default_gem?)
  run.call("-S", "gem", "install", "--no-document", "bundler", "-v", INSTALLED_BUNDLER, chdir: root)
end

Dir.mktmpdir("monkey-control-rails") do |tmp|
  # Never read the invoking user's ~/.bundle (config or plugins): its settings
  # would change what is installed and booted.
  clean_env["BUNDLE_USER_HOME"] = File.join(tmp, "bundle-home")
  # Check mode compares fresh results with this checkout, so never overwrite it.
  options[:out] ||= options[:check] ? File.join(tmp, "out") : root
  # The app's Gemfile.lock records this relative path, not a machine path.
  File.symlink(options[:tool], File.join(tmp, "monkey_control"))

  generator = File.join(tmp, "generator")
  FileUtils.mkdir_p(generator)
  File.write(File.join(generator, "Gemfile"), %(source "https://rubygems.org"\ngem "rails", "#{rails}"\n))
  generator_env = {"BUNDLE_GEMFILE" => File.join(generator, "Gemfile")}
  run.call("-S", "bundle", "_#{default_bundler}_", "install", "--quiet", chdir: generator, env: generator_env)
  # A genuine default application: every framework and default Gemfile gem.
  run.call("-S", "bundle", "_#{default_bundler}_", "exec", "rails", "new", "app",
    "--skip-bundle", "--skip-git", "--no-rc", chdir: tmp, env: generator_env)
  app = File.join(tmp, "app")

  # `rails new` writes a version range; pin the exact target.
  gemfile = File.read(File.join(app, "Gemfile")).sub(/^gem "rails", .*$/) { %(gem "rails", "#{rails}") }
  gemfile = gemfile.sub(/\n*\z/, "\n\n") + %(gem "monkey_control", path: "../monkey_control"\n)
  if locked
    unless File.read(File.join(recorded, "Gemfile")) == gemfile
      abort "`rails new` produced a different Gemfile than #{recorded}/Gemfile; rerun with --update and review"
    end
    unless File.read(recorded_lock)[/^BUNDLED WITH\n\s+(\S+)/, 1] == default_bundler
      abort "#{recorded_lock} is not BUNDLED WITH Ruby's default Bundler #{default_bundler}; rerun with --update"
    end
    FileUtils.cp(recorded_lock, app)
  end
  File.write(File.join(app, "Gemfile"), gemfile)
  run.call("-S", "bundle", "_#{default_bundler}_", "install", "--quiet", chdir: app)
  lock = File.read(File.join(app, "Gemfile.lock"))

  # Bundler patches RubyGems while booting. Those patches belong to `bundler`
  # when it runs as an installed gem and to `ruby-stdlib` when it is Ruby's
  # default gem. Applications use both, so boot with each (activated by the
  # lock's BUNDLED WITH, as `init` and `check` are) and ship the union.
  # A Bundler config file (~/.bundle/config or the app's .bundle/config, both
  # common) makes Bundler load its YAML serializer at boot, which can define
  # Psych before Ruby's psych does; boot with and without one.
  task = File.join(options[:tool], "lib/tasks/monkey_control.rake")
  config_dir = File.join(tmp, "bundle-config")
  FileUtils.mkdir_p(config_dir)
  File.write(File.join(config_dir, "config"), %(---\nBUNDLE_JOBS: "4"\n))
  configs = [{}, {"BUNDLE_APP_CONFIG" => config_dir}]
  boots = [default_bundler, INSTALLED_BUNDLER].product(configs).each_with_index.map do |(bundler, config), index|
    File.write(File.join(app, "Gemfile.lock"), lock.sub(/^(BUNDLED WITH\n\s+)\S+/) { "#{$1}#{bundler}" })
    output = File.join(tmp, "boot-#{index}.yml")
    run.call("-S", "bundle", "_#{bundler}_", "exec", "rake", "-f", task, "monkey_control:generate_baseline",
      "BOOTSTRAP=rails", "OUTPUT=#{output}", chdir: app, env: config.merge("BUNDLE_FROZEN" => "true"))
    boot = YAML.safe_load_file(output)
    abort "Booted Bundler #{boot.dig("gems", "bundler")}, expected #{bundler}" unless boot.dig("gems", "bundler") == bundler
    abort "Booted Rails #{boot["rails"]}, expected #{rails}" unless boot["rails"] == rails
    boot
  end
  abort "Bundler variants loaded different gems" unless boots.map { |boot| boot["gems"].except("bundler") }.uniq.size == 1
  File.write(File.join(app, "Gemfile.lock"), lock)

  identity = ->(entry) { entry.values_at("class", "type", "name", "source_gem") }
  entries = boots.flat_map { |boot| boot.fetch("entries") }.uniq(&identity).sort_by(&identity)
  baseline = File.join(options[:out], "lib/monkey_control/baselines/#{name}.yml")
  provenance = File.join(options[:out], "provenance", name)
  FileUtils.mkdir_p([File.dirname(baseline), provenance])
  File.write(baseline, boots.first.merge("entries" => entries).to_yaml)
  File.write(File.join(provenance, "Gemfile"), gemfile)
  File.write(File.join(provenance, "Gemfile.lock"), lock)
  puts "#{name}: #{entries.size} entries from Ruby #{RUBY_VERSION}, Rails #{rails}"
  next unless options[:check]

  stale = [[File.join(root, "lib/monkey_control/baselines/#{name}.yml"), baseline],
    [File.join(recorded, "Gemfile"), File.join(provenance, "Gemfile")],
    [File.join(recorded, "Gemfile.lock"), File.join(provenance, "Gemfile.lock")]].reject do |shipped, generated|
    File.exist?(shipped) && File.read(shipped) == File.read(generated)
  end
  unless stale.empty?
    stale.each { |shipped, generated| system("diff", "-u", shipped, generated) }
    abort "Rails baseline #{name} is stale. Run Generate baselines on this branch with " \
      "commit_baselines: true, then review the committed diff."
  end

  # An application initializer that runs after eager loading must not make the
  # bootstrap's forced eager loading cyclic.
  application = File.join(app, "config/application.rb")
  source = File.read(application)
  probed = source.sub(/^(  class Application < Rails::Application\n)/) do
    "#{$1}    initializer(:monkey_control_probe, after: :eager_load!) {}\n"
  end
  abort "Cannot find the Application class in #{application}" if probed == source
  File.write(application, probed)
  cli = ->(*args, env: {}, exit_status: 0) { run.call("-S", "bundle", "exec", "monkey_control", *args, chdir: app, env: env, exit_status: exit_status) }
  summary = cli.call("init", "--preset", "rails")
  abort "init --preset rails left findings to review:\n#{cli.call("check", exit_status: 1)}" unless summary.include?(" 0 need review.")
  cli.call("check")
  cli.call("check", env: {"CI" => "true"})
  File.write(File.join(app, "config/initializers/monkey_control_probe.rb"), <<~RUBY)
    class String
      def monkey_control_probe = self
    end
    ActiveSupport.on_load(:action_view) { include ApplicationHelper }
  RUBY
  report = cli.call("check", exit_status: 1)
  ["String#monkey_control_probe", "ActionView::Base <- ApplicationHelper"].each do |finding|
    abort "check did not report #{finding}:\n#{report}" unless report.include?(finding)
  end
  puts "#{name}: init --preset rails is clean and new application patches are reported"
end
