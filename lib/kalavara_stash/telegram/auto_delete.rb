require "telegram/bot"

module KalavaraStash
  # Deletes temporary messages after the times in config/features.yml, so that the chat stays
  # clean. Everything else in the chat stays.
  #
  # The list is only in memory: messages that wait while the bot restarts stay in the chat.
  class AutoDelete
    INTERVAL = 1 # seconds

    Entry = Struct.new(:kind, :due, :on_delete)

    # seconds: { error: 20, result: 60, list: 120 }
    # clock: seconds that only go up, also when the time of the computer is changed.
    def initialize(api:, seconds:, logger:, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
      @api = api
      @seconds = seconds
      @logger = logger
      @clock = clock
      @lock = Mutex.new # the bot adds messages while our thread deletes others
      @waiting = {} # [chat id, message id] => Entry
    end

    def start
      Thread.new do
        loop do
          run
          sleep(INTERVAL)
        end
      end
    end

    # kind: :error, :result or :list. A second call for the same message starts again.
    # on_delete: is called when the time is over.
    def add(chat_id, message_id, kind, on_delete: nil)
      entry = Entry.new(kind, due(kind), on_delete)
      @lock.synchronize { @waiting[[chat_id, message_id]] = entry }
    end

    # Somebody uses the message: its time starts again. Other messages are not changed.
    def restart(chat_id, message_id)
      @lock.synchronize do
        entry = @waiting[[chat_id, message_id]]
        entry.due = due(entry.kind) if entry
      end
    end

    # The message stays in the chat.
    def keep(chat_id, message_id) = @lock.synchronize { @waiting.delete([chat_id, message_id]) }

    # Does not wait. Never raises, like #run.
    def delete_now(chat_id, message_id)
      keep(chat_id, message_id)
      delete(chat_id, message_id, Entry.new(:now))
    end

    # Deletes everything whose time is over. Never raises: an error must not stop the thread.
    def run
      take_due.each { |(chat_id, message_id), entry| delete(chat_id, message_id, entry) }
    end

    private

    def due(kind) = @clock.call + @seconds.fetch(kind)

    def take_due
      now = @clock.call
      @lock.synchronize do
        over = @waiting.select { |_message, entry| entry.due <= now }
        over.each_key { |message| @waiting.delete(message) }
        over
      end
    end

    # It can fail: the user deleted the message, or the bot may not delete in this group.
    # Log only the class: the message of some errors contains the bot token.
    def delete(chat_id, message_id, entry)
      entry.on_delete&.call
      @api.delete_message(chat_id: chat_id, message_id: message_id)
      @logger.debug("Deleted message #{message_id} (#{entry.kind})")
    rescue StandardError => e
      @logger.warn("Could not delete a message (#{e.class})")
    end
  end
end
