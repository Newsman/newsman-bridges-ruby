# frozen_string_literal: true

require "test_helper"
require "rake"

class BootTest < ActiveSupport::TestCase
  test "the subscribers of the bridge are Spree subscribers" do
    assert_includes Spree.subscribers.to_a, Newsman::Spree::OrderSubscriber
    assert_includes Spree.subscribers.to_a, Newsman::Spree::NewsletterSubscriber
    assert_includes Newsman::Spree::OrderSubscriber.subscription_patterns, "order.placed"
  end

  test "an unknown key of config.newsman_spree is refused" do
    with_spree_config(use_skus: true) do
      error = assert_raises(Newsman::Rails::ConfigurationError) { Newsman::Spree.check_config! }
      assert_match(/use_skus/, error.message)
    end
  end

  test "the settings have their defaults" do
    assert Newsman::Spree.setting(:sync_orders)
    assert_nil Newsman::Spree.setting(:opt_in)
    assert Newsman::Spree.setting(:newsletter)
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Spree.setting(:nope) }
  end

  test "the rake task is there" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("newsman:spree:orders")

    assert Rake::Task.task_defined?("newsman:spree:orders")
  end
end
