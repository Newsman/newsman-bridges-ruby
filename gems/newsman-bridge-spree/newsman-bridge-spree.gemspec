# frozen_string_literal: true

require_relative "lib/newsman/spree/version"

Gem::Specification.new do |spec|
  spec.name = "newsman-bridge-spree"
  spec.version = Newsman::Spree::VERSION
  spec.authors = ["NewsMAN"]
  spec.summary = "NewsMAN for Spree: the orders and their status in NewsMAN remarketing, the newsletter " \
                 "opt-in, the purchase event of the confirmation page, a rake task for the past orders."
  spec.homepage = "https://github.com/Newsman/newsman-bridges-ruby"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"

  spec.metadata = {
    "homepage_uri" => spec.homepage,
    "source_code_uri" => "#{spec.homepage}/tree/main/gems/newsman-bridge-spree",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*.{rb,rake}", "app/**/*.erb", "README.md"]
  spec.require_paths = ["lib"]

  spec.add_dependency "newsman-bridge-rails", ">= 1.0.0", "< 2"
  spec.add_dependency "newsman-sdk", ">= 1.0.0", "< 2"
  spec.add_dependency "spree_core", ">= 6.0", "< 7"
end
