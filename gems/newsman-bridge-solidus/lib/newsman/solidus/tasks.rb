# frozen_string_literal: true

module Newsman
  module Solidus
    # What the rake task newsman:solidus:orders does, written to an IO so it can be called from
    # code too.
    module Tasks
      module_function

      # Sends the completed orders of the store (the past orders, for a first load) to NewsMAN
      # remarketing, in calls of +orders_per_call+ orders. The orders are read from the database
      # 200 at a time, so a long history is never all in memory. An order that cannot be sent
      # (no email, no product) is skipped and named.
      #
      # @param since [String, Time, Date, nil] only the orders completed from then on
      # @param list_id [Integer, String, nil] the list; default +config.newsman.list_id+
      # @param orders_per_call [Integer] the most orders in one API call (5000 at most)
      # @param scope [ActiveRecord::Relation, nil] the orders; default every completed order
      # @param out [IO]
      # @return [Hash{String => Object}] "sent" (how many orders were sent), "saved" (how many
      #   NewsMAN took), "skipped" (order numbers), "failed" (order number => what NewsMAN said)
      # @raise [Newsman::Error] when a call fails; the orders of the earlier calls are queued
      def orders(since: nil, list_id: nil, orders_per_call: 1000, scope: nil, out: $stdout)
        list = Newsman::Rails.list_id(list_id)
        scope ||= Spree::Order.complete
        scope = scope.where(completed_at: since_time(since)..) unless Newsman::Rails.blank?(since)
        scope = scope.includes(*Mapper::PRELOAD)
        if Spree::Order.reflect_on_association(:order_promotions)
          scope = scope.includes(order_promotions: :promotion_code)
        end
        use_sku = Newsman::Solidus.setting(:use_sku)
        sent = 0
        skipped = []
        orders = scope.find_each(batch_size: 200).lazy.filter_map do |order|
          sent += 1
          Newsman::Solidus.to_order(order, use_sku: use_sku)
        rescue Newsman::InvalidArgumentError => e
          sent -= 1
          skipped << order.number
          out.puts "Order #{order.number} skipped: #{e.message}"
          nil
        end
        results = Newsman::OrderSync.new(Newsman::Rails.client, orders_per_call: orders_per_call).save_orders(list,
                                                                                                              orders)
        failed = results.reject { |_number, result| result["saved"] }.transform_values { |result| result["errors"] }
        failed.each { |number, errors| out.puts "Order #{number} not saved: #{Array(errors).join("; ")}" }
        out.puts "Sent #{sent} #{sent == 1 ? "order" : "orders"} to list #{list}: #{results.length - failed.length} " \
                 "saved, #{failed.length} refused, #{skipped.length} skipped."
        { "sent" => sent, "saved" => results.length - failed.length, "skipped" => skipped, "failed" => failed }
      end

      def since_time(value)
        return value if value.respond_to?(:to_time) && !value.is_a?(String)

        Time.zone.parse(value.to_s) || raise(Newsman::InvalidArgumentError, "SINCE is not a date: #{value}.")
      end
      private_class_method :since_time
    end
  end
end
