# frozen_string_literal: true

module Newsman
  module Spree
    # Listens to Spree's newsletter list (Spree::NewsletterSubscriber) and hands the changes to
    # Events: a confirmed address is subscribed in NewsMAN, a removed one unsubscribed. The engine
    # adds it to +Spree.subscribers+; +config.newsman_spree.newsletter = false+ turns it off.
    class NewsletterSubscriber < ::Spree::Subscriber
      subscribes_to "newsletter_subscriber.verified", "newsletter_subscriber.deleted", async: false

      on "newsletter_subscriber.verified", :verified
      on "newsletter_subscriber.deleted", :deleted

      # @param event [::Spree::Event]
      def verified(event)
        subscriber = ::Spree::NewsletterSubscriber.find_by_prefix_id(event.payload["id"])
        Events.newsletter_confirmed(subscriber) if subscriber
      end

      # The row is gone: the email comes from the payload.
      #
      # @param event [::Spree::Event]
      def deleted(event)
        Events.newsletter_removed(event.payload["email"]) if event.payload["verified"]
      end
    end
  end
end
