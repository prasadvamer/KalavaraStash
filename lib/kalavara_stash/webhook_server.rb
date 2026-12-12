require "json"
require "openssl"
require "telegram/bot"
require "webrick"
require_relative "message_handler"

module KalavaraStash
  # A small web server for Render. Telegram sends every new message to /webhook.
  class WebhookServer
    def initialize(api:, token:, public_url:, port:, handler:, logger:)
      @api = api
      @public_url = public_url.chomp("/")
      @port = port
      @handler = handler
      @logger = logger
      # Telegram sends this secret back in a header, so we know that a request is
      # really from Telegram. It is derived from the token: no extra setting needed.
      @secret = OpenSSL::Digest::SHA256.hexdigest("webhook:#{token}")
      @queue = Queue.new
      @seen_ids = [] # newest update ids, see #receive
    end

    def start
      server = WEBrick::HTTPServer.new(Port: @port, BindAddress: "0.0.0.0", AccessLog: [],
                                       Logger: WEBrick::Log.new($stdout, WEBrick::Log::WARN))
      server.mount_proc("/") { |req, res| health(req, res) }
      server.mount_proc("/webhook") { |req, res| receive(req, res) }
      %w[INT TERM].each { |signal| trap(signal) { server.shutdown } }

      Thread.new { work }
      @api.set_webhook(url: "#{@public_url}/webhook", secret_token: @secret,
                       allowed_updates: MessageHandler::UPDATES)
      @logger.info("Webhook mode: listening on port #{@port}")
      server.start
    end

    private

    # GET / : lets Render (and you) check that the bot is alive.
    def health(req, res)
      res.status = req.path == "/" ? 200 : 404
      res.body = res.status == 200 ? "OK" : "Not found"
    end

    # Telegram wants a quick answer. So we only put the message in a queue and
    # reply 200; the work thread does the slow part (website, AI, Notion).
    def receive(req, res)
      unless OpenSSL.secure_compare(req["X-Telegram-Bot-Api-Secret-Token"].to_s, @secret)
        res.status = 403
        return
      end

      update = Telegram::Bot::Types::Update.new(JSON.parse(req.body.to_s))
      res.status = 200
      # While Render wakes up, Telegram may send the same update twice.
      return if @seen_ids.include?(update.update_id)

      @seen_ids = [*@seen_ids, update.update_id].last(100)
      content = update.message || update.callback_query
      @queue << content if content
    rescue JSON::ParserError, Dry::Struct::Error => e
      @logger.error("Ignored an unreadable update (#{e.class})")
      res.status = 200 # otherwise Telegram keeps sending it again
    end

    # One message at a time, in the order they arrived.
    def work
      loop { @handler.handle(@queue.pop) }
    end
  end
end
