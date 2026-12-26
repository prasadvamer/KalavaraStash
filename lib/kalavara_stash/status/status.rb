require_relative "../categorizer/categorizer"
require_relative "../links/web_search"
require_relative "../log"
require_relative "../notion/notion_database"
require_relative "../revisits/revisit_schedule"
require_relative "../texts"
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
      threads = %i[ai web_search notion].map { |service| [service, Thread.new { run(service) }] }
      deadline = Log.clock + @timeout
      parts = threads.map do |service, thread|
        thread.join([deadline - Log.clock, 0].max) ? thread.value : failed(service, Texts["status.timeout"])
      end
      "#{Texts["status.heading"]}\n\n#{[*parts, last_error].join("\n\n\n")}"
    ensure
      threads&.each { |_service, thread| thread.kill }
    end

    private

    # service: the name of the check, and of its label in the texts. A check returns the text
    # for its line, and groups of more lines to show below it, with an empty line before each.
    def run(service)
      text, *groups = send(service)
      groups = groups.map { |lines| lines.compact.map { |detail| Texts["status.detail", text: detail] }.join("\n") }
      [line(service, text), *groups.reject(&:empty?)].join("\n\n")
    rescue *OUR_ERRORS => e
      failed(service, e.message.include?("Timeout") ? Texts["status.timeout"] : e.message.delete_suffix("."))
    rescue StandardError => e
      failed(service, e.class.name)
    end

    def line(service, text) = Texts["status.line", service: Texts["status.#{service}"], text: text]

    def failed(service, reason)
      @logger.warn("Status: #{Texts["status.#{service}"]}: #{reason}")
      @last_error.record({ ai: @categorizer.name, web_search: WebSearch::SERVICE, notion: NotionDatabase::SERVICE }[service], reason)
      line(service, service == :web_search ? Texts["status.web_search_off"] : Texts["status.error", reason: reason])
    end

    def ai
      data = @categorizer.live_status(@http)
      backups = @categorizer.models.drop(1)
      [Texts["status.ai_model", name: @categorizer.name, model: @categorizer.model],
       (backups.any? ? [Texts["status.ai_backups"], *backups.map { |model| Texts["status.ai_backup", model: model] }] : []),
       (@categorizer.is_a?(Categorizer::OpenRouter) ? open_router(data) : [])]
    end

    def open_router(data)
      free = data["free_model_daily_requests"]
      if free.is_a?(Hash) && free["limit"]
        requests = Texts["status.ai_requests", used: number(free["used"].to_i), limit: number(free["limit"]), time: reset]
      end
      [requests, spending(data)]
    end

    # OpenRouter tells us the limit of this key, but not the balance of the account.
    def spending(data)
      Texts["status.ai_spent", used: dollars(data["usage"]),
                               limit: (dollars(data["limit"]).delete_suffix(".00") if data["limit"]),
                               free_tier: (Texts["status.ai_free_tier"] if data["is_free_tier"])]
    end

    def web_search
      return [Texts["status.web_search_off"]] unless @web_search

      data = @web_search.live_status(@http)
      # The plan counts for the whole account, so it is what stops a search first.
      used, limit = data["account"].values_at("plan_usage", "plan_limit") if data["account"].is_a?(Hash)
      [Texts["status.web_search_on", name: WebSearch::SERVICE, used: used, limit: limit]]
    end

    def notion
      info = @store.live_status
      [Texts["status.notion_items", name: info[:name], count: "#{number(info[:count])}#{'+' if info[:more]}"]]
    end

    # "Last error: 13 Dec 14:05, OpenRouter: ..."
    def last_error
      error = @last_error.entry
      return Texts["status.no_last_error"] unless error

      Texts["status.last_error", time: RevisitSchedule.local(error.time).strftime(Texts["dates.error"]),
                                 service: error.service, problem: error.message]
    end

    # OpenRouter starts a new day at 00:00 UTC: "9:00 JST"
    def reset
      now = @clock.call.getutc
      RevisitSchedule.local(Time.utc(now.year, now.month, now.day) + (24 * 60 * 60)).strftime(Texts["dates.reset"])
    end

    def dollars(amount) = format("$%.2f", amount.to_f)

    # 1000 -> "1,000"
    def number(value) = value.to_s.gsub(/(?<=\d)(?=(\d{3})+\z)/, ",")
  end
end
