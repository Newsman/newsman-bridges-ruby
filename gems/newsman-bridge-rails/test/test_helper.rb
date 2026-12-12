# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
# The tests set what they need; nothing comes from the machine.
%w[NEWSMAN_API_TOKEN NEWSMAN_LIST_ID NEWSMAN_REMARKETING_ID NEWSMAN_WEBHOOK_SECRET].each { |name| ENV.delete(name) }

require_relative "dummy/config/environment"
require "rails/test_help"
require "newsman/rails/test_helper"

module NewsmanTestSupport
  # Changes config.newsman for the block, then puts it back.
  def with_newsman_config(**values)
    config = Rails.application.config.newsman
    saved = values.keys.to_h { |key| [key, [config.key?(key), config[key]]] }
    values.each { |key, value| config[key] = value }
    Newsman::Rails.reset!
    yield
  ensure
    saved&.each { |key, (had, value)| had ? config[key] = value : config.delete(key) }
    Newsman::Rails.reset!
  end

  # Sets ENV for the block, then puts it back.
  def with_env(values)
    saved = values.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
    values.each { |name, value| ENV[name] = value }
    yield
  ensure
    saved&.each { |name, value| ENV[name] = value }
  end
end

module ActiveSupport
  class TestCase
    include Newsman::Rails::TestHelper
    include NewsmanTestSupport
  end
end
