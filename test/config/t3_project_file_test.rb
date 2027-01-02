# frozen_string_literal: true

require "test_helper"
require "json"

class T3ProjectFileTest < ActiveSupport::TestCase
  setup do
    @scripts = JSON.parse(Rails.root.join("t3.json").read).fetch("scripts")
  end

  # T3 Code runs only the first runOnWorktreeCreate script, and by default lets
  # the agent start before it finishes.
  test "one script prepares new worktrees and holds the agent until it exits" do
    setup_script = @scripts.select { |script| script["runOnWorktreeCreate"] }.sole

    assert_equal "bin/worktree-setup", setup_script.fetch("command")
    assert_equal false, setup_script["async"]
  end

  test "resetting the demo before starting the dev server is opt-in" do
    server = @scripts.find { |script| script["name"] == "Dev server" }
    demo = @scripts.find { |script| script["name"] == "Reset demo and start dev server" }

    assert_equal "bin/dev", server.fetch("command")
    assert_equal "bin/rails demo:seed && bin/dev", demo.fetch("command")
    assert demo["stopOnSettle"]
  end

  test "every script runs an executable from this repository" do
    @scripts.each do |script|
      executable = script.fetch("command").split.first
      assert Rails.root.join(executable).executable?, "#{executable} is not executable"
    end
  end
end
