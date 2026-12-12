# frozen_string_literal: true

require "test_helper"
require "rake"
require "tempfile"

class TasksTest < ActiveSupport::TestCase
  LISTS = [
    { "list_id" => "12345", "list_name" => "Newsletter", "list_type" => "newsletter" },
    { "list_id" => "678", "list_name" => "Customers", "list_type" => "sms" }
  ].freeze

  def doctor
    out = StringIO.new
    [Newsman::Rails::Tasks.doctor(out), out.string]
  end

  test "the rake tasks are defined" do
    Rails.application.load_tasks if Rake::Task.tasks.empty?

    %w[newsman:doctor newsman:lists newsman:import].each { |name| assert Rake::Task.task_defined?(name), "#{name} is not defined" }
  end

  test "doctor reports a working configuration" do
    newsman_mock_api.reply(LISTS)
    ok, text = doctor

    assert ok, "doctor failed: #{text}"
    assert_includes text, "Token: from config.newsman.token"
    assert_includes text, "List: 12345 (from config.newsman.list_id)"
    assert_includes text, "Webhook secret: set"
    assert_includes text, "Delivery method: :newsman"
    assert_includes text, "Connection: ok, the account has 2 lists"
    refute_includes text, "testkey"
  end

  test "doctor fails without a token and calls nothing" do
    with_newsman_config(token: nil) do
      ok, text = doctor

      refute ok
      assert_includes text, "Token: MISSING"
    end
  end

  test "doctor fails when NewsMAN refuses the token" do
    newsman_mock_api.reply_error(1, "Invalid authorization header", status: 401)
    ok, text = doctor

    refute ok
    assert_includes text, "Connection: FAILED"
  end

  test "doctor fails when the list is not in the account" do
    newsman_mock_api.reply(LISTS.drop(1))
    ok, text = doctor

    refute ok
    assert_includes text, "List 12345: NOT FOUND"
  end

  test "lists writes the lists of the account" do
    newsman_mock_api.reply(LISTS)
    out = StringIO.new
    Newsman::Rails::Tasks.lists(out)

    assert_equal ["12345  newsletter  Newsletter", "678    sms         Customers"], out.string.lines.map(&:chomp)
  end

  test "import sends the subscribers of a CSV file" do
    newsman_mock_api.reply(["imp-1"])
    out = StringIO.new
    Tempfile.create(["subscribers", ".csv"]) do |file|
      file.write("﻿email,firstname,city\nana@example.org,Ana,Cluj\njohn@example.org,John,Iasi\n")
      file.flush
      ids = Newsman::Rails::Tasks.import(file.path, list_id: "678", segments: ["tag_vip"], out: out)

      assert_equal ["imp-1"], ids
    end

    request = newsman_mock_api.last_request

    assert_equal "678", request.params["list_id"]
    lines = request.params["json_lines"].lines.map { |line| JSON.parse(line) }

    assert_equal(%w[ana@example.org john@example.org], lines.map { |line| line["email"] })
    assert_includes out.string, "Queued 1 import into list 678: imp-1"
  end

  test "import without a file is refused" do
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Rails::Tasks.import(nil, out: StringIO.new) }
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Rails::Tasks.import("/no/such/file.csv", out: StringIO.new) }
  end
end
