# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

# minitest 6 is untried here, and the 3.3 floor no longer excludes it.
gem 'minitest', '~> 5.25'
gem 'rake', '~> 13.0'
gem 'rubocop', '~> 1.66', require: false
# The Railtie's test boots a Rails app; the gem itself needs only Rack.
# RAILS_VERSION, such as 7.2, picks an older one, as CI does.
gem 'railties', ENV['RAILS_VERSION'].to_s.empty? ? '>= 7.1' : "~> #{ENV.fetch('RAILS_VERSION')}.0"
gem 'typhoeus', '~> 1.4'
