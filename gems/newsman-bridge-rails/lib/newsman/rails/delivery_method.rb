# frozen_string_literal: true

module Newsman
  module Rails
    # What a message delivered through NewsMAN carries after the delivery.
    #
    #   message = OrderMailer.confirmation(order).deliver_now
    #   message.newsman_results # [{"email" => "john@example.org", "status" => "queued", "send_id" => "..."}]
    module DeliveredMessage
      # @return [Array<Hash>] what NewsMAN answered: one result per recipient, with its send_id
      attr_accessor :newsman_results
    end

    # The Action Mailer delivery method :newsman: sends each message through the NewsMAN
    # transactional API (transactional.messageSendRaw), as the MIME text Rails built, so the
    # attachments, Cc, Reply-To and every other header stay as they are. Bcc recipients get the
    # message without the Bcc header.
    #
    #   # config/environments/production.rb
    #   config.action_mailer.delivery_method = :newsman
    #
    #   # one mailer through another list or SMTP account
    #   class InvoiceMailer < ApplicationMailer
    #     self.newsman_settings = { list_id: 12345, account_id: "smtp-2" }
    #   end
    #
    # Settings (+config.action_mailer.newsman_settings+, +self.newsman_settings+ of a mailer, or
    # +delivery_method_options:+ of one +mail+ call): +list_id+ (default +config.newsman.list_id+),
    # +account_id+ (default +config.newsman.account_id+).
    class DeliveryMethod
      # @return [Hash] the settings of the delivery method
      attr_accessor :settings

      # @param settings [Hash] list_id, account_id
      def initialize(settings = {})
        @settings = (settings || {}).to_h.transform_keys(&:to_sym)
      end

      # Sends one message. Action Mailer calls it; errors follow +raise_delivery_errors+.
      #
      # @param message [Mail::Message]
      # @return [Array<Hash>] one result per recipient
      # @raise [ConfigurationError] when no list is set
      # @raise [Newsman::Error] when the send fails
      def deliver!(message)
        mailer = Newsman::Rails.mailer(list_id: settings[:list_id], account_id: settings[:account_id])
        results = mailer.send_message(message)
        message.extend(DeliveredMessage) unless message.is_a?(DeliveredMessage)
        message.newsman_results = results
        results
      end
    end
  end
end
