# frozen_string_literal: true

require_relative 'test_helper'
require 'rack/builder'
require 'rack/mock_request'

# `allow_bots`, through a real Rack stack built as the README builds it: the
# request's own User-Agent reaches the API, and a crawler the answer calls
# `verified` is never refused. Every request comes from a public peer, since a
# bogon is answered locally with nothing sent.
class AllowBotsTest < Minitest::Test
  include TestHelper

  PEER = '66.249.66.1'
  OTHER_PEER = '66.249.66.2'
  GOOGLEBOT = 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)'

  APP = ->(env) do
    lookup = InternetData::Rails.lookup(env)
    body = JSON.generate('verdict' => lookup&.result&.user_agent&.fetch('verdict'),
                         'is_hosting' => lookup&.result&.is_hosting)
    [200, { 'content-type' => 'application/json' }, [body]]
  end

  # Answers every lookup as a hosting address, with `verdict` for the agent it
  # was sent, or none, and `bot` where given, as a plan that answers it does.
  # Returns the user_agent query each lookup carried.
  def origin(verdict, bot: nil)
    sent = []
    Typhoeus.stub(%r{\A#{Regexp.escape(BASE_URL)}/}).and_return do |request|
      agent = (request.options[:params] || {}).transform_keys(&:to_s)['user_agent']
      sent << agent
      body = answer(PEER, 'is_vpn' => false, 'is_hosting' => true)
      body['bot'] = bot unless bot.nil?
      body['user_agent'] = { 'agent' => 'Googlebot', 'kind' => 'bot', 'verdict' => verdict } if agent && verdict
      json_response(200, body)
    end
    sent
  end

  def teardown
    Typhoeus::Expectation.clear
  end

  # The README's Rack form, built once as a server builds config.ru:
  # Rack::Builder#call would build the middleware afresh for every request.
  def readme_app(**extra)
    Rack::Builder.new do
      use InternetData::Rails::Middleware, api_key: 'k_readme', block_condition: { is_hosting: true }, **extra
      run APP
    end.to_app
  end

  def get(app, user_agent = GOOGLEBOT, peer = PEER)
    env = { 'REMOTE_ADDR' => peer }
    env['HTTP_USER_AGENT'] = user_agent unless user_agent.nil?
    response = Rack::MockRequest.new(app).get('/', env)
    [response.status, response.status == 200 ? JSON.parse(response.body) : nil]
  end

  def test_a_verified_crawler_passes_with_its_answer_attached
    sent = origin('verified')
    status, body = get(readme_app(allow_bots: true))

    assert_equal [GOOGLEBOT], sent, "the request's own User-Agent reaches the API"
    assert_equal 200, status
    assert_equal({ 'verdict' => 'verified', 'is_hosting' => true }, body)
  end

  def examplebot(number)
    "Mozilla/5.0 (compatible; Examplebot/#{number}.0)"
  end

  # A visitor inventing an agent per request costs at most four lookups an hour:
  # the fifth crawler agent from one address goes with no agent and is refused, a
  # known one is sent again, and another address has its own four. The cache is
  # off so every lookup reaches the origin, and the stack is built once, as a
  # server builds it, since the core remembers the agents.
  def test_one_address_is_looked_up_with_at_most_four_crawler_agents
    sent = origin('verified')
    client = InternetData::Client.new(api_key: 'k_readme', cache: false, retries: 0)
    app = readme_app(allow_bots: true, client: client)

    assert_equal([200, 200, 200, 200, 403], (1..5).map { |n| get(app, examplebot(n)).first })
    assert_equal [examplebot(1), examplebot(2), examplebot(3), examplebot(4), nil], sent

    assert_equal 200, get(app, examplebot(1)).first, 'a known agent is sent again'
    assert_equal examplebot(1), sent.last
    assert_equal 200, get(app, examplebot(5), OTHER_PEER).first, 'another address has its own four'
    assert_equal examplebot(5), sent.last
  end

  def test_a_spoofed_or_not_bot_crawler_is_refused
    %w[spoofed not_bot].each do |verdict|
      sent = origin(verdict)
      status, = get(readme_app(allow_bots: true))

      assert_equal 403, status, verdict
      assert_equal [GOOGLEBOT], sent, verdict
      Typhoeus::Expectation.clear
    end
  end

  def test_off_by_default_no_user_agent_is_sent
    sent = origin('verified')
    status, = get(readme_app)

    assert_equal [nil], sent
    assert_equal 403, status
  end

  def test_no_or_an_empty_user_agent_sends_none
    sent = origin('verified')
    get(readme_app(allow_bots: true), nil)
    get(readme_app(allow_bots: true), '')

    assert_equal [nil, nil], sent
  end

  def test_a_condition_on_the_verdict_refuses_a_forged_crawler
    origin('spoofed')
    app = Rack::Builder.new do
      use InternetData::Rails::Middleware, api_key: 'k_readme', allow_bots: true,
                                           block_condition: { user_agent: { verdict: 'spoofed' } }
      run APP
    end

    assert_equal 403, get(app).first
  end

  # The README's check for a crawler agent that was not sent: past four for one address no verdict comes back,
  # so a condition on the verdict cannot refuse it.
  def checked_app
    guard = lambda do |env|
      lookup = InternetData::Rails.lookup(env)
      bot = lookup&.result&.bot
      next [403, {}, []] if lookup&.agent_withheld? && bot && bot['verified'] != true

      APP.call(env)
    end
    Rack::Builder.new do
      use InternetData::Rails::Middleware, api_key: 'k_readme', allow_bots: true,
                                           block_condition: { user_agent: { verdict: 'spoofed' } }
      run guard
    end.to_app
  end

  def test_a_withheld_agent_is_refused_by_the_readmes_check
    origin('verified', bot: {})
    app = checked_app

    assert_equal([200, 200, 200, 200, 403], (1..5).map { |n| get(app, examplebot(n)).first })
  end

  def test_a_withheld_agent_of_a_verified_address_passes_the_readmes_check
    sent = origin('verified', bot: { 'verified' => true })
    app = checked_app

    assert_equal([200] * 5, (1..5).map { |n| get(app, examplebot(n)).first })
    assert_equal [examplebot(1), examplebot(2), examplebot(3), examplebot(4), nil], sent
  end

  # A plan without `bot` leaves nothing to check the request with, so a real crawler must not be refused.
  def test_the_readmes_check_lets_a_withheld_agent_through_where_the_answer_has_no_bot
    sent = origin('verified')
    app = checked_app

    assert_equal([200] * 5, (1..5).map { |n| get(app, examplebot(n)).first })
    assert_equal [examplebot(1), examplebot(2), examplebot(3), examplebot(4), nil], sent
  end

  # Keyless, or past a free key's full answers for the day, no answer carries a verdict.
  def test_an_answer_without_a_verdict_warns_once
    origin(nil)
    warnings = []
    app = readme_app(allow_bots: true, on_warn: ->(m) { warnings << m })
    2.times { assert_equal 403, get(app).first }

    assert_equal 1, warnings.length
    assert_match(/no user_agent verdict/, warnings.first)
  end
end
