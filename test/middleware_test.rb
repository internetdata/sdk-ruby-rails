# frozen_string_literal: true

require_relative 'test_helper'
require 'rack/builder'
require 'rack/mock_request'

# The Rack middleware, driven through a real Rack stack, plus the shared corpus.
#
# A Rack::MockRequest connects from 127.0.0.1 by default, which is a bogon and
# is answered locally without a request. Anything that needs a served answer
# therefore has to arrive wearing a public address, through a selector.
class MiddlewareTest < Minitest::Test
  include TestHelper

  PUBLIC_IP = '45.83.91.1'
  MIDDLEWARE = TestHelper::CORPUS['middleware']

  APP = ->(env) do
    lookup = InternetData::Rails.lookup(env)
    body = JSON.generate(
      'ip' => lookup&.ip,
      'country' => lookup&.result&.location&.fetch('country', nil),
      'bogon' => lookup&.result&.bogon?,
      'company' => lookup&.result&.company,
      'abuse' => lookup&.result&.abuse,
      'error' => lookup&.error&.class&.name,
      'error_kind' => lookup&.error&.kind,
      'answered' => !lookup&.result.nil?,
      'attached' => !lookup.nil?
    )
    [200, { 'content-type' => 'application/json' }, [body]]
  end

  def setup
    Typhoeus::Expectation.clear
  end

  def teardown
    Typhoeus::Expectation.clear
  end

  def serving(body, status: 200, headers: {})
    ip = body['ip'] || PUBLIC_IP
    calls = stub_lookups(ip => { status: status, body: body, headers: headers })
    [InternetData::Client.new(cache: false, retries: 0), calls]
  end

  # Rack::MockRequest sets NO REMOTE_ADDR, so without this every request would
  # resolve to nothing and exercise the unresolvable path instead of the one
  # under test.
  def call(headers: {}, env: {}, remote_addr: '127.0.0.1', **options)
    stack = InternetData::Rails::Middleware.new(APP, **options)
    env_headers = headers.transform_keys { |k| "HTTP_#{k.upcase.tr('-', '_')}" }
    response = Rack::MockRequest.new(stack)
                                .get('/', env_headers.merge(env)
                                                     .merge('REMOTE_ADDR' => remote_addr))
    [response.status, JSON.parse(response.body.empty? ? '{}' : response.body)]
  end

  # The README's Rack form, an API key from the environment and nothing else,
  # set and unset: every other test hands the middleware a client of its own.
  def test_it_builds_as_the_readme_does_from_a_key_alone
    [['k_readme', 'Bearer k_readme'], [nil, nil]].each do |key, header|
      seen = []
      Typhoeus.stub(%r{\A#{Regexp.escape(BASE_URL)}/}).and_return do |request|
        seen << request.options[:headers]['Authorization']
        json_response(200, answer(PUBLIC_IP))
      end
      saved = ENV.fetch('INTERNETDATA_API_KEY', nil)
      ENV['INTERNETDATA_API_KEY'] = key
      app = Rack::Builder.new do
        use InternetData::Rails::Middleware, api_key: ENV['INTERNETDATA_API_KEY']
        run APP
      end
      ENV['INTERNETDATA_API_KEY'] = saved

      body = JSON.parse(Rack::MockRequest.new(app).get('/', 'REMOTE_ADDR' => PUBLIC_IP).body)

      assert_equal 'AT', body['country'], key.inspect
      assert_equal [header], seen, key.inspect
      Typhoeus::Expectation.clear
    end
  end

  def test_enriches_the_request_and_leaves_the_decision_to_the_app
    client, calls = serving(answer(PUBLIC_IP))
    status, body = call(client: client, ip_selector: ->(_r) { PUBLIC_IP })

    assert_equal 200, status
    assert body['attached']
    assert_equal 'AT', body['country']
    assert_equal PUBLIC_IP, body['ip']
    assert_equal 1, calls.length
  end

  def test_blocks_when_the_condition_matches_and_the_app_never_runs
    client, = serving(answer(PUBLIC_IP))
    status, body = call(client: client, ip_selector: ->(_r) { PUBLIC_IP },
                        block_condition: { 'location' => { 'country' => %w[CU IR AT] } })

    assert_equal 403, status
    assert_equal({ 'error' => 'access denied' }, body)
    assert_nil body['attached'], 'the app answered a blocked request'
  end

  def test_on_blocked_replaces_the_refusal
    client, = serving(answer(PUBLIC_IP))
    refusal = lambda do |_request, lookup|
      [451, { 'content-type' => 'application/json' },
       [JSON.generate('why' => lookup.result.location['country'])]]
    end
    status, body = call(client: client, ip_selector: ->(_r) { PUBLIC_IP },
                        block_condition: { 'location' => { 'country' => 'AT' } }, on_blocked: refusal)

    assert_equal 451, status
    assert_equal({ 'why' => 'AT' }, body)
  end

  def test_skip_leaves_the_request_untouched
    client, calls = serving(answer(PUBLIC_IP))
    status, body = call(client: client, ip_selector: ->(_r) { PUBLIC_IP },
                        block_condition: { 'location' => { 'country' => 'AT' } }, skip: ->(_r) { true })

    assert_equal 200, status
    refute body['attached']
    assert_empty calls
  end

  def test_a_failing_lookup_lets_the_visitor_through
    client, = serving({ 'ip' => PUBLIC_IP, 'error' => 'boom' }, status: 500)
    status, body = call(client: client, ip_selector: ->(_r) { PUBLIC_IP },
                        block_condition: { 'location' => { 'country' => 'AT' } })

    assert_equal 200, status
    assert_match(/InternetData/, body['error'])
  end

  # A spent quota is a 429 with no answer. Only the failure is attached to
  # a request the middleware lets through.
  def test_a_spent_quota_is_logged_once_whether_or_not_the_request_passes
    c = MIDDLEWARE.fetch('quotaSpent')
    [false, true].each do |closed|
      Typhoeus::Expectation.clear
      client, calls = serving(c['body'], status: c['status'], headers: c['headers'])
      errors = []
      stack = InternetData::Rails::Middleware.new(
        APP, client: client, block_condition: c['condition'], fail_closed: closed,
             on_error: ->(m) { errors << m }, on_warn: ->(m) { flunk("warned: #{m}") }
      )
      expected = c['expect'].fetch(closed ? 'failClosed' : 'failOpen')
      2.times do
        response = Rack::MockRequest.new(stack).get('/', 'REMOTE_ADDR' => PUBLIC_IP)
        assert_equal expected['passes'] ? 200 : 403, response.status
        next unless expected['passes']

        body = JSON.parse(response.body)
        assert_equal expected['attached'], body['answered']
        assert_equal c['expect']['log']['names'], body['error_kind']
      end
      assert_equal 2, calls.length
      assert_equal 1, errors.length
      assert_includes errors.first, c['expect']['log']['names']
    end
  end

  # A capped lookup is a failed one, end to end: the visitor is let through with no
  # answer on the request, or refused under fail_closed, and one error naming
  # quota_exceeded is logged however many requests fail open. Without it a key past
  # its quota would run on, answering with the basics.
  def test_a_capped_lookup_fails_open_with_no_answer_and_logs_once
    c = MIDDLEWARE.fetch('capped')
    client, calls = serving(c['body'])
    errors = []
    stack = InternetData::Rails::Middleware.new(
      APP, client: client, ip_selector: ->(_r) { c['body']['ip'] },
           block_condition: { 'location' => { 'country' => 'AT' } },
           on_error: ->(m) { errors << m }, on_warn: ->(m) { flunk("warned: #{m}") }
    )
    requests = Array.new(4) { Rack::MockRequest.new(stack).get('/', 'REMOTE_ADDR' => '127.0.0.1') }

    assert_equal [200] * 4, requests.map(&:status), 'it fails open'
    requests.each do |response|
      body = JSON.parse(response.body)
      assert_equal false, body['answered'], 'with no answer on the request'
      assert_equal 'InternetData::Error', body['error']
      assert_equal 'quota_exceeded', body['error_kind']
    end
    assert_equal 4, calls.length
    assert_equal 1, errors.length, 'one line however many requests fail open'
    assert_match(/#{c['expect']['log']['names']}/, errors.first)
  end

  def test_a_capped_lookup_is_refused_under_fail_closed
    capped = MIDDLEWARE.fetch('capped')['body']
    client, calls = serving(capped)
    errors = []
    status, body = call(client: client, ip_selector: ->(_r) { capped['ip'] }, fail_closed: true,
                        block_condition: { 'location' => { 'country' => 'AT' } }, on_error: ->(m) { errors << m })

    assert_equal 1, calls.length, 'the lookup was made, and capped'
    assert_equal 1, errors.length
    assert_equal 403, status
    assert_equal({ 'error' => 'access denied' }, body)
  end

  # Rails' RemoteIp leaves the trusted answer on the env, and Rack::Request#ip
  # does NOT read it - so using Rack's alone would silently ignore whatever
  # trusted_proxies the application configured. This is what makes the Railtie's
  # placement after RemoteIp mean anything.
  def test_rails_own_remote_ip_wins_over_racks
    client, calls = serving(answer(PUBLIC_IP))
    _, body = call(client: client,
                   env: { 'action_dispatch.remote_ip' => PUBLIC_IP },
                   headers: { 'X-Forwarded-For' => '203.0.113.9' })

    assert_equal PUBLIC_IP, body['ip']
    assert_equal 1, calls.length
  end

  # Rack's own `ip` reads X-Forwarded-For only when the connecting address is a
  # trusted proxy, as the loopback REMOTE_ADDR here is.
  def test_racks_default_reads_a_forwarded_header_from_a_trusted_proxy
    client, calls = serving(answer(PUBLIC_IP))
    _, body = call(client: client, headers: { 'X-Forwarded-For' => PUBLIC_IP })

    assert_equal PUBLIC_IP, body['ip']
    assert_equal 1, calls.length

    header_client, header_calls = serving(answer('45.83.91.9'))
    _, body = call(client: header_client,
                   ip_selector: InternetData::Rails.header_ip_selector('CF-Connecting-IP'),
                   headers: { 'CF-Connecting-IP' => '45.83.91.9',
                              'X-Forwarded-For' => PUBLIC_IP })

    assert_equal '45.83.91.9', body['ip'], 'a named header must win over the chain'
    assert_equal 1, header_calls.length
  end

  # From a peer that is not a trusted proxy, Rack 3's `ip` is that peer, whatever
  # X-Forwarded-For says.
  def test_racks_default_ignores_a_forwarded_header_from_a_public_peer
    client, calls = serving(answer('45.83.91.9'))
    _, body = call(client: client, remote_addr: '45.83.91.9', headers: { 'X-Forwarded-For' => PUBLIC_IP })

    assert_equal '45.83.91.9', body['ip']
    assert_equal 1, calls.length
  end

  # Rails' RemoteIp believes X-Forwarded-For, Client-IP and, from 8.1 and through
  # Rack 3, Forwarded from any peer outside trusted_proxies, so with nothing in
  # front of the app server a visitor names the address looked up. The default
  # still reads it; the middleware says so once.
  def test_warns_once_when_a_public_peer_names_the_visitor_to_rails
    client, calls = serving(answer(PUBLIC_IP))
    headers = { 'X-Forwarded-For' => PUBLIC_IP, 'Client-IP' => PUBLIC_IP }
    headers['Forwarded'] = "for=#{PUBLIC_IP}" if remote_ip_reads_forwarded?
    headers.each do |header, value|
      warnings = []
      stack = remote_ip_stack(client: client, on_warn: ->(m) { warnings << m })
      2.times do
        body = request_through(stack, remote_addr: '45.83.91.9', headers: { header => value })
        assert_equal PUBLIC_IP, body['ip'], 'the default must keep reading remote_ip'
      end

      assert_equal 1, warnings.length, header
      assert_includes warnings.first, "carrying #{header} came from 45.83.91.9"
      assert_includes warnings.first, 'trusted_proxies'
    end
    assert_equal headers.length * 2, calls.length
  end

  # Before 8.1 RemoteIp never reads Forwarded, so neither a visitor's own nor one
  # passed through a proxy names anybody, and neither spends the one warning a
  # forged X-Forwarded-For still has to get.
  def test_a_forwarded_header_rails_does_not_read_spends_no_warning
    skip 'RemoteIp reads Forwarded from Rails 8.1' if remote_ip_reads_forwarded?

    client, = serving(answer(PUBLIC_IP))
    warnings = []
    stack = remote_ip_stack(client: client, on_warn: ->(m) { warnings << m })
    forwarded = { 'Forwarded' => "for=#{PUBLIC_IP}" }
    body = request_through(stack, remote_addr: '45.83.91.9', headers: forwarded)
    assert_equal '45.83.91.9', body['ip']
    body = request_through(stack, remote_addr: '10.0.0.5', headers: forwarded.merge('X-Forwarded-For' => '45.83.91.9'))
    assert_equal '45.83.91.9', body['ip']
    assert_empty warnings

    body = request_through(stack, remote_addr: '45.83.91.9', headers: { 'X-Forwarded-For' => PUBLIC_IP })
    assert_equal PUBLIC_IP, body['ip']
    assert_equal 1, warnings.length
    assert_includes warnings.first, 'carrying X-Forwarded-For came from 45.83.91.9'
  end

  # nginx writes X-Forwarded-For and passes a visitor's Forwarded through, and
  # Rack 3 reads Forwarded first, for Rack::Request#ip and RemoteIp (from 8.1)
  # alike, so a forged one names the visitor even from a trusted proxy. The default still
  # reads it; the middleware says so once, in Rails and in a bare Rack app.
  # From actionpack 8.1.4.1 RemoteIp refuses the disagreement itself
  # (GHSA-2gff-2mmg-m73p), and the middleware leaves that refusal, Rails' 400,
  # to Rails, as the app's own remote_ip call would.
  def test_warns_once_when_a_trusted_proxy_passes_a_forwarded_header_through
    client, calls = serving(answer(PUBLIC_IP))
    nginx = { 'Forwarded' => "for=#{PUBLIC_IP}", 'X-Forwarded-For' => '45.83.91.9' }
    kinds = remote_ip_reads_forwarded? ? [true, false] : [false]
    kinds.each do |rails|
      warnings = []
      options = { client: client, on_warn: ->(m) { warnings << m } }
      stack = rails ? remote_ip_stack(**options) : InternetData::Rails::Middleware.new(APP, **options)
      2.times do
        if rails && remote_ip_refuses_a_disagreeing_forwarded?
          assert_raises(ActionDispatch::RemoteIp::IpSpoofAttackError) do
            request_through(stack, remote_addr: '10.0.0.5', headers: nginx)
          end
        else
          body = request_through(stack, remote_addr: '10.0.0.5', headers: nginx)
          assert_equal PUBLIC_IP, body['ip'], 'the default must keep reading what Rack reads'
        end
      end

      assert_equal 1, warnings.length, rails ? 'rails' : 'rack'
      assert_includes warnings.first, 'through 10.0.0.5'
      assert_includes warnings.first, 'proxy_set_header Forwarded "";'
      assert_includes warnings.first, 'Rack::Request.forwarded_priority = [:x_forwarded]'
    end
    looked_up = kinds.reject { |rails| rails && remote_ip_refuses_a_disagreeing_forwarded? }
    assert_equal looked_up.length * 2, calls.length
  end

  # The warnings above name the peer and which header arrived, never the header's own text.
  def test_the_forwarding_warnings_print_none_of_what_a_visitor_writes
    client, = serving(answer(PUBLIC_IP))
    forged = "\e[2J forged log text"
    warnings = []
    options = { client: client, on_warn: ->(m) { warnings << m } }
    request_through(remote_ip_stack(**options), remote_addr: '45.83.91.9', headers: { 'X-Forwarded-For' => forged })
    request_through(InternetData::Rails::Middleware.new(APP, **options), remote_addr: '10.0.0.5',
                                                                          headers: { 'Forwarded' => forged,
                                                                                     'X-Forwarded-For' => forged })

    assert_equal(2, warnings.count { |m| m.include?('carrying') || m.include?('through') })
    warnings.each { |m| refute_match(/forged|[[:cntrl:]]/, m) }
  end

  # A header a visitor writes can name a different private address on every request, so through one
  # running middleware the warning is said once however many arrive, and it names no zone's text.
  def test_corpus_a_non_public_client_address_is_warned_of_once_through_the_stack
    c = MIDDLEWARE.fetch('bogonWarning')
    client, calls = serving(answer(PUBLIC_IP))
    warnings = []
    stack = InternetData::Rails::Middleware.new(
      APP, client: client, block_condition: { 'is_hosting' => true }, on_warn: ->(m) { warnings << m },
           ip_selector: InternetData::Rails.header_ip_selector('CF-Connecting-IP')
    )

    c['ips'].each do |ip|
      assert request_through(stack, remote_addr: '127.0.0.1', headers: { 'CF-Connecting-IP' => ip })['bogon'], ip
    end

    assert_equal c['warnings'], warnings.length, c['why']
    assert_includes warnings.first, "resolved the client address as #{c['ips'].first},"
    assert_empty calls

    request_through(stack, remote_addr: '127.0.0.1', headers: { 'CF-Connecting-IP' => PUBLIC_IP })

    assert_equal c['warnings'] + 1, warnings.length, 'a warning of another kind still comes out'
    assert_match(/names is_hosting/, warnings.last)
  end

  def test_corpus_the_warning_through_the_stack_names_a_zoned_address_without_its_zone
    zoned = MIDDLEWARE.fetch('bogonWarning').fetch('zoned')
    client, = serving(answer(PUBLIC_IP))
    warnings = []
    stack = InternetData::Rails::Middleware.new(
      APP, client: client, on_warn: ->(m) { warnings << m },
           ip_selector: InternetData::Rails.header_ip_selector('CF-Connecting-IP')
    )

    request_through(stack, remote_addr: '127.0.0.1', headers: { 'CF-Connecting-IP' => zoned['ip'] })

    assert_equal 1, warnings.length
    assert_includes warnings.first, "resolved the client address as #{zoned['names']},"
    refute_match(/forged|%|[[:cntrl:]]/, warnings.first)
  end

  def remote_ip_reads_forwarded?
    require 'action_dispatch'
    ActionPack.gem_version >= Gem::Version.new('8.1')
  end

  def remote_ip_refuses_a_disagreeing_forwarded?
    require 'action_dispatch'
    ActionPack.gem_version >= Gem::Version.new('8.1.4.1')
  end

  # Each fix the warning names finds the visitor, and none warns: the header
  # cleared at the proxy, or Rack told to read X-Forwarded-For alone.
  def test_no_forwarded_warning_once_the_header_is_cleared_or_rack_reads_x_forwarded_for_alone
    client, calls = serving(answer('45.83.91.9'))
    warnings = []
    options = { client: client, on_warn: ->(m) { warnings << m } }
    body = request_through(remote_ip_stack(**options), remote_addr: '10.0.0.5',
                                                       headers: { 'X-Forwarded-For' => '45.83.91.9' })
    assert_equal '45.83.91.9', body['ip']

    priority = Rack::Request.forwarded_priority
    begin
      Rack::Request.forwarded_priority = [:x_forwarded]
      [remote_ip_stack(**options), InternetData::Rails::Middleware.new(APP, **options)].each do |stack|
        [['10.0.0.5', { 'Forwarded' => "for=#{PUBLIC_IP}", 'X-Forwarded-For' => '45.83.91.9' }],
         ['45.83.91.9', { 'Forwarded' => "for=#{PUBLIC_IP}" }]].each do |peer, headers|
          body = request_through(stack, remote_addr: peer, headers: headers)
          assert_equal '45.83.91.9', body['ip'], headers.inspect
        end
      end
    ensure
      Rack::Request.forwarded_priority = priority
    end
    assert_empty warnings
    assert_equal 5, calls.length
  end

  def test_no_warning_behind_a_trusted_proxy_without_the_header_or_with_the_apps_selector
    # Rack's own selector sees the public peer, even with a forwarded address.
    calls = stub_lookups([PUBLIC_IP, '45.83.91.9'].to_h { |ip| [ip, { body: answer(ip) }] })
    client = InternetData::Client.new(cache: false, retries: 0)
    warnings = []
    on_warn = ->(m) { warnings << m }
    forwarded = { 'X-Forwarded-For' => PUBLIC_IP }
    [
      [remote_ip_stack(client: client, on_warn: on_warn), '10.0.0.5', forwarded],
      [remote_ip_stack(client: client, on_warn: on_warn), '127.0.0.1', forwarded],
      [remote_ip_stack(proxies: [IPAddr.new('45.83.91.0/24')], client: client, on_warn: on_warn),
       '45.83.91.9', forwarded],
      [remote_ip_stack(proxies: ['45.83.91.9'], client: client, on_warn: on_warn), '45.83.91.9', forwarded],
      [remote_ip_stack(client: client, on_warn: on_warn), PUBLIC_IP, {}],
      [remote_ip_stack(client: client, on_warn: on_warn, ip_selector: lambda(&:ip)), '45.83.91.9', forwarded]
    ].each do |stack, peer, headers|
      body = request_through(stack, remote_addr: peer, headers: headers)
      assert body['answered'], peer
    end

    assert_equal 6, calls.length
    assert_empty warnings
  end

  def remote_ip_stack(proxies: nil, **options)
    require 'action_dispatch'
    ActionDispatch::RemoteIp.new(InternetData::Rails::Middleware.new(APP, **options), true, proxies)
  end

  def request_through(stack, remote_addr:, headers: {})
    env = headers.transform_keys { |k| "HTTP_#{k.upcase.tr('-', '_')}" }
    JSON.parse(Rack::MockRequest.new(stack).get('/', env.merge('REMOTE_ADDR' => remote_addr)).body)
  end

  def test_a_header_selector_reads_the_edge_that_writes_it
    client, calls = serving(answer('45.83.91.9'))
    _, body = call(client: client,
                   ip_selector: InternetData::Rails.header_ip_selector('CF-Connecting-IP'),
                   headers: { 'CF-Connecting-IP' => '45.83.91.9' })

    assert_equal '45.83.91.9', body['ip']
    assert_equal 1, calls.length
  end

  # A repeated header is one list (RFC 9110 section 5.3). A Rack app is handed what its server made of the
  # lines, and Puma, WEBrick and the rest join them with ", ", so two X-Forwarded-For lines arrive as one
  # string: the hop one trusted proxy in is the rightmost, the address the proxy saw, never the first
  # line's, which the visitor wrote.
  def test_two_x_forwarded_for_lines_are_one_list_and_the_rightmost_hop_is_looked_up
    client, calls = serving(answer('8.8.4.4'))
    lines = ['6.6.6.6', '8.8.4.4']
    _, body = call(client: client, ip_selector: InternetData::Rails.xff_ip_selector(1),
                   headers: { 'X-Forwarded-For' => lines.join(', ') })

    assert_equal '8.8.4.4', body['ip']
    assert_equal ["#{BASE_URL}/8.8.4.4"], calls
  end

  def test_a_private_client_address_is_answered_locally_and_never_blocks
    client, calls = serving(answer(PUBLIC_IP))
    status, body = call(client: client, block_condition: { 'location' => { 'country' => 'AT' } },
                        on_warn: ->(_m) {})

    assert_equal 200, status, 'local development must not lock you out of your own app'
    assert body['bogon']
    assert_empty calls
  end

  # A condition on the bot flag reaches the core from a public peer, refuses a
  # crawler's address and lets a person's through, with no warning where the
  # answers carry the flag, as a paid plan's do.
  def test_a_condition_on_the_bot_flag_refuses_a_bot_from_a_public_peer
    calls = stub_lookups(
      '66.249.66.1' => { body: answer('66.249.66.1', 'is_bot' => true) },
      PUBLIC_IP => { body: answer(PUBLIC_IP, 'is_bot' => false) },
    )
    client = InternetData::Client.new(cache: false, retries: 0)
    warnings = []
    statuses = ['66.249.66.1', PUBLIC_IP].map do |peer|
      call(client: client, remote_addr: peer, block_condition: { is_bot: true },
           on_warn: ->(m) { warnings << m }).first
    end

    assert_equal [403, 200], statuses
    assert_equal 2, calls.length
    assert_empty warnings
  end

  # The free answer has no bot flag: the plan gap is reported, never read as false.
  def test_a_condition_on_the_bot_flag_is_a_plan_gap_on_a_free_answer
    stub_lookups(PUBLIC_IP => { body: answer(PUBLIC_IP) })
    warnings = []
    status, = call(client: InternetData::Client.new(cache: false, retries: 0), remote_addr: PUBLIC_IP,
                   block_condition: { is_bot: true }, on_warn: ->(m) { warnings << m })

    assert_equal 200, status
    assert_equal 1, warnings.length
    assert_match(/names is_bot, which your plan does not include/, warnings.first)
  end

  # A condition on is_place, or on place's category, reaches the core from a public peer and refuses an
  # address in a place, with its point or with none, and lets one in no place through, with no warning
  # where the answers carry the members, as a paid plan's do.
  def test_a_condition_on_is_place_and_place_category_refuses_a_place_from_a_public_peer
    place = { 'category' => 'airport', 'name' => 'Zayed International Airport', 'iata' => 'AUH', 'country' => 'AE',
              'latitude' => 24.44097, 'longitude' => 54.64924 }
    calls = stub_lookups(
      '37.218.227.5' => { body: answer('37.218.227.5', 'is_place' => true, 'place' => place) },
      '103.120.113.104' => { body: answer('103.120.113.104', 'is_place' => true,
                                                              'place' => place.merge('latitude' => nil, 'longitude' => nil)) },
      PUBLIC_IP => { body: answer(PUBLIC_IP, 'is_place' => false, 'place' => {}) },
    )
    client = InternetData::Client.new(cache: false, retries: 0)

    [{ is_place: true }, { place: { category: 'airport' } }].each do |condition|
      warnings = []
      statuses = ['37.218.227.5', '103.120.113.104', PUBLIC_IP].map do |peer|
        call(client: client, remote_addr: peer, block_condition: condition, on_warn: ->(m) { warnings << m }).first
      end

      assert_equal [403, 403, 200], statuses, condition.inspect
      assert_empty warnings, condition.inspect
    end
    assert_equal 6, calls.length
  end

  # The free answer has neither is_place nor place: the plan gap is reported, never read as false.
  def test_a_condition_on_is_place_is_a_plan_gap_on_a_free_answer
    stub_lookups(PUBLIC_IP => { body: answer(PUBLIC_IP) })
    [{ is_place: true }, { place: { category: 'airport' } }].each do |condition|
      warnings = []
      status, = call(client: InternetData::Client.new(cache: false, retries: 0), remote_addr: PUBLIC_IP,
                     block_condition: condition, on_warn: ->(m) { warnings << m })

      assert_equal 200, status, condition.inspect
      assert_equal 1, warnings.length, condition.inspect
      assert_match(/which your plan does not include/, warnings.first)
    end
  end

  # The free answer carries neither company nor abuse: the lookup is attached all the same, each
  # reads nil, and a condition inside one is reported by the object's name, never matching.
  def test_a_free_answer_without_company_or_abuse_is_attached_and_a_condition_inside_one_is_a_plan_gap
    conditions = { 'company' => { company: { name: 'M247' } }, 'abuse' => { abuse: { email: 'abuse@m247.ro' } } }

    conditions.each do |member, condition|
      client, = serving(answer(PUBLIC_IP))
      warnings = []
      status, body = call(client: client, remote_addr: PUBLIC_IP, block_condition: condition,
                          on_warn: ->(m) { warnings << m })

      assert_equal 200, status, member
      assert_equal 'AT', body['country'], member
      assert body.key?('company') && body['company'].nil?, member
      assert body.key?('abuse') && body['abuse'].nil?, member
      assert_equal 1, warnings.length, member
      assert_match(/names #{member}, which your plan does not include/, warnings.first)
      Typhoeus::Expectation.clear
    end
  end

  def test_a_condition_that_constrains_nothing_is_refused_at_construction
    cases = MIDDLEWARE.fetch('invalidConditions')
    refute_empty cases
    cases.each do |c|
      error = assert_raises(ArgumentError, c['name']) do
        InternetData::Rails::Middleware.new(APP, block_condition: c['condition'])
      end
      assert_match(/constrains nothing/, error.message, c['name'])
    end
  end

  def test_an_on_blocked_that_cannot_be_called_is_refused_where_the_middleware_is_built
    client, calls = serving(answer(PUBLIC_IP, 'is_vpn' => true))
    [5, true, 'x', Object.new].each do |value|
      %i[on_blocked skip ip_selector].each do |option|
        assert_raises(ArgumentError, "#{option} #{value.inspect}") do
          InternetData::Rails::Middleware.new(APP, client: client, option => value)
        end
      end
    end
    assert_empty calls
    status, = call(client: client, ip_selector: nil, skip: nil, on_blocked: nil, remote_addr: PUBLIC_IP,
                   block_condition: { is_vpn: true })
    assert_equal 403, status, 'nil is unset'
    status, = call(client: client, ip_selector: false, skip: false, on_blocked: false, remote_addr: PUBLIC_IP,
                   block_condition: { is_vpn: true })
    assert_equal 403, status, 'false is unset too'
  end

  # `ip_selector: nil` is the default selector, so it is warned of as one.
  def test_a_nil_ip_selector_keeps_the_warning_of_a_forgeable_default
    client, = serving(answer(PUBLIC_IP))
    warnings = []
    call(client: client, ip_selector: nil, on_warn: ->(m) { warnings << m }, remote_addr: '45.83.91.200',
         env: { 'action_dispatch.remote_ip' => ActionDispatch::RemoteIp::GetIp.new(
           ActionDispatch::Request.new('REMOTE_ADDR' => '45.83.91.200'), false, []
         ) }, headers: { 'X-Forwarded-For' => PUBLIC_IP })

    assert_equal 1, warnings.grep(/trusted_proxies/).length, warnings.inspect
  end

  # A CDN in front of the proxy: its edge is the right-most address the proxy
  # added, the visitor's left of it. Said once, with no text of the header.
  def test_a_public_address_left_of_the_one_looked_up_warns_once_of_a_cdn
    client, = serving(answer(PUBLIC_IP))
    warnings = []
    stack = InternetData::Rails::Middleware.new(APP, client: client, on_warn: ->(m) { warnings << m })
    ["45.83.91.7, #{PUBLIC_IP}", "45.83.91.8, #{PUBLIC_IP}"].each do |forwarded|
      Rack::MockRequest.new(stack).get('/', 'REMOTE_ADDR' => '10.0.0.2', 'HTTP_X_FORWARDED_FOR' => forwarded)
    end

    assert_equal 1, warnings.length, warnings.inspect
    assert_match(/If a CDN is in front, add its ranges to trusted_proxies/, warnings.first)
    refute_match(/45\.83\.91\./, warnings.first)
  end

  def test_no_cdn_is_suspected_of_one_address_a_private_one_an_untrusted_peer_or_a_named_selector
    calls = stub_lookups([PUBLIC_IP, '45.83.91.200'].to_h { |ip| [ip, { body: answer(ip) }] })
    client = InternetData::Client.new(cache: false, retries: 0)
    warnings = []
    warn = ->(m) { warnings << m }
    [PUBLIC_IP, "10.0.0.9, #{PUBLIC_IP}", "#{PUBLIC_IP}, #{PUBLIC_IP}", ''].each do |forwarded|
      _, body = call(client: client, on_warn: warn, remote_addr: '10.0.0.2', headers: { 'X-Forwarded-For' => forwarded })
      assert body['answered'], forwarded
    end
    forwarded = { 'X-Forwarded-For' => "45.83.91.7, #{PUBLIC_IP}" }
    _, body = call(client: client, on_warn: warn, remote_addr: '45.83.91.200', headers: forwarded)
    assert body['answered']
    _, body = call(client: client, on_warn: warn, remote_addr: '10.0.0.2',
                   ip_selector: InternetData::Rails.xff_ip_selector(1), headers: forwarded)
    assert body['answered']

    assert_equal 5, calls.length, 'only the request from the private peer with an empty header is answered locally'
    assert_empty warnings.grep(/CDN/), warnings.inspect
  end

  # What a failed lookup says, end to end through the adapter, once a minute.
  def test_corpus_a_failed_lookup_is_said_once_and_the_request_let_through_or_refused
    failed = MIDDLEWARE.fetch('failedLookups')
    failed['cases'].each do |c|
      [false, true].each do |closed|
        Typhoeus::Expectation.clear
        client, = serving({ 'ip' => PUBLIC_IP }.merge(c['body']), status: c['status'], headers: c['headers'])
        errors = []
        warnings = []
        stack = InternetData::Rails::Middleware.new(
          APP, client: client, ip_selector: ->(_r) { PUBLIC_IP }, block_condition: failed['condition'],
               fail_closed: closed, on_error: ->(m) { errors << m }, on_warn: ->(m) { warnings << m }
        )
        responses = Array.new(3) { Rack::MockRequest.new(stack).get('/', 'REMOTE_ADDR' => '127.0.0.1') }
        why = "#{c['name']}, fail_closed #{closed}"

        assert_equal [closed ? 403 : 200] * 3, responses.map(&:status), why
        refute JSON.parse(responses.first.body)['answered'], why unless closed
        lines = c['log'] && (c['log']['level'] == 'error' ? errors : warnings)
        if lines.nil?
          assert_empty errors + warnings, why
          next
        end
        assert_equal 1, lines.length, "#{why}: #{errors + warnings}"
        assert_equal 1, (errors + warnings).length, why
        assert_includes lines.first, "a lookup raised #{c['log']['names']}", why
        assert_includes lines.first, closed ? 'refused' : 'let through', why
        refute_includes lines.first, c['body'].values.first.to_s, why
      end
    end
  end

  # A base_url that names no lookup API, over a real socket: every lookup is a 404 and nobody is checked,
  # which one error line a minute says, naming neither the URL nor the answer.
  def test_a_wrong_base_url_is_logged_as_an_error_and_the_visitor_let_through
    server = TestServer.new(delay: 0) { |_path, _body| [404, '{"error":"no such route"}'] }
    origin = server.base_url
    errors = []
    stack = InternetData::Rails::Middleware.new(
      APP, api_key: 'k_wrong', base_url: "#{origin}/wrong", ip_selector: ->(_r) { PUBLIC_IP },
           block_condition: { is_vpn: true }, on_error: ->(m) { errors << m }, on_warn: ->(m) { flunk("warned: #{m}") }
    )
    statuses = Array.new(3) { Rack::MockRequest.new(stack).get('/', 'REMOTE_ADDR' => '127.0.0.1').status }
    server.stop

    assert_equal [200] * 3, statuses
    assert_equal 1, errors.length, errors.inspect
    assert_includes errors.first, 'status 404'
    assert_includes errors.first, 'check the base URL'
    refute_includes errors.first, origin
    refute_includes errors.first, 'no such route'
  end

  def test_corpus_a_middleware_given_no_key_says_so_once_when_built
    expect = MIDDLEWARE.fetch('noKey')
    expect['keys'].each do |key|
      warnings = []
      InternetData::Rails::Middleware.new(APP, api_key: key, on_warn: ->(m) { warnings << m })

      assert_equal expect['warnings'], warnings.length, "#{key.inspect}: #{warnings}"
      assert_includes warnings.first, expect['names'], key.inspect
    end
  end

  def test_corpus_a_long_agent_is_cut_and_the_visitor_refused
    long = MIDDLEWARE.fetch('longAgent')
    long['agents'].each do |spec|
      agent = spec['prefix'] + (spec['repeat'] * spec['times'])
      requests = []
      server = TestServer.new(delay: 0) do |path, _body|
        requests << path
        path.bytesize > 8192 ? [414, '{"error":"URI too long"}'] : [200, JSON.generate(answer(long['ip'], 'is_vpn' => true))]
      end
      status, = call(api_key: 'k_long', base_url: server.base_url, allow_bots: true, block_condition: long['condition'],
                     ip_selector: ->(_r) { long['ip'] }, env: { 'HTTP_USER_AGENT' => agent.b })
      server.stop
      query = URI.decode_www_form(URI.parse(requests.first).query, Encoding::BINARY).to_h

      assert_equal 403, status, spec['repeat']
      assert_equal long['expect']['requests'], requests.length, spec['repeat']
      assert_equal agent.b.byteslice(0, spec['sentBytes']), query['user_agent'].b, spec['repeat']
    end
  end

  # Inserted by hand in a Rails app, an error still goes to Rails' own logger.
  def test_a_hand_inserted_middleware_logs_an_error_to_the_rails_logger
    require 'rails'
    client, = serving({ 'ip' => PUBLIC_IP, 'error' => 'bad key' }, status: 401)
    io = StringIO.new
    saved = ::Rails.logger
    ::Rails.logger = Logger.new(io)
    call(client: client, ip_selector: ->(_r) { PUBLIC_IP })

    assert_match(/ERROR.*\[internetdata\] a lookup raised unauthorized/, io.string)
  ensure
    ::Rails.logger = saved if ::Rails.respond_to?(:logger=)
  end

  def test_corpus_conditions
    MIDDLEWARE['conditions'].each do |c|
      why = "#{c['name']}: #{c['why']}"
      ip = c['bogon'] || c['body']['ip']
      client, calls = serving(c['body'] || { 'ip' => ip })
      warnings = []
      status, body = call(client: client, ip_selector: ->(_r) { ip },
                          block_condition: c['condition'], on_warn: ->(m) { warnings << m })

      assert_equal(c['expect']['blocked'] ? 403 : 200, status, why)
      # A case expecting no refusal passed with the lookup never made.
      unless c['expect']['blocked']
        assert body['attached'], why
        assert body['answered'], why
      end
      assert_equal(c['bogon'] ? 0 : 1, calls.length, why)
      reported = warnings.grep(/does not include/)
      assert_equal(c['expect']['missing'].empty? ? 0 : 1, reported.length, why)
      c['expect']['missing'].each { |m| assert_match(/#{m}/, reported.first, why) }
      Typhoeus::Expectation.clear
    end
  end
end
