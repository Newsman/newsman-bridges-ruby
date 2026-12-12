# NewsMAN for Solidus

Connect a [Solidus](https://solidus.io) store to [NewsMAN](https://www.newsman.com): the orders
and their later status go to NewsMAN Remarketing, the buyers who ask for the newsletter are
subscribed, the order confirmation page reports the purchase, and a rake task sends the past
orders.

Built on the NewsMAN bridge for Rails (`newsman-bridge-rails`): the API token, the list, the
remarketing id and the jobs come from its configuration. Part of
[newsman-bridges-ruby](https://github.com/Newsman/newsman-bridges-ruby).

- Ruby 3.3 or newer
- Solidus 4.5 or newer, up to 4.x (checked with Solidus 4.8 on Rails 8.1)

## Install

```ruby
# Gemfile
gem "newsman-bridge-solidus"
```

Until the gems are on RubyGems, take them from GitHub:

```ruby
# Gemfile
gem "newsman-sdk", git: "https://github.com/Newsman/newsman-sdk-ruby", tag: "1.0.0"
gem "newsman-bridge-rails", git: "https://github.com/Newsman/newsman-bridges-ruby", tag: "1.0.0",
                            glob: "gems/*/*.gemspec"
gem "newsman-bridge-solidus", git: "https://github.com/Newsman/newsman-bridges-ruby", tag: "1.0.0",
                              glob: "gems/*/*.gemspec"
```

```bash
bundle install
bin/rails generate newsman:install --list-id=12345
```

Put the API token in the credentials (`newsman: { token: "<user id>-<api key>" }`) and the
remarketing id in `config.newsman.remarketing_id`, as the
[Rails bridge](../newsman-bridge-rails/README.md) explains. Then check the connection:

```bash
bin/rails newsman:doctor
```

From then on every completed order is sent to NewsMAN. The jobs run through Active Job: give
the application a real queue (Solid Queue, Sidekiq) in production.

## Configuration

The settings of this bridge live in `config.newsman_solidus`:

```ruby
# config/initializers/newsman.rb
Rails.application.configure do
  config.newsman.list_id = 12345
  config.newsman.remarketing_id = "..."
  config.newsman_solidus.opt_in = :newsletter_opt_in
end
```

| Key | What it does | Default |
|---|---|---|
| `sync_orders` | Send each completed order | `true` |
| `send_statuses` | Send the later status of an order (canceled, shipped, refunded, returned) | `true` |
| `use_sku` | Send the SKU of the variant as the product id, instead of the product id | `false` |
| `opt_in` | The newsletter box of the checkout: the name of a boolean attribute of the order, or a lambda that takes the order | none |
| `confirm_opt_in` | Ask NewsMAN to send a confirmation email first (double opt-in) | `false` |
| `status` | A lambda that takes the order and returns the status to send, in place of the bridge's | none |

A key the bridge does not know stops the application at start.

## Orders

When Solidus finishes a checkout (its `order_finalized` event), the order is queued with the
Rails bridge's `Newsman::Rails::OrderSyncJob`, which saves it in NewsMAN Remarketing
(`remarketing.saveOrders`).

What is sent: the order number; the email of the order (Solidus keeps it for guests too) and
the name of the billing address; the phone of the shipping address; one product per line, with
the id of the Solidus product, the SKU of the variant as variation code (none for a product
without variants), the quantity and the price of one piece with tax, before discounts; the
promotions as the discount, with the promotion code; manual adjustments (a charge is a fee, a
reduction a discount); the shipping cost with its tax; the total; the currency; the status; the
time the order was completed, in the time zone of the application.

```ruby
Newsman::Solidus.to_order(order)       # the Hash that is sent
Newsman::Solidus.to_subscriber(order)  # {email:, firstname:, lastname:}
```

An order that cannot be sent (no email, no product) is logged and reported to `Rails.error`;
the checkout goes on. NewsMAN never stops the store.

## Order status

Later changes are sent with `remarketing.setPurchaseStatus`, in Solidus's own words:

| Solidus event | Status sent |
|---|---|
| `order_canceled` | `canceled` |
| `carton_shipped` | `shipped`, once every shipment left (a partial shipment sends nothing) |
| `reimbursement_reimbursed` | `returned` when everything came back, else `refunded` |

`Newsman::Solidus.status_of(order)` gives the status of any order: `canceled`, `returned` and
`awaiting_return` as the state of the order says, then `refunded` when money was given back,
`shipped` when every shipment left, else the state of the order (`complete`). Solidus publishes
no event for a refund made outside a reimbursement; send it yourself:

```ruby
Newsman::Solidus::Events.status_changed(order)
```

## Newsletter

Solidus has no newsletter box of its own. Add a boolean column to the orders, a checkbox to the
checkout, and name it:

```ruby
# a migration
add_column :spree_orders, :newsletter_opt_in, :boolean, default: false, null: false

# config/initializers/newsman.rb
config.newsman_solidus.opt_in = :newsletter_opt_in
Rails.application.config.to_prepare do
  Spree::PermittedAttributes.checkout_confirm_attributes << :newsletter_opt_in
end
```

```erb
<%# app/views/checkouts/steps/_confirm_step.html.erb %>
<%= hidden_field_tag "order[newsletter_opt_in]", "0", id: nil %>
<%= check_box_tag "order[newsletter_opt_in]", "1", @order.newsletter_opt_in %> Send me the newsletter
```

The buyer is then subscribed with `Newsman::Rails::SubscribeJob`, with the IP address the order
was placed from.

For a box in the account, include the concern in the user class and name its boolean
attribute; ticking it subscribes, unticking it unsubscribes:

```ruby
class Spree::User < Spree::Base
  include Newsman::Solidus::NewsletterOptIn
  newsman_newsletter :newsletter # confirm: true for a double opt-in
end
```

The IP address is the one Devise kept of the last sign-in, else `config.newsman.default_ip`.

## The confirmation page

Print the tracking script in the layout (`<%= newsman_tracking_script %>`, before `</body>`),
and the purchase on the order page:

```erb
<%# app/views/orders/show.html.erb %>
<%= render "newsman/solidus/purchase", order: @order %>
```

The partial prints the purchase only right after the checkout (the `order_completed` flash
Solidus sets), so a reload does not report it again. It reports the buyer (`identify`), then
the products and the order. The helper does the same anywhere:

```erb
<%= newsman_solidus_purchase_script(@order) if flash["order_completed"] %>
```

## Past orders

```bash
bin/rails newsman:solidus:orders                     # every completed order
bin/rails newsman:solidus:orders SINCE=2025-01-01    # the orders completed from then on
bin/rails newsman:solidus:orders LIST_ID=12345 PER_CALL=5000
```

The orders are read 200 at a time and sent in calls of 1000 (`PER_CALL`, at most 5000).
NewsMAN saves them in the background. The task names the orders it skipped and the ones
NewsMAN refused, and fails when NewsMAN refused any. From code:
`Newsman::Solidus::Tasks.orders(since: 1.year.ago)`.

## Testing your store

The Rails bridge's test helper puts a fake NewsMAN in place:

```ruby
include Newsman::Rails::TestHelper

test "a completed order is sent" do
  newsman_mock_api.reply({})
  perform_enqueued_jobs { complete_checkout }
  assert_equal "remarketing.saveOrders", newsman_mock_api.last_request.operation
end
```

The tests of this gem run on Solidus's own test application (SQLite, `tmp/spec/dummy`), with
no network: `bundle exec rake test`.

## License

MIT
