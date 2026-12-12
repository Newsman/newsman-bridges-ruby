# frozen_string_literal: true

module Newsman
  module Spree
    # Listens to the order events of Spree and hands the orders to Events. The engine adds it to
    # +Spree.subscribers+. It runs at once (async: false).
    #
    # - +order.placed+: the order, and the newsletter opt-in of the checkout
    # - +order.canceled+, +order.paid+, +order.fulfilled+, +order.delivered+: that word as the
    #   new status (Spree publishes them before it writes the statuses of the order)
    # - +payment.refunded+, +payment.voided+: the payment status of the order ("refunded",
    #   "partially_refunded", "voided"), which Spree's own subscriber has written by then; a
    #   payment voided by a cancellation sends nothing more
    class OrderSubscriber < ::Spree::Subscriber
      subscribes_to "order.placed", "order.canceled", "order.paid", "order.fulfilled", "order.delivered",
                    "payment.refunded", "payment.voided", async: false

      on "order.placed", :order_placed
      on "payment.refunded", :payment_changed
      on "payment.voided", :payment_changed

      # @param event [::Spree::Event]
      def order_placed(event)
        order = ::Spree::Order.find_by_prefix_id(event.payload["id"])
        Events.order_placed(order) if order
      end

      # order.canceled, order.paid, order.fulfilled, order.delivered
      #
      # @param event [::Spree::Event]
      def handle(event)
        order = ::Spree::Order.find_by_prefix_id(event.payload["id"])
        Events.status_changed(order, event.name.delete_prefix("order.")) if order
      end

      # @param event [::Spree::Event]
      def payment_changed(event)
        payment = ::Spree::Payment.find_by_prefix_id(event.payload["id"])
        order = payment.try(:order) || payment.try(:owner)
        return unless order.is_a?(::Spree::Order)

        order.reload
        Events.status_changed(order) unless order.status == "canceled"
      end
    end
  end
end
