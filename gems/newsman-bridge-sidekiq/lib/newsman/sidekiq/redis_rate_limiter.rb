# frozen_string_literal: true

require "digest/sha1"
require "securerandom"

module Newsman
  module Sidekiq
    # A rate limiter shared by every Sidekiq and web process, kept in Redis.
    #
    #   limiter = Newsman::Sidekiq::RedisRateLimiter.new # through the Redis of Sidekiq
    #   client = Newsman::Client.new(ENV.fetch("NEWSMAN_API_TOKEN"), rate_limiter: limiter)
    #
    # The limiter of the SDK (Newsman::MemoryRateLimiter) counts the calls of one process.
    # Sidekiq runs many processes, often on several machines: the count has to live where all of
    # them see it. It paces the calls with the sliding window of the SDK (Newsman::SlidingWindow):
    # a call that would pass the limit of its operation, or of the account, waits for a free
    # place; one that would wait longer than max_wait raises Newsman::RateLimitError and is not
    # counted.
    #
    # Needs Redis 5 or newer.
    class RedisRateLimiter
      # One call is one member of a sorted set, scored with the moment it is sent (Redis's own
      # clock, in milliseconds, so the machines need not agree on the time). The script drops what
      # left the window, works out how long the new call has to wait for a free place, and books it
      # at that moment. All of it is one step for Redis: two processes cannot take the same place.
      SCRIPT = <<~LUA
        local time = redis.call('TIME')
        local now = time[1] * 1000 + math.floor(time[2] / 1000)
        local window = tonumber(ARGV[1])
        local allowed = tonumber(ARGV[2])
        local max_wait = tonumber(ARGV[3])
        redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', now - window)
        local count = redis.call('ZCARD', KEYS[1])
        local wait = 0
        if count >= allowed then
          local oldest = redis.call('ZRANGE', KEYS[1], count - allowed, count - allowed, 'WITHSCORES')
          wait = tonumber(oldest[2]) + window - now
          if wait < 0 then wait = 0 end
          if wait > max_wait then return -wait end
        end
        redis.call('ZADD', KEYS[1], now + wait, ARGV[4])
        redis.call('PEXPIRE', KEYS[1], window + wait + 1000)
        return wait
      LUA
      SCRIPT_SHA = Digest::SHA1.hexdigest(SCRIPT)
      DEFAULT_KEY_PREFIX = "newsman:rate:"

      # @return [String] put before every Redis key
      attr_reader :key_prefix

      # @param redis [#call, #with, nil] where the calls are counted: a ConnectionPool (of
      #   RedisClient or Redis connections), or a RedisClient / Redis object that is safe for use
      #   by many threads; nil for the Redis of Sidekiq (Sidekiq.redis)
      # @param share [Numeric] the part of every limit these processes may use, above 0 and at
      #   most 1 (another application on the same account: give each a part)
      # @param max_wait [Numeric] the longest wait before one call, in seconds; a longer one raises
      #   Newsman::RateLimitError
      # @param key_prefix [String] put before every Redis key; give each NewsMAN account its own
      #   when several accounts share one Redis
      # @param sleep [#call, nil] waits a number of seconds (tests)
      # @raise [Newsman::InvalidArgumentError] when a setting cannot be used
      def initialize(redis: nil, share: 1.0, max_wait: 120.0, key_prefix: DEFAULT_KEY_PREFIX, sleep: nil)
        unless redis.nil? || redis.respond_to?(:with) || redis.respond_to?(:call)
          raise Newsman::InvalidArgumentError, "RedisRateLimiter takes a ConnectionPool, a RedisClient or a Redis."
        end
        unless key_prefix.is_a?(String) && !key_prefix.empty?
          raise Newsman::InvalidArgumentError, "The key prefix of RedisRateLimiter must be a non-empty String."
        end

        @window = Newsman::SlidingWindow.new(share: share, max_wait: max_wait)
        @redis = redis
        @key_prefix = key_prefix.dup.freeze
        @sleep = sleep || ->(seconds) { Kernel.sleep(seconds) }
      end

      # Waits until the operation may be called (the rate limiter of Newsman::Client).
      #
      # @param operation [String] the operation, for example "subscriber.saveSubscribe"
      # @return [void]
      # @raise [Newsman::RateLimitError] when the wait would be longer than max_wait; the call is
      #   not counted
      def acquire(operation)
        limit = Newsman.operation_rate_limit(operation) or return
        args = [limit.seconds * 1000, @window.allowed(limit), (@window.max_wait * 1000).ceil, SecureRandom.hex(16)]
        milliseconds = Integer(with_connection { |conn| book(conn, "#{@key_prefix}#{limit.bucket}", args) })
        refuse(limit, operation, milliseconds) if milliseconds.negative?
        @sleep.call(milliseconds / 1000.0) if milliseconds.positive?
      end

      def inspect = "#<Newsman::Sidekiq::RedisRateLimiter key_prefix=#{@key_prefix.inspect} share=#{@window.share}>"

      private

      def with_connection(&)
        if @redis.nil? then ::Sidekiq.redis(&)
        elsif @redis.respond_to?(:with) then @redis.with(&)
        else yield @redis
        end
      end

      # Runs the script by its digest; Redis keeps the script after the first EVAL.
      def book(conn, key, args)
        conn.call("EVALSHA", SCRIPT_SHA, 1, key, *args)
      rescue StandardError => e
        raise unless e.message.start_with?("NOSCRIPT")

        conn.call("EVAL", SCRIPT, 1, key, *args)
      end

      def refuse(limit, operation, milliseconds)
        raise Newsman::RateLimitError.client_side(operation, limit, @window.allowed(limit), -milliseconds / 1000.0)
      end
    end
  end
end
