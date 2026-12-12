# NewsMAN for Sidekiq

Send data to [NewsMAN](https://www.newsman.com) from Sidekiq: jobs that subscribe, unsubscribe,
import subscribers, save orders and send email, tried again only when doing it twice is
harmless, and a rate limiter shared by all your processes through Redis.

Built on the NewsMAN SDK for Ruby (`newsman-sdk`). Part of
[newsman-bridges-ruby](https://github.com/Newsman/newsman-bridges-ruby).

- Ruby 3.3 or newer
- Sidekiq 7.3 or newer, up to 8.1
- Redis 5 or newer, for the rate limiter

## Install

```ruby
# Gemfile
gem "newsman-bridge-sidekiq"
```

Until the gems are on RubyGems, take them from GitHub:

```ruby
# Gemfile
gem "newsman-sdk", git: "https://github.com/Newsman/newsman-sdk-ruby", tag: "1.0.0"
gem "newsman-bridge-sidekiq", git: "https://github.com/Newsman/newsman-bridges-ruby", tag: "1.0.0",
                              glob: "gems/*/*.gemspec"
```

Then set it up where the application sets Sidekiq up (in Rails, an initializer):

```ruby
Newsman::Sidekiq.configure do |config|
  config.token = ENV.fetch("NEWSMAN_API_TOKEN") # "<user id>-<api key>"
  config.list_id = 12345
  config.client_options = { rate_limiter: Newsman::Sidekiq::RedisRateLimiter.new }
end
```

The token is the API key of your NewsMAN account (Settings > API), written as
`<user id>-<api key>`. It stays in your processes: it is never part of a job.

| Setting | What it is | Default |
|---|---|---|
| `token` | The API key, `<user id>-<api key>` | `ENV["NEWSMAN_API_TOKEN"]` |
| `list_id` | The list of the jobs given none | `ENV["NEWSMAN_LIST_ID"]` |
| `account_id` | The SMTP account of the list, for `SendEmailJob`, when it has several | |
| `default_ip` | The IP address of subscribes and unsubscribes made without one | |
| `client_options` | Other settings of `Newsman::Client.new`: `rate_limiter`, `timeout`, `endpoint`, ... | `{}` |
| `client` | A client to use in place of one made from the token, or a Proc that returns one | |

An application that already has a client (the Rails bridge, for one) hands it over:

```ruby
Newsman::Sidekiq.configure { |config| config.client = -> { Newsman::Rails.client } }
```

`Newsman::Sidekiq.client` is the client of the process, made at its first use and shared by
every job.

## Jobs

Sidekiq keeps the arguments of a job as JSON, so the options of a job are a Hash with String
keys. Every job takes `"list_id"`; without it, `config.list_id` is used.

### Subscribe and unsubscribe

```ruby
Newsman::Sidekiq::SubscribeJob.perform_async(
  "ana@example.org", { "ip" => request.remote_ip, "firstname" => "Ana", "props" => { "city" => "Cluj" } }
)
Newsman::Sidekiq::SubscribeJob.perform_async("ana@example.org", { "ip" => request.remote_ip, "confirm" => true })
Newsman::Sidekiq::UnsubscribeJob.perform_async("ana@example.org", { "ip" => request.remote_ip })
```

With `"confirm" => true` NewsMAN first sends a confirmation email (double opt-in). Subscribes and
unsubscribes need the IP address of the person: pass `"ip"`, or set `config.default_ip` for
those made without a request.

### Import subscribers

```ruby
User.where(newsletter: true).in_batches(of: 5000) do |users|
  rows = users.map { |user| { "email" => user.email, "firstname" => user.first_name } }
  Newsman::Sidekiq::ImportJob.perform_async(rows, { "segments" => ["tag_customers"] })
end
```

One Hash per subscriber: `"email"`, and what else is known (`firstname`, `lastname`, `ip`; any
other key is saved as a property). Send one job per slice of a few thousand rows: the job stays
small, and a job tried again sends only its own rows.

### Save orders

```ruby
order = Newsman::Order.create(order_no: 1042, email: "john@example.org", total: "89.97", currency: "EUR",
                              products: [{ id: 23, quantity: 3, price: "24.99" }])
Newsman::Sidekiq::OrderSyncJob.perform_async(order)
```

One order or an Array of orders, as `Newsman::Order.create` gives them. One order is saved at
once; an Array is saved by NewsMAN in the background.

### Send email

```ruby
Newsman::Sidekiq::SendEmailJob.perform_async(
  { "from" => { "email" => "shop@example.org", "name" => "My Shop" }, "to" => "john@example.org",
    "subject" => "Your order", "html" => "<p>Thank you.</p>" },
  { "account_id" => "..." } # optional: another list or SMTP account
)
```

The email is the Hash `Newsman::TransactionalMailer#send_email` takes; the job returns one
result per recipient.

### When a job fails

A job is tried again only when that is safe:

| What happened | Subscribe, unsubscribe, import, order sync | Confirmation request, email |
|---|---|---|
| The rate limit of the account (or the rate limiter) refused the call | again in 65 seconds | again in 65 seconds |
| The connection could not be made | again, as Sidekiq does | again, as Sidekiq does |
| Timeout, internal error of NewsMAN | again, as Sidekiq does | Dead set |
| Bad input, a missing setting, a wrong token, any other refusal of NewsMAN | Dead set | Dead set |

A second subscribe, import or order sync leaves the data as one does (NewsMAN keeps one
purchase per order number); a second email or confirmation request would reach the person
twice, so after a timeout it is not sent again. An import stopped after a part of its rows
reached NewsMAN is not tried again either. A job in the Dead set can be tried again from the
Sidekiq web page once the cause is fixed.

The jobs are tried again ten times at most and run on the queue `"default"`. Change the
options of all of them at once:

```ruby
Newsman::Sidekiq::Job.sidekiq_options queue: "newsman", retry: 5
```

A job of your own made from one of these (`class WelcomeEmailJob < Newsman::Sidekiq::SendEmailJob`)
keeps the same rules.

## A rate limit shared by all processes

NewsMAN limits the calls of an account per minute, and some operations have a limit of their
own. The limiter of the SDK counts the calls of one process; Sidekiq runs many, often on
several machines. `Newsman::Sidekiq::RedisRateLimiter` keeps the count in Redis, where all of
them see it: a call that would pass the limit waits for a free place.

```ruby
limiter = Newsman::Sidekiq::RedisRateLimiter.new                  # the Redis of Sidekiq
limiter = Newsman::Sidekiq::RedisRateLimiter.new(redis: ConnectionPool.new { RedisClient.new(url: ENV["REDIS_URL"]) })

client = Newsman::Client.new(ENV.fetch("NEWSMAN_API_TOKEN"), rate_limiter: limiter)
```

Give it to every client of the account, the web processes included, so they share the count.

- `share: 0.5`: these processes use half of each limit (another application calls NewsMAN on
  the same account).
- `max_wait: 120`: a call that would wait longer raises `Newsman::RateLimitError`; in a job,
  that means trying again in 65 seconds.
- `key_prefix: "newsman:rate:"`: give each NewsMAN account its own when several share one
  Redis.

Each call is booked by a Lua script that runs inside Redis in one step, on the clock of Redis,
so two processes never take the same place and the machines need not agree on the time. The
keys expire by themselves.

## Testing your application

Put the fake API of the SDK in place of NewsMAN; nothing leaves the machine:

```ruby
api = Newsman::Testing::MockAPI.new
Newsman::Sidekiq.configure { |config| config.client = api.client }

api.reply("4321")
Newsman::Sidekiq::SubscribeJob.perform_async("ana@example.org", { "ip" => "203.0.113.7" })
Newsman::Sidekiq::SubscribeJob.drain # Sidekiq's testing mode

assert_equal "subscriber.saveSubscribe", api.last_request.operation
```

`Newsman::Sidekiq.reset!` puts the settings back to their defaults.

## License

MIT
