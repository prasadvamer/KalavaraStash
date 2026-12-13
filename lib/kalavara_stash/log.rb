require "logger"

module KalavaraStash
  # The log of the bot. LOG_LEVEL in .env chooses how much it shows:
  #   debug - every message, the AI answer, the Notion save and the reply (local default)
  #   info  - only the start and problems (default on a server, in webhook mode)
  #   warn, error - even less
  module Log
    LEVELS = %w[debug info warn error].freeze
    PREVIEW = 60 # characters of a message that the log shows

    class Error < StandardError; end

    # setting: the value of LOG_LEVEL, or nil. default: the level without a setting.
    def self.build(setting, default:, io: $stdout)
      level = setting.to_s.strip.downcase
      level = default if level.empty?
      raise Error, "LOG_LEVEL=#{setting} is unknown. Use one of: #{LEVELS.join(', ')}." unless LEVELS.include?(level)

      logger = Logger.new(io, progname: "KalavaraStash", level: level)
      logger.formatter = method(:format_line)
      logger
    end

    # "2026-12-13 04:37:33 INFO  Long polling started"
    def self.format_line(severity, time, _progname, message)
      "#{time.strftime('%Y-%m-%d %H:%M:%S')} #{severity.ljust(5)} #{message}\n"
    end

    # The start of a text, on one line, in quotes. We never log whole messages.
    def self.preview(text, size = PREVIEW)
      line = text.to_s.gsub(/\s+/, " ").strip
      line = "#{line[0, size - 1]}…" if line.size > size
      "\"#{line}\""
    end

    # Seconds since start, for "in 1.2s".
    def self.since(start) = format("%.1fs", Process.clock_gettime(Process::CLOCK_MONOTONIC) - start)

    def self.clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # The lines of a backtrace that are in our own code, without the folder.
    def self.our_lines(error, limit = 5)
      root = File.expand_path("../..", __dir__)
      (error.backtrace || []).select { |line| line.start_with?(root) || line.include?("bot.rb") }
                             .first(limit).map { |line| line.delete_prefix("#{root}/") }
    end
  end
end
