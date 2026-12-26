require "telegram/bot"
require_relative "../notion/notion_database"
require_relative "revisit_buttons"
require_relative "revisit_schedule"
require_relative "../texts"

module KalavaraStash
  # Sends the revisits. A thread looks into Notion every 5 minutes.
  #
  # Notion knows what was sent (the status), so a restart loses nothing.
  class RevisitScheduler
    INTERVAL = 5 * 60 # seconds
    TEST_INTERVAL = 60
    TEXT_LIMIT = 3000 # characters of a saved text. Telegram allows 4096 in a message

    attr_reader :interval

    # test_revisits: also send the test revisits, and look every minute.
    def initialize(api:, store:, revisits:, users:, logger:, test_revisits: false, clock: -> { Time.now })
      @api = api
      @store = store
      @revisits = revisits
      @users = users
      @logger = logger
      @test_revisits = test_revisits
      @interval = test_revisits ? TEST_INTERVAL : INTERVAL
      @clock = clock
      @sent = {} # revisit id => what we sent, when Notion did not accept the new status
    end

    def start
      Thread.new do
        loop do
          run
          # Wake up at 10:00, 10:05 and so on.
          sleep(@interval - (@clock.call.to_i % @interval))
        end
      end
    end

    # Sends everything that is due. Never raises: an error must not stop the thread.
    def run
      now = @clock.call
      # Notion answers with an error until somebody used the button once.
      safely { send_test_revisits(now) } if @test_revisits
      statuses = RevisitSchedule.due_statuses(now)
      return if statuses.empty?

      @revisits.due(statuses, RevisitSchedule.today(now)).each { |revisit| safely { process(revisit.id, now) } }
    rescue StandardError => e
      log(e)
    end

    private

    # Revisits from the test button, also at night. After that they
    # continue like normal ones, with the revisit at 18:00.
    def send_test_revisits(now)
      @revisits.due([RevisitSchedule::TEST], RevisitSchedule.local(now)).each do |revisit|
        safely do
          next unless @revisits.find(revisit.id)&.status == RevisitSchedule::TEST

          status = send_revisit(revisit, now)
          @revisits.update_status(revisit.id, status) if status
        end
      end
    end

    def process(id, now)
      # Read it again: somebody may have pressed "Done" since we got the list.
      revisit = @revisits.find(id)
      return unless revisit && RevisitSchedule.due?(revisit, now) && @users.allowed?(revisit.chat_id)

      state = [revisit.due, revisit.status]
      sent = @sent.delete(id)
      status = sent && sent[:state] == state ? sent[:status] : send_revisit(revisit, now)
      return unless status

      @sent[id] = { state: state, status: status }
      @revisits.update_status(id, status)
      @sent.delete(id)
    end

    # Returns the new status, or nil to try again in 5 minutes.
    def send_revisit(revisit, now)
      item = revisit.link_id && @store.find(revisit.link_id)
      status = item ? RevisitSchedule.status_after_sending(now) : RevisitSchedule::MISSED
      message = item ? due_message(revisit, item, status) : { text: Texts["revisits.link_deleted", title: revisit.title] }
      @api.send_message(chat_id: revisit.chat_id, link_preview_options: { is_disabled: true }, **message)
      status
    rescue Telegram::Bot::Exceptions::ResponseError => e
      @logger.error("Could not send a revisit (Telegram error #{e.error_code})")
      # This person blocked the bot or never started it. Trying again does not help.
      RevisitSchedule::MISSED if [400, 403].include?(e.error_code)
    end

    def due_message(revisit, item, status)
      title = item.title.empty? ? revisit.title : item.title
      text = Texts["revisits.due", heading: Texts["revisits.due_heading"], title: title, category: item.category,
                                   content: item.text? ? whole_text(item) : item.url,
                                   last: (Texts["revisits.last"] if status == RevisitSchedule::MISSED)]
      { text: text, reply_markup: RevisitButtons.for_due(revisit.id) }
    end

    # nil when the title already says everything
    def whole_text(item)
      text = item.note.to_s
      return if text.empty? || text.split.join(" ") == item.title

      text.size > TEXT_LIMIT ? "#{text[0, TEXT_LIMIT]}…" : text
    end

    def safely
      yield
    rescue StandardError => e
      log(e)
    end

    # Only our own errors with their text: some others contain the bot token.
    def log(error)
      @logger.error(error.is_a?(NotionDatabase::Error) ? error.message : "Revisits: #{error.class} at #{error.backtrace&.first}")
    end
  end
end
