# frozen_string_literal: true

module InternetData
  module Rails
    # The client-address selectors, bound to a Rack request.
    #
    # There is no portable default, so this is yours to choose - but Rails
    # already has an answer for the common case, and it is the one to reach for
    # first.
    SELECTORS = InternetData::Middleware::Selectors.new do |request|
      InternetData::Middleware::RequestView.new(
        header: ->(name) { request.get_header("HTTP_#{name.upcase.tr('-', '_')}") },
        framework_ip: -> { framework_ip(request) }
      )
    end

    module_function

    # Rails' own answer where there is one, and Rack's otherwise.
    #
    # `ActionDispatch::RemoteIp` computes the visitor from `X-Forwarded-For`
    # minus your `config.action_dispatch.trusted_proxies` and leaves it on
    # `env['action_dispatch.remote_ip']`. That is the right fix behind a load
    # balancer, so it is read first - `Rack::Request#ip` does NOT consult it,
    # and using Rack's alone would silently ignore the trusted_proxies you
    # configured.
    #
    # Rails 7.1 to 8.0 drop an `X-Forwarded-For` entry written with a port, as
    # some load balancers do, so there the answer is asked of RemoteIp again
    # with the ports taken off. `request.remote_ip` stays as Rails computed it.
    #
    # **With nothing in front of the app server, Rails' answer can be forged**:
    # `RemoteIp` believes `X-Forwarded-For` from any peer outside
    # trusted_proxies, so a visitor names the address looked up. The middleware
    # says so once when it sees that setup.
    #
    # Outside Rails there is no such entry and this falls back to
    # `Rack::Request#ip`, under Rack 2 and 3 alike: the peer itself unless the
    # peer is a trusted proxy (loopback or private by default), and then the
    # right-most `X-Forwarded-For` entry that is no trusted proxy. With nothing
    # in front of the app server, a public visitor is the peer, which it answers.
    def default_ip_selector
      SELECTORS.default
    end

    # @api private
    def framework_ip(request)
      # `to_s` because RemoteIp leaves a lazily-resolving object here, not a
      # String, and a lookup needs the address.
      rails = request.get_header('action_dispatch.remote_ip')
      return request.ip if rails.nil?

      without_ports(request, rails) || rails.to_s
    end

    # @api private
    # RemoteIp's answer for `X-Forwarded-For` with each entry's port taken off,
    # by its own code and trusted proxies, or nil to leave the answer it has: no
    # entry has a port, Rails reads ports itself (from 8.1),
    # or something other than RemoteIp set it. Without this the proxy that wrote
    # the port was looked up, or an entry the visitor wrote left of it.
    def without_ports(request, remote_ip)
      return nil if remote_ip_reads_forwarded?
      return nil unless defined?(::ActionDispatch::RemoteIp::GetIp) &&
                        remote_ip.instance_of?(::ActionDispatch::RemoteIp::GetIp)

      # Split as RemoteIp splits it.
      entries = request.get_header('HTTP_X_FORWARDED_FOR').to_s.scrub.strip.split(/[,\s]+/)
      bare = entries.map { |entry| InternetData::Middleware.without_port(entry) }
      return nil if bare == entries

      env = request.env.merge('HTTP_X_FORWARDED_FOR' => bare.join(', '))
      ask_again(env, remote_ip, remote_ip.instance_variable_get(:@check_ip))
    end

    # @api private
    def ask_again(env, remote_ip, check_ip)
      proxies = remote_ip.instance_variable_get(:@proxies)
      remote_ip.class.new(::ActionDispatch::Request.new(env), check_ip, proxies).to_s
    rescue ::ActionDispatch::RemoteIp::IpSpoofAttackError
      # A Client-IP that disagrees. These Rails never compared it with a ported entry, so their own
      # answer is the Client-IP a visitor can write. Unchecked, X-Forwarded-For comes first.
      ask_again(env, remote_ip, false)
    end

    # @api private
    # The peer, when Rails' RemoteIp let a header that peer sent name the
    # visitor: `X-Forwarded-For`, `Client-IP` or, from Rails 8.1, `Forwarded`,
    # from a public address outside the proxies RemoteIp trusts, its defaults or
    # trusted_proxies.
    def forgeable_peer(request)
      remote_ip = request.get_header('action_dispatch.remote_ip')
      return nil if remote_ip.nil? || forwarding_header(request).nil?

      peer = request.get_header('REMOTE_ADDR').to_s
      return nil unless public_address?(peer)

      # RemoteIp's own list, from the object it leaves in env; Rails has kept
      # it there as @proxies since 4.0.
      proxies = remote_ip.instance_variable_get(:@proxies)
      return nil unless proxies.respond_to?(:any?)
      return nil if proxies.any? { |proxy| proxy === peer } # rubocop:disable Style/CaseEquality

      peer
    end

    # @api private
    # The first header on the request that can name the visitor to RemoteIp, or
    # nil. One it never reads would spend the only warning on a harmless request.
    def forwarding_header(request)
      names = { 'X-Forwarded-For' => 'HTTP_X_FORWARDED_FOR', 'Client-IP' => 'HTTP_CLIENT_IP' }
      names['Forwarded'] = 'HTTP_FORWARDED' if remote_ip_reads_forwarded? && forwarded_priority.include?(:forwarded)
      names.find { |_, key| !request.get_header(key).to_s.empty? }&.first
    end

    # @api private
    # The proxy, when a request through it carries `Forwarded` beside
    # `X-Forwarded-For` and Rack reads `Forwarded` first, as Rack 3 does by
    # default, and so does Rails' RemoteIp from 8.1, which asks Rack. A proxy
    # writing only `X-Forwarded-For`, as nginx does, passes the visitor's own
    # `Forwarded` through, and that names the address looked up.
    def passed_through_forwarded(request)
      return nil unless forwarded_priority.first == :forwarded
      return nil if request.get_header('action_dispatch.remote_ip') && !remote_ip_reads_forwarded?
      return nil if %w[HTTP_FORWARDED HTTP_X_FORWARDED_FOR].any? { |name| request.get_header(name).to_s.empty? }

      request.get_header('REMOTE_ADDR').to_s
    end

    # @api private
    # Before 8.1 Rails' RemoteIp reads `X-Forwarded-For` alone, whatever Rack does.
    def remote_ip_reads_forwarded?
      defined?(::ActionPack) && ::ActionPack.gem_version >= Gem::Version.new('8.1')
    end

    # @api private
    # Rack 2 reads only `X-Forwarded-For`, and has no such setting (2.2.24).
    def forwarded_priority
      ::Rack::Request.respond_to?(:forwarded_priority) ? ::Rack::Request.forwarded_priority : [:x_forwarded]
    end

    # @api private
    def public_address?(ip)
      IPAddr.new(ip)
      !InternetData::Bogon.bogon?(ip)
    rescue ArgumentError
      false
    end

    # @api private
    # Whether a request from a trusted proxy holds, in its X-Forwarded-For, a
    # public address left of `looked_up` and other than it: what a CDN in front
    # of that proxy, its ranges not trusted, looks like. Only the last few
    # entries left of it are read, since a visitor can write any number.
    def address_behind?(request, looked_up)
      return false unless trusted_peer?(request, request.get_header('REMOTE_ADDR').to_s)

      header = request.get_header('HTTP_X_FORWARDED_FOR').to_s
      chain = header.split(',').map { |entry| InternetData::Middleware.without_port(entry.strip) }
      at = chain.rindex { |entry| same_address?(entry, looked_up) }
      return false if at.nil?

      chain[0, at].last(10).any? { |entry| public_address?(entry) && !same_address?(entry, looked_up) }
    end

    # @api private
    # Whether Rails' RemoteIp, or else Rack, takes `peer` for a proxy.
    def trusted_peer?(request, peer)
      # A unix socket's peer is "" or "unix:", which IPAddr#=== raises for.
      return false unless ip_address?(peer)

      remote_ip = request.get_header('action_dispatch.remote_ip')
      return request.trusted_proxy?(peer) if remote_ip.nil?

      proxies = remote_ip.instance_variable_get(:@proxies)
      proxies.respond_to?(:any?) && proxies.any? { |proxy| proxy === peer } # rubocop:disable Style/CaseEquality
    end

    # @api private
    def ip_address?(text)
      !IPAddr.new(text).nil?
    rescue ArgumentError
      false
    end

    # @api private
    def same_address?(one, other)
      IPAddr.new(one.to_s) == IPAddr.new(other.to_s)
    rescue ArgumentError
      false
    end

    # An address from `X-Forwarded-For`, ignoring Rails' trusted-proxy list.
    #
    # The LEFT-MOST entry (depth 0) is whatever the caller sent, because proxies
    # append to this header. Prefer `trusted_proxies`; reach for this only when
    # you cannot express your topology there.
    def xff_ip_selector(depth = 0)
      SELECTORS.xff(depth)
    end

    # An address from a single-value header your edge writes -
    # `header_ip_selector('CF-Connecting-IP')` behind Cloudflare. Falls back to
    # the Rails accessor when the header is absent.
    def header_ip_selector(name)
      SELECTORS.header(name)
    end
  end
end
