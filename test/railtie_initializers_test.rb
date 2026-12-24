# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# `config.internetdata` set in a file under config/initializers, where a Rails app
# sets a gem's options, in a booted app of its own process. Every lookup is stubbed
# as a VPN visitor's.
class RailtieInitializersTest < Minitest::Test
  PUBLIC_IP = '45.83.91.1'
  CORPUS = File.expand_path('../testdata/testdata.json', __dir__)

  BOOT = <<~'RUBY'
    require 'cgi'
    require 'json'
    require 'rails'
    require 'action_controller/railtie'
    require 'rack/mock_request'
    require 'typhoeus'
    require 'internetdata'
    require 'internetdata/rails'
    require 'internetdata/rails/railtie'

    body = JSON.parse(File.read(ARGV[1]))['lookup'].find { |c| c['name'] == 'free-answer' }['body']
    SENT = []
    Typhoeus.stub(/./).and_return do |request|
      SENT << request.options[:headers]['Authorization']
      ip = CGI.unescape(request.url.split('/').last)
      Typhoeus::Response.new(code: 200, headers: { 'Content-Type' => 'application/json' },
                             body: JSON.generate(body.merge('ip' => ip, 'is_vpn' => true)))
    end

    class Marker
      def initialize(app) = @app = app
      def call(env) = @app.call(env)
    end

    class InitializersApp < ::Rails::Application
      config.root = ARGV[0]
      config.eager_load = false
      config.logger = Logger.new(nil)
      config.secret_key_base = 'x' * 64
      config.hosts.clear
      %<app>s
      routes.append { root to: ->(_env) { [200, {}, ['handler ran']] } }
    end
    InitializersApp.initialize!

    stack = InitializersApp.middleware.map(&:klass)
    ours = stack.index(InternetData::Rails::Middleware)
    puts "after ours #{stack[ours + 1]}"
    client = Rack::MockRequest.new(InitializersApp)
    ARGV.drop(2).each do |forwarded|
      response = client.get('/', 'REMOTE_ADDR' => '10.0.0.2', 'HTTP_X_FORWARDED_FOR' => forwarded)
      puts "status #{response.status}"
    end
    puts "sent #{SENT.uniq.inspect}"
  RUBY

  SETTINGS = <<~RUBY
    Rails.application.config.internetdata = { api_key: 'k_initializer', block_condition: { is_vpn: true } }
  RUBY

  # Boots the app with `initializer` in config/initializers/internetdata.rb and
  # requests it once for each X-Forwarded-For given.
  def boot(initializer, *forwarded, app: '')
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, 'config', 'initializers'))
      File.write(File.join(root, 'config', 'initializers', 'internetdata.rb'), initializer)
      Open3.capture2e(RbConfig.ruby, '-I', File.expand_path('../lib', __dir__), '-e', format(BOOT, app: app),
                      root, CORPUS, *forwarded)
    end
  end

  def test_options_set_in_config_initializers_reach_the_middleware
    output, status = boot(SETTINGS, PUBLIC_IP)

    assert status.success?, output
    assert_match(/^status 403$/, output, 'a VPN visitor is refused')
    assert_match(/^sent \["Bearer k_initializer"\]$/, output)
  end

  # A CDN in front of the proxy: its edge is the right-most address the proxy
  # added, the visitor's left of it. Said once, with no text of the header.
  def test_two_public_addresses_through_a_private_peer_warn_once_that_a_cdn_may_be_in_front
    output, status = boot(SETTINGS, "45.83.91.7, #{PUBLIC_IP}", "45.83.91.8, #{PUBLIC_IP}")

    assert status.success?, output
    warnings = output.lines.grep(/If a CDN is in front, add its ranges to trusted_proxies/)
    assert_equal 1, warnings.length, output
    refute_match(/45\.83\.91\./, warnings.first)
  end

  def test_one_public_address_or_a_private_one_left_of_it_warns_of_no_cdn
    output, status = boot(SETTINGS, PUBLIC_IP, "10.0.0.9, #{PUBLIC_IP}", "#{PUBLIC_IP}, #{PUBLIC_IP}")

    assert status.success?, output
    refute_match(/CDN/, output)
  end

  # What the later initializer costs: a file in config/initializers can no longer
  # place a middleware against ours, and an initializer declared after ours can.
  def test_placing_a_middleware_against_ours_takes_an_initializer_declared_after_it
    output, status = boot("Rails.application.config.middleware.insert_after InternetData::Rails::Middleware, Marker\n")

    refute status.success?, output
    assert_match(/No such middleware to insert after/, output)

    after_ours = <<~RUBY
      initializer 'marker', after: 'internetdata.middleware' do |app|
        app.middleware.insert_after InternetData::Rails::Middleware, Marker
      end
    RUBY
    output, status = boot(SETTINGS, PUBLIC_IP, app: after_ours)

    assert status.success?, output
    assert_match(/^after ours Marker$/, output)
    assert_match(/^status 403$/, output)
  end
end
