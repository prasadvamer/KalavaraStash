require_relative "../test_helper"
require "tempfile"
require_relative "../../lib/kalavara_stash/categorizer/ai_limits"

module KalavaraStash
  class AiLimitsTest < Minitest::Test
    MODEL = "gemini-3.5-flash-lite".freeze

    def setup
      @now = 1000.0
      @limits = AiLimits.new(clock: -> { @now })
    end

    def send_request(tokens, model: MODEL) = @limits.start(model).tokens = tokens

    def test_the_real_file
      assert_equal 500, @limits.per_day(MODEL)
      assert_nil @limits.per_day("other")
    end

    def test_waits_for_the_fifteenth_request_of_a_minute
      14.times { send_request(10) && @now += 1 }
      assert_equal 0, @limits.wait(MODEL)
      send_request(10)
      assert_equal AiLimits::MINUTE - 14, @limits.wait(MODEL) # until the first one is a minute old
      @now += AiLimits::MINUTE - 14
      assert_equal 0, @limits.wait(MODEL)
      assert_equal 15, @limits.sent(MODEL)
    end

    def test_keeps_room_for_two_requests
      13.times { send_request(10) }
      assert_equal 0, @limits.wait(MODEL, requests: 2)
      send_request(100_000)
      assert_equal [0, AiLimits::MINUTE], [@limits.wait(MODEL), @limits.wait(MODEL, requests: 2)]
    end

    def test_waits_for_the_tokens_of_a_minute
      send_request(100_000)
      assert_equal 0, @limits.wait(MODEL)
      @now += 10
      send_request(60_000) # one more of 100,000 is too much
      assert_equal AiLimits::MINUTE - 10, @limits.wait(MODEL)
      send_request(300_000) # bigger than the limit itself: wait for an empty minute, not forever
      assert_equal AiLimits::MINUTE, @limits.wait(MODEL)
    end

    def test_other_models_are_not_checked
      100.times { send_request(1_000_000, model: "other") }
      assert_equal [0, 0], [@limits.wait("other"), @limits.wait(MODEL)]
    end

    def test_a_mistake_in_the_file_is_explained
      load = lambda do |text|
        Tempfile.create("limits") do |file|
          file.write(text)
          file.close
          AiLimits.new(path: file.path)
        end
      end
      ["gemini: 5", "gemini: [", "gemini:\n  a: 5", "gemini:\n  a:\n    requests_per_day: many"].each do |text|
        assert_raises(AiLimits::Error, text) { load.call(text) }
      end
      ["", "gemini:", "other: 1"].each { |text| assert_nil load.call(text).per_day("a"), text }
    end
  end
end
