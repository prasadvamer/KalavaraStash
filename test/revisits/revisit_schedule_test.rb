require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/revisits/revisit_schedule"
require_relative "../../lib/kalavara_stash/revisits/revisit_store"

module KalavaraStash
  class RevisitScheduleTest < Minitest::Test
    S = RevisitSchedule
    DAY = Date.new(2026, 12, 15)

    def at(clock, day: DAY) = Time.iso8601("#{day}T#{clock}:00+09:00")

    def test_the_day_is_the_day_in_japan
      assert_equal DAY, S.today(Time.utc(2026, 12, 14, 15, 0))
      assert_equal DAY - 1, S.today(Time.utc(2026, 12, 14, 14, 59))
    end

    def test_due_statuses
      { "00:00" => [], "09:59" => [], "10:00" => ["Pending"], "17:59" => ["Pending"],
        "18:00" => ["Pending", "Morning sent"], "23:59" => ["Pending", "Morning sent"] }.each do |clock, statuses|
        assert_equal statuses, S.due_statuses(at(clock)), clock
        assert_equal statuses, S.due_statuses(at(clock).utc), clock # the server can have another zone
      end
    end

    def test_due
      revisit = RevisitStore::Revisit.new(due: DAY, status: "Pending")
      refute S.due?(revisit, at("12:00", day: DAY - 1))
      refute S.due?(revisit, at("09:59"))
      assert S.due?(revisit, at("10:00"))
      refute S.due?(revisit, at("05:00", day: DAY + 1)) # late, but not at night
      assert S.due?(revisit, at("10:00", day: DAY + 1))
      revisit.status = "Morning sent"
      refute S.due?(revisit, at("17:59"))
      assert S.due?(revisit, at("18:00"))
      %w[Done Missed].each do |status|
        revisit.status = status
        refute S.due?(revisit, at("18:00"))
      end
    end

    def test_status_after_sending
      assert_equal "Morning sent", S.status_after_sending(at("10:00"))
      assert_equal "Missed", S.status_after_sending(at("18:00"))
    end

    def test_first_status
      assert_equal "Pending", S.first_status(DAY + 1, at("23:00"))
      assert_equal "Pending", S.first_status(DAY, at("09:00"))
      assert_equal "Morning sent", S.first_status(DAY, at("10:00")) # only 18:00 is left
      assert_nil S.first_status(DAY, at("18:00"))
      assert_nil S.first_status(DAY - 1, at("09:00"))
    end

    def test_describe
      assert_equal "Wed 16 Dec 2026, 10:00 JST", S.describe(DAY + 1, at("12:00"))
      assert_equal "Tue 15 Dec 2026, 18:00 JST", S.describe(DAY, at("12:00"))
    end
  end
end
