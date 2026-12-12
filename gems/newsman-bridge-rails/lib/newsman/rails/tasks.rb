# frozen_string_literal: true

module Newsman
  module Rails
    # What the rake tasks do (newsman:doctor, newsman:lists, newsman:import), written to an IO so
    # it can be called from code too.
    module Tasks
      module_function

      # Checks the configuration and the connection to NewsMAN.
      #
      # @param out [IO] where the report is written
      # @return [Boolean] true when NewsMAN can be called with the configuration
      def doctor(out = $stdout)
        ok = true
        token_source = Newsman::Rails.setting_source(:token)
        if token_source
          out.puts "Token: from #{token_source}"
        elsif Newsman::Rails.setting(:user_id) && Newsman::Rails.setting(:api_key)
          out.puts "Token: user_id and api_key from #{Newsman::Rails.setting_source(:api_key)}"
        else
          out.puts "Token: MISSING. Set config.newsman.token, the credential newsman.token or " \
                   "ENV[\"NEWSMAN_API_TOKEN\"] to \"<user id>-<api key>\" (NewsMAN account, Settings > API)."
          ok = false
        end
        list_id = Newsman::Rails.setting(:list_id)
        out.puts(if list_id
                   "List: #{list_id} (from #{Newsman::Rails.setting_source(:list_id)})"
                 else
                   "List: not set (the :newsman delivery method and the jobs need one, or a list_id of their own)"
                 end)
        report_optional(out, :remarketing_id, "the tracking script needs it")
        report_optional(out, :webhook_secret, "the webhook endpoint answers 404 without it")
        out.puts "Delivery method: #{delivery_method_text}"
        return false unless ok

        begin
          lists = Newsman::Rails.client.list.all
        rescue Newsman::Error, ConfigurationError => e
          out.puts "Connection: FAILED. #{e.message}"
          return false
        end
        lists = lists.is_a?(Array) ? lists.grep(Hash) : []
        out.puts "Connection: ok, the account has #{lists.length} #{lists.length == 1 ? "list" : "lists"}"
        if list_id && lists.none? { |list| list["list_id"].to_s == list_id.to_s }
          out.puts "List #{list_id}: NOT FOUND in the account"
          return false
        end
        true
      end

      # Writes the lists of the account: id, type, name.
      #
      # @param out [IO]
      # @return [Array<Hash>] the lists
      def lists(out = $stdout)
        lists = Newsman::Rails.client.list.all
        lists = lists.is_a?(Array) ? lists.grep(Hash) : []
        width = lists.map { |list| list["list_id"].to_s.length }.max || 0
        lists.each do |list|
          out.puts "#{list["list_id"].to_s.ljust(width)}  #{list["list_type"].to_s.ljust(10)}  #{list["list_name"]}"
        end
        out.puts "No lists." if lists.empty?
        lists
      end

      # Imports the subscribers of a CSV file: a header line, then one subscriber per line;
      # "email" is required, firstname, lastname and ip are standard fields, any other column is
      # saved as a property.
      #
      # @param file [String] the path of the file
      # @param list_id [Integer, String, nil] the list; default +config.newsman.list_id+
      # @param segments [Array<String>, nil] segment ids, or tags as "tag_<name>"
      # @param separator [String] the character between two fields
      # @param out [IO]
      # @return [Array<String>] the ids of the imports NewsMAN queued
      # @raise [Newsman::InvalidArgumentError] when the file is missing or has no email column
      def import(file, list_id: nil, segments: nil, separator: ",", out: $stdout)
        if Newsman::Rails.blank?(file) || !File.file?(file.to_s)
          raise Newsman::InvalidArgumentError, "Give the CSV file to import: FILE=path/to/subscribers.csv."
        end

        list = Newsman::Rails.list_id(list_id)
        File.open(file.to_s, "r:bom|utf-8") do |io|
          rows = Newsman::CSVText.each_record(io, separator: separator)
          import_ids = Newsman::SubscriberImporter.new(Newsman::Rails.client).import(list, rows, segments: segments)
          out.puts "Queued #{import_ids.length} #{import_ids.length == 1 ? "import" : "imports"} into list " \
                   "#{list}: #{import_ids.join(", ")}"
          import_ids
        end
      end

      def report_optional(out, name, why)
        value = Newsman::Rails.setting(name)
        text = value ? "set (from #{Newsman::Rails.setting_source(name)})" : "not set (#{why})"
        out.puts "#{name.to_s.tr("_", " ").capitalize}: #{text}"
      end

      def delivery_method_text
        return "Action Mailer is not loaded" unless defined?(::ActionMailer::Base)

        method = ::ActionMailer::Base.delivery_method
        method == :newsman ? ":newsman (email goes through NewsMAN)" : ":#{method} (email does not go through NewsMAN)"
      end
      private_class_method :report_optional, :delivery_method_text
    end
  end
end
