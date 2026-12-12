# frozen_string_literal: true

# The tests set what they need; nothing comes from the machine.
%w[NEWSMAN_API_TOKEN NEWSMAN_LIST_ID NEWSMAN_REMARKETING_ID NEWSMAN_WEBHOOK_SECRET].each { |name| ENV.delete(name) }
ENV["APP_ENV"] = "test"

require "newsman/bridge/sinatra"
require "minitest/autorun"
require "rack/test"

module Minitest
  class Test
    # Test names as sentences: test "stops on an empty page" do ... end
    def self.test(name, &)
      method_name = "test_#{name.gsub(/[^A-Za-z0-9]+/, "_")}"
      raise "Test defined twice: #{name}" if method_defined?(method_name)

      define_method(method_name, &)
    end
  end
end

# A test against a Sinatra application made for it (#app_class), with Rack::Test.
class SinatraTestCase < Minitest::Test
  include Rack::Test::Methods

  REMARKETING_ID = "12-345-6-abcdef"
  TOKEN = "12345-0123456789abcdef0123456789abcdef"

  attr_reader :app

  # Makes the application of the test: the block is its body.
  def make_app(&)
    @app = Class.new(Sinatra::Base) do
      set :environment, :test
      set :show_exceptions, false
      set :raise_errors, false
      register Newsman::Sinatra
    end
    @app.class_eval(&) if block_given?
    @app
  end

  def with_env(values)
    saved = values.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
    values.each { |name, value| ENV[name] = value }
    yield
  ensure
    saved&.each { |name, value| ENV[name] = value }
  end

  # The form body NewsMAN posts.
  def webhook_body(events)
    URI.encode_www_form("newsman_events" => JSON.generate(events))
  end
end
