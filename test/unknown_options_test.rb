# frozen_string_literal: true

require_relative 'test_helper'
require 'rack/builder'
require 'rack/mock_request'

# An option the middleware does not read did nothing and said nothing: `block_conditon: { is_vpn: true }` built,
# and a VPN visitor got the page where the right spelling answers 403, as `allow_bot`, `failclosed`, `timeout_ms`
# and `bogus` did (measured on 2.0.4). Building warns of each stray key, once, naming the nearest option, and
# never raises, so an app already carrying one keeps booting.
class UnknownOptionsTest < Minitest::Test
  include TestHelper

  PUBLIC_IP = '45.83.91.1'
  APP = ->(env) { [200, {}, [InternetData::Rails.lookup(env).nil? ? 'no answer' : 'answered']] }

  # The README's options, spelled as it spells them, with the adapter's own `on_blocked` and `enabled` beside.
  FULL_SET = {
    block_condition: { is_vpn: true },
    ip_selector: ->(_request) { PUBLIC_IP },
    allow_bots: true,
    fail_closed: true,
    on_missing_field: :ignore,
    skip: ->(_request) { false },
    retries: 1,
    on_error: ->(_message) {},
    client: InternetData::Client.new(cache: false, retries: 0),
    api_key: 'k_full_set',
    base_url: 'http://127.0.0.1:9',
    timeout: 3,
    on_blocked: ->(_request, _lookup) { [403, {}, []] },
    enabled: true,
  }.freeze

  def setup
    Typhoeus::Expectation.clear
  end

  def teardown
    Typhoeus::Expectation.clear
  end

  def named(text, key)
    text.scan(/#{Regexp.escape(key.inspect)}(?!\w)/).length
  end

  # The README's Rack form, a key and a condition, built with the condition's option misspelled.
  def test_the_readmes_rack_form_with_a_misspelled_option_warns_naming_both_spellings
    app = nil
    _out, err = capture_io do
      app = Rack::Builder.new do
        use InternetData::Rails::Middleware, api_key: 'k_readme', block_conditon: { is_vpn: true }
        run APP
      end.to_app
    end

    assert_match(/\A\[internetdata\] /, err)
    assert_equal 1, named(err, :block_conditon)
    assert_equal 1, named(err, :block_condition)
    calls = stub_lookups(PUBLIC_IP => { body: answer(PUBLIC_IP, 'is_vpn' => true) })
    response = Rack::MockRequest.new(app).get('/', 'REMOTE_ADDR' => PUBLIC_IP)

    assert_equal 'answered', response.body, 'the app still serves, with the answer attached'
    assert_equal 1, calls.length
  end

  def test_each_stray_option_is_warned_of_once_through_on_warn_naming_the_nearest_option
    warnings = []
    InternetData::Rails::Middleware.new(
      APP, api_key: 'k', block_conditon: { is_vpn: true }, allow_bot: true, failclosed: true, timeout_ms: 5, bogus: 1,
           on_warn: ->(message) { warnings << message }
    )

    assert_equal 5, warnings.length
    { block_conditon: :block_condition, allow_bot: :allow_bots, failclosed: :fail_closed,
      timeout_ms: :timeout }.each do |key, nearest|
      one = warnings.select { |message| named(message, key).positive? }

      assert_equal 1, one.length, key.inspect
      assert_equal 1, named(one.first, nearest), "#{key.inspect} names #{nearest.inspect}"
    end
    refute(warnings.find { |message| named(message, :bogus).positive? }.match?(/did you mean/i))
  end

  def test_a_correctly_spelled_full_option_set_warns_of_nothing
    _out, err = capture_io { InternetData::Rails::Middleware.new(APP, **FULL_SET) }

    assert_empty err
    warnings = []
    InternetData::Rails::Middleware.new(APP, **FULL_SET, on_warn: ->(message) { warnings << message })

    assert_empty warnings
  end

  # `on_blocked` and `enabled` are the adapter's own, so a stray key is measured against them too.
  def test_the_adapters_own_options_are_known_and_are_what_a_misspelling_of_them_suggests
    warnings = []
    InternetData::Rails::Middleware.new(
      APP, api_key: 'k_own', on_blockd: ->(_request, _lookup) { [403, {}, []] }, enable: false,
           on_warn: ->(message) { warnings << message }
    )

    assert_equal 2, warnings.length
    assert_equal 1, named(warnings.find { |message| named(message, :on_blockd).positive? }, :on_blocked)
    assert_equal 1, named(warnings.find { |message| named(message, :enable).positive? }, :enabled)
  end

  def test_a_string_key_is_warned_of_with_the_symbol_to_write
    warnings = []
    InternetData::Rails::Middleware.new(
      APP, **{ 'block_condition' => { is_vpn: true } }, api_key: 'k_string', on_warn: ->(message) { warnings << message }
    )

    assert_equal 1, warnings.length
    assert_match(/"block_condition"/, warnings.first)
    assert_equal 1, named(warnings.first, :block_condition)
  end
end
