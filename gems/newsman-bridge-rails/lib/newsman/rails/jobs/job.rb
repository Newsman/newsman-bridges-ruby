# frozen_string_literal: true

require "active_job"

module Newsman
  module Rails
    # The base of the jobs of the bridge. They run on the queue +config.newsman.queue_name+
    # (default "default"); a job that hit the rate limit of the account waits 65 seconds (NewsMAN
    # refuses the account for 60) and is tried again, five times at most. The token stays in the
    # application: it is never part of a job.
    class Job < ActiveJob::Base
      queue_as { Newsman::Rails.config[:queue_name].presence || "default" }

      retry_on Newsman::RateLimitError, wait: 65.seconds, attempts: 5

      private

      def client = Newsman::Rails.client

      # The IP address of a subscribe or an unsubscribe: the one given, else
      # +config.newsman.default_ip+.
      def ip_of(given)
        ip = Newsman::Rails.blank?(given) ? Newsman::Rails.setting(:default_ip) : given
        return ip.to_s unless Newsman::Rails.blank?(ip)

        raise Newsman::InvalidArgumentError,
              "NewsMAN needs the IP address of the subscriber: pass ip: request.remote_ip, or set " \
              "config.newsman.default_ip (the public address of the server)."
      end
    end
  end
end
