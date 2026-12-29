# frozen_string_literal: true

# A visitor's address a proxy wrote with its port, through a real request: looked up and handed on without it.

require_relative 'test_helper'
require 'rack/mock_request'

class ForwardedPortTest < Minitest::Test
  include TestHelper

  PUBLIC_IP = '45.83.91.1'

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

  # Rack's `ip` is the peer as the server wrote it, a port included.
  def test_an_address_with_its_port_from_the_default_accessor_is_read_without_it
    status, handed, calls = serve({ 'REMOTE_ADDR' => "#{PUBLIC_IP}:51234" })

    assert_equal [403, PUBLIC_IP], [status, handed]
    assert_equal ["#{BASE_URL}/#{PUBLIC_IP}"], calls
  end
end
