# frozen_string_literal: true

module InternetData
  module Rails
    # Inserts the middleware for a Rails app, configured from
    # `config.internetdata`.
    #
    # Placed right after Rails' own RemoteIp, so `request.ip` already means
    # what your `trusted_proxies` say it means, and before the router, so a
    # refusal costs no controller work.
    #
    # A lookup that raises `quota_exceeded` with its answer (none does today) is logged
    # to `Rails.logger` at error level, at most once a minute, unless
    # `config.internetdata` names an `on_error`.
    #
    # Every key but `enabled` goes to the middleware as an option, so one it does
    # not read, a misspelling, is warned of when the app boots.
    class Railtie < ::Rails::Railtie
      config.internetdata = ActiveSupport::OrderedOptions.new

      LOG_ERROR = lambda do |message|
        logger = ::Rails.logger
        logger ? logger.error("[internetdata] #{message}") : Kernel.warn("[internetdata] error: #{message}")
      end

      # After config/initializers, where an app sets a gem's options: before
      # them, a key or a block_condition set there was never read.
      initializer 'internetdata.middleware', after: :load_config_initializers do |app|
        options = app.config.internetdata.to_h
        next if options.delete(:enabled) == false

        options[:on_error] ||= LOG_ERROR

        app.middleware.insert_after(
          ActionDispatch::RemoteIp, InternetData::Rails::Middleware, **options
        )
      end
    end
  end
end
