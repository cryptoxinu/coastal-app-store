// Serves MTA data to Coastal. The MTA's terms ask apps to read from their own server, not the MTA's,
// and the bus key has to stay out of the app. Nothing about the rider is stored or logged.

const FEEDS = new Set(['gtfs', 'gtfs-ace', 'gtfs-bdfm', 'gtfs-g', 'gtfs-jz', 'gtfs-nqrw', 'gtfs-l', 'gtfs-si'])
const MTA = 'https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/'
const BUS = 'https://bustime-classic.mta.info/api/siri/stop-monitoring.json'

const MINUTE = 60000
const MAX_AGE = 300
// Any 4 to 7 digit number could be a bus stop, so made-up ones may cost only this many calls a minute in all.
// BUS_LIMIT in wrangler.toml keeps one address from using them up.
const MOST_BUS_CALLS = 120
const MAX_FEED_BYTES = 7 << 20 // Leave room for metadata in one SQLite-backed value.
const fail = status => new Response(null, { status })
const text = (value) => (value?.translation ?? []).find((t) => t.language === 'en')?.text ?? value?.translation?.[0]?.text ?? ''

// The design caps an alert's station list. Past it the alert counts line-wide, never as a cut list that hides stations.
const MOST_STOPS = 50
const station = (stop) => stop?.replace(/^(\w{3})[NS]$/, '$1')
// MTA's direction_id 0 runs to the N platforms and 1 to the S ones. A platform stop_id says it too.
const way = (e) => (e.direction_id === 0 ? 'N' : e.direction_id === 1 ? 'S' : /^\w{3}([NS])$/.exec(e.stop_id ?? '')?.[1] ?? null)

// Stations the alert names, without the platform's N or S, so the app can tell whether a ride's stops are affected.
// `ways` names the stations where every selector gives one direction, so the other direction there is unaffected.
// Both are left out when the feed doesn't say, so older app builds see the same fields as before.
export function slimAlerts(feed, now) {
  return (feed.entity ?? []).flatMap(({ alert }) => {
    const active = (alert?.active_period ?? []).find((p) => (p.start ?? 0) <= now && (p.end ?? Infinity) > now)
    const entities = alert?.informed_entity ?? []
    const routes = [...new Set(entities.map((e) => e.route_id).filter(Boolean))]
    const header = text(alert?.header_text).replace(/\s+/g, ' ').trim()
    if (!active || !routes.length || !header) return []
    const directions = new Map()
    for (const e of entities) {
      const name = station(e.stop_id)
      if (name) directions.set(name, (directions.get(name) ?? new Set()).add(way(e)))
    }
    const stops = directions.size <= MOST_STOPS ? [...directions.keys()] : []
    const ways = !stops.length ? {} : Object.fromEntries([...directions].filter(([, d]) => d.size === 1 && !d.has(null)).map(([name, d]) => [name, [...d][0]]))
    return [{ routes, header, kind: alert['transit_realtime.mercury_alert']?.alert_type ?? '',
      ...(stops.length ? { stops } : {}), ...(Object.keys(ways).length ? { ways } : {}) }]
  })
}

// Bus Time says when a bus last reported (RecordedAtTime) and until when that holds (ValidUntilTime). `seen` carries
// the first, so the app never shows an old report as fresh, and a report past the second is dropped. Both are optional.
export function slimBuses(feed, now = Date.now() / 1000) {
  const visits = feed?.Siri?.ServiceDelivery?.StopMonitoringDelivery?.[0]?.MonitoredStopVisit ?? []
  const one = (value) => (Array.isArray(value) ? value[0] : value) ?? ''
  return visits.flatMap(({ MonitoredVehicleJourney: bus, RecordedAtTime, ValidUntilTime }) => {
    if (Date.parse(ValidUntilTime ?? '') / 1000 <= now) return []
    const seen = Date.parse(RecordedAtTime ?? '')
    const time = Date.parse(bus?.MonitoredCall?.ExpectedDepartureTime ?? bus?.MonitoredCall?.ExpectedArrivalTime ?? '')
    const line = one(bus?.PublishedLineName)
    return time && line ? [{ line, to: one(bus.DestinationName), at: Math.round(time / 1000), ...(seen ? { seen: Math.round(seen / 1000) } : {}) }] : []
  })
}

// One visit at a time through slimBuses, so its rules stay in one place, plus the run's trip, direction and
// its onward calls in feed order. MTA's example OnwardCall has no time, and its docs say the first may come
// before the monitored stop, so `at` is optional and the app finds the stops it needs. Old builds ignore all three.
export function slimBusTrips(feed, now = Date.now() / 1000) {
  const visits = feed?.Siri?.ServiceDelivery?.StopMonitoringDelivery?.[0]?.MonitoredStopVisit ?? []
  const wrap = (visit) => ({ Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: [visit] }] } } })
  return visits.flatMap((visit) => slimBuses(wrap(visit), now).map((slim) => ({ ...slim, ...busRun(visit?.MonitoredVehicleJourney) })))
}

const first = (value) => (Array.isArray(value) ? value[0] : value)
const ONWARD_LIMIT = 30

function busRun(bus) {
  const trip = String(first(bus?.FramedVehicleJourneyRef?.DatedVehicleJourneyRef) ?? '').replace(/^(MTA NYCT|MTABC)_/, '')
  const dir = String(first(bus?.DirectionRef) ?? '')
  const onward = (bus?.OnwardCalls?.OnwardCall ?? []).flatMap((call) => {
    const stop = String(first(call?.StopPointRef) ?? '').replace(/^MTA_/, '')
    const time = Date.parse(call?.ExpectedArrivalTime ?? call?.ExpectedDepartureTime ?? '')
    return stop ? [{ stop, ...(time ? { at: Math.round(time / 1000) } : {}) }] : []
  }).slice(0, ONWARD_LIMIT)
  return { ...(trip ? { trip } : {}), ...(dir ? { dir } : {}), ...(onward.length ? { onward } : {}) }
}

// Each alert as slimAlerts keeps it, plus `until`: the end of the period in effect, when the feed gives one.
export function timedAlerts(feed, now) {
  return (feed.entity ?? []).flatMap((entity) => slimAlerts({ entity: [entity] }, now).map((alert) => {
    const end = (entity.alert?.active_period ?? []).find((p) => (p.start ?? 0) <= now && (p.end ?? Infinity) > now)?.end
    return end ? { ...alert, until: end } : alert
  }))
}

function allowed(path) {
  const subway = /^\/v1\/subway\/([\w-]+)$/.exec(path)
  return path === '/v1/bart' || path === '/v1/alerts' || /^\/v1\/bus\/\d{4,7}$/.test(path) || (subway && FEEDS.has(subway[1]))
}

async function upstream(path, env) {
  const [, , kind, name] = path.split('/')
  let url = MTA + 'camsys%2Fsubway-alerts.json'
  if (kind === 'bart') url = 'https://api.bart.gov/gtfsrt/tripupdate.aspx'
  if (kind === 'subway') url = MTA + 'nyct%2F' + name
  if (kind === 'bus') {
    const query = new URLSearchParams({ key: env.BUS_KEY, version: '2', OperatorRef: 'MTA', MonitoringRef: name,
      MaximumStopVisits: '20', StopMonitoringDetailLevel: 'calls', MaximumNumberOfCallsOnwards: String(ONWARD_LIMIT) })
    url = BUS + '?' + query
  }
  const response = await fetch(url, { signal: AbortSignal.timeout(3000), redirect: 'manual', cache: 'no-store' })
  if (!response.ok) return null
  if (kind === 'subway' || kind === 'bart') {
    const body = await response.arrayBuffer()
    return body.byteLength > 0 && body.byteLength < MAX_FEED_BYTES ? { body, type: 'application/x-protobuf' } : null
  }
  const data = await response.json()
  if (kind === 'bus' ? !data?.Siri?.ServiceDelivery?.StopMonitoringDelivery?.length : !Array.isArray(data?.entity)) return null
  const rows = kind === 'bus' ? slimBusTrips(data) : timedAlerts(data, Date.now() / 1000)
  const body = JSON.stringify(rows)
  return new TextEncoder().encode(body).length < MAX_FEED_BYTES ? { body, type: 'application/json' } : null
}

// All edge locations use one SQLite Durable Object. Persist the attempt before network I/O so a
// restart or failed fetch cannot open a second window. Never pass a rider's headers or query.
export class TransitFeeds {
  constructor(state, env) {
    this.storage = state.storage
    this.env = env
    this.pending = new Map()
    // Bus stops stay in memory. There can be many, and each stored row uses up the free plan's daily writes.
    this.stops = new Map()
    this.buses = { since: 0, calls: 0 }
  }

  async fetch(request) {
    const path = new URL(request.url).pathname
    if (!allowed(path)) return fail(404)
    if (path === '/v1/bart' && this.env.BART_ENABLED !== 'true') return fail(503)
    if (path.startsWith('/v1/bus/') && !this.env.BUS_KEY) return fail(503)
    if (!this.pending.has(path)) {
      this.pending.set(path, this.refresh(path).finally(() => this.pending.delete(path)))
    }
    const value = await this.pending.get(path)
    if (!value || Date.now() - value.at >= MAX_AGE * 1000) return fail(502)
    return new Response(value.body, { headers: { 'content-type': value.type, 'x-transit-at': String(value.at),
      'cache-control': 'public, max-age=' + MAX_AGE } })
  }

  async refresh(path) {
    const bus = path.startsWith('/v1/bus/')
    const now = Date.now()
    if (bus) for (const [stop, row] of this.stops) if (now - row.attempt >= MAX_AGE * 1000) this.stops.delete(stop)
    const rows = bus ? { get: key => this.stops.get(key), put: (key, row) => this.stops.set(key, row) } : this.storage
    const last = await rows.get(path)
    if (last && now - last.attempt < MINUTE) return last.good
    if (bus) {
      if (now - this.buses.since >= MINUTE) this.buses = { since: now, calls: 0 }
      if (this.buses.calls >= MOST_BUS_CALLS) return last?.good
      this.buses.calls += 1
    }
    await rows.put(path, { attempt: now, good: last?.good })
    let response
    try {
      response = await upstream(path, this.env)
    } catch {
      // Network errors can contain the upstream URL and bus credential. Never log them.
      return last?.good
    }
    if (!response) return last?.good
    const good = { ...response, at: now }
    await rows.put(path, { attempt: now, good })
    return good
  }
}

function age(response) {
  const stamp = response?.headers.get('x-transit-at')
  if (!stamp || !Number.isFinite(Number(stamp))) return Infinity
  return Math.max(0, Math.floor((Date.now() - Number(stamp)) / 1000))
}

function riderResponse(response) {
  const seconds = age(response)
  if (seconds >= MAX_AGE) return fail(502)
  return new Response(response.body, { headers: { 'content-type': response.headers.get('content-type'),
    'x-transit-age': String(seconds), 'x-transit-stale': seconds >= 60 ? '1' : '0', 'cache-control': 'no-store' } })
}

// Who a limit counts. One IPv6 connection owns a whole /64, so its first four groups stand for all of it.
export function network(ip) {
  if (!ip?.includes(':')) return ip ?? 'unknown'
  const [head, tail] = ip.split('::').map((part) => part.split(':').filter(Boolean))
  const gap = tail ? Array(Math.max(0, 8 - head.length - tail.length)).fill('0') : []
  return [...head, ...gap, ...(tail ?? [])].slice(0, 4).map((group) => parseInt(group, 16).toString(16)).join(':')
}

export async function serve(request, env, cache) {
  if (request.method !== 'GET') return fail(405)
  const rider = network(request.headers.get('cf-connecting-ip'))
  const over = async (limit) => limit && !(await limit.limit({ key: rider })).success
  if (await over(env.LIMIT)) return fail(429)
  const { origin, pathname } = new URL(request.url)
  // Legacy build 19 assets.
  if (env.ASSETS && /^\/v1\/schedule\/Plan(Subway|Bus)\.json$/.test(pathname)) {
    return env.ASSETS.fetch(new Request(origin + pathname.slice(3)))
  }
  if (!allowed(pathname)) return fail(404)
  if (pathname === '/v1/bart' && env.BART_ENABLED !== 'true') return fail(503)
  if (!env.FEEDS || (pathname.startsWith('/v1/bus/') && !env.BUS_KEY)) return fail(503)
  const key = new Request(origin + pathname)
  const cached = await cache?.match(key).catch(() => undefined)
  if (age(cached) < 60) return riderResponse(cached)
  if (pathname.startsWith('/v1/bus/') && await over(env.BUS_LIMIT)) return fail(429)
  try {
    const object = env.FEEDS.get(env.FEEDS.idFromName('nyc'))
    const response = await object.fetch(key)
    if (response.ok) {
      if (cache && age(response) < 60) await cache.put(key, response.clone()).catch(() => undefined)
      return riderResponse(response)
    }
  } catch {
    // Fail closed if the coordinator is unavailable. Only it may contact the agencies.
    return riderResponse(cached)
  }
  return riderResponse(cached)
}

export default {
  fetch(request, env) { return serve(request, env, globalThis.caches?.default) }
}
