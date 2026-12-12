# frozen_string_literal: true

module Newsman
  module Rails
    # Imports subscribers into a list (Newsman::SubscriberImporter).
    #
    #   rows = User.where(newsletter: true).map { |user| { "email" => user.email, "firstname" => user.first_name } }
    #   rows.each_slice(5000) { |slice| Newsman::Rails::ImportJob.perform_later(slice, segments: ["tag_customers"]) }
    #
    # One Hash per subscriber: "email", and what else is known (firstname, lastname, ip; any other
    # key is saved as a property). Send one job per slice of a few thousand rows: the job stays
    # small, and a job tried again sends only its own rows. A job stopped after a part of its rows
    # was queued (Newsman::ImportInterruptedError) is not tried again, so nothing is sent twice.
    class ImportJob < Job
      # @param subscribers [Array<Hash>] the subscribers
      # @param list_id [Integer, String, nil] the list; default +config.newsman.list_id+
      # @param segments [Array<Integer, String>, nil] segment ids, or tags as "tag_<name>"
      # @return [Array<String>] the ids of the imports NewsMAN queued (follow them with
      #   +client.import.status+)
      def perform(subscribers, list_id: nil, segments: nil)
        Newsman::SubscriberImporter.new(client).import(Newsman::Rails.list_id(list_id), subscribers,
                                                       segments: segments)
      end
    end
  end
end
