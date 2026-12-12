# Boot and trust

MonkeyControl boots your real application before scanning it.

The `bundler` bootstrap calls `Bundler.require`, then requires each configured
`require_paths` entry. The `rails` bootstrap loads `config/environment.rb` with
`config.eager_load` forced on right after `config/environments/*.rb` loads
(where `CI=true` would set it, so your initializers see it too), then calls
`Rails.application.eager_load!`; `RAILS_ENV` defaults to `test` if unset.
Rails' generated test environment eager loads only when `CI` is set, and eager
loading also loads framework code and routes; forcing it makes every scan see
the same runtime whether or not it runs on CI.
The executable activates the target bundle before inherited Ruby preloads.
Application boot output is sent to stderr so stdout can contain the report.

`check`, `init`, and `review` are analysis commands, not installers. MonkeyControl
disables Bundler's `auto_install` during its bundle setup, even when your
configuration enables it. Missing dependencies, including a desired Bundler
version, exit with status **2** and guidance to run `bundle install` first.
Install explicitly before scanning: installing gems during analysis would
change the environment being measured.

These commands execute real application/dependency code, initializers, and
their side effects. Run them only in a **trusted project**, with an appropriate
environment. They are not a source parser or a sandbox.
