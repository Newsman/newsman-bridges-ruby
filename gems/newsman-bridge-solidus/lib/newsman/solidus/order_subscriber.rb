# frozen_string_literal: true

require "omnes"

module Newsman
  module Solidus
    # Listens to the events of Solidus (Spree::Bus) and hands the orders to Events. The engine
    # adds it to +Spree::Config.environment.subscribers+.
    #
    # - +order_finalized+ (the checkout is done): the order, and the newsletter opt-in
    # - +order_canceled+: the status "canceled"
    # - +carton_shipped+: the status of each order of the carton ("shipped" once every
    #   shipment left)
    # - +reimbursement_reimbursed+: the status of the order ("refunded", "returned")
    class OrderSubscriber
      include Omnes::Subscriber

      handle :order_finalized, with: :order_finalized, id: :newsman_order_finalized
      handle :order_canceled, with: :order_canceled, id: :newsman_order_canceled
      handle :carton_shipped, with: :carton_shipped, id: :newsman_carton_shipped
      handle :reimbursement_reimbursed, with: :reimbursement_reimbursed, id: :newsman_reimbursement_reimbursed

      # @param event [Omnes::UnstructuredEvent]
      def order_finalized(event)
        Events.order_completed(event[:order])
      end

      # @param event [Omnes::UnstructuredEvent]
      def order_canceled(event)
        Events.status_changed(event[:order])
      end

      # @param event [Omnes::UnstructuredEvent]
      def carton_shipped(event)
        # A part of the order shipped changes nothing NewsMAN shows.
        Array(event[:carton]&.orders).each do |order|
          order.reload
          Events.status_changed(order) if order.shipment_state == "shipped"
        end
      end

      # @param event [Omnes::UnstructuredEvent]
      def reimbursement_reimbursed(event)
        order = event[:reimbursement]&.order
        Events.status_changed(order.reload) if order
      end
    end
  end
end
