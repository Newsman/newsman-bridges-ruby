# NewsMAN for Sinatra

Use [NewsMAN](https://www.newsman.com) from a Sinatra application: settings, the API client as a
helper, a route for NewsMAN's webhooks, transactional email, and the remarketing tracking script
with the nonce of your Content Security Policy.

Built on the NewsMAN SDK for Ruby (`newsman-sdk`). Part of
[newsman-bridges-ruby](https://github.com/Newsman/newsman-bridges-ruby).

- Ruby 3.3 or newer
- Sinatra 3.x or 4.x (Sinatra 3 on Ruby 4 also needs the `logger` and `ostruct` gems, which
  Rack 2 loads)

Another Rack framework (Roda, Hanami, a `config.ru`) can mount the webhook app of the SDK,
`Newsman::Webhook::RackApp`, directly.

## Install

```ruby
# Gemfile
gem "newsman-bridge-sinatra"
```

Until the gems are on RubyGems, take them from GitHub:

```ruby
# Gemfile
gem "newsman-sdk", git: "https://github.com/Newsman/newsman-sdk-ruby", tag: "1.0.0"
gem "newsman-bridge-sinatra", git: "https://github.com/Newsman/newsman-bridges-ruby", tag: "1.0.0",
                              glob: "gems/*/*.gemspec"
```

```ruby
require "sinatra/base"
require "newsman/bridge/sinatra"

class App < Sinatra::Base
  register Newsman::Sinatra

  set :newsman_list_id, 12345
end
```

A classic application (`require "sinatra"`) writes `register Newsman::Sinatra` at the top of the
file.

## Settings

| Setting | What it is | Default |
|---|---|---|
| `newsman_token` | The API key, `<user id>-<api key>` | `ENV["NEWSMAN_API_TOKEN"]` |
| `newsman_list_id` | The list the mailer sends through | `ENV["NEWSMAN_LIST_ID"]` |
| `newsman_account_id` | The SMTP account of that list, when it has several | |
| `newsman_remarketing_id` | The remarketing id, for the tracking script | `ENV["NEWSMAN_REMARKETING_ID"]` |
| `newsman_webhook_secret` | A long random text the webhook URL carries | `ENV["NEWSMAN_WEBHOOK_SECRET"]` |
| `newsman_client_options` | Other settings of `Newsman::Client.new`: `timeout`, `rate_limiter`, `endpoint`, ... | `{}` |

The token is the API key of your NewsMAN account (Settings > API). The defaults read the
environment at each use; a setting made before `register` is kept.

## The client

```ruby
post "/signup" do
  newsman.subscriber.save_subscribe(list_id: settings.newsman_list_id, email: params[:email], ip: request.ip)
  redirect "/thanks"
end

get "/lists" do
  content_type :json
  JSON.generate(newsman.list.all)
end
```

`newsman` is one client for the application and the process, made at its first use and safe for
use by many threads at once (`settings.newsman_client` outside a route).

## Email through NewsMAN

```ruby
post "/orders/:id/confirm" do
  results = newsman_mailer.send_email(
    from: { email: "shop@example.org", name: "My Shop" },
    to: "john@example.org",
    subject: "Your order",
    html: "<p>Thank you.</p>"
  )
  results.first["status"] # "queued"
end
```

`newsman_mailer` sends through `newsman_list_id` (and `newsman_account_id`); give
`newsman_mailer(list_id: 12345, account_id: "...")` for another list or SMTP account.

## Webhooks

NewsMAN can call your application when something happens on a list: a subscribe, an
unsubscribe, a bounce, a spam complaint, a click.

```ruby
class App < Sinatra::Base
  register Newsman::Sinatra

  newsman_webhook "/newsman/webhook" do |event|
    User.where(email: event.email).update(newsletter: false) if event.should_stop_sending?
    logger.info("NewsMAN #{event.type} for #{event.email}")
  end
end
```

Register the URL in NewsMAN with the secret as a query parameter:
`https://shop.example.org/newsman/webhook?secret=<newsman_webhook_secret>`.

- The block runs once for each event of a call, in the scope of the request: helpers,
  `settings` and `logger` work in it. Use `next` to skip an event.
- NewsMAN does not sign its calls: the secret in the URL is what proves where a call comes
  from, so make it long and random. A wrong secret is answered 403. Without a secret in the
  settings the route answers 404.
- A body that does not hold events is answered 400. A block that raises makes the route answer
  500, and NewsMAN sends the call again.
- `newsman_webhook "/path", secret: "..."` adds another route, with a secret of its own.

The events are `Newsman::Webhook::Event` objects of the SDK: `event.type` (`"unsub"`,
`"bounce"`, `"spam"`, `"click"`, ...), `event.email`, `event.unsubscribe?`,
`event.should_stop_sending?` (unsubscribe, spam complaint or hard bounce), `event.link`, ...

## Tracking script

Set `newsman_remarketing_id` (the id from the NewsMAN account, Settings > Remarketing), then in
the layout, before `</body>`:

```erb
<%= newsman_tracking_script %>
```

This reports a page view; without a remarketing id it prints nothing. A page that reports more
adds it in a block:

```erb
<%= newsman_tracking_script do |script|
      script.view_product({ "id" => @product.sku, "name" => @product.name, "price" => @product.price })
    end %>
```

or hands over a script the route prepared:

```ruby
get "/orders/:id/thanks" do
  order = Order.find(params[:id])
  @newsman_script = Newsman::TrackingScript.new(settings.newsman_remarketing_id).purchase(
    { "id" => order.number, "revenue" => order.total },
    order.lines.map { |line| { "id" => line.sku, "name" => line.name, "price" => line.price, "quantity" => line.quantity } }
  )
  erb :thanks
end
```

```erb
<%= newsman_tracking_script(@newsman_script) %>
```

The script encodes every value it prints, so names and search terms from customers cannot break
out of it. With templates that escape by default (`set :erb, escape_html: true`), print it raw:
`<%== newsman_tracking_script %>`.

### Content Security Policy

The script element carries a nonce when there is one, taken from, in order:

1. the argument: `newsman_tracking_script(nonce: @nonce)`;
2. a `content_security_policy_nonce` helper of your application;
3. `request.env["newsman.csp_nonce"]`, where a middleware of yours can put it.

## Testing your application

Put the fake API of the SDK in place of NewsMAN; nothing leaves the machine:

```ruby
api = Newsman::Testing::MockAPI.new
App.newsman_client = api.client

api.reply("4321")
post "/signup", email: "ana@example.org"

assert_equal "subscriber.saveSubscribe", api.last_request.operation
```

`App.newsman_client = nil` puts the client of the settings back.

## License

MIT
