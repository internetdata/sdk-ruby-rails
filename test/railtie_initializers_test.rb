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

    PEERS = ENV.fetch('PEERS', '10.0.0.2').split(',', -1)

    class InitializersApp < ::Rails::Application
      config.root = ARGV[0]
      config.eager_load = false
      config.logger = Logger.new(nil)
      config.secret_key_base = 'x' * 64
      config.hosts.clear
      routes.append { root to: ->(_env) { [200, {}, ['handler ran']] } }
    end
    InitializersApp.initialize!

    stack = InitializersApp.middleware.map(&:klass)
    ours = stack.index(InternetData::Rails::Middleware)
    puts "after ours #{stack[ours + 1]}"
    puts "before ours #{stack[ours - 1]}"
    client = Rack::MockRequest.new(InitializersApp)
    ARGV.drop(2).each do |forwarded|
      PEERS.each do |peer|
        response = client.get('/', 'REMOTE_ADDR' => peer, 'HTTP_X_FORWARDED_FOR' => forwarded)
        puts "status #{response.status}"
      end
    end
    puts "sent #{SENT.uniq.inspect}"
  RUBY

  SETTINGS = <<~RUBY
    Rails.application.config.internetdata = { api_key: 'k_initializer', block_condition: { is_vpn: true } }
  RUBY

  # Boots the app with `initializer` in config/initializers/internetdata.rb and
  # requests it once for each X-Forwarded-For given.
  def boot(initializer, *forwarded, peers: ['10.0.0.2'])
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, 'config', 'initializers'))
      File.write(File.join(root, 'config', 'initializers', 'internetdata.rb'), initializer)
      Open3.capture2e({ 'PEERS' => peers.join(',') }, RbConfig.ruby, '-I', File.expand_path('../lib', __dir__),
                      '-e', BOOT, root, CORPUS, *forwarded)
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
    assert_equal 3, output.scan(/^status 403$/).length, output
    assert_match(/^sent \["Bearer k_initializer"\]$/, output)
    refute_match(/CDN/, output)
  end

  # Reading later moves nothing: a file in config/initializers still places a
  # middleware against ours, and one it puts after RemoteIp still runs first.
  def test_a_file_in_config_initializers_places_a_middleware_as_before
    against_ours = "#{SETTINGS}Rails.application.config.middleware.insert_after InternetData::Rails::Middleware, Marker\n"
    output, status = boot(against_ours, PUBLIC_IP)

    assert status.success?, output
    assert_match(/^after ours Marker$/, output)
    assert_match(/^status 403$/, output)

    after_remote_ip = "#{SETTINGS}Rails.application.config.middleware.insert_after ActionDispatch::RemoteIp, Marker\n"
    output, status = boot(after_remote_ip, PUBLIC_IP)

    assert status.success?, output
    assert_match(/^before ours Marker$/, output)
  end

  def test_enabled_false_in_config_initializers_lets_every_request_through
    output, status = boot(SETTINGS.sub('block_condition', 'enabled: false, block_condition'), PUBLIC_IP)

    assert status.success?, output
    assert_match(/^status 200$/, output)
    assert_match(/^sent \[\]$/, output)
  end

  # A unix socket's peer is no address, behind Rails' RemoteIp.
  def test_a_peer_that_is_no_address_is_served
    output, status = boot(SETTINGS, "45.83.91.7, #{PUBLIC_IP}", peers: ['', 'unix:'])

    assert status.success?, output
    assert_equal 2, output.scan(/^status 403$/).length, output
    assert_match(/^sent \["Bearer k_initializer"\]$/, output)
    refute_match(/CDN/, output)
  end
end
