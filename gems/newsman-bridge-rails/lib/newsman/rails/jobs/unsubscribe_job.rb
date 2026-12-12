# frozen_string_literal: true

module Newsman
  module Rails
    # Unsubscribes an email address from a list.
    #
    #   Newsman::Rails::UnsubscribeJob.perform_later("ana@example.org", ip: request.remote_ip)
    #
    # With +confirm: true+ NewsMAN sends an email with a link that confirms the unsubscribe
    # (subscriber.initUnsubscribe); otherwise the address is unsubscribed at once
    # (subscriber.saveUnsubscribe).
    class UnsubscribeJob < Job
      # @param email [String] the address
      # @param list_id [Integer, String, nil] the list; default +config.newsman.list_id+
      # @param ip [String, nil] the IP address of the action; default +config.newsman.default_ip+
      # @param confirm [Boolean] true to ask for a confirmation first
      # @param options [Hash, nil] the options of subscriber.initUnsubscribe (template_id)
      # @return [Object] what NewsMAN answered
      def perform(email, list_id: nil, ip: nil, confirm: false, options: nil)
        list = Newsman::Rails.list_id(list_id)
        if confirm
          client.subscriber.init_unsubscribe(list_id: list, email: email, options: options)
        else
          client.subscriber.save_unsubscribe(list_id: list, email: email, ip: ip_of(ip))
        end
      end
    end
  end
end
