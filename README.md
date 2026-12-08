# MonkeyControl

TODO: Delete this and the text below, and describe your gem

Welcome to your new gem! In this directory, you'll find the files you need to be able to package up your Ruby library into a gem. Put your Ruby code in the file `lib/monkey_control`. To experiment with that code, run `bin/console` for an interactive prompt.

## Installation

TODO: Replace `UPDATE_WITH_YOUR_GEM_NAME_IMMEDIATELY_AFTER_RELEASE_TO_RUBYGEMS_ORG` with your gem name right after releasing it to RubyGems.org. Please do not do it earlier due to security reasons. Alternatively, replace this section with instructions to install your gem from git if you don't plan to release to RubyGems.org.

Install the gem and add to the application's Gemfile by executing:

```bash
bundle add UPDATE_WITH_YOUR_GEM_NAME_IMMEDIATELY_AFTER_RELEASE_TO_RUBYGEMS_ORG
```

If bundler is not being used to manage dependencies, install the gem by executing:

```bash
gem install UPDATE_WITH_YOUR_GEM_NAME_IMMEDIATELY_AFTER_RELEASE_TO_RUBYGEMS_ORG
```

## Usage

Run `bundle exec monkey_control init` from the project root. It detects Rails
(`config/environment.rb`) or uses Bundler with the core preset. A matching
Ruby/Rails preset approves only patches observed from the same known source;
patches with an unknown source remain for review. Init warns if it selects a
baseline for an older Ruby or Rails minor version. If no
compatible baseline ships with the gem, init reports that without writing a
config. To explicitly accept everything currently observed instead, run:

```bash
bundle exec monkey_control init --preset=current
bundle exec monkey_control check
```

Commit `.monkey_control.yml`, `.monkey_control/allowed/`, and any
`.monkey_control/todo.yml` so CI can flag new patches. Init requires `--force`
to replace existing allowlists, even if the configuration is missing.
Only one `init` or `review` can run per project at a time; retry after the
other command finishes. Leave `.monkey_control/write.lock` untracked.

Run `bundle exec monkey_control review` to allow a patch, record it as a todo
(warning), or skip it. Quit or end input to save decisions made so far.
Review can promote a todo to the allowlist. Filter with `--gem` (source key,
including `application`) or `--class`; bulk changes require a filter:

```bash
bundle exec monkey_control review --gem=application --batch=todo
bundle exec monkey_control review --class=Array --batch=allow
```

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake test` to run the tests. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

To install this gem onto your local machine, run `bundle exec rake install`. To release a new version, update the version number in `version.rb`, and then run `bundle exec rake release`, which will create a git tag for the version, push git commits and the created tag, and push the `.gem` file to [rubygems.org](https://rubygems.org).

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/[USERNAME]/monkey_control. This project is intended to be a safe, welcoming space for collaboration, and contributors are expected to adhere to the [code of conduct](https://github.com/[USERNAME]/monkey_control/blob/master/CODE_OF_CONDUCT.md).

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

## Code of Conduct

Everyone interacting in the MonkeyControl project's codebases, issue trackers, chat rooms and mailing lists is expected to follow the [code of conduct](https://github.com/[USERNAME]/monkey_control/blob/master/CODE_OF_CONDUCT.md).
