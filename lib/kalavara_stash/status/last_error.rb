require "fileutils"
require "json"
require "time"
require_relative "../texts"

module KalavaraStash
  # Remembers the most recent error of the AI, the web search or Notion, for /ai. It is kept
  # in a small file, so it is still there after a restart.
  #
  # Like the log it never raises: a full disk must not stop the bot from saving links.
  class LastError
    FILE = File.expand_path("../../../data/last_error.json", __dir__).freeze
    MESSAGE_LIMIT = 150
    # Some services repeat a part of the key in their error messages.
    SECRETS = /\b(?:sk|gsk|tvly|ntn|secret)[-_][^\s,;]*|\bAIza\S*|\bBearer \S+|\b(?=\S*\d)[\w-]{24,}/

    Entry = Struct.new(:time, :service, :message)

    # path: nil keeps it only in memory, for the tests.
    def initialize(path: nil, logger: nil, clock: -> { Time.now })
      @path = path
      @logger = logger
      @clock = clock
      @lock = Mutex.new # the revisits and the Brain work in their own threads
      @entry = read
    end

    # An Entry, or nil when there was no error yet.
    def entry = @lock.synchronize { @entry }

    # service: the name to show, for example "OpenRouter"
    def record(service, message)
      @lock.synchronize do
        @entry = Entry.new(@clock.call, service, clean(service, message))
        write
      end
    end

    private

    # Safe to show, short, and without the name of the service, because /ai shows it in front.
    def clean(service, message)
      text = message.to_s.gsub(SECRETS) { Texts["status.hidden"] }.gsub(/\s+/, " ").strip
      text.delete_prefix("#{service} ").sub(" of #{service}", "").delete_suffix(" Try again later.").delete_suffix(".")[0, MESSAGE_LIMIT]
    end

    def read
      return unless @path && File.exist?(@path)

      data = JSON.parse(File.read(@path))
      Entry.new(Time.iso8601(data.fetch("time")), data.fetch("service"), data.fetch("message"))
    rescue SystemCallError, JSON::ParserError, ArgumentError, KeyError, TypeError, NoMethodError => e
      @logger&.warn("Cannot read #{File.basename(@path)} (#{e.class})")
      nil
    end

    # First a new file, then the new name: a crash in between cannot leave half a file.
    def write
      return unless @path

      FileUtils.mkdir_p(File.dirname(@path))
      File.write("#{@path}.tmp", JSON.generate(time: @entry.time.iso8601, service: @entry.service, message: @entry.message))
      File.rename("#{@path}.tmp", @path)
    rescue SystemCallError => e
      @logger&.warn("Cannot write #{File.basename(@path)} (#{e.class})")
    end
  end
end
