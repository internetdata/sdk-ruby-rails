# [<img src="https://s3.internetdata.io/internetdata-public/brand/mark.svg" alt="InternetData" height="28"/>](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-ruby-rails) InternetData Rails Middleware

[![Gem](https://img.shields.io/gem/v/internetdata-rails.svg)](https://rubygems.org/gems/internetdata-rails)
[![license](https://img.shields.io/github/license/internetdata/sdk-ruby-rails.svg)](LICENSE)

The official [Rails](https://rubyonrails.org) middleware for the [InternetData](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-ruby-rails) API.

It looks up the visitor behind each request, where they are, which network they come from and whether it's a VPN, a proxy, Tor or a hosting server, and hands the answer to your controllers. Blocking is opt-in.

It is Rack middleware, so it works in Sinatra, Hanami, Roda or a bare Rack app too; the Railtie is only what saves a Rails user from inserting it by hand.

## Getting Started

```bash
bundle add internetdata-rails
```

Requires Ruby 3.3 or newer, and libcurl at runtime, which the `curl` package brings on Debian and Alpine. The Dockerfile Rails generates already installs it.

**Start with a free API key**, no card needed: create one in the [console](https://app.internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-ruby-rails) and pass it in. A free key answers the basics on its organization's quota: the Tor, relay and anycast flags, the hostname, `location` to the country and `asn` without its `type`. Past the quota, each lookup fails with `quota_exceeded` until the quota resets ([below](#when-a-lookup-fails)). A paid plan answers more, the company and its abuse contact, the VPN and proxy flags, the city and the services among them, at the volume you need ([pricing](https://internetdata.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-ruby-rails)).

```ruby
# config/application.rb
config.internetdata = { api_key: ENV["INTERNETDATA_API_KEY"] }
```

Or set it from a file in `config/initializers`, as `Rails.application.config.internetdata = { ... }`: it is read when the middleware stack is built.

```ruby
class HomeController < ApplicationController
  def index
    result = InternetData::Rails.lookup(request)&.result
    render plain: "Hello, visitor from #{result&.location&.fetch("country_name") || "somewhere"}"
  end
end
```

In a non-Rails Rack app, insert it yourself:

```ruby
use InternetData::Rails::Middleware, api_key: ENV["INTERNETDATA_API_KEY"]
```

By default nothing is blocked. Every request gets an answer and your own code decides what it means: a currency to show, a sign-up to review, a page to keep from some countries.

## Blocking

Set a `block_condition` and a matching request is answered with `403` and never reaches your controllers.

```ruby
config.internetdata = {
  api_key: ENV["INTERNETDATA_API_KEY"],
  block_condition: { location: { country: %w[CU IR KP] } },
}
```

A condition is written in the shape of an answer, keyed by the same names the API uses, and only the members you name are considered, so it can refuse on anything in the answer. The country works on every plan, and so do `is_tor`, `is_relay` and `is_anycast`; the rest need a paid plan that includes them:

```ruby
[{ is_tor: true }, { is_relay: true }, { is_anycast: true }] # on every plan
{ asn: { asn: [9009, 212_238] } }                            # networks by number
[{ is_carrier: true }, { is_satellite: true }]               # carrier and satellite space
{ is_bot: true }                                             # crawlers, monitors and scanners
{ place: { category: "airport" } }                           # an address in a known place
{ is_cdn: true }                                             # a content delivery network
[{ is_vpn: true }, { is_tor: true }]                         # anonymity: a list is OR
{ is_vpn: true, vpn: { provider: :nordvpn } }                # one provider
{ dcproxy: { hits: { gte: 5 } } }                            # a numeric threshold
```

A rule on residential proxies or hosting also refuses people on iCloud Private Relay, Apple's service for iPhone and Mac users, whose addresses are often seen as both. To act on either, leave `block_condition` alone and decide in your own code, asking `is_relay` first:

```ruby
result = InternetData::Rails.lookup(request)&.result
suspect = result && !result.relay? && (result.resproxy? || result.hosting?)
```

Symbol and string keys both work. Values are matched by equality, strings without regard to case, and a Symbol as its name. A Range matches a number it covers. An Array means any-of. A Hash of `gte`/`gt`/`lte`/`lt` compares numbers, and every bound you give must hold, so two of them are a range. A member the answer holds as a list, such as `pubproxy.protocols` or the `web` rows, matches when any element does, and a nested condition on one matches when every member of it matches the same element (`{ web: { port: 443 } }`). Members set to `false` or `nil` are ignored, so a condition states the signals you act on; one that constrains nothing would match every request, and is refused when the middleware is built rather than silently blocking all your traffic. So is a value nothing in an answer can match, such as a Regexp.

Replace the refusal with `on_blocked`, which returns a Rack triplet:

```ruby
on_blocked: ->(request, lookup) { [303, { "location" => "/unavailable" }, []] }
```

An option the middleware does not read does nothing, and a misspelled `block_condition` would block nobody, so building the middleware warns of it, once for each key, naming the option it is nearest to (`unknown option :block_conditon, which does nothing. Did you mean :block_condition?`). It never stops the app booting. Option names are symbols: a key written as a string is warned of too.

## Let verified crawlers through

With `allow_bots: true`, the request's own `User-Agent` goes with its lookup when it names a crawler, and a request whose answer says its crawler is `verified`, the agent's operator vouching for the address, is never refused, whatever your `block_condition` matches. The answer is still on the request. It is off by default. Any other agent, or none, is not sent, since its verdict could only be `not_bot`. One address is looked up with at most four crawler agents an hour: past those its lookup sends none, and a request passes as a crawler only where the answer's `bot.verified` is true.

```ruby
# config/application.rb
config.internetdata = {
  api_key: ENV["INTERNETDATA_API_KEY"],
  block_condition: { is_bot: true },
  allow_bots: true,
}
```

```ruby
# config.ru, or any Rack app
use InternetData::Rails::Middleware, api_key: ENV["INTERNETDATA_API_KEY"],
                                     block_condition: { is_bot: true }, allow_bots: true
```

The verdict is on `lookup.result.user_agent`: `verified`, `spoofed` where the operator does not vouch for the address, `unverifiable` for a bot nothing published can confirm, or `not_bot`. Only an answer from a paid plan that includes it carries one: a key on any other plan, a free key included, is never answered one, so nothing is let through, and the middleware warns once. With it on, a condition can name the verdict, refusing a client that claims a crawler it is not:

```ruby
block_condition: { user_agent: { verdict: "spoofed" } }
```

`lookup.agent_withheld?` is true where a crawler's agent was not sent: past those four, or because its name came after the 1,024 bytes an agent is cut to. No verdict comes back for such a request, so a condition on the verdict cannot match it. To refuse a forged crawler there too, check it in your controllers against `bot`, on a plan that answers it. On a plan that does not, nothing can check such a request, and this lets it through, a forged one included, rather than refuse the real crawler:

```ruby
class ApplicationController < ActionController::Base
  before_action do
    lookup = InternetData::Rails.lookup(request)
    bot = lookup&.result&.bot  # nil on a plan that does not answer it
    if lookup&.agent_withheld? && bot && bot["verified"] != true
      head :forbidden
    end
  end
end
```

An answer with an agent is cached apart from the address's plain answer and from another agent's, so a cache that held one entry per visitor holds one per visitor and agent.

## Where the client address comes from

This is the setting that decides whether any of the above works, and it is the one thing only you can get right.

**In Rails**, the default reads `env["action_dispatch.remote_ip"]`, the answer `ActionDispatch::RemoteIp` computed from `X-Forwarded-For` minus your `config.action_dispatch.trusted_proxies`. That is the right fix behind a load balancer: tell Rails which proxies are yours and it resolves the visitor for you. A CDN in front of your own proxy (Cloudflare in front of nginx or Kamal, say) is one more: add its address ranges to `trusted_proxies` too, or every visitor is looked up as the CDN's edge. The middleware warns once when a request shows another public address left of the one looked up. Kamal's proxy with `ssl: true` drops the header a CDN writes unless `forward_headers: true` is set, so nothing on the request shows it there. Without it, and behind one, every visitor gets your proxy's country and network, and if it is a hosting address, a hosting rule blocks everyone. `Rack::Request#ip` does *not* read that entry, so reading Rails' own is what makes your `trusted_proxies` mean anything here. Some load balancers write the port beside the address (`203.0.113.7:51234`), and Rails 7.1 to 8.0 drop such an entry from `remote_ip`, so there the default asks `RemoteIp` again with the ports taken off, under your own `trusted_proxies`, and takes the `X-Forwarded-For` entry where a `Client-IP` header disagrees with it (for a proxy that writes `Client-IP` alone, pass `ip_selector: InternetData::Rails.header_ip_selector("Client-IP")`); `request.remote_ip` in your controllers is as Rails computed it. **With nothing in front of the app server, that default can be forged**: `RemoteIp` believes `X-Forwarded-For` without checking that the connection came from a proxy, so any visitor picks the address that gets looked up. There, pass `ip_selector: ->(request) { request.ip }`. The middleware warns once when it sees that setup: a request carrying `X-Forwarded-For`, `Client-IP` or, from Rails 8.1, `Forwarded` from a public address outside `trusted_proxies`.

**In a bare Rack app** there is no such entry and the default falls back to `Rack::Request#ip`. Rack's `ip` returns the connecting address, `REMOTE_ADDR`, unless that is a trusted proxy, which by default means a loopback or private address. Only then does it read the forwarding headers, and it takes the right-most entry that is not a trusted proxy. The test suite pins both. Behind an edge on a public address, or one that appends rather than overwrites, name your edge's header instead:

```ruby
ip_selector: InternetData::Rails.header_ip_selector("CF-Connecting-IP")
```

That header is read from every connection, whatever your proxy settings, so name it only when your edge is the one way in: let only its published address ranges reach the app, or have your own proxy drop the header from every other connection. Otherwise a visitor who reaches the app directly picks the address that gets looked up.

`InternetData::Rails.xff_ip_selector` reads `X-Forwarded-For` directly, and `xff_ip_selector(1)` counts one trusted hop from the right. Anything else, pass your own callable: it receives the Rack request and returns an address.

**Behind a proxy that writes only `X-Forwarded-For`, a visitor's own `Forwarded` header names the address.** Rack 3 reads `Forwarded` first for `Rack::Request#ip`, and from Rails 8.1 for `remote_ip` too (older ones read `X-Forwarded-For` alone), and nginx passes a visitor's copy through untouched, so a request sending `Forwarded: for=1.1.1.1` is looked up as `1.1.1.1`. Clear the header at the proxy, `proxy_set_header Forwarded "";` in nginx, or tell Rack to read `X-Forwarded-For` alone at the top of `config.ru`:

```ruby
Rack::Request.forwarded_priority = [:x_forwarded]
```

The middleware warns once when a request through a proxy carries both headers. From Rails 8.1.4.1, `RemoteIp` itself refuses a request whose `Forwarded` and `X-Forwarded-For` name different visitors, raising `ActionDispatch::RemoteIp::IpSpoofAttackError`, a 400, and the middleware leaves that to Rails, as your own `remote_ip` call would.

If the address resolves to a private one, the middleware says so once. That is expected locally and is the signal to fix your configuration anywhere else.

## When a lookup fails

The request is let through, and the reason is on `lookup.error`. Our outage should not become yours, so a network failure, a rate limit or a rejected key all fail open. Pass `fail_closed: true` to block instead. Private addresses are answered locally and never fail, so this will not lock you out in development.

Each of those is said, at most once a minute per middleware. A rejected key (`unauthorized`, `forbidden`) is logged as an error, to `Rails.logger` in Rails, standard error elsewhere, or your `on_error:`. A network failure, a server error or a rate limit is a warning, to standard error or your `on_warn:`. A `bad_request` logs nothing, since a visitor can cause one, but for a 404 to an address with no zone: the API answers no address with one, so the `base_url` is wrong and nobody is being checked, which is logged as an error too. Without an `api_key` or a `client:`, addresses are looked up on the small quota your server's own address has, and the middleware warns once when it is built.

**A spent quota is a failed lookup too**: the organization's, or with no key the address's own. The API answers it with a `429`, which `internetdata` raises as `quota_exceeded`. The middleware lets the request through with no answer on it, so a condition built on the fields a free key lacks never runs on a bare answer, or refuses it under `fail_closed`. An answer that carries `cap_reached` true (none does today) is raised the same way. Each one is also logged as one error naming `quota_exceeded`, at most once a minute per middleware: to `Rails.logger` in Rails, to stderr elsewhere, or to the `on_error:` callable you pass. A key past its quota is logged from 2.0.3. The answer is on the error when you want it:

```ruby
lookup = InternetData::Rails.lookup(request)
if lookup&.error&.kind == :quota_exceeded
  answer = lookup.error.result  # nil on a 429; the answer that carried cap_reached otherwise
end
```

## Cost and latency

Answers are cached for an hour, so a returning visitor costs nothing, and private addresses never leave the process. A cache miss is one request to our API, bounded at 2.5 seconds by default and not retried: on a request path, failing open quickly beats holding a visitor while we try again.

Files in `public/`, compiled assets included, never reach the middleware: `ActionDispatch::Static` answers them first, so they cost no lookup. Skip the routes you do not care about:

```ruby
skip: ->(request) { request.path == "/up" || request.path.start_with?("/webhooks") }
```

Beyond a few million distinct visitors a day, stop calling the API per request: look addresses up locally in [our databases](https://internetdata.io/databases?utm_source=readme&utm_medium=referral&utm_campaign=sdk-ruby-rails) instead.

## Absent is not false

The free plan's answer leaves out `is_vpn`, `is_hosting`, `is_cdn`, the five proxy flags (`is_resproxy`, `is_dcproxy`, `is_mobproxy`, `is_ispproxy` and `is_pubproxy`), `is_bot`, `is_place`, `is_carrier`, `is_satellite`, `is_ssh`, `is_smtp`, `is_web`, `is_dns_resolver` and `is_bittorrent`, the detail behind them (`place` among it), `company` and `abuse`, the network's type, and the paid members inside `location`, such as `location["city"]`. A member your plan does not include is `nil`, which means "not in your plan" rather than "checked, and no", and Ruby makes that easy to lose, since `nil` and `false` are both falsy.

```ruby
lookup.result.vpn?            # true or false, never nil
lookup.result.is_vpn          # nil when your plan does not include it
lookup.result.included?(:is_vpn)
lookup.result.company         # nil when your plan does not include it, and so is abuse
```

A `block_condition` naming a member your plan does not serve, such as `location.city` or `company.name` on the free plan, can never match, so the middleware warns once instead of failing silently. Pass `on_missing_field: :raise` to make it an error.

## Other Libraries

There are official InternetData client libraries available for many languages including PHP, Python, Go, Java, and Ruby. See our GitHub at https://github.com/internetdata for more.

## About InternetData

Geolocation, anonymity, ownership, network, service and domain data for any IP address, AS or domain, by API or as databases you download.

[<picture><source media="(prefers-color-scheme: dark)" srcset="https://s3.internetdata.io/internetdata-public/brand/logo-dark.svg"><img src="https://s3.internetdata.io/internetdata-public/brand/logo.svg" alt="InternetData" height="40"/></picture>](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-ruby-rails)

## License

This project is licensed under the [MIT License](LICENSE).
