# Independent Ruby Consumer

This module targets `praxo-core` `0.14.0` and verifies an allow/deny governed
tool path through the released candidate entry point without local replacements.

```bash
bundle install
bundle exec ruby test_starter.rb
```

For a source checkout without Bundler:

```bash
ruby -I language/ruby/lib test_starter.rb
```

The packaged artifact check builds the gem, installs it into an isolated gem
home, and runs both governance scenarios against the installed artifact:

```bash
ruby packaged_test.rb
```

The Gemfile pin is for the release-prepared `0.14.0` package. Until RubyGems
publication completes, use `packaged_test.rb` for artifact verification.

The starter uses a deterministic model. It does not prove live provider behavior,
authentic identity, durable approvals, or production readiness.
