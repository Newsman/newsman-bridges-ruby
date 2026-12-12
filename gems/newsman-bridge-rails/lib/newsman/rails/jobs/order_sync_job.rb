# frozen_string_literal: true

module Newsman
  module Rails
    # Saves orders in NewsMAN remarketing (Newsman::OrderSync).
    #
    #   order = Newsman::Order.create(order_no: 1042, email: "john@example.org", total: "89.97",
    #                                 products: [{ id: 23, quantity: 3, price: "24.99" }])
    #   Newsman::Rails::OrderSyncJob.perform_later(order)
    #
    # One order is saved at once (remarketing.saveOrder), so a status sent after it finds it in
    # NewsMAN. Several orders go in calls of up to 1000 that NewsMAN saves in the background
    # (remarketing.saveOrders).
    #
    # @see Newsman::Order.create for the shape of an order
    class OrderSyncJob < Job
      # @param orders [Hash, Array<Hash>] one order or several
      # @param list_id [Integer, String, nil] the list linked to the website; default
      #   +config.newsman.list_id+
      # @return [String, Boolean, Hash{String => Hash}] for one order: the NewsMAN id of the
      #   purchase, "already_saved" when NewsMAN got the same order in the last hour, false when
      #   it could not be saved; for several: order_no => {"saved" => ..., "errors" => [...]}
      def perform(orders, list_id: nil)
        sync = Newsman::OrderSync.new(client)
        list = Newsman::Rails.list_id(list_id)
        return sync.save_orders(list, orders) unless orders.is_a?(Hash)

        saved = sync.save_order(list, orders)
        warn_unsaved(orders) if saved == false
        saved
      end

      private

      def warn_unsaved(order)
        number = order["order_no"] || order[:order_no]
        ::Rails.logger&.warn("NewsMAN did not save the order #{number}.")
      end
    end
  end
end
