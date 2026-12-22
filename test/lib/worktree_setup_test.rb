# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "timeout"
require "tmpdir"

# Runs the real script in a throwaway linked worktree, with stand-ins for
# Bundler and Rails so no gems or databases are touched.
class WorktreeSetupTest < ActiveSupport::TestCase
  setup do
    @directory = File.realpath(Dir.mktmpdir("worktree-setup"))
    @primary = File.join(@directory, "primary")
    @worktree = File.join(@directory, "linked")
    @events = File.join(@directory, "events")
    @release = File.join(@directory, "release")
    FileUtils.touch(@events)

    write_executable "stubs/bundle", "exit 0"
    write_executable "primary/bin/rails", <<~SHELL
      echo start >> "#{@events}"
      while [ ! -e "#{@release}" ]; do sleep 0.05; done
      echo finish >> "#{@events}"
    SHELL
    FileUtils.mkdir_p(File.join(@primary, "config"))
    FileUtils.cp(Rails.root.join("bin/worktree-setup"), File.join(@primary, "bin"))
    FileUtils.cp(Rails.root.join("config/worktree_database.rb"), File.join(@primary, "config"))

    git "init", "--quiet"
    git "add", "."
    git "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false",
        "commit", "--quiet", "--message", "Initial"
    git "worktree", "add", "--quiet", "--detach", @worktree
    File.write(File.join(@primary, "config/master.key"), "placeholder")
  end

  teardown do
    FileUtils.touch(@release)
    FileUtils.remove_entry(@directory)
  end

  test "overlapping runs prepare the databases one at a time" do
    first = start_setup
    wait_for_events "start"
    second = start_setup
    sleep 0.5
    assert_equal %w[start], events

    FileUtils.touch(@release)
    assert_includes first.value, "Worktree ready: linked config/master.key"
    assert_includes second.value, "Worktree ready: databases prepared"
    assert_equal %w[start finish start finish], events
  end

  test "a killed run keeps the lock until the command it started has finished" do
    killed = start_setup
    wait_for_events "start"
    Process.kill("KILL", killed[:pid])
    second = start_setup
    sleep 0.5
    assert_equal %w[start], events

    FileUtils.touch(@release)
    assert_includes second.value, "Worktree ready"
    assert_equal %w[start finish start finish], events
  end

  test "a run that cannot get the lock in time says so" do
    script = File.join(@worktree, "bin/worktree-setup")
    source = File.read(script)
    assert_includes source, "LOCK_WAIT_SECONDS = 240"
    first = start_setup
    wait_for_events "start"
    File.write(script, source.sub("LOCK_WAIT_SECONDS = 240", "LOCK_WAIT_SECONDS = 0.2"))

    assert_includes start_setup.value, "still running in this worktree"
    FileUtils.touch(@release)
    assert_includes first.value, "Worktree ready"
    assert_equal %w[start finish], events
  end

  private

  def write_executable(relative_path, body)
    path = File.join(@directory, relative_path)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#!/bin/sh\n#{body}\n")
    FileUtils.chmod(0o755, path)
  end

  def git(*arguments)
    output, status = Open3.capture2e("git", "-C", @primary, *arguments)
    assert status.success?, output
  end

  # A thread whose value is the script's output and whose :pid is its process.
  def start_setup
    environment = { "PATH" => "#{File.join(@directory, "stubs")}:#{ENV["PATH"]}" }
    input, output, process = Open3.popen2e(environment, File.join(@worktree, "bin/worktree-setup"))
    input.close
    thread = Thread.new { Timeout.timeout(20) { output.read } }
    thread[:pid] = process.pid
    thread
  end

  def events
    File.readlines(@events, chomp: true)
  end

  def wait_for_events(*expected)
    Timeout.timeout(20) { sleep 0.05 until events == expected }
  end
end
