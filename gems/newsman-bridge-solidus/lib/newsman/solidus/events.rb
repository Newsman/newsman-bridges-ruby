# frozen_string_literal: true

module Newsman
  module Solidus
    # What the bridge does when something happens to an order. OrderSubscriber calls these on
    # the events of Solidus; call them yourself for a change Solidus publishes no event for.
    #
    #   Newsman::Solidus::Events.status_changed(order)
    #
    # Nothing here stops the store: an order that cannot be sent, or any other error, is logged
    # (and reported to Rails.error) and the checkout goes on.
    module Events
      module_function

      # A completed order: queues the order (Newsman::Rails::OrderSyncJob), then the subscribe
      # of the buyer when the order carries the newsletter opt-in (+config.newsman_solidus.opt_in+).
      #
      # @param order [Spree::Order]
      # @return [void]
      def order_completed(order)
        guard(order) do
          Newsman::Rails::OrderSyncJob.perform_later(Newsman::Solidus.to_order(order)) if setting(:sync_orders)
        end
        guard(order) { subscribe(order) if opted_in?(order) }
      end

      # A later change of an order (canceled, shipped, returned, refunded): queues its new status
      # (Newsman::Rails::PurchaseStatusJob).
      #
      # @param order [Spree::Order]
      # @param status [String, nil] the status; default Newsman::Solidus.status_of(order)
      # @return [void]
      def status_changed(order, status = nil)
        return unless setting(:send_statuses) && order.try(:completed_at)

        guard(order) do
          word = (status || Newsman::Solidus.status_of(order)).to_s
          Newsman::Rails::PurchaseStatusJob.perform_later(order.number.to_s, word) unless word.empty?
        end
      end

      # @param order [Spree::Order]
      # @return [Boolean] true when the buyer asked for the newsletter at checkout
      def opted_in?(order)
        rule = setting(:opt_in)
        case rule
        when nil, false then false
        when Symbol, String then order.respond_to?(rule) && order.public_send(rule) ? true : false
        else rule.call(order) ? true : false
        end
      end

      # Queues the subscribe of the buyer of an order (Newsman::Rails::SubscribeJob), with the
      # IP address the order was placed from.
      #
      # @param order [Spree::Order]
      # @return [void]
      def subscribe(order)
        person = Newsman::Solidus.to_subscriber(order)
        return if person[:email].empty?

        Newsman::Rails::SubscribeJob.perform_later(person[:email], ip: order.try(:last_ip_address).presence,
                                                                   firstname: person[:firstname],
                                                                   lastname: person[:lastname],
                                                                   confirm: setting(:confirm_opt_in) ? true : false)
      end

      def setting(name) = Newsman::Solidus.setting(name)

      def guard(order)
        yield
      rescue StandardError => e
        number = order.try(:number)
        ::Rails.logger&.error("NewsMAN: order #{number} was not sent: #{e.class}: #{e.message}")
        ::Rails.error.report(e, handled: true, context: { order: number }) if ::Rails.respond_to?(:error)
        nil
      end
      private_class_method :setting, :guard
    end
  end
end
