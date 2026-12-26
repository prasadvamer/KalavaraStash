require "yaml"
require_relative "../log"

module KalavaraStash
  # Keeps /reclassify within the limits from config/ai_limits.yml. It knows every request of the
  # bot in the last minute, also those for new links that somebody saves in the meantime.
  #
  # Nothing is stored: after a restart it does not know what was sent before.
  class AiLimits
    FILE = File.expand_path("../../../config/ai_limits.yml", __dir__).freeze
    NAMES = %w[requests_per_minute input_tokens_per_minute requests_per_day].freeze
    MINUTE = 61 # seconds, a bit more to be sure

    class Error < StandardError; end

    Request = Struct.new(:time, :tokens)

    # clock: seconds that only go forward
    def initialize(path: FILE, clock: -> { Log.clock })
      @clock = clock
      @limits = read(path)
      @lock = Mutex.new # links are saved and sorted in different threads
      @requests = Hash.new { |all, model| all[model] = [] }
      @sent = Hash.new(0)
    end

    # Call it before a request. Returns the Request, for its size in tokens when we know it.
    def start(model)
      @lock.synchronize do
        @sent[model] += 1
        @requests[model].reject! { |request| request.time <= @clock.call - MINUTE }
        Request.new(@clock.call, 0).tap { |request| @requests[model] << request }
      end
    end

    # How many requests since the bot started
    def sent(model) = @lock.synchronize { @sent[model] }

    # A number, or nil when we do not know the limit.
    def per_day(model) = @limits.dig(model, "requests_per_day")

    # How many seconds to wait, so that this many more requests are within the limits of a
    # minute. We expect that each is as big as the biggest one of the last minute.
    def wait(model, requests: 1)
      limits = @limits[model] or return 0
      @lock.synchronize do
        now = @clock.call
        recent = @requests[model].select { |request| request.time > now - MINUTE }
        next_one = recent.map(&:tokens).max.to_i
        free_at = now
        while recent.any? && (recent.size + requests > limits["requests_per_minute"] || recent.sum(&:tokens) + (next_one * requests) > limits["input_tokens_per_minute"])
          free_at = recent.shift.time + MINUTE
        end
        free_at - now
      end
    end

    private

    def read(path)
      models = YAML.safe_load_file(path)&.fetch("gemini", nil) || {}
      wrong = models.reject { |_model, limits| NAMES.all? { |name| limits[name].is_a?(Integer) && limits[name].positive? } }
      raise Error, "ai_limits.yml: #{wrong.keys.join(', ')} needs a whole number for #{NAMES.join(', ')}." if wrong.any?

      models
    rescue SystemCallError, Psych::Exception, NoMethodError, TypeError => e
      raise Error, "Cannot read #{File.basename(path)} (#{e.class})."
    end
  end
end
