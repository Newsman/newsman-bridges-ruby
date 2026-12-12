# frozen_string_literal: true

module Newsman
  module Rails
    # Sends the new status of an order to NewsMAN remarketing (remarketing.setPurchaseStatus).
    #
    #   Newsman::Rails::PurchaseStatusJob.perform_later("R123456789", "canceled")
    #
    # When NewsMAN does not have the order yet, it tries again in the background.
    class PurchaseStatusJob < Job
      # @param order_no [String] the number of the order
      # @param status [String] the new status
      # @param list_id [Integer, String, nil] the list linked to the website; default
      #   +config.newsman.list_id+
      # @param email [String, nil] the email of the buyer, to clear its cart in NewsMAN too
      # @return [Boolean] true
      def perform(order_no, status, list_id: nil, email: nil)
        params = { list_id: Newsman::Rails.list_id(list_id), order_id: order_no.to_s, status: status.to_s }
        params[:email] = email unless Newsman::Rails.blank?(email)
        client.remarketing.set_purchase_status(**params)
      end
    end
  end
end
