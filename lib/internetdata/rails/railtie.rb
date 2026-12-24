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

      # Inserted here, before config/initializers, so a file there can place a
      # middleware of its own against this one; the options are read later, as
      # the stack is built, so what such a file sets is read too.
      initializer 'internetdata.middleware' do |app|
        next if app.config.internetdata.to_h[:enabled] == false

        options_from = lambda do
          options = app.config.internetdata.to_h
          options if options.delete(:enabled) != false
        end
        app.middleware.insert_after(
          ActionDispatch::RemoteIp, InternetData::Rails::Middleware, options_from: options_from
        )
      end
    end
  end
end
