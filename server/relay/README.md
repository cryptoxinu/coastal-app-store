# Coastal transit relay

Optional Cloudflare Worker for New York and BART. Plan works from its local schedules when the relay is unset or unavailable. BART live times are on by default. [MTA data terms](https://www.mta.info/developers/terms-and-conditions) apply.

## BART predictions

The [BART agreement](https://www.bart.gov/schedules/developers/developer-license-agreement) grants “non-exclusive, limited and revocable rights to use, reproduce, and redistribute BART Data” and says “By using BART Data, you agree to be bound”. It reserves ownership and permits changes or revocation. It offers no warranty. The posted terms contain no fee or indemnity clause. The [official trip feed](https://www.bart.gov/schedules/developers/gtfs-realtime) needs no registration. Use no BART marks, logos or official map.

Whoever runs the relay is the one who accepts the agreement, by using the data. The maintainer accepted it for Coastal on December 23, 2026. Riders have nothing to accept. The bundled BART schedule falls under the same agreement. [wrangler.toml](wrangler.toml) sets `BART_ENABLED` to `true`. With any other value, even cached requests to `/v1/bart` return 503. The upstream is the HTTPS form of the agency's tripupdate.aspx URL. On December 23, 2026 it answered over HTTPS and 40 of its 50 trains matched the published schedule. The rest stay on the timetable. Coastal matches trip IDs and service days against the local schedule. Unsupported trips, including the unmatched Antioch and Pittsburg Center IDs, and stations without predictions stay on the timetable.

## Sharing one refresh

Only GET requests for the eight named subway feeds, subway alerts, numeric Bus Time stop IDs and the single BART trip feed are live endpoints. Each bus stop has its own upstream response. A request for a different stop cannot use the same predictions. The optional static schedule endpoint serves two previous-build files only.

[Cache API entries](https://developers.cloudflare.com/workers/runtime-apis/cache/) are local to a data center. Every miss goes to the same SQLite Durable Object, which shares an in-flight promise by feed and records the attempt before fetching. For trains and alerts even a timeout, restart or failed refresh consumes the 60-second window. Upstream requests time out after three seconds. There is no direct upstream fallback.

Each response has `X-Transit-Age` in seconds since the upstream request and `X-Transit-Stale` (1 at 60 seconds). On failure the last good copy can be served with that label for less than five minutes total. After that the relay answers 502. The app ignores stale predictions, preserves the feed's timestamp for trains and subtracts cache age for buses and alerts. A bus also carries `seen`, when it last reported to Bus Time, and the app counts its age from the older of the two. The relay drops bus reports past their `ValidUntilTime`. Previously received service alerts retain their own expiry.

The cache holds public transit responses, attempt times and feed identifiers, including public stop IDs. No rider identifier, coordinates, query string or inbound headers go to the coordinator or the agencies. The rate limiter uses the connecting IP at the edge. Application request logs, traces and Logpush are disabled. Keep them off and avoid live request tailing.

A stop ID is only a number, so anyone could ask for made-up ones. All stops together share 120 upstream calls a minute, and one address may ask for 12 that aren't in the edge cache. Stops are kept in memory only, for five minutes. A refused stop answers 502 or 429 and the app shows scheduled times.

## Free plan

[Workers Free](https://developers.cloudflare.com/workers/platform/limits/) allows 100,000 incoming requests per UTC day across the account. Every poll counts, including cache hits, errors and rate-limited calls. Plan and the guide poll separately in time, every 60 seconds, with failure backoff up to five minutes. A plan without transit makes zero live calls. A BART poll costs one request. A New York poll costs one request per distinct train feed (up to 8), up to 4 bus stops, plus alerts.

Budget 30,000 scheduled calls per day. With four calls per poll, 100 aggregate active rider-hours cost 24,000 requests. At the 13-call maximum, 38 aggregate hours cost 29,640. Allow for first plans, foreground refreshes, retries, other services and traffic spikes. A fixed interval cannot protect unlimited traffic.

[Durable Objects Free](https://developers.cloudflare.com/durable-objects/platform/pricing/) has separate daily limits of 100,000 requests, 100,000 SQLite rows written and 13,000 GB-s. Each edge miss uses one object request. Each upstream attempt for trains, BART or alerts writes one gate and at most one result. Those ten feeds refresh at most once a minute, so they take at most 28,800 writes a day. Buses write nothing. A single continuously active 128 MB object uses 10,800 GB-s/day at 0.125 GB. Check both free quotas in the dashboard before expanding usage. Leave the account on Free. If capacity runs out the app uses scheduled times until midnight UTC. Someone could use it up on purpose, because refused requests count too. That costs nothing and reveals nothing, but only a custom domain with a firewall rule can stop it. Keep the relay in an account of its own, so nothing else stops with it.

## Deployment by the operator

1. Use an existing Cloudflare Workers Free account and a current Node LTS. Check that the name `coastal-transit` and rate-limit namespaces 31001 and 31002 in [wrangler.toml](wrangler.toml) are available in that account. The first migration creates the SQLite Durable Object. No paid resources or API keys are required for subway service.
2. From the repository root run the following commands. Select the intended Free account at login and verify its identity before publishing.

   ```sh
   cd server/relay
   node --test worker.test.mjs
   npx wrangler@4 login
   npx wrangler@4 whoami
   npx wrangler@4 deploy
   ```

3. Leave `BUS_KEY` unset for scheduled buses (HTTP 503). To enable live buses with a separately approved existing MTA Bus Time credential, run `npx wrangler@4 secret put BUS_KEY` and supply the value at the masked prompt. Never put it in the app or the configuration file.
4. Set the shell variable `RELAY` to the HTTPS origin printed by Wrangler without a trailing slash. Run `curl -fsS -D - -o /dev/null "$RELAY/v1/subway/gtfs-l"` twice within one minute. Check status 200, protobuf content, nondecreasing age and a fresh flag of 0. Check `curl -fsS "$RELAY/v1/alerts"` for a JSON list. Verify an unknown feed returns 404. A custom domain on an existing zone enables the edge cache where the default hostname lacks it. The object enforces the shared limit on either hostname.
5. For a local iPhone build, set the `transitRelay` user default to the same origin using the Xcode launch arguments `-transitRelay` followed by the URL. For distribution set `CoastalTransitRelay` in the build's private copy of `ios/project.yml` before generating the Xcode project. Keep the public value empty. Clear the setting to disable relay use.
