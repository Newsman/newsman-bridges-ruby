# frozen_string_literal: true

module Newsman
  module Rails
    # Subscribes an email address to a list.
    #
    #   Newsman::Rails::SubscribeJob.perform_later("ana@example.org", ip: request.remote_ip,
    #                                              firstname: "Ana", props: { "city" => "Cluj" })
    #
    # With +confirm: true+ NewsMAN first sends the confirmation email (double opt-in,
    # subscriber.initSubscribe); otherwise the address is subscribed at once
    # (subscriber.saveSubscribe).
    class SubscribeJob < Job
      # @param email [String] the address
      # @param list_id [Integer, String, nil] the list; default +config.newsman.list_id+
      # @param ip [String, nil] the IP address of the subscriber; default +config.newsman.default_ip+
      # @param firstname [String, nil]
      # @param lastname [String, nil]
      # @param props [Hash, nil] other fields of the subscriber
      # @param confirm [Boolean] true to ask for a confirmation first
      # @param options [Hash, nil] the options of subscriber.initSubscribe (form_id, segments, ...)
      # @return [Object] what NewsMAN answered: the subscriber id, or true for a confirmation sent
      def perform(email, list_id: nil, ip: nil, firstname: nil, lastname: nil, props: nil, confirm: false,
                  options: nil)
        params = { list_id: Newsman::Rails.list_id(list_id), email: email, ip: ip_of(ip) }
        params[:firstname] = firstname unless firstname.nil?
        params[:lastname] = lastname unless lastname.nil?
        params[:props] = props unless props.nil?
        if confirm
          params[:options] = options unless options.nil?
          client.subscriber.init_subscribe(**params)
        else
          client.subscriber.save_subscribe(**params)
        end
      end
    end
  end
end
