# frozen_string_literal: true

module Newsman
  module Spree
    # What the bridge does when something happens in the store. The subscribers of the bridge
    # call these on Spree's events; call them yourself for a change Spree publishes no event for.
    #
    #   Newsman::Spree::Events.status_changed(order)
    #
    # Nothing here stops the store: an order that cannot be sent, or any other error, is logged
    # (and reported to Rails.error) and the store goes on.
    module Events
      module_function

      # A placed order: queues the order (Newsman::Rails::OrderSyncJob), then the subscribe of
      # the buyer when the order carries the newsletter opt-in (+config.newsman_spree.opt_in+,
      # default the "accept marketing" box of Spree's checkout).
      #
      # @param order [::Spree::Order]
      # @return [void]
      def order_placed(order)
        guard(order) do
          Newsman::Rails::OrderSyncJob.perform_later(Newsman::Spree.to_order(order)) if setting(:sync_orders)
        end
        guard(order) { subscribe(order) if opted_in?(order) }
      end

      # A later change of a placed order (canceled, paid, fulfilled, delivered, refunded):
      # queues its new status (Newsman::Rails::PurchaseStatusJob).
      #
      # @param order [::Spree::Order]
      # @param status [String, nil] the status; default Newsman::Spree.status_of(order).
      #   +config.newsman_spree.status+, when set, wins over both.
      # @return [void]
      def status_changed(order, status = nil)
        return unless setting(:send_statuses) && order.try(:completed_at)

        guard(order) do
          word = (setting(:status) || status.nil? ? Newsman::Spree.status_of(order) : status).to_s
          Newsman::Rails::PurchaseStatusJob.perform_later(order.number.to_s, word) unless word.empty?
        end
      end

      # @param order [::Spree::Order]
      # @return [Boolean] true when the buyer asked for the newsletter at checkout
      def opted_in?(order)
        rule = setting(:opt_in)
        case rule
        when nil, false then false
        when Symbol, String then order.respond_to?(rule) && order.public_send(rule) ? true : false
        else rule.call(order) ? true : false
        end
      end

      # Queues the subscribe of the buyer of an order, with the IP address it was placed from.
      #
      # @param order [::Spree::Order]
      # @return [void]
      def subscribe(order)
        person = Newsman::Spree.to_subscriber(order)
        return if person[:email].empty?

        Newsman::Rails::SubscribeJob.perform_later(person[:email], ip: order.try(:last_ip_address).presence,
                                                                   firstname: person[:firstname],
                                                                   lastname: person[:lastname],
                                                                   confirm: setting(:confirm_opt_in) ? true : false)
      end

      # An address of Spree's newsletter list was confirmed (the double opt-in of Spree, or a
      # customer who ticked the box of the account): queues its subscribe in NewsMAN, at once
      # (Spree already had it confirmed). The IP address is the one of the last consent Spree
      # recorded for the address, else +config.newsman.default_ip+.
      #
      # @param subscriber [::Spree::NewsletterSubscriber]
      # @return [void]
      def newsletter_confirmed(subscriber)
        return unless setting(:newsletter)

        guard(nil) do
          person = Newsman::Spree.to_subscriber(subscriber.try(:customer) || subscriber)
          email = subscriber.email.to_s.strip
          next if email.empty?

          Newsman::Rails::SubscribeJob.perform_later(email, ip: consent_ip(email), firstname: person[:firstname],
                                                            lastname: person[:lastname])
        end
      end

      # An address left Spree's newsletter list (the customer unticked the box, or it was
      # deleted): queues its unsubscribe in NewsMAN.
      #
      # @param email [String]
      # @return [void]
      def newsletter_removed(email)
        return unless setting(:newsletter)

        guard(nil) do
          email = email.to_s.strip
          Newsman::Rails::UnsubscribeJob.perform_later(email, ip: consent_ip(email)) unless email.empty?
        end
      end

      def consent_ip(email)
        return nil unless defined?(::Spree::ConsentRecord) && ::Spree::ConsentRecord.column_names.include?("ip_address")

        ::Spree::ConsentRecord.where(email: email).where.not(ip_address: [nil, ""]).order(:id).last&.ip_address
      end

      def setting(name) = Newsman::Spree.setting(name)

      def guard(order)
        yield
      rescue StandardError => e
        number = order.try(:number)
        what = number ? "order #{number} was not sent" : "the newsletter change was not sent"
        ::Rails.logger&.error("NewsMAN: #{what}: #{e.class}: #{e.message}")
        ::Rails.error.report(e, handled: true, context: { order: number }) if ::Rails.respond_to?(:error)
        nil
      end
      private_class_method :consent_ip, :setting, :guard
    end
  end
end
