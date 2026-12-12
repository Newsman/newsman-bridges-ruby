# frozen_string_literal: true

require "rails/generators"

module Newsman
  module Generators
    # rails generate newsman:install [--list-id=12345] [--skip-routes]
    #
    # Writes config/initializers/newsman.rb and adds the webhook route to config/routes.rb.
    class InstallGenerator < ::Rails::Generators::Base
      source_root File.expand_path("templates", __dir__)

      desc "Writes the NewsMAN initializer and adds the webhook route."

      class_option :list_id, type: :string, default: nil, desc: "The NewsMAN list of the application"
      class_option :skip_routes, type: :boolean, default: false, desc: "Do not add the webhook route"

      def create_initializer
        template "newsman.rb.tt", "config/initializers/newsman.rb"
      end

      def add_webhook_route
        return if options[:skip_routes]

        route 'newsman_webhook "/newsman/webhook"'
      end

      def show_next_steps
        say <<~TEXT

          NewsMAN: put the API token in the credentials (bin/rails credentials:edit):

            newsman:
              token: "<user id>-<api key>"
              webhook_secret: "<a long random text>"

          or in ENV["NEWSMAN_API_TOKEN"] and ENV["NEWSMAN_WEBHOOK_SECRET"], then run:

            bin/rails newsman:doctor
        TEXT
      end

      private

      def list_id_value
        value = options[:list_id].to_s.strip
        value.match?(/\A[0-9]+\z/) ? value : nil
      end
    end
  end
end
