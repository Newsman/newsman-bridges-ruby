# NewsMAN for Rails

Use [NewsMAN](https://www.newsman.com) from a Rails application: the API client from your
configuration, Action Mailer delivery through NewsMAN, Active Job jobs, an endpoint for
NewsMAN's webhooks, the remarketing tracking script with the nonce of your Content Security
Policy, rake tasks and a test helper.

Built on the NewsMAN SDK for Ruby (`newsman-sdk`). Part of
[newsman-bridges-ruby](https://github.com/Newsman/newsman-bridges-ruby).

- Ruby 3.3 or newer
- Rails 7.2 or newer, up to 8.1

## Install

```ruby
# Gemfile
gem "newsman-bridge-rails"
```

Until the gems are on RubyGems, take them from GitHub:

```ruby
# Gemfile
gem "newsman-sdk", git: "https://github.com/Newsman/newsman-sdk-ruby", tag: "1.0.0"
gem "newsman-bridge-rails", git: "https://github.com/Newsman/newsman-bridges-ruby", tag: "1.0.0",
                            glob: "gems/*/*.gemspec"
```

```bash
bundle install
bin/rails generate newsman:install --list-id=12345
```

The generator writes `config/initializers/newsman.rb` and adds the webhook route to
`config/routes.rb` (`--skip-routes` leaves the routes alone).

Put the API token in the credentials (`bin/rails credentials:edit`):

```yaml
newsman:
  token: "<user id>-<api key>"
  webhook_secret: "<a long random text>"
```

The token is the API key of your NewsMAN account (Settings > API), written as
`<user id>-<api key>`. Then check everything:

```bash
bin/rails newsman:doctor
```

## Configuration

Everything lives in `config.newsman`:

```ruby
# config/initializers/newsman.rb
Rails.application.configure do
  config.newsman.list_id = 12345
  config.newsman.remarketing_id = "..."
end
```

Some keys are also read from the credentials (under `newsman:`) and from the environment, in
this order: `config.newsman`, the credentials, the environment.

| Key | What it is | Credentials | Environment |
|---|---|---|---|
| `token` | The API key, `<user id>-<api key>` | yes | `NEWSMAN_API_TOKEN` |
| `user_id`, `api_key` | The same, given apart | yes | |
| `list_id` | The list the email and the jobs use | yes | `NEWSMAN_LIST_ID` |
| `account_id` | The SMTP account of that list, when it has several | yes | |
| `remarketing_id` | The remarketing id, for the tracking script | yes | `NEWSMAN_REMARKETING_ID` |
| `webhook_secret` | A long random text the webhook URL carries | yes | `NEWSMAN_WEBHOOK_SECRET` |
| `webhook_handler` | Who gets the webhook events (see below) | | |
| `default_ip` | The IP address of subscribes made without one | | |
| `queue_name` | The queue of the jobs; default `"default"` | | |
| `endpoint`, `timeout`, `max_retries`, `retry_delay`, `wait_on_rate_limit`, `text_protection`, `rate_limiter`, `transport` | Settings of `Newsman::Client` | | |
| `logger` | Where the client logs its calls; default `Rails.logger`, `false` for none | | |

A key the bridge does not know stops the application at start, so a typing mistake does not
go unnoticed.

## The client

```ruby
lists = Newsman::Rails.client.list.all
Newsman::Rails.client.subscriber.save_subscribe(list_id: 12345, email: "ana@example.org", ip: request.remote_ip)
```

`Newsman::Rails.client` is one client for the process, made at its first use and safe for use
by many threads at once.

## Email through NewsMAN

```ruby
# config/environments/production.rb
config.action_mailer.delivery_method = :newsman
```

Every mailer then sends through the NewsMAN transactional API. The message goes as the MIME
text Rails built, so attachments, Cc, Reply-To and the other headers stay as they are; Bcc
recipients get the message without the Bcc header. `deliver_later` works as usual.

```ruby
message = OrderMailer.confirmation(order).deliver_now
message.newsman_results # [{"email" => "john@example.org", "status" => "queued", "send_id" => "..."}]
```

"queued" means NewsMAN took the message. To learn what became of it:

```ruby
Newsman::Rails.mailer.status_of(message.newsman_results.first).state # "sent", "viewed", ...
```

One mailer, or one message, through another list or SMTP account:

```ruby
class InvoiceMailer < ApplicationMailer
  self.newsman_settings = { list_id: 12345, account_id: "..." }
end

mail(to: "john@example.org", subject: "Hello", delivery_method_options: { list_id: 12345 })
```

## Jobs

```ruby
Newsman::Rails::SubscribeJob.perform_later("ana@example.org", ip: request.remote_ip, firstname: "Ana")
Newsman::Rails::SubscribeJob.perform_later("ana@example.org", ip: request.remote_ip, confirm: true) # double opt-in
Newsman::Rails::UnsubscribeJob.perform_later("ana@example.org", ip: request.remote_ip)

rows = User.where(newsletter: true).map { |user| { "email" => user.email, "firstname" => user.first_name } }
rows.each_slice(5000) { |slice| Newsman::Rails::ImportJob.perform_later(slice, segments: ["tag_customers"]) }

order = Newsman::Order.create(order_no: 1042, email: "john@example.org", total: "89.97", currency: "EUR",
                              products: [{ id: 23, quantity: 3, price: "24.99" }])
Newsman::Rails::OrderSyncJob.perform_later(order)
Newsman::Rails::PurchaseStatusJob.perform_later("1042", "shipped")
```

- Every job takes `list_id:`; without it, `config.newsman.list_id` is used.
- One order is saved at once, so a status sent after it finds it in NewsMAN. An Array of orders
  is saved by NewsMAN in the background.
- Subscribes and unsubscribes need the IP address of the person: pass `ip:`, or set
  `config.newsman.default_ip` for those made without a request.
- A job that hits the rate limit of the account waits 65 seconds and is tried again, five
  times at most.
- An import stopped after a part of its rows reached NewsMAN is not tried again, so nothing is
  sent twice.
- The token stays in the application: it is never part of a job.

## Webhooks

NewsMAN can call your application when something happens on a list: a subscribe, an
unsubscribe, a bounce, a spam complaint, a click.

```ruby
# config/routes.rb
Rails.application.routes.draw do
  newsman_webhook "/newsman/webhook"
end
```

Register the URL in NewsMAN with the secret as a query parameter:

```ruby
newsman_webhook_url(secret: Newsman::Rails.setting(:webhook_secret))
# "https://shop.example.org/newsman/webhook?secret=..."
```

Each event is published as `ActiveSupport::Notifications` event `newsman.webhook.<type>`
(`newsman.webhook.unsub`, `newsman.webhook.bounce`, ...), with the event and the request:

```ruby
# config/initializers/newsman.rb
ActiveSupport::Notifications.subscribe(/\Anewsman\.webhook\./) do |notification|
  event = notification.payload[:event]
  User.where(email: event.email).update_all(newsletter: false) if event.should_stop_sending?
end
```

Or name a handler, an object with `call(event)`, or a class that has one:

```ruby
config.newsman.webhook_handler = "NewsmanWebhookHandler"

class NewsmanWebhookHandler
  def self.call(event)
    NewsletterOptOut.create!(email: event.email) if event.unsubscribe?
  end
end
```

- NewsMAN does not sign its calls: the secret in the URL is what proves where a call comes
  from, so make it long and random. A wrong secret is answered 403. Without a secret in the
  configuration the endpoint answers 404 to everything.
- A handler that raises makes the endpoint answer 500, and NewsMAN sends the call again.
- `newsman_webhook "/path", as: :name, secret: "..."` mounts another endpoint, with a secret of
  its own.

## Tracking script

Set `config.newsman.remarketing_id`, then in the layout, before `</body>`:

```erb
<%= newsman_tracking_script %>
```

This reports a page view. A page that reports more adds it in a block:

```erb
<%= newsman_tracking_script do |script|
      script.view_product({ "id" => @product.sku, "name" => @product.name, "price" => @product.price })
    end %>
```

or hands over a script the controller prepared:

```ruby
@newsman_script = Newsman::Rails.tracking_script.purchase(
  { "id" => order.number, "revenue" => order.total },
  order.lines.map { |line| { "id" => line.sku, "name" => line.name, "price" => line.price, "quantity" => line.quantity } }
)
```

```erb
<%= newsman_tracking_script(@newsman_script) %>
```

With a Content Security Policy that uses nonces (`content_security_policy_nonce_generator`),
the script element carries the nonce of the request by itself.

## Rake tasks

```bash
bin/rails newsman:doctor                                # checks the configuration and the connection
bin/rails newsman:lists                                 # the lists of the account
bin/rails newsman:import FILE=subscribers.csv           # imports a CSV file into config.newsman.list_id
bin/rails newsman:import FILE=subscribers.csv LIST_ID=12345 SEGMENTS=tag_vip SEPARATOR=";"
```

The CSV file has a header line; `email` is required, `firstname`, `lastname` and `ip` are
standard fields, any other column is saved as a property of the subscriber.

## Testing your application

```ruby
# test/test_helper.rb
require "newsman/rails/test_helper"

class ActiveSupport::TestCase
  include Newsman::Rails::TestHelper
end
```

```ruby
test "signing up subscribes to the newsletter" do
  newsman_mock_api.reply("4321")
  perform_enqueued_jobs { post signups_path, params: { email: "ana@example.org" } }

  assert_equal "subscriber.saveSubscribe", newsman_mock_api.last_request.operation
  assert_equal "ana@example.org", newsman_mock_api.last_request.params["email"]
end
```

`newsman_mock_api` puts the fake API of the SDK (`Newsman::Testing::MockAPI`) in place of
NewsMAN until the test ends: it answers what you queue and records every call; a call nobody
prepared fails the test. Nothing leaves the machine. With another test framework, use the
block form:

```ruby
with_newsman_mock_api do |api|
  api.reply([])
  # ...
end
```

## License

MIT
