# frozen_string_literal: true

require_relative "lib/newsman/rails/version"

Gem::Specification.new do |spec|
  spec.name = "newsman-bridge-rails"
  spec.version = Newsman::Rails::VERSION
  spec.authors = ["NewsMAN"]
  spec.summary = "NewsMAN for Rails: the API client from the configuration, Action Mailer delivery through " \
                 "NewsMAN, Active Job jobs, a webhook endpoint, the tracking script, rake tasks."
  spec.homepage = "https://github.com/Newsman/newsman-bridges-ruby"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"

  spec.metadata = {
    "homepage_uri" => spec.homepage,
    "source_code_uri" => "#{spec.homepage}/tree/main/gems/newsman-bridge-rails",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*.{rb,rake,tt}", "README.md"]
  spec.require_paths = ["lib"]

  spec.add_dependency "actionmailer", ">= 7.2", "< 9"
  spec.add_dependency "activejob", ">= 7.2", "< 9"
  spec.add_dependency "newsman-sdk", ">= 1.0.0", "< 2"
  spec.add_dependency "railties", ">= 7.2", "< 9"
end
