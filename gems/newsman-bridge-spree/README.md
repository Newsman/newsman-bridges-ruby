# NewsMAN for Spree

Connect a [Spree](https://spreecommerce.org) store to [NewsMAN](https://www.newsman.com): the
orders and their later status go to NewsMAN Remarketing, the addresses of Spree's newsletter
list are subscribed and unsubscribed, the purchase is reported from the confirmation page, and
a rake task sends the past orders.

Built on the NewsMAN bridge for Rails (`newsman-bridge-rails`): the API token, the list, the
remarketing id and the jobs come from its configuration. Part of
[newsman-bridges-ruby](https://github.com/Newsman/newsman-bridges-ruby).

- Ruby 3.3 or newer
- Spree 6.x (checked with Spree 6.0 on Rails 8.1)

## Install

```ruby
# Gemfile
gem "newsman-bridge-spree"
```

Until the gems are on RubyGems, take them from GitHub:

```ruby
# Gemfile
gem "newsman-sdk", git: "https://github.com/Newsman/newsman-sdk-ruby", tag: "1.0.0"
gem "newsman-bridge-rails", git: "https://github.com/Newsman/newsman-bridges-ruby", tag: "1.0.0",
                            glob: "gems/*/*.gemspec"
gem "newsman-bridge-spree", git: "https://github.com/Newsman/newsman-bridges-ruby", tag: "1.0.0",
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

From then on every placed order is sent to NewsMAN. The jobs run through Active Job: give the
application a real queue (Solid Queue, Sidekiq) in production.

## Configuration

The settings of this bridge live in `config.newsman_spree`:

```ruby
# config/initializers/newsman.rb
Rails.application.configure do
  config.newsman.list_id = 12345
  config.newsman.remarketing_id = "..."
  config.newsman_spree.use_sku = true
end
```

| Key | What it does | Default |
|---|---|---|
| `sync_orders` | Send each placed order | `true` |
| `send_statuses` | Send the later status of an order (paid, fulfilled, delivered, canceled, refunded) | `true` |
| `use_sku` | Send the SKU of the variant as the product id, instead of the product id | `false` |
| `newsletter` | Follow Spree's newsletter list: a confirmed address is subscribed, a removed one unsubscribed | `true` |
| `opt_in` | Subscribe at checkout too: the name of a method of the order (`:accept_marketing?`), or a lambda that takes the order | none |
| `confirm_opt_in` | With `opt_in`: ask NewsMAN to send a confirmation email first (double opt-in) | `false` |
| `status` | A lambda that takes the order and returns the status to send, in place of the bridge's | none |

A key the bridge does not know stops the application at start.

## Orders

When Spree places an order (its `order.placed` event), the order is queued with the Rails
bridge's `Newsman::Rails::OrderSyncJob`, which saves it in NewsMAN Remarketing
(`remarketing.saveOrders`).

What is sent: the order number; the email of the order (guests too) and the name of the
customer, else of the billing address; the phone of the shipping address, else of the billing
address; one product per line, with the id of the Spree product (`prod_...`), the SKU of the
variant as variation code, the quantity and the price of one piece with an added sales tax,
before discounts; the discounts, with the coupon code; the fees; the delivery cost with its
tax; the total; the currency; the status; the time the order was placed, in the time zone of
the application.

```ruby
Newsman::Spree.to_order(order)       # the Hash that is sent
Newsman::Spree.to_subscriber(order)  # {email:, firstname:, lastname:}; a Spree::Customer too
```

An order that cannot be sent (no email, no product) is logged and reported to `Rails.error`;
the checkout goes on. NewsMAN never stops the store.

## Order status

Later changes are sent with `remarketing.setPurchaseStatus`, in Spree's own words:

| Spree event | Status sent |
|---|---|
| `order.paid` | `paid` |
| `order.fulfilled` | `fulfilled` |
| `order.delivered` | `delivered` |
| `order.canceled` | `canceled` |
| `payment.refunded` | `refunded` or `partially_refunded` |
| `payment.voided` | `voided` (nothing more for a payment voided by a cancellation) |

`Newsman::Spree.status_of(order)` gives the status of any order, the one sent with the order
itself: `canceled`; then a refunded or voided payment status; then `delivered`, `fulfilled` or
`shipped`; then `paid`; else `placed`.

## Newsletter

Spree keeps its own newsletter list (`Spree::NewsletterSubscriber`): the box of the checkout
(`accept_marketing`), the box of the account and the storefront's sign-up form all write to
it, and a guest's address is on it only after Spree's confirmation email is answered. The
bridge follows that list: an address that is confirmed is subscribed in NewsMAN with
`Newsman::Rails::SubscribeJob`, with the IP address Spree recorded for the consent; an address
taken off it is unsubscribed with `Newsman::Rails::UnsubscribeJob`.

To skip Spree's confirmation and subscribe every buyer who ticks the box at checkout, set
`opt_in` (and `newsletter = false`, so the address is not subscribed twice):

```ruby
config.newsman_spree.opt_in = :accept_marketing?
config.newsman_spree.confirm_opt_in = true # NewsMAN sends its own confirmation email
config.newsman_spree.newsletter = false
```

## The purchase

Spree 6 has no Rails storefront of its own: its storefront is a separate Next.js application.
The bridge gives the purchase both ways.

For a storefront in Rails views, print the tracking script in the layout
(`<%= newsman_tracking_script %>`, before `</body>`) and the purchase on the confirmation page:

```erb
<%= render "newsman/spree/purchase", order: @order %>
```

The partial prints the purchase only when `flash[:order_completed]` is set (`always: true`
prints it anyway); the helper `newsman_spree_purchase_script(order)` does the same anywhere.
Both report the buyer (`identify`), then the products and the order.

For a headless storefront, give it the data from an endpoint of your own:

```ruby
Newsman::Spree::Mapper.purchase_data(order)
# {"order" => {"id", "revenue", "tax", "shipping"}, "products" => [{"id", "name", "category",
#  "variant", "price", "quantity"}], "customer" => {"email", "first_name", "last_name"},
#  "currency" => "USD"}
```

## Past orders

```bash
bin/rails newsman:spree:orders                     # every placed order
bin/rails newsman:spree:orders SINCE=2025-01-01    # the orders placed from then on
bin/rails newsman:spree:orders LIST_ID=12345 PER_CALL=5000
```

The orders are read 200 at a time and sent in calls of 1000 (`PER_CALL`, at most 5000).
NewsMAN saves them in the background. The task names the orders it skipped and the ones
NewsMAN refused, and fails when NewsMAN refused any. From code:
`Newsman::Spree::Tasks.orders(since: 1.year.ago)`.

## Testing your store

The Rails bridge's test helper puts a fake NewsMAN in place:

```ruby
include Newsman::Rails::TestHelper

test "a placed order is sent" do
  newsman_mock_api.reply({})
  perform_enqueued_jobs { place_order }
  assert_equal "remarketing.saveOrders", newsman_mock_api.last_request.operation
end
```

The tests of this gem run on Spree's test application (SQLite), with no network:

```bash
bundle exec rake test_app   # once: generates spec/dummy
bundle exec rake test
```

## License

MIT
