# Changelog

What each release changed for you, newest first. Each line is a commit's summary, linked to its full description and diff.

## 2.0.18 - 2027-01-01

### Fixes

- Require internetdata 3.9.3 to ignore empty block alternatives and hide credentials in client JSON ([`959581a`](https://github.com/internetdata/sdk-ruby-rails/commit/959581ac75afd7bc3652baec36e896086417b67e))
- Look up a Rails visitor when REMOTE_ADDR includes a port ([`d72b334`](https://github.com/internetdata/sdk-ruby-rails/commit/d72b3343731010e76f152e32c46ea058c2e9e01a))

## 2.0.17 - 2026-12-30

### Fixes

- Require internetdata 3.9.2: a base URL with an unusable port is refused, and a User-Agent is sent as UTF-8 ([`a99b9d4`](https://github.com/internetdata/sdk-ruby-rails/commit/a99b9d4108d91195b934ae5a006a3e7fdac5c9fb))
- Under Rails 7.1 to 8.0, a Client-IP header never wins over an X-Forwarded-For entry with a port ([`e971800`](https://github.com/internetdata/sdk-ruby-rails/commit/e971800bbdbdd5d1747f43705acfb1856f1797b0))
- Warn of a CDN when X-Forwarded-For entries carry ports ([`94b8cad`](https://github.com/internetdata/sdk-ruby-rails/commit/94b8cadc2dfd2fe02c6253152c31f4c498b0307d))
- Under Rails 7.1 to 8.0, look up the visitor whose X-Forwarded-For entry has a port ([`5c53d3a`](https://github.com/internetdata/sdk-ruby-rails/commit/5c53d3a33f42d04fdd8b010eaa7eb64db74a1a47))

## 2.0.16 - 2026-12-29

### Fixes

- Require internetdata 3.9.1: a visitor's address with a port is looked up ([`a476e3f`](https://github.com/internetdata/sdk-ruby-rails/commit/a476e3f91945d911631670020118a08d5cab0852))

## 2.0.15 - 2026-12-28

### Features

- Require internetdata 3.9.0: proxy details say how they matched, and long batch lines fail alone ([`7180489`](https://github.com/internetdata/sdk-ruby-rails/commit/7180489f4385c29d8ba247abee1a51d12b1ceb48))

## 2.0.14 - 2026-12-27

### Fixes

- Require internetdata 3.8.1: a header holding a bad byte no longer raises ([`6bad675`](https://github.com/internetdata/sdk-ruby-rails/commit/6bad6751efa407a6491b298eb78bc97df4610d10))

## 2.0.13 - 2026-12-26

### Features

- Require internetdata 3.8.0: a wrong base URL is logged, and a withheld crawler agent can be checked ([`af2cab7`](https://github.com/internetdata/sdk-ruby-rails/commit/af2cab73327e208dbba973b5490859c771510fd4))

## 2.0.12 - 2026-12-25

### Fixes

- Rails before 8.1: say nothing of a Forwarded header Rails does not read ([`2d87e5d`](https://github.com/internetdata/sdk-ruby-rails/commit/2d87e5d1cabdb555a34418d9241921352e38c266))

## 2.0.11 - 2026-12-24

### Features

- Require internetdata 3.7.0: a refused key and a failed lookup are logged, and a long User-Agent no longer gets past a block ([`c6913fd`](https://github.com/internetdata/sdk-ruby-rails/commit/c6913fdf59f50f7b99a381a440e70209702e5d1d))
- Warn once that a CDN may be in front, its edge looked up as the visitor ([`8e012f0`](https://github.com/internetdata/sdk-ruby-rails/commit/8e012f0e9a06685af6a524cbff7c4b70046be720))

### Fixes

- Read config.internetdata set in config/initializers, moving no middleware ([`1f33d30`](https://github.com/internetdata/sdk-ruby-rails/commit/1f33d300439ff1a6968183698ca8d181c9ea1c13))
- Refuse an on_blocked that cannot be called where the middleware is built ([`60362b3`](https://github.com/internetdata/sdk-ruby-rails/commit/60362b31efdd4af0871d2c8645b5fc92036da0bf))
- Keep the forgeable-peer warning when ip_selector is nil ([`3fff94d`](https://github.com/internetdata/sdk-ruby-rails/commit/3fff94dd973a44c6968ca54383ed33d0048b8ac2))
- Log errors to Rails.logger however the middleware is inserted ([`87db717`](https://github.com/internetdata/sdk-ruby-rails/commit/87db7178a46685e24f751cd4dac98200da3c3056))

## 2.0.10 - 2026-12-23

### Fixes

- Require internetdata 3.6.2: the middleware warns once of a non-public client address, whatever the address ([`70f6ddd`](https://github.com/internetdata/sdk-ruby-rails/commit/70f6ddd088e5626948923ad184789ec9ab1d7b74))
- README: a spent quota, with no key the address's own ([`1b2b873`](https://github.com/internetdata/sdk-ruby-rails/commit/1b2b873a812959457f7260c1f8b91ccc7a0d5b08))

## 2.0.9 - 2026-12-21

### Fixes

- Require internetdata 3.6.1: a NaN bound is refused when built, and allow_bots sends the User-Agent of 25 more named crawlers ([`3452f13`](https://github.com/internetdata/sdk-ruby-rails/commit/3452f13d9b8ce6acfbbd142150d638e0cc37dafc))

## 2.0.8 - 2026-12-16

### Features

- Require internetdata 3.6.0: IP Place's is_place and place, and the capped message ([`acc6e4f`](https://github.com/internetdata/sdk-ruby-rails/commit/acc6e4f21acd46975f99a7a497b42497f0ff065b))

## 2.0.7 - 2026-12-15

### Fixes

- Require internetdata 3.5.1: an empty error message falls back to the API's rc ([`575f58a`](https://github.com/internetdata/sdk-ruby-rails/commit/575f58a0743549e9ff4661690b9372f4fb552f95))
- README: a paid plan, at the volume you need, with no plan named ([`01b5675`](https://github.com/internetdata/sdk-ruby-rails/commit/01b56758f6a991545db09019cc59fa881d782ad6))
- README: a header selector believes that header on every connection ([`26cfaea`](https://github.com/internetdata/sdk-ruby-rails/commit/26cfaeaf73a2845a9e23bb6ad51d66964e04ee7d))

## 2.0.6 - 2026-12-11

### Features

- Require internetdata 3.5.0: ip_ranges.domains and a range's domain, and allow_bots sends the User-Agent of 9 more named crawlers ([`a0392f1`](https://github.com/internetdata/sdk-ruby-rails/commit/a0392f1efcfc02971d84bd8ceb0dd015a2e1a4cd))

## 2.0.5 - 2026-12-10

### Features

- Require internetdata 3.4.0: allow_bots sends the User-Agent of 10 more named crawlers, and a misspelled option is warned of ([`e3ffdcd`](https://github.com/internetdata/sdk-ruby-rails/commit/e3ffdcdaebbeaa6b46e0de52a7477670474ac33d))

### Fixes

- Warn of an option the middleware does not read, naming the nearest one ([`87f8cb3`](https://github.com/internetdata/sdk-ruby-rails/commit/87f8cb36fc7bfd6129d0d804440fb3e3b9ec41ab))

## 2.0.4 - 2026-12-08

### Fixes

- Require internetdata 3.3.1: allow_bots sends the User-Agent of 36 more named crawlers ([`e524742`](https://github.com/internetdata/sdk-ruby-rails/commit/e5247425b7a47d77e1b8076114a7cab655628743))

## 2.0.3 - 2026-12-07

### Features

- Require internetdata 3.3.0: a spent quota's 429 is logged once a minute ([`ebbea7d`](https://github.com/internetdata/sdk-ruby-rails/commit/ebbea7d54c6f30295a311efc9546514b06ea8b1f))

## 2.0.2 - 2026-12-05

### Features

- Require internetdata 3.2.0: is_ispproxy and ispproxy ([`5787557`](https://github.com/internetdata/sdk-ruby-rails/commit/5787557fb75568177ef551ec6201631c7f629143))

### Fixes

- Docs: a free key answers the basics on its quota ([`c1f12d9`](https://github.com/internetdata/sdk-ruby-rails/commit/c1f12d9965bc3ce5afe278d2a10a43c82464d30f))

## 2.0.1 - 2026-12-03

### Features

- Require internetdata 3.1.0: reverse_ip, reverse_asn, reverse_ns, reverse_mx and a domain's company ([`ecd6d73`](https://github.com/internetdata/sdk-ruby-rails/commit/ecd6d736c0a959b79e93e30fb6c1f0c61ecc3fea))

## 2.0.0 - 2026-11-29

### Breaking changes

- Require internetdata 3.0.0: a capped lookup fails open with nothing attached ([`7bb1456`](https://github.com/internetdata/sdk-ruby-rails/commit/7bb1456849d3ba61bdb6e7630661fd843d97e228))

### Features

- Log a capped lookup to Rails.logger at error level ([`857cdd0`](https://github.com/internetdata/sdk-ruby-rails/commit/857cdd09fe99017988037ebc770af57719c260ba))

## 1.1.4 - 2026-11-29

### Features

- Require internetdata 2.21.0: an answer without company or abuse is read ([`0ac0045`](https://github.com/internetdata/sdk-ruby-rails/commit/0ac00456d36c69432ed5db25f4eb69abb1850910))

### Fixes

- README: what a lookup without a key answers ([`a1f99b6`](https://github.com/internetdata/sdk-ruby-rails/commit/a1f99b60c405d065576fbc9b0c9ec32511e6ac74))

## 1.1.3 - 2026-11-28

### Fixes

- Require internetdata 2.20.1: a timeout past 2147483 seconds is refused where it is set ([`1671032`](https://github.com/internetdata/sdk-ruby-rails/commit/1671032479120ac50401db386dde70423b38d687))

## 1.1.2 - 2026-11-28

### Features

- Require internetdata 2.20.0: allow_bots sends only a crawler's User-Agent, at most four an address ([`d0b1356`](https://github.com/internetdata/sdk-ruby-rails/commit/d0b1356d7198a0301568469518acc3ef7da45850))

## 1.1.1 - 2026-11-26

### Features

- Require internetdata 2.19.0: a keyless answer is read without the bot, carrier, satellite and service flags ([`398b508`](https://github.com/internetdata/sdk-ruby-rails/commit/398b5088060a9dabd7d16de8dbc4fe1b93ed6fce))

## 1.1.0 - 2026-11-25

### Features

- Require internetdata 2.18.0: a lookup can send the request's user agent ([`f248ae0`](https://github.com/internetdata/sdk-ruby-rails/commit/f248ae018751a05b1ea2a33aa271fb6d3f4dbd6f))
- allow_bots: let a crawler its operator vouches for through ([`147e812`](https://github.com/internetdata/sdk-ruby-rails/commit/147e812c31688f760b2a5f8c16bd489e1a8614c1))

## 1.0.7 - 2026-11-24

### Features

- Require internetdata 2.17.0: a condition on a list member matches when any element does ([`f078f6a`](https://github.com/internetdata/sdk-ruby-rails/commit/f078f6a7de06d3274a240dfcea8a72a79168be02))

## 1.0.6 - 2026-11-23

### Fixes

- Require internetdata 2.16.1, on spec 2026.11.22 ([`433ca64`](https://github.com/internetdata/sdk-ruby-rails/commit/433ca64f85e9cad016a56dc5de008c222a60f73e))

## 1.0.5 - 2026-11-22

### Features

- Require internetdata 2.16.0: whether a bot uses an address, and whose ([`c1a8535`](https://github.com/internetdata/sdk-ruby-rails/commit/c1a85353cf6d2f50e66579cc15db8ff6b0ba3a4e))

## 1.0.4 - 2026-11-20

### Features

- Require internetdata 2.15.0: a paid domain answer's hosting, co-hosted domains, home page, redirects and backlinks ([`44e3c68`](https://github.com/internetdata/sdk-ruby-rails/commit/44e3c6813a8f5ffe0d8abd8a4999c38abd657f8d))

## 1.0.3 - 2026-11-20

### Fixes

- Require internetdata 2.14.3: its docs no longer give the trial a count ([`5d1cdfa`](https://github.com/internetdata/sdk-ruby-rails/commit/5d1cdfafc6c33fd5f2774cf3d4b0681edbe0335b))

## 1.0.2 - 2026-11-19

### Fixes

- README: the gem needs libcurl at runtime ([`e9d7868`](https://github.com/internetdata/sdk-ruby-rails/commit/e9d7868db87b0e9d2e97ce7dc70d8ddcc7031077))
- Require internetdata 2.14.2: a reduced answer is cached a minute at most ([`9339e38`](https://github.com/internetdata/sdk-ruby-rails/commit/9339e38d880f72e69be2ab8c16be6200cbe4697d))

## 1.0.1 - 2026-11-14

### Fixes

- Require internetdata 2.11.1: a 403 can mean the key lacks the ip.lookup scope ([`9641381`](https://github.com/internetdata/sdk-ruby-rails/commit/9641381a97e9d015377041e769a73448ccbb827a))

## 1.0.0 - 2026-11-14

### Features

- Attach the visitor's InternetData record to every request, read with `InternetData::Rails.lookup(request)`: the location, the network and the company behind the address, and the anonymity and hosting flags your plan serves ([`d76e466`](https://github.com/internetdata/sdk-ruby-rails/commit/d76e4661bc40a69abc2ac600a0ad0792a17836dd))
- Refuse a request with a `block_condition` in `config.internetdata`, written in the shape of the answer, by country, network type, anonymity or any other member, with 403 or an `on_blocked` of your own ([`d76e466`](https://github.com/internetdata/sdk-ruby-rails/commit/d76e4661bc40a69abc2ac600a0ad0792a17836dd))
- Insert it after Rails' own `RemoteIp` with the Railtie, or as Rack middleware in Sinatra, Hanami or Roda ([`d76e466`](https://github.com/internetdata/sdk-ruby-rails/commit/d76e4661bc40a69abc2ac600a0ad0792a17836dd))
- Choose where the client address comes from: Rails' `remote_ip` by default and Rack's `ip` outside Rails, `xff_ip_selector`, `header_ip_selector` for a header your edge writes, or a callable of your own, with a warning once when the default can be forged ([`d76e466`](https://github.com/internetdata/sdk-ruby-rails/commit/d76e4661bc40a69abc2ac600a0ad0792a17836dd))
- Fail open on any lookup failure unless `fail_closed` is set, with a 2.5 s bound, no retry and a cache by default ([`d76e466`](https://github.com/internetdata/sdk-ruby-rails/commit/d76e4661bc40a69abc2ac600a0ad0792a17836dd))
