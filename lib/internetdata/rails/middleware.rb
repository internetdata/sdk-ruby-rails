# frozen_string_literal: true

require 'json'
require 'rack'

module InternetData
  module Rails
    # Rack middleware that looks up the visitor and optionally refuses the
    # request.
    #
    # Being Rack rather than Rails-specific is deliberate: the same object works
    # in Sinatra, Hanami, Roda or a bare Rack app, and the Railtie below is only
    # what saves a Rails user from inserting it by hand.
    #
    # Without a `block_condition` this only enriches the request and never
    # refuses one, leaving the decision to your own controllers. The answer is
    # on `request.env['internetdata']`, or `InternetData::Rails.lookup(request)`.
    #
    # `allow_bots: true` sends the request's own `User-Agent` with its lookup and
    # never refuses a request whose crawler the answer calls `verified`.
    #
    # An option no one reads, `block_conditon` for `block_condition`, builds all the
    # same and is warned of once, naming the nearest option; a stray key never raises.
    class Middleware
      ENV_KEY = 'internetdata'

      # The options this adapter reads beside the core's: `on_blocked` here, and `enabled`, which
      # `config.internetdata` takes to leave the middleware out. Known to the core, so none is a stray.
      OWN_OPTIONS = %i[on_blocked enabled].freeze

      # Where errors go without an `on_error`: Rails' own logger where there is
      # one, however the middleware was inserted, and standard error otherwise.
      LOG_ERROR = lambda do |message|
        logger = defined?(::Rails.logger) ? ::Rails.logger : nil
        logger ? logger.error("[internetdata] #{message}") : Kernel.warn("[internetdata] error: #{message}")
      end

      # `options_from` is how the Railtie hands over `config.internetdata`, so it
      # is read as the middleware stack is built, after config/initializers. It
      # answers nil for `enabled: false`, and every request then passes through.
      def initialize(app, **options)
        @app = app
        options_from = options.delete(:options_from)
        if options_from
          configured = options_from.call
          @off = configured.nil?
          return if @off

          options = configured.merge(options)
        end
        @on_blocked = options.delete(:on_blocked)
        # Refused here: a non-callable one raised NoMethodError on every refusal.
        unless !@on_blocked || @on_blocked.respond_to?(:call)
          raise ArgumentError, "internetdata: on_blocked must respond to call, not #{@on_blocked.inspect}"
        end

        @on_blocked ||= method(:refuse)
        # Only the default selector reads Rails' remote_ip, or Rack's ip.
        @check_forgery = !options[:ip_selector]
        @check_passed_through = @check_forgery
        @check_behind = @check_forgery
        @on_warn = options[:on_warn]
        options[:on_error] ||= LOG_ERROR
        @core = InternetData::Middleware::Core.new(
          Rails.default_ip_selector, Rails::SELECTORS.user_agent, known_options: OWN_OPTIONS, **options
        )
      end

      def call(env)
        return @app.call(env) if @off

        request = ::Rack::Request.new(env)
        warn_forgeable(request) if @check_forgery
        warn_passed_through(request) if @check_passed_through
        lookup = @core.evaluate(request)
        return @app.call(env) if lookup.nil?

        warn_behind(request, lookup.ip) if @check_behind
        env[ENV_KEY] = lookup
        return @on_blocked.call(request, lookup) if lookup.blocked?

        @app.call(env)
      end

      private

      # Once: the setup is the same on every request.
      def warn_forgeable(request)
        peer = Rails.forgeable_peer(request)
        return if peer.nil?

        @check_forgery = false
        message = "a request carrying #{Rails.forwarding_header(request)} came from #{peer}, a public " \
                  'address outside config.action_dispatch.trusted_proxies, so Rails takes the visitor ' \
                  'from that header, which anyone connecting directly can set. If a proxy sits in front of this app, ' \
                  'add its addresses to trusted_proxies; if nothing does, pass ' \
                  'ip_selector: ->(request) { request.ip }.'
        say(message)
      end

      # Once, as above.
      def warn_passed_through(request)
        proxy = Rails.passed_through_forwarded(request)
        return if proxy.nil?

        @check_passed_through = false
        message = "a request through #{proxy} carries Forwarded beside X-Forwarded-For, and Rack " \
                  'reads Forwarded first. A proxy that writes only X-Forwarded-For, as nginx does, ' \
                  "passes a visitor's own Forwarded through, and that names the address looked up. " \
                  'If yours does, clear the header there (nginx: proxy_set_header Forwarded "";), ' \
                  'or set Rack::Request.forwarded_priority = [:x_forwarded] in config.ru.'
        say(message)
      end

      # Once, as above. A visitor can write the header too, so it says "if".
      def warn_behind(request, looked_up)
        return unless Rails.address_behind?(request, looked_up)

        @check_behind = false
        say('a request through a trusted proxy holds another public address in X-Forwarded-For, left of the ' \
            'one looked up. If a CDN is in front, add its ranges to trusted_proxies, or every visitor is ' \
            "looked up as the CDN's own edge.")
      end

      def say(message)
        @on_warn ? @on_warn.call(message) : Kernel.warn("[internetdata] #{message}")
      end

      def refuse(_request, _lookup)
        body = JSON.generate({ 'error' => 'access denied' })
        [403, { 'content-type' => 'application/json' }, [body]]
      end
    end

    module_function

    # What the middleware found out about this visitor, or nil when it has not
    # run for this request or `skip` claimed it.
    def lookup(request)
      env = request.respond_to?(:env) ? request.env : request
      env[Middleware::ENV_KEY]
    end
  end
end
