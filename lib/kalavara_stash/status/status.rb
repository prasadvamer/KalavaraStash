require_relative "../categorizer/categorizer"
require_relative "../links/web_search"
require_relative "../log"
require_relative "../notion/notion_database"
require_relative "../revisits/revisit_schedule"
require_relative "last_error"
require_relative "status_http"

module KalavaraStash
  # The answer to /ai: does every service work right now, and how much of it is used?
  # The checks cost nothing: they use no AI request and no web search.
  class Status
    TIMEOUT = 9 # seconds for all checks together
    # Only these errors are shown with their text, we know what is in it.
    OUR_ERRORS = [Categorizer::Error, NotionDatabase::Error, WebSearch::Error, StatusHttp::Error].freeze

    # last_error: a LastError
    # web_search: a WebSearch, or nil when it is off.
    def initialize(categorizer:, store:, logger:, last_error:, web_search: nil, http: StatusHttp, clock: -> { Time.now }, timeout: TIMEOUT)
      @categorizer = categorizer
      @store = store
      @logger = logger
      @last_error = last_error
      @web_search = web_search
      @http = http
      @clock = clock
      @timeout = timeout
    end

    # Each check runs in its own thread, so that a slow or broken service does not stop the others.
    def text
      checks = { "AI" => method(:ai), "Web search" => method(:web_search), NotionDatabase::SERVICE => method(:notion) }
      threads = checks.map { |label, check| [label, Thread.new { run(label, check) }] }
      deadline = Log.clock + @timeout
      parts = threads.map do |label, thread|
        thread.join([deadline - Log.clock, 0].max) ? thread.value : failed(label, "timeout")
      end
      ["🤖 Status, checked just now", *parts, last_error].join("\n\n")
    ensure
      threads&.each { |_label, thread| thread.kill }
    end

    private

    # A check returns the text for its line, and more lines to show below it.
    def run(label, check)
      text, *details = check.call
      ["• #{label}: #{text}", *details.compact.map { |line| "   #{line}" }].join("\n")
    rescue *OUR_ERRORS => e
      failed(label, e.message.include?("Timeout") ? "timeout" : e.message.delete_suffix("."))
    rescue StandardError => e
      failed(label, e.class.name)
    end

    def failed(label, reason)
      @logger.warn("Status: #{label}: #{reason}")
      @last_error.record({ "AI" => @categorizer.name, "Web search" => WebSearch::SERVICE }.fetch(label, label), reason)
      label == "Web search" ? "• #{label}: off" : "• #{label}: error (#{reason})"
    end

    def ai
      data = @categorizer.live_status(@http)
      backups = @categorizer.models.drop(1)
      ["#{@categorizer.name} (#{@categorizer.model})", *("Backups: #{backups.join(', ')}" if backups.any?),
       *(open_router(data) if @categorizer.is_a?(Categorizer::OpenRouter))]
    end

    def open_router(data)
      free = data["free_model_daily_requests"]
      if free.is_a?(Hash) && free["limit"]
        requests = "Free requests Today: #{number(free['used'].to_i)} / #{number(free['limit'])}, resets #{reset}"
      end
      [requests, spending(data)]
    end

    # OpenRouter tells us the limit of this key, but not the balance of the account.
    def spending(data)
      limit = data["limit"] ? " / #{dollars(data['limit']).delete_suffix('.00')}" : ""
      "Spent: #{dollars(data['usage'])}#{limit}#{', free tier' if data['is_free_tier']}"
    end

    def web_search
      return ["off"] unless @web_search

      data = @web_search.live_status(@http)
      # The plan counts for the whole account, so it is what stops a search first.
      used, limit = data["account"].values_at("plan_usage", "plan_limit") if data["account"].is_a?(Hash)
      ["#{WebSearch::SERVICE} on#{", #{used} / #{limit} monthly limit" if used && limit}"]
    end

    def notion
      info = @store.live_status
      ["\"#{info[:name]}\", #{number(info[:count])}#{'+' if info[:more]} items"]
    end

    # "Last error: 13 Dec 14:05, OpenRouter: ..."
    def last_error
      error = @last_error.entry
      return "Last error: none" unless error

      "Last error: #{RevisitSchedule.local(error.time).strftime('%-d %b %H:%M')}, #{error.service}: #{error.message}"
    end

    # OpenRouter starts a new day at 00:00 UTC: "9:00 JST"
    def reset
      now = @clock.call.getutc
      RevisitSchedule.local(Time.utc(now.year, now.month, now.day) + (24 * 60 * 60)).strftime("%-H:%M JST")
    end

    def dollars(amount) = format("$%.2f", amount.to_f)

    # 1000 -> "1,000"
    def number(value) = value.to_s.gsub(/(?<=\d)(?=(\d{3})+\z)/, ",")
  end
end
