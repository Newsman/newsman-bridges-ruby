# frozen_string_literal: true

require_relative "lib/newsman/sidekiq/version"

Gem::Specification.new do |spec|
  spec.name = "newsman-bridge-sidekiq"
  spec.version = Newsman::Sidekiq::VERSION
  spec.authors = ["NewsMAN"]
  spec.summary = "NewsMAN for Sidekiq: jobs that subscribe, unsubscribe, import, sync orders and send email, " \
                 "retried only when it is safe, and a rate limiter shared by all processes through Redis."
  spec.homepage = "https://github.com/Newsman/newsman-bridges-ruby"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"

  spec.metadata = {
    "homepage_uri" => spec.homepage,
    "source_code_uri" => "#{spec.homepage}/tree/main/gems/newsman-bridge-sidekiq",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*.rb", "README.md"]
  spec.require_paths = ["lib"]

  spec.add_dependency "newsman-sdk", ">= 1.0.0", "< 2"
  spec.add_dependency "sidekiq", ">= 7.3", "< 9"
end
