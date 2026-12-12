require "date"

module KalavaraStash
  # Turns words such as "3d", "next Monday" or "24 Dec" into a date. No AI needed.
  module RevisitDates
    EXAMPLES = "\"5 days\", \"in 2 weeks\", \"next Monday\", \"24 Dec\" or \"2026-12-24\"".freeze

    NUMBERS = { "a" => 1, "an" => 1, "one" => 1, "two" => 2, "three" => 3, "four" => 4, "five" => 5,
                "six" => 6, "seven" => 7, "ten" => 10 }.freeze
    UNIT = /(?:d|days?|w|weeks?|m|months?)/
    DURATION = /\A(?:(?:in|within|after|next) )?(?:(\d{1,3}) ?|(#{NUMBERS.keys.join('|')}) )(#{UNIT})\z/
    WEEKDAY = /\A(?:(?:next|this) )?(sun|mon|tue|wed|thu|fri|sat)(?:s|nes|rs|ur)?(?:day)?\z/
    MONTH = /(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*/
    DAYS = %w[sun mon tue wed thu fri sat].freeze
    MONTHS = %w[jan feb mar apr may jun jul aug sep oct nov dec].freeze

    REVISIT = /\b(?:revisit|remind(?:er)?(?: me)?)\b:? */i # "remind" works too
    LONGEST_PHRASE = 4 # words, for example "on 24 Dec 2026"

    module_function

    # Returns a Date, or nil when the text is not a date. The date can be in the past.
    def parse(text, today:)
      words = text.to_s.downcase.gsub(/[,.!]/, " ").split.join(" ").sub(/\A(?:on|by) /, "")
      case words
      when "today" then today
      when "tomorrow" then today + 1
      when "day after tomorrow" then today + 2
      when "next week" then today + 7
      when "next month" then today >> 1
      when "weekend", "this weekend", "next weekend" then next_weekday(5, today) # Friday
      when DURATION then add(today, $1 || $2, $3)
      when WEEKDAY then next_weekday(DAYS.index($1), today)
      when %r{\A(\d{4})[-/](\d{1,2})[-/](\d{1,2})\z} then date($1, $2, $3)
      when /\A(\d{1,2})(?:st|nd|rd|th)? #{MONTH}(?: (\d{4}))?\z/ then day_of_month($1, $2, $3, today)
      when /\A#{MONTH} (\d{1,2})(?:st|nd|rd|th)?(?: (\d{4}))?\z/ then day_of_month($2, $1, $3, today)
      end
    end

    # Looks for a revisit in the note of a link. Returns the date (or nil) and the rest
    # of the note:
    #   "nice movie, revisit 3d" -> [in 3 days, "nice movie"]
    #   "revisit the docs in a week" -> [in a week, the same note: it has useful words]
    #   "in a week" -> [in a week, ""]
    # Without "revisit", the date must be the whole note: "Learn Ruby in 30 days" is a title.
    def extract(note, today:)
      match = note.match(REVISIT)
      unless match
        date = parse(note, today: today) if note.match?(/\A(?:in|within|after) |\A\d+ ?#{UNIT}\z/i)
        return date ? [date, ""] : [nil, note]
      end

      words = match.post_match.split
      [words.size, LONGEST_PHRASE].min.downto(1) do |count|
        date = parse(words.first(count).join(" "), today: today)
        next unless date

        rest = [match.pre_match.strip.sub(/[,;.\-]\z/, ""), *words.drop(count)].join(" ").strip
        return [date, rest]
      end
      [date_inside(words, today), note]
    end

    # A date later in the sentence. It must start with a word that shows it is a date, so
    # "revisit the sun cream shop" does not mean Sunday.
    def date_inside(words, today)
      words.each_index do |start|
        next unless words[start].match?(/\A(?:in|within|after|on|by|next|this|today|tomorrow)\b/i)

        LONGEST_PHRASE.downto(1) do |count|
          date = parse(words[start, count].join(" "), today: today)
          return date if date
        end
      end
      nil
    end

    def add(today, number, unit)
      count = NUMBERS.fetch(number) { number.to_i }
      case unit[0]
      when "d" then today + count
      when "w" then today + (count * 7)
      else today >> count # 31 January + 1 month is the last day of February
      end
    end

    # Always in the future: on a Friday, "Friday" means the next one.
    def next_weekday(wday, today)
      days = (wday - today.wday) % 7
      today + (days.zero? ? 7 : days)
    end

    # Without a year: the next time this day comes.
    def day_of_month(day, month, year, today)
      month = MONTHS.index(month) + 1
      return date(year, month, day) if year

      [today.year, today.year + 1].filter_map { |y| date(y, month, day) }.find { |found| found >= today }
    end

    def date(year, month, day)
      parts = [year, month, day].map(&:to_i)
      Date.new(*parts) if Date.valid_date?(*parts)
    end
    private_class_method :date_inside, :add, :next_weekday, :day_of_month, :date
  end
end
