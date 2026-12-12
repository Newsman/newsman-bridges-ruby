# frozen_string_literal: true

require "test_helper"
require "generators/newsman/install/install_generator"

class InstallGeneratorTest < Rails::Generators::TestCase
  tests Newsman::Generators::InstallGenerator
  destination File.expand_path("../tmp/generator", __dir__)

  setup do
    prepare_destination
    FileUtils.mkdir_p(File.join(destination_root, "config"))
    File.write(File.join(destination_root, "config/routes.rb"), "Rails.application.routes.draw do\nend\n")
  end

  test "writes the initializer and the webhook route" do
    run_generator ["--list-id=12345"]

    assert_file "config/initializers/newsman.rb" do |content|
      assert_match(/^  config\.newsman\.list_id = 12345$/, content)
      assert_match(/NEWSMAN_API_TOKEN/, content)
      assert_match(/<%= newsman_tracking_script %>/, content)
    end
    assert_file "config/routes.rb", %r{newsman_webhook "/newsman/webhook"}
  end

  test "without a list id the setting is left commented" do
    run_generator ["--skip-routes"]

    assert_file "config/initializers/newsman.rb", /# config\.newsman\.list_id = 12345/
    assert_file "config/routes.rb" do |content|
      refute_match(/newsman_webhook/, content)
    end
  end

  test "the initializer is valid Ruby" do
    run_generator ["--list-id=12345"]

    assert_nothing_raised { RubyVM::InstructionSequence.compile_file(File.join(destination_root, "config/initializers/newsman.rb")) }
  end
end
