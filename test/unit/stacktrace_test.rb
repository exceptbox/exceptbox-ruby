# frozen_string_literal: true

require "test_helper"

class StacktraceTest < Minitest::Test
  include ExceptboxTestHelpers

  def frames(backtrace) = Exceptbox::Stacktrace.frames(backtrace, Exceptbox.configuration)

  def test_project_frames_are_relative_with_source_lines
    line = __LINE__ + 1
    backtrace = ["#{__FILE__}:#{line}:in 'StacktraceTest#test_project_frames_are_relative_with_source_lines'"]
    frame = frames(backtrace).first

    assert_equal "test/unit/stacktrace_test.rb", frame["file"]
    assert_equal line, frame["line"]
    assert frame["in_project"]
    assert_equal "StacktraceTest#test_project_frames_are_relative_with_source_lines", frame["method"]
    assert_includes frame["code"][line.to_s], "backtrace = "
    assert_equal (line - 4..line + 4).map(&:to_s), frame["code"].keys
  end

  def test_gem_and_ruby_frames_are_shortened_and_not_in_project
    gem_frame, ruby_frame = frames([
      "/usr/lib/ruby/gems/3.4.0/gems/actionpack-8.1.0/lib/action_controller/metal.rb:10:in `dispatch'",
      "/usr/lib/ruby/3.4.0/net/http.rb:20:in `request'"
    ])

    assert_equal "actionpack-8.1.0/lib/action_controller/metal.rb", gem_frame["file"]
    refute gem_frame["in_project"]
    refute gem_frame.key?("code")
    assert_equal "ruby/net/http.rb", ruby_frame["file"]
  end

  def test_vendored_code_inside_the_project_is_not_in_project
    frame = frames(["#{PROJECT_ROOT}/vendor/bundle/ruby/3.4.0/gems/x-1.0/lib/x.rb:1:in `x'"]).first
    refute frame["in_project"]
  end

  def test_unparseable_frames_are_kept_as_is
    frame = frames(["something weird"]).first
    assert_equal "something weird", frame["file"]
    refute frame["in_project"]
  end

  def test_source_lines_can_be_turned_off
    Exceptbox.configuration.send_code = false
    frame = frames(["#{__FILE__}:1:in `x'"]).first
    refute frame.key?("code")
  end
end
