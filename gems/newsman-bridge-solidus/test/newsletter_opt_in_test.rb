# frozen_string_literal: true

require "test_helper"

class NewsletterOptInTest < ActiveSupport::TestCase
  class Member < Spree::LegacyUser
    attribute :newsletter, :boolean, default: false
    attribute :current_sign_in_ip, :string
    include Newsman::Solidus::NewsletterOptIn

    newsman_newsletter :newsletter
  end

  test "ticking the box subscribes, unticking it unsubscribes" do
    member = Member.create!(email: "ana@example.org", password: "secret123", current_sign_in_ip: "203.0.113.9")

    assert_empty jobs_of(Newsman::Rails::SubscribeJob)
    member.update!(newsletter: true)

    assert_equal ["ana@example.org", { "ip" => "203.0.113.9", "firstname" => "", "lastname" => "",
                                       "confirm" => false, "_aj_ruby2_keywords" => %w[ip firstname lastname confirm] }],
                 jobs_of(Newsman::Rails::SubscribeJob).first["arguments"]
    member.update!(newsletter: false)

    assert_equal "ana@example.org", jobs_of(Newsman::Rails::UnsubscribeJob).first["arguments"].first
  end

  test "an account made with the box ticked subscribes; one made without it sends nothing" do
    Member.create!(email: "ana@example.org", password: "secret123", newsletter: true)
    Member.create!(email: "ion@example.org", password: "secret123")

    assert_equal 1, jobs_of(Newsman::Rails::SubscribeJob).length
    assert_empty jobs_of(Newsman::Rails::UnsubscribeJob)
  end
end
