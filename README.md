# NewsMAN bridges for Ruby

Small gems that connect the [NewsMAN SDK for Ruby](https://github.com/Newsman/newsman-sdk-ruby)
(`newsman-sdk`) to the frameworks and stores of the Ruby world. One repository, one gem per
bridge (`gems/*`).

| Gem | For |
| --- | --- |
| [`newsman-bridge-rails`](gems/newsman-bridge-rails) | Rails 7.2 to 8.1: configuration, Action Mailer delivery, Active Job jobs, webhook endpoint, tracking script, rake tasks |
| [`newsman-bridge-sidekiq`](gems/newsman-bridge-sidekiq) | Sidekiq 7.3 and 8: jobs with safe retries, a rate limiter shared through Redis |
| [`newsman-bridge-sinatra`](gems/newsman-bridge-sinatra) | Sinatra 3.2 and 4: settings, client helper, webhook route, tracking script |
| [`newsman-bridge-solidus`](gems/newsman-bridge-solidus) | Solidus stores: orders, newsletter opt-in, purchase tracking, past orders |
| [`newsman-bridge-spree`](gems/newsman-bridge-spree) | Spree stores: orders, newsletter list, purchase tracking, past orders |

Roda, Hanami and plain Rack applications need no gem: the webhook Rack app of the SDK is enough.

All the gems need Ruby 3.3 or newer. Until they are on RubyGems, take them from GitHub (the
README of each gem has the lines for its Gemfile), for example:

```ruby
# Gemfile
gem "newsman-sdk", git: "https://github.com/Newsman/newsman-sdk-ruby", tag: "1.0.0"
gem "newsman-bridge-rails", git: "https://github.com/Newsman/newsman-bridges-ruby", tag: "1.0.0",
                            glob: "gems/*/*.gemspec"
```

## Working here

```sh
# Each gem takes the SDK from the folder beside this repository, so a change to both can be
# tried together.
git clone https://github.com/Newsman/newsman-sdk-ruby ../newsman-sdk-ruby
cd gems/newsman-bridge-rails
bundle install
bundle exec rake test
bundle exec rubocop
```

The Spree gem needs its test application once: `bundle exec rake test_app`. The Sidekiq gem
runs its Redis tests against `NEWSMAN_TEST_REDIS_URL` (default `redis://127.0.0.1:6379/11`) and
skips them when there is no Redis. Other versions of Rails, Sidekiq and Sinatra:
`BUNDLE_GEMFILE=gemfiles/<name>.gemfile bundle exec rake test`.

## License

MIT, see [LICENSE](LICENSE).
