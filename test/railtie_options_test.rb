# frozen_string_literal: true

require_relative 'test_helper'
require 'open3'
require 'rbconfig'

# `config.internetdata = { ... }` takes the same path into the middleware as `use` does, so a misspelled key there
# did nothing and said nothing too: the README's `block_condition` written `block_conditon` booted an app that
# refused nobody (2.0.4). Booted in a process of its own, since one process holds one Rails app.
class RailtieOptionsTest < Minitest::Test
  PUBLIC_IP = '45.83.91.1'

  BOOT = <<~'RUBY'
    require 'json'
    require 'rails'
    require 'action_controller/railtie'
    require 'rack/mock_request'
    require 'internetdata'
    require 'internetdata/rails'
    require 'internetdata/rails/railtie'

    class OptionsApp < ::Rails::Application
      config.eager_load = false
      config.logger = Logger.new(nil)
      config.secret_key_base = 'x' * 64
      config.hosts.clear
      config.internetdata = %<config>s
      routes.append { root to: ->(_env) { [200, {}, ['handler ran']] } }
    end
    OptionsApp.initialize!

    response = Rack::MockRequest.new(OptionsApp).get('/', 'REMOTE_ADDR' => ARGV[0])
    puts "status #{response.status}"
  RUBY

  def boot(config)
    Open3.capture2e(RbConfig.ruby, '-I', File.expand_path('../lib', __dir__), '-e', format(BOOT, config: config),
                    PUBLIC_IP)
  end

  def test_a_misspelled_key_in_config_internetdata_is_warned_of_when_the_app_boots
    output, status = boot("{ api_key: 'k_config', base_url: 'http://127.0.0.1:9', block_conditon: { is_vpn: true } }")

    assert status.success?, output
    assert_match(/^\[internetdata\] .*:block_conditon\b.*:block_condition\b/, output)
    assert_equal 1, output.scan('block_conditon').length, 'warned of once'
    assert_match(/^status 200$/, output, 'the app still boots and answers')
  end

  # The Railtie's own `enabled`, and the adapter's `on_blocked`, are known keys beside the base's.
  def test_a_correctly_spelled_config_warns_of_nothing
    config = "{ api_key: 'k_config', base_url: 'http://127.0.0.1:9', block_condition: { is_vpn: true }, " \
             'allow_bots: true, fail_closed: false, on_missing_field: :ignore, skip: ->(_request) { false }, ' \
             'retries: 0, timeout: 2, ip_selector: InternetData::Rails.header_ip_selector("X-Visitor"), ' \
             'on_blocked: ->(_request, _lookup) { [403, {}, []] }, enabled: true }'
    output, status = boot(config)

    assert status.success?, output
    # The lookup fails against a closed port, which is logged; no key is stray or missing.
    refute_match(/unknown option|no API key/, output)
    assert_match(/^status 200$/, output)
  end
end
