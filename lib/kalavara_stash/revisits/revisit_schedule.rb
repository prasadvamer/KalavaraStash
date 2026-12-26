require "date"
require_relative "../texts"

module KalavaraStash
  # When a revisit is sent: on its day at 10:00, and again at 18:00 if it is not done.
  # All times are in Japan, wherever the bot runs. Japan has no summer time.
  module RevisitSchedule
    ZONE = "+09:00".freeze
    MORNING = 10
    EVENING = 18

    # The life of a revisit: Pending -> Morning sent -> Missed, or Done at any time.
    PENDING = "Pending".freeze
    MORNING_SENT = "Morning sent".freeze
    DONE = "Done".freeze
    MISSED = "Missed".freeze
    TEST = "Test".freeze # a test revisit, see config/features.yml
    OPEN = [PENDING, MORNING_SENT].freeze

    module_function

    def local(time) = time.getlocal(ZONE)

    def today(time) = local(time).to_date

    # Which revisits must be sent now, when their day has come. Nothing at night.
    def due_statuses(time)
      hour = local(time).hour
      return [] if hour < MORNING

      hour < EVENING ? [PENDING] : OPEN
    end

    def due?(revisit, time)
      !revisit.due.nil? && revisit.due <= today(time) && due_statuses(time).include?(revisit.status)
    end

    # The status after sending. When the bot slept the whole day and the first revisit
    # goes out in the evening, there is no second one a few minutes later.
    def status_after_sending(time)
      local(time).hour < EVENING ? MORNING_SENT : MISSED
    end

    # The status of a new revisit. Today after 10:00, only the evening one is left.
    # nil: this day is over.
    def first_status(due, time)
      return PENDING if due > today(time)
      return if due < today(time) || local(time).hour >= EVENING

      local(time).hour < MORNING ? PENDING : MORNING_SENT
    end

    # "Tue 15 Dec 2026, 10:00 JST"
    def describe(due, time)
      hour = first_status(due, time) == MORNING_SENT ? EVENING : MORNING
      Texts["revisits.when", date: due.strftime(Texts["dates.long"]), hour: hour]
    end
  end
end
