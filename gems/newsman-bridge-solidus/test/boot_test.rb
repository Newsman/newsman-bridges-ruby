# frozen_string_literal: true

require "test_helper"
require "rake"

class BootTest < ActiveSupport::TestCase
  test "the subscriber of the bridge listens to Spree::Bus" do
    assert_includes Spree::Config.environment.subscribers.to_a, Newsman::Solidus::OrderSubscriber
    ids = Spree::Bus.subscriptions.map(&:id)

    assert_includes ids, :newsman_order_finalized
    assert_includes ids, :newsman_carton_shipped
  end

  test "an unknown key of config.newsman_solidus is refused" do
    with_solidus_config(use_skus: true) do
      error = assert_raises(Newsman::Rails::ConfigurationError) { Newsman::Solidus.check_config! }
      assert_match(/use_skus/, error.message)
    end
  end

  test "the settings have their defaults" do
    assert Newsman::Solidus.setting(:sync_orders)
    refute Newsman::Solidus.setting(:use_sku)
    assert_nil Newsman::Solidus.setting(:opt_in)
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Solidus.setting(:nope) }
  end

  test "the rake task is there" do
    Rails.application.load_tasks if Rake::Task.tasks.empty?

    assert Rake::Task.task_defined?("newsman:solidus:orders")
  end
end
