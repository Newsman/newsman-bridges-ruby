# frozen_string_literal: true

module Newsman
  module Sidekiq
    # The base of the jobs of the bridge. Sidekiq stores the arguments of a job as JSON, so the
    # options of a job are a Hash with String keys:
    #
    #   Newsman::Sidekiq::SubscribeJob.perform_async("ana@example.org", { "ip" => "203.0.113.7" })
    #
    # When a job fails, it is tried again only when that is safe:
    #
    # - NewsMAN refused the call for the rate limit of the account (or the rate limiter refused
    #   it): nothing was done, the job is tried again in 65 seconds (NewsMAN refuses the account
    #   for 60).
    # - The connection could not be made: nothing was sent, the job is tried again as Sidekiq
    #   does (after 15 seconds, then longer).
    # - The call timed out, or NewsMAN had an internal error: only jobs whose second run cannot do
    #   a thing twice (a subscribe, an unsubscribe, an import, an order sync) are tried again; an
    #   email or a confirmation request is not, so nobody gets it twice.
    # - Bad input, a missing setting, a refused token, any other refusal of NewsMAN: trying again
    #   gives the same answer, so the job goes straight to the Dead set, where it can be tried
    #   again by hand once the cause is fixed.
    #
    # Ten retries at most (+sidekiq_options retry: 10+). Change the options of all the jobs on
    # this class: +Newsman::Sidekiq::Job.sidekiq_options queue: "newsman"+.
    class Job
      include ::Sidekiq::Job

      sidekiq_options retry: 10

      # Seconds a job that hit the rate limit waits before it is tried again (Sidekiq adds a few
      # more at random).
      RATE_LIMIT_DELAY = Newsman::Client::RATE_LIMIT_WAIT + 4

      class << self
        # Every job class gets the retry rules of the bridge.
        def inherited(subclass)
          super
          subclass.sidekiq_retry_in { |count, error, message| subclass.retry_in(count, error, message) }
        end

        # What Sidekiq does with a job that failed (the sidekiq_retry_in of the jobs).
        #
        # @param _count [Integer] how many times it was tried again so far
        # @param error [Exception] what it raised
        # @param message [Hash] the job, as Sidekiq keeps it ("args" are its arguments)
        # @return [Integer, Symbol, nil] the seconds to wait, :kill (to the Dead set, not tried
        #   again), or nil for the usual wait of Sidekiq
        def retry_in(_count, error, message)
          return RATE_LIMIT_DELAY if error.is_a?(Newsman::RateLimitError)

          retry_safe?(error, Array(message && message["args"])) ? nil : :kill
        end

        # @param error [Exception]
        # @param args [Array] the arguments of the job
        # @return [Boolean] whether running the job again after this error is harmless
        def retry_safe?(error, args)
          return Newsman.retryable?(error, repeatable: repeatable?(args)) if error.is_a?(Newsman::Error)

          # A missing setting or a bad argument gives the same answer again. Any other error from
          # outside the SDK leaves unknown whether NewsMAN did the call.
          !(error.is_a?(ConfigurationError) || error.is_a?(::ArgumentError)) && repeatable?(args)
        end

        # @param _args [Array] the arguments of the job
        # @return [Boolean] whether running the job twice does nothing more than running it once
        def repeatable?(_args) = false

        # @api private
        # The options Hash of a job (the last argument), with String keys.
        def options_of(args, position)
          options = args[position]
          options.is_a?(Hash) ? options.transform_keys(&:to_s) : {}
        end
      end

      private

      def client = Newsman::Sidekiq.client

      # The options of a job, with String keys; an unknown key is refused, so a typing mistake
      # does not go unnoticed.
      def read_options(options, allowed)
        unless options.nil? || options.is_a?(Hash)
          raise Newsman::InvalidArgumentError, "The options of #{self.class.name} must be a Hash."
        end

        options = (options || {}).transform_keys(&:to_s)
        unknown = options.keys - allowed
        unless unknown.empty?
          raise Newsman::InvalidArgumentError, "#{self.class.name} does not know the options " \
                                               "#{unknown.join(", ")}. The options are: #{allowed.join(", ")}."
        end
        options
      end

      # The IP address of a subscribe or an unsubscribe: the one given, else config.default_ip.
      def ip_of(given)
        ip = Newsman::Sidekiq.blank?(given) ? Newsman::Sidekiq.config.default_ip : given
        return ip.to_s unless Newsman::Sidekiq.blank?(ip)

        raise Newsman::InvalidArgumentError,
              "NewsMAN needs the IP address of the subscriber: pass \"ip\", or set config.default_ip of " \
              "Newsman::Sidekiq (the public address of the server)."
      end
    end

    # Subscribes an email address to a list.
    #
    #   Newsman::Sidekiq::SubscribeJob.perform_async(
    #     "ana@example.org", { "ip" => "203.0.113.7", "firstname" => "Ana", "props" => { "city" => "Cluj" } }
    #   )
    #
    # With "confirm" => true NewsMAN first sends the confirmation email (double opt-in,
    # subscriber.initSubscribe); otherwise the address is subscribed at once
    # (subscriber.saveSubscribe). A subscribe is tried again after a timeout or an error of
    # NewsMAN; a confirmation request is not, so nobody gets two emails.
    class SubscribeJob < Job
      OPTIONS = %w[list_id ip firstname lastname props confirm options].freeze

      def self.repeatable?(args) = !options_of(args, 1)["confirm"]

      # @param email [String] the address
      # @param options [Hash, nil] "list_id" (default config.list_id), "ip" (default
      #   config.default_ip), "firstname", "lastname", "props" (other fields), "confirm",
      #   "options" (of subscriber.initSubscribe: "form_id", "segments", ...)
      # @return [Object] what NewsMAN answered: the subscriber id, or true for a confirmation sent
      def perform(email, options = nil)
        options = read_options(options, OPTIONS)
        params = { list_id: Newsman::Sidekiq.list_id(options["list_id"]), email: email, ip: ip_of(options["ip"]) }
        %w[firstname lastname props].each { |name| params[name.to_sym] = options[name] unless options[name].nil? }
        if options["confirm"]
          params[:options] = options["options"] unless options["options"].nil?
          client.subscriber.init_subscribe(**params)
        else
          client.subscriber.save_subscribe(**params)
        end
      end
    end

    # Unsubscribes an email address from a list.
    #
    #   Newsman::Sidekiq::UnsubscribeJob.perform_async("ana@example.org", { "ip" => "203.0.113.7" })
    #
    # With "confirm" => true NewsMAN sends an email with a link that confirms the unsubscribe
    # (subscriber.initUnsubscribe), and the job is not tried again after a timeout; otherwise
    # the address is unsubscribed at once (subscriber.saveUnsubscribe).
    class UnsubscribeJob < Job
      OPTIONS = %w[list_id ip confirm options].freeze

      def self.repeatable?(args) = !options_of(args, 1)["confirm"]

      # @param email [String] the address
      # @param options [Hash, nil] "list_id", "ip", "confirm", "options" (of
      #   subscriber.initUnsubscribe: "template_id")
      # @return [Object] what NewsMAN answered
      def perform(email, options = nil)
        options = read_options(options, OPTIONS)
        list = Newsman::Sidekiq.list_id(options["list_id"])
        if options["confirm"]
          client.subscriber.init_unsubscribe(list_id: list, email: email, options: options["options"])
        else
          client.subscriber.save_unsubscribe(list_id: list, email: email, ip: ip_of(options["ip"]))
        end
      end
    end

    # Imports subscribers into a list (Newsman::SubscriberImporter).
    #
    #   User.where(newsletter: true).in_batches(of: 5000) do |users|
    #     rows = users.map { |user| { "email" => user.email, "firstname" => user.first_name } }
    #     Newsman::Sidekiq::ImportJob.perform_async(rows, { "segments" => ["tag_customers"] })
    #   end
    #
    # One Hash per subscriber: "email", and what else is known (firstname, lastname, ip; any
    # other key is saved as a property). Send one job per slice of a few thousand rows: the job
    # stays small, and a job tried again sends only its own rows. Importing the same rows twice
    # leaves the list as once, so the job is tried again after a timeout; a job stopped after a
    # part of its rows was queued (Newsman::ImportInterruptedError) is not.
    class ImportJob < Job
      OPTIONS = %w[list_id segments].freeze

      def self.repeatable?(_args) = true

      # @param subscribers [Array<Hash>] the subscribers
      # @param options [Hash, nil] "list_id", "segments" (segment ids, or tags as "tag_<name>")
      # @return [Array<String>] the ids of the imports NewsMAN queued
      def perform(subscribers, options = nil)
        options = read_options(options, OPTIONS)
        Newsman::SubscriberImporter.new(client).import(Newsman::Sidekiq.list_id(options["list_id"]), subscribers,
                                                       segments: options["segments"])
      end
    end

    # Saves orders in NewsMAN remarketing (Newsman::OrderSync).
    #
    #   order = Newsman::Order.create(order_no: 1042, email: "john@example.org", total: "89.97", currency: "EUR",
    #                                 products: [{ id: 23, quantity: 3, price: "24.99" }])
    #   Newsman::Sidekiq::OrderSyncJob.perform_async(order)
    #
    # One order is saved at once (remarketing.saveOrder), so a status sent after it finds it in
    # NewsMAN; several go in calls that NewsMAN saves in the background (remarketing.saveOrders).
    # NewsMAN keeps one purchase per order number, so the job is tried again after a timeout.
    #
    # @see Newsman::Order.create for the shape of an order
    class OrderSyncJob < Job
      OPTIONS = %w[list_id].freeze

      def self.repeatable?(_args) = true

      # @param orders [Hash, Array<Hash>] one order or several
      # @param options [Hash, nil] "list_id": the list linked to the website
      # @return [String, Boolean, Hash{String => Hash}] for one order: the NewsMAN id of the
      #   purchase, "already_saved" when NewsMAN got the same order in the last hour, false when
      #   it could not be saved; for several: order_no => {"saved" => ..., "errors" => [...]}
      def perform(orders, options = nil)
        options = read_options(options, OPTIONS)
        sync = Newsman::OrderSync.new(client)
        list = Newsman::Sidekiq.list_id(options["list_id"])
        return sync.save_orders(list, orders) unless orders.is_a?(Hash)

        saved = sync.save_order(list, orders)
        logger.warn("NewsMAN did not save the order #{orders["order_no"]}.") if saved == false
        saved
      end
    end

    # Sends a transactional email through NewsMAN (Newsman::TransactionalMailer#send_email).
    #
    #   Newsman::Sidekiq::SendEmailJob.perform_async(
    #     { "from" => { "email" => "shop@example.org", "name" => "My Shop" }, "to" => "john@example.org",
    #       "subject" => "Your order", "html" => "<p>Thank you.</p>" }
    #   )
    #
    # The email is checked before anything is sent; a bad one goes to the Dead set. The job is
    # tried again only when NewsMAN cannot have sent the email: the rate limit refused it, or the
    # connection could not be made. After a timeout or an error of NewsMAN it is not, so nobody
    # gets the email twice.
    class SendEmailJob < Job
      OPTIONS = %w[list_id account_id].freeze

      # @param email [Hash] the message, as Newsman::TransactionalMailer#send_email takes it
      # @param options [Hash, nil] "list_id" (the list whose SMTP account sends it; default
      #   config.list_id), "account_id" (default config.account_id)
      # @return [Array<Hash>] one result per recipient ("email", "status", "send_id")
      def perform(email, options = nil)
        options = read_options(options, OPTIONS)
        raise Newsman::InvalidArgumentError, "SendEmailJob takes the email as a Hash." unless email.is_a?(Hash)

        account = [options["account_id"], Newsman::Sidekiq.config.account_id].find { |item| !Newsman::Sidekiq.blank?(item) }
        mailer = Newsman::TransactionalMailer.new(client, list_id: Newsman::Sidekiq.list_id(options["list_id"]),
                                                          account_id: account&.to_s)
        mailer.send_email(email)
      end
    end
  end
end
