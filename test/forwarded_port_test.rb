# frozen_string_literal: true

# A visitor's address a proxy wrote with its port, through a real request: looked up and handed on without it.

require_relative 'test_helper'
require 'action_dispatch'
require 'rack/mock_request'

class ForwardedPortTest < Minitest::Test
  include TestHelper

  PUBLIC_IP = '45.83.91.1'
  OTHER = '9.9.9.9'
  V6 = '2001:4860:4860::8888'

  def setup
    Typhoeus::Expectation.clear
  end

  def teardown
    Typhoeus::Expectation.clear
  end

  # The status of one request, the address a refusal was handed and every lookup sent.
  def serve(env, **options)
    calls = stub_lookups(PUBLIC_IP => { body: answer(PUBLIC_IP, 'is_vpn' => true) })
    handed = nil
    refuse = lambda do |_request, lookup|
      handed = lookup.ip
      [403, {}, []]
    end
    middleware = InternetData::Rails::Middleware.new(
      ->(_env) { [200, {}, []] },
      client: InternetData::Client.new(cache: false, retries: 0),
      block_condition: { is_vpn: true }, on_blocked: refuse, **options
    )
    [middleware.call(::Rack::MockRequest.env_for('/', env)).first, handed, calls]
  end

  def test_an_address_with_its_port_in_x_forwarded_for_is_read_without_it_by_the_xff_selector
    status, handed, calls = serve({ 'HTTP_X_FORWARDED_FOR' => "#{PUBLIC_IP}:51234" },
                                  ip_selector: InternetData::Rails.xff_ip_selector)

    assert_equal [403, PUBLIC_IP], [status, handed]
    assert_equal ["#{BASE_URL}/#{PUBLIC_IP}"], calls
  end

  # The address looked up behind a proxy at 10.0.0.2, and what the middleware warned of, under Rails' RemoteIp.
  def through_rails(headers)
    calls = stub_lookups(PUBLIC_IP => { body: answer(PUBLIC_IP) }, OTHER => { body: answer(OTHER) },
                         V6 => { body: answer(V6) })
    warned = []
    handed = nil
    middleware = InternetData::Rails::Middleware.new(
      lambda do |env|
        handed = InternetData::Rails.lookup(env)&.ip
        [200, {}, []]
      end,
      client: InternetData::Client.new(cache: false, retries: 0), on_warn: ->(message) { warned << message }
    )
    env = ::Rack::MockRequest.env_for('/', { 'REMOTE_ADDR' => '10.0.0.2' }.merge(headers))
    ActionDispatch::RemoteIp.new(middleware).call(env)
    Typhoeus::Expectation.clear
    [handed, calls.length, warned]
  end

  def test_the_default_reads_an_x_forwarded_for_entry_with_a_port_under_rails
    { "#{PUBLIC_IP}:51234" => PUBLIC_IP, "[#{V6}]:443" => V6, "#{PUBLIC_IP}:51234, 10.0.0.9:80" => PUBLIC_IP }
      .each do |forwarded, visitor|
        handed, sent, = through_rails('HTTP_X_FORWARDED_FOR' => forwarded)

        assert_equal [visitor, 1], [handed, sent], forwarded
      end
  end

  # Rails before 8.1 dropped the proxy's entry and took the one the visitor wrote.
  def test_the_entry_the_proxy_added_wins_over_one_the_visitor_wrote
    handed, = through_rails('HTTP_X_FORWARDED_FOR' => "#{OTHER}, #{PUBLIC_IP}:51234")

    assert_equal PUBLIC_IP, handed
  end

  def test_the_cdn_warning_reads_entries_with_their_ports_taken_off
    _, _, warned = through_rails('HTTP_X_FORWARDED_FOR' => "#{PUBLIC_IP}:51234, #{OTHER}:443")

    assert_equal 1, warned.grep(/left of the one looked up/).length, warned.inspect
  end

  # Before 8.1 Rails answers the Client-IP here, which the visitor wrote; 8.1 refuses the request.
  def test_a_client_ip_never_wins_over_the_entry_the_proxy_wrote_with_a_port
    headers = { 'HTTP_X_FORWARDED_FOR' => "#{PUBLIC_IP}:51234", 'HTTP_CLIENT_IP' => OTHER }
    if ActionPack.gem_version >= Gem::Version.new('8.1')
      assert_raises(ActionDispatch::RemoteIp::IpSpoofAttackError) { through_rails(headers) }
    else
      assert_equal PUBLIC_IP, through_rails(headers).first
    end
  end

  # Rack's `ip` is the peer as the server wrote it, a port included.
  def test_an_address_with_its_port_from_the_default_accessor_is_read_without_it
    status, handed, calls = serve({ 'REMOTE_ADDR' => "#{PUBLIC_IP}:51234" })

    assert_equal [403, PUBLIC_IP], [status, handed]
    assert_equal ["#{BASE_URL}/#{PUBLIC_IP}"], calls
  end

  # RemoteIp drops a peer with a port even on Rails versions that read
  # a port in X-Forwarded-For.
  def test_rails_looks_up_a_direct_peer_with_a_port
    { "#{PUBLIC_IP}:51234" => PUBLIC_IP, "[#{V6}]:443" => V6 }.each do |peer, expected|
      handed, sent, = through_rails('REMOTE_ADDR' => peer)

      assert_equal [expected, 1], [handed, sent], peer
    end
  end

  def test_a_port_on_the_peer_preserves_rails_proxy_warnings
    _, _, direct = through_rails('REMOTE_ADDR' => "#{PUBLIC_IP}:51234", 'HTTP_X_FORWARDED_FOR' => OTHER)
    assert_equal 1, direct.grep(/trusted_proxies/).length, direct.inspect

    handed, sent, proxy = through_rails('REMOTE_ADDR' => '10.0.0.2:443',
                                       'HTTP_X_FORWARDED_FOR' => "#{OTHER}, #{PUBLIC_IP}")
    assert_equal [PUBLIC_IP, 1], [handed, sent]
    assert_equal 1, proxy.grep(/left of the one looked up/).length, proxy.inspect
  end

  def test_a_port_on_the_peer_preserves_the_rails_check_for_conflicting_headers
    assert_raises(ActionDispatch::RemoteIp::IpSpoofAttackError) do
      through_rails('REMOTE_ADDR' => '10.0.0.2:443', 'HTTP_CLIENT_IP' => OTHER, 'HTTP_X_FORWARDED_FOR' => PUBLIC_IP)
    end
  end
end
