# frozen_string_literal: true

module Newsman
  module Solidus
    # Subscribes the users who tick the newsletter box of their account, and unsubscribes those
    # who untick it, through the jobs of the Rails bridge.
    #
    #   # app/models/spree/user.rb (or the user class of the store), with a boolean column
    #   class Spree::User < Spree::Base
    #     include Newsman::Solidus::NewsletterOptIn
    #     newsman_newsletter :newsletter
    #   end
    #
    # The job runs after the change is saved (after_commit). The IP address is the one Devise
    # kept of the last sign-in (current_sign_in_ip, last_sign_in_ip) when the class has it; else
    # +config.newsman.default_ip+.
    module NewsletterOptIn
      extend ActiveSupport::Concern

      class_methods do
        # Names the boolean attribute that holds the choice of the user.
        #
        # @param attribute [Symbol] the attribute
        # @param confirm [Boolean] true to ask NewsMAN for a confirmation email first (double
        #   opt-in)
        # @return [void]
        def newsman_newsletter(attribute, confirm: false)
          class_attribute :newsman_newsletter_attribute, instance_writer: false
          class_attribute :newsman_newsletter_confirm, instance_writer: false
          self.newsman_newsletter_attribute = attribute.to_sym
          self.newsman_newsletter_confirm = confirm
          after_commit :newsman_newsletter_changed, on: %i[create update]
        end
      end

      private

      def newsman_newsletter_changed
        attribute = newsman_newsletter_attribute
        return unless saved_change_to_attribute?(attribute)

        before, now = saved_change_to_attribute(attribute)
        email = Newsman::Solidus.to_subscriber(self)[:email]
        return if email.empty?

        ip = [try(:current_sign_in_ip), try(:last_sign_in_ip)].map(&:presence).compact.first&.to_s
        if now
          person = Newsman::Solidus.to_subscriber(self)
          Newsman::Rails::SubscribeJob.perform_later(email, ip: ip, firstname: person[:firstname],
                                                            lastname: person[:lastname],
                                                            confirm: newsman_newsletter_confirm ? true : false)
        elsif before
          Newsman::Rails::UnsubscribeJob.perform_later(email, ip: ip)
        end
      end
    end
  end
end
