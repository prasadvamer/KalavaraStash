require "fileutils"
require "json"

module KalavaraStash
  # Remembers which message holds the buttons at the bottom of each chat, so that the next one
  # can replace it. It is kept in a small file, so this also works after a restart.
  #
  # Like the log it never raises: a broken file must not stop the bot.
  class ButtonLines
    FILE = File.expand_path("../../../data/button_lines.json", __dir__).freeze

    # path: nil keeps it only in memory, for the tests.
    def initialize(path: nil, logger: nil)
      @path = path
      @logger = logger
      @lock = Mutex.new
      @lines = read # { "chat id" => message id }
    end

    # Remembers the new message and returns the id of the one before, or nil.
    def replace(chat_id, message_id)
      @lock.synchronize do
        old = @lines[chat_id.to_s]
        @lines[chat_id.to_s] = message_id
        write
        old
      end
    end

    private

    def read
      return {} unless @path && File.exist?(@path)

      data = JSON.parse(File.read(@path))
      data.is_a?(Hash) ? data.select { |_chat_id, message_id| message_id.is_a?(Integer) } : {}
    rescue SystemCallError, JSON::ParserError, EncodingError => e
      @logger&.warn("Cannot read #{File.basename(@path)} (#{e.class})")
      {}
    end

    # First a new file, then the new name: a crash in between cannot leave half a file.
    def write
      return unless @path

      FileUtils.mkdir_p(File.dirname(@path))
      File.write("#{@path}.tmp", JSON.generate(@lines))
      File.rename("#{@path}.tmp", @path)
    rescue SystemCallError => e
      @logger&.warn("Cannot write #{File.basename(@path)} (#{e.class})")
    end
  end
end
