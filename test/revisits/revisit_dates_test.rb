require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/revisits/revisit_dates"

module KalavaraStash
  class RevisitDatesTest < Minitest::Test
    MONDAY = Date.new(2026, 12, 14)

    def parse(text, today: MONDAY) = RevisitDates.parse(text, today: today)&.iso8601

    def test_days_weeks_and_months
      { "3d" => "2026-12-17", "3 days" => "2026-12-17", "in 3 days" => "2026-12-17", "Within 3 Days." => "2026-12-17",
        "1w" => "2026-12-21", "in a week" => "2026-12-21", "after two weeks" => "2026-12-28", "next week" => "2026-12-21",
        "1m" => "2027-01-14", "in a month" => "2027-01-14", "next month" => "2027-01-14",
        "today" => "2026-12-14", "tomorrow" => "2026-12-15", "day after tomorrow" => "2026-12-16" }.each do |text, date|
        assert_equal date, parse(text), text
      end
    end

    def test_a_month_after_the_end_of_a_long_month
      assert_equal "2027-02-28", parse("1 month", today: Date.new(2027, 1, 31))
      assert_equal "2028-02-29", parse("1m", today: Date.new(2028, 1, 31))
    end

    def test_next_friday
      { "2026-12-14" => "2026-12-18", # Monday
        "2026-12-17" => "2026-12-18", # Thursday
        "2026-12-18" => "2026-12-25", # on a Friday: the next one
        "2026-12-19" => "2026-12-25" }.each do |today, friday|
        ["friday", "Fri", "next Friday", "weekend", "next weekend"].each do |text|
          assert_equal friday, parse(text, today: Date.iso8601(today)), "#{text} on #{today}"
        end
      end
    end

    def test_weekdays
      { "monday" => "2026-12-21", "on next Monday" => "2026-12-21", "tuesday" => "2026-12-15", "wed" => "2026-12-16",
        "Wednesday" => "2026-12-16", "thursday" => "2026-12-17", "saturday" => "2026-12-19", "sun" => "2026-12-20" }
        .each { |text, date| assert_equal date, parse(text), text }
    end

    def test_calendar_dates
      { "2026-12-24" => "2026-12-24", "2026/12/24" => "2026-12-24", "24 Dec" => "2026-12-24", "Dec 24" => "2026-12-24",
        "24th December 2027" => "2027-12-24", "3 jan" => "2027-01-03", "January 3, 2028" => "2028-01-03",
        "2020-01-01" => "2020-01-01" }.each { |text, date| assert_equal date, parse(text), text }
    end

    def test_other_text_is_not_a_date
      ["", "hello", "soon", "am", "2026-13-40", "31 feb", "12", "3 cats", "watch on monday"].each { |text| assert_nil parse(text), text }
    end

    def extract(note)
      due, rest = RevisitDates.extract(note, today: MONDAY)
      [due&.iso8601, rest]
    end

    def test_revisit_in_a_note
      { "revisit 3d" => ["2026-12-17", ""],
        "remind 3d" => ["2026-12-17", ""],
        "nice movie, revisit 3d" => ["2026-12-17", "nice movie"],
        "Remind me in a week good tool" => ["2026-12-21", "good tool"],
        "revisit: next monday" => ["2026-12-21", ""],
        "Revisit on 24 Dec 2026 gift" => ["2026-12-24", "gift"],
        "in a week" => ["2026-12-21", ""],
        "5 days" => ["2026-12-19", ""],
        "revisit the docs in 3 days" => ["2026-12-17", "revisit the docs in 3 days"] }.each do |note, expected|
        assert_equal expected, extract(note), note
      end
    end

    def test_notes_without_a_revisit_stay_the_same
      ["", "Learn Ruby in 30 days", "revisit", "remind", "revisit the sun cream shop", "friday", "revisits app", "in a nice place"].each do |note|
        assert_equal [nil, note], extract(note), note
      end
    end
  end
end
