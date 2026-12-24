// node --test server/relay/worker.test.mjs
import assert from 'node:assert/strict'
import { test } from 'node:test'
import worker, { TransitFeeds, network, serve, slimAlerts, slimBuses, slimBusTrips, timedAlerts } from './worker.js'

const alert = (start, end, routes, header) => ({ alert: {
  active_period: [{ start, end }], informed_entity: routes.map((route_id) => ({ route_id })),
  header_text: { translation: [{ language: 'en-html', text: '<p>no</p>' }, { language: 'en', text: header }] },
  'transit_realtime.mercury_alert': { alert_type: 'Delays' } } })

test('keeps only alerts in effect', () => {
  const feed = { entity: [alert(10, 20, ['L', 'L'], 'L trains\nare delayed'), alert(30, 40, ['A'], 'Later'), alert(10, undefined, ['G'], 'Open')] }
  assert.deepEqual(slimAlerts(feed, 15), [
    { routes: ['L'], header: 'L trains are delayed', kind: 'Delays' }, { routes: ['G'], header: 'Open', kind: 'Delays' }])
})

test('names the stations an alert affects', () => {
  const suspended = { id: 'lmm:alert:1', alert: { active_period: [{ start: 10 }],
    informed_entity: [{ route_id: 'L', stop_id: 'L01N' }, { route_id: 'L', stop_id: 'L01S' }, { route_id: 'L', stop_id: 'L02' }, { route_id: 'L' }],
    header_text: { translation: [{ language: 'en', text: 'No L at 8 Av' }] }, 'transit_realtime.mercury_alert': { alert_type: 'Suspended' } } }
  assert.deepEqual(slimAlerts({ entity: [suspended] }, 15), [
    { routes: ['L'], header: 'No L at 8 Av', kind: 'Suspended', stops: ['L01', 'L02'] }])
})

test('says which way a one-direction alert runs at each station', () => {
  // MTA's direction_id 0 is the N platforms and 1 the S ones, as in "Manhattan-bound [D]" (0) and "Downtown [1]" (1).
  const partSuspended = { alert: { active_period: [{ start: 10 }],
    informed_entity: [{ route_id: 'J', stop_id: 'J20', direction_id: 1 }, { route_id: 'J', stop_id: 'J21' },
      { route_id: 'J', stop_id: 'J27', direction_id: 0 }, { route_id: 'J', stop_id: 'J24', direction_id: 0 },
      { route_id: 'J', stop_id: 'J24', direction_id: 1 }, { route_id: 'J', stop_id: 'M11S' }, { route_id: 'J' }],
    header_text: { translation: [{ language: 'en', text: 'No J between Crescent St and Broadway Junction' }] },
    'transit_realtime.mercury_alert': { alert_type: 'Planned - Part Suspended' } } }
  assert.deepEqual(slimAlerts({ entity: [partSuspended] }, 15), [{ routes: ['J'], header: 'No J between Crescent St and Broadway Junction',
    kind: 'Planned - Part Suspended', stops: ['J20', 'J21', 'J27', 'J24', 'M11'], ways: { J20: 'S', J27: 'N', M11: 'S' } }])
})

test('treats an alert naming more than 50 stations as line-wide', () => {
  const stations = (count) => Array.from({ length: count }, (_, i) => ({ route_id: 'A', stop_id: `A${String(i + 2).padStart(2, '0')}`, direction_id: 0 }))
  const wide = (count) => ({ alert: { active_period: [{ start: 10 }], informed_entity: stations(count),
    header_text: { translation: [{ language: 'en', text: 'A trains run local' }] }, 'transit_realtime.mercury_alert': { alert_type: 'Delays' } } })
  assert.equal(slimAlerts({ entity: [wide(50)] }, 15)[0].stops.length, 50)
  // A cut list would hide stations the alert covers, so the whole line counts instead.
  assert.deepEqual(slimAlerts({ entity: [wide(51)] }, 15), [{ routes: ['A'], header: 'A trains run local', kind: 'Delays' }])
})

test('reads bus arrivals and skips ones without a time', () => {
  const bus = (call) => ({ MonitoredVehicleJourney: { PublishedLineName: ['B63'], DestinationName: ['PIER 6'], MonitoredCall: call } })
  const feed = { Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: [
    bus({ ExpectedArrivalTime: '2026-12-16T22:00:00.000-05:00' }), bus({})] }] } } }
  assert.deepEqual(slimBuses(feed), [{ line: 'B63', to: 'PIER 6', at: 1797476400 }])
  assert.deepEqual(slimBuses({}), [])
})

test('serves only known paths', async () => {
  const get = (path, init) => worker.fetch(new Request('https://relay.example' + path, init), {})
  for (const path of ['/', '/v1/subway/other', '/v1/bus/12;key', '/v2/alerts', '/v1/schedule/x.json', '/v1/schedule/PlanBus.json', '/v1/timetable/manifest.json']) assert.equal((await get(path)).status, 404, path)
  assert.equal((await get('/v1/bus/308214')).status, 503)
  assert.equal((await get('/v1/alerts', { method: 'POST' })).status, 405)
})

test('turns away an address over its limit', async () => {
  const env = { LIMIT: { limit: async ({ key }) => ({ success: key !== '203.0.113.9' }) } }
  const get = (ip) => worker.fetch(new Request('https://relay.example/v1/nope', { headers: { 'cf-connecting-ip': ip } }), env)
  assert.equal((await get('203.0.113.9')).status, 429)
  assert.equal((await get('198.51.100.1')).status, 404)
})

// The shape of MTA Bus Time SIRI 2 JSON with StopMonitoringDetailLevel=calls, after the documented example
// (bustime.mta.info/developers/siri/stop-monitoring). Times are those seen at 307026 on 17 December.
const visit = (onward, extra = {}) => ({ MonitoredVehicleJourney: {
  LineRef: 'MTA NYCT_B46', DirectionRef: '0', PublishedLineName: ['B46'], DestinationName: ['KINGS PLAZA'],
  FramedVehicleJourneyRef: { DataFrameRef: '2026-12-17', DatedVehicleJourneyRef: 'MTA NYCT_FP_D6-Weekday-SDon-108300_B46_602' },
  MonitoredCall: { StopPointRef: 'MTA_307026', ExpectedArrivalTime: '2026-12-17T18:05:00.000-05:00' },
  ...(onward ? { OnwardCalls: { OnwardCall: onward } } : {}), ...extra } })

test('bus visits carry trip and onward calls', async () => {
  const calls = [
    { StopPointRef: 'MTA_307027', ExpectedArrivalTime: '2026-12-17T18:06:00.000-05:00' },
    { StopPointRef: ['MTA_308799'], ExpectedDepartureTime: '2026-12-17T18:07:30.000-05:00' },
    { StopPointRef: 'MTA_306479' }, { ExpectedArrivalTime: '2026-12-17T18:09:00.000-05:00' }]
  const feed = { Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: [
    visit(calls), visit(null, { DirectionRef: '1', FramedVehicleJourneyRef: { DatedVehicleJourneyRef: 'MTABC_29074123-JKPD6-JK_D6-Weekday-10' } }),
    visit(null, { FramedVehicleJourneyRef: undefined, DirectionRef: undefined }),
    visit(calls, { MonitoredCall: {} })] }] } } }
  assert.deepEqual(slimBusTrips(feed), [
    { line: 'B46', to: 'KINGS PLAZA', at: 1797548700, trip: 'FP_D6-Weekday-SDon-108300_B46_602', dir: '0',
      onward: [{ stop: '307027', at: 1797548760 }, { stop: '308799', at: 1797548850 }, { stop: '306479' }] },
    { line: 'B46', to: 'KINGS PLAZA', at: 1797548700, trip: '29074123-JKPD6-JK_D6-Weekday-10', dir: '1' },
    { line: 'B46', to: 'KINGS PLAZA', at: 1797548700 }])
  assert.deepEqual(slimBusTrips(feed).map(({ line, to, at }) => ({ line, to, at })), slimBuses(feed))
  const many = Array.from({ length: 40 }, (_, i) => ({ StopPointRef: `MTA_${300000 + i}` }))
  assert.equal(slimBusTrips({ Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: [visit(many)] }] } } })[0].onward.length, 30)
  assert.deepEqual(slimBusTrips({}), [])
})

test('bus visits keep when the bus last reported and drop expired reports', () => {
  const now = Date.parse('2026-12-17T18:00:00.000-05:00') / 1000
  const report = (recorded, until) => ({ ...visit(null), RecordedAtTime: recorded, ...(until ? { ValidUntilTime: until } : {}) })
  const feed = { Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: [
    report('2026-12-17T17:59:30.000-05:00', '2026-12-17T18:01:00.000-05:00'),
    report('2026-12-17T17:50:00.000-05:00'),
    report('2026-12-17T17:58:00.000-05:00', '2026-12-17T17:59:59.000-05:00'),
    report('not a time', 'not a time')] }] } } }
  for (const slim of [slimBuses, slimBusTrips]) {
    assert.deepEqual(slim(feed, now).map((bus) => bus.seen), [now - 30, now - 600, undefined], 'The expired report is gone')
  }
})

test('asks Bus Time for onward calls', async (t) => {
  const asked = []
  t.mock.method(globalThis, 'fetch', async (url) => {
    asked.push(new URL(url))
    return new Response(JSON.stringify({ Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: [visit(null)] }] } } }))
  })
  const { env } = cluster()
  env.BUS_KEY = 'test-key'
  const response = await worker.fetch(new Request('https://relay.example/v1/bus/307026'), env)
  assert.equal(response.status, 200)
  assert.equal((await response.json())[0].trip, 'FP_D6-Weekday-SDon-108300_B46_602')
  assert.equal(asked[0].searchParams.get('StopMonitoringDetailLevel'), 'calls')
  assert.equal(asked[0].searchParams.get('MaximumNumberOfCallsOnwards'), '30')
  assert.equal(asked[0].searchParams.get('MonitoringRef'), '307026')
})

test('alerts carry until', async (t) => {
  const feed = { entity: [alert(10, 20, ['L'], 'Ends'), alert(10, undefined, ['G'], 'Open'), alert(30, 40, ['A'], 'Later'),
    { alert: { ...alert(5, 8, ['C'], 'Two periods').alert, active_period: [{ start: 5, end: 8 }, { start: 12, end: 50 }] } }] }
  assert.deepEqual(timedAlerts(feed, 15), [
    { routes: ['L'], header: 'Ends', kind: 'Delays', until: 20 }, { routes: ['G'], header: 'Open', kind: 'Delays' },
    { routes: ['C'], header: 'Two periods', kind: 'Delays', until: 50 }])
  assert.deepEqual(timedAlerts(feed, 15).map(({ until, ...rest }) => rest), slimAlerts(feed, 15))
  const now = Date.now() / 1000
  const live = { entity: [alert(now - 10, now + 600, ['L'], 'Soon over')] }
  t.mock.method(globalThis, 'fetch', async () => new Response(JSON.stringify(live)))
  const served = await (await worker.fetch(new Request('https://relay.example/v1/alerts'), cluster().env)).json()
  assert.equal(served[0].until, live.entity[0].alert.active_period[0].end)
})

// Different edge caches still reach the same coordinator. Replacing its instance simulates eviction.
function cluster() {
  const rows = new Map()
  const state = { storage: { get: async key => rows.get(key), put: async (key, value) => rows.set(key, value) } }
  let object
  const env = { FEEDS: { idFromName: name => name, get: () => object } }
  const restart = () => { object = new TransitFeeds(state, env) }
  restart()
  return { env, restart, rows, state }
}

function edge() {
  const entries = new Map()
  return {
    match: async request => entries.get(request.url)?.clone(),
    put: async (request, response) => entries.set(request.url, response)
  }
}

test('all riders share one attempt per minute even after eviction or upstream failure', async t => {
  let now = 200000
  t.mock.method(Date, 'now', () => now)
  const { env, restart } = cluster()
  const caches = [edge(), edge()]
  let attempts = 0
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    attempts++
    assert.ok(options.signal instanceof AbortSignal)
    if (attempts > 1) throw new Error('timeout')
    return new Response('train')
  })
  const ask = async index => {
    const reply = await serve(new Request('https://relay.example/v1/subway/gtfs-l?ignored=' + index), env, caches[index % 2])
    return [reply.status, await reply.text(), reply.headers.get('X-Transit-Age'), reply.headers.get('X-Transit-Stale')]
  }
  const answers = await Promise.all(Array.from({ length: 20 }, (_, i) => ask(i)))
  assert.ok(answers.every(a => a[0] === 200 && a[1] === 'train' && a[2] === '0'))
  assert.equal(attempts, 1)
  now += 59000
  restart()
  caches[0] = edge()
  assert.deepEqual(await ask(0), [200, 'train', '59', '0'])
  assert.equal(attempts, 1)
  now += 1000
  assert.deepEqual(await ask(1), [200, 'train', '60', '1'])
  restart()
  assert.deepEqual(await ask(0), [200, 'train', '60', '1'])
  assert.equal(attempts, 2)
  now += 240000
  assert.equal((await ask(0))[0], 502)
  assert.equal(attempts, 3)
})

test('bad paths, missing coordinator and failed cold loads never bypass the limit', async t => {
  const { env } = cluster()
  const calls = t.mock.method(globalThis, 'fetch', async () => new Response(null, { status: 503 }))
  const ask = (path, bindings = env) => worker.fetch(new Request('https://relay.example/v1/' + path), bindings)
  for (const path of ['alerts/path', 'subway/gtfs/x', 'bus/308214/extra', 'bus/abc', 'subway/unknown']) {
    assert.equal((await ask(path)).status, 404)
  }
  assert.equal((await ask('alerts', {})).status, 503)
  assert.equal(calls.mock.callCount(), 0)
  assert.equal((await ask('alerts')).status, 502)
  assert.equal((await ask('alerts')).status, 502)
  assert.equal((await ask('subway/gtfs')).status, 502)
  assert.equal(calls.mock.callCount(), 2)
})

test('edge hits avoid the coordinator and cannot mix stops or forward rider data', async t => {
  const { env } = cluster()
  env.BUS_KEY = 'test-key'
  const cache = edge()
  const seen = []
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    const query = new URL(url).searchParams
    assert.equal(query.has('rider'), false)
    assert.equal(options.headers, undefined)
    const stop = query.get('MonitoringRef')
    seen.push(stop)
    const trips = [visit(null, { PublishedLineName: ['Line ' + stop] })]
    return Response.json({ Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: trips }] } } })
  })
  const ask = async (stop, bindings) => {
    const request = new Request('https://relay.example/v1/bus/' + stop + '?rider=ignored', { headers: { 'x-rider': 'ignored' } })
    return (await (await serve(request, bindings, cache)).json())[0].line
  }
  assert.equal(await ask('307026', env), 'Line 307026')
  const hits = t.mock.method(env.FEEDS, 'get')
  assert.equal(await ask('307026', env), 'Line 307026')
  assert.equal(hits.mock.callCount(), 0)
  assert.equal(await ask('307027', env), 'Line 307027')
  assert.deepEqual(seen, ['307026', '307027'])
})

test('BART requires opt-in even on cache hits and shares one fixed upstream', async t => {
  const { env } = cluster()
  const cache = edge()
  const request = new Request('https://relay.example/v1/bart?stop=ignored')
  const bytes = new Uint8Array([10, 2, 24, 1])
  const upstream = t.mock.method(globalThis, 'fetch', async url => {
    assert.equal(url, 'https://api.bart.gov/gtfsrt/tripupdate.aspx')
    return new Response(bytes)
  })
  assert.equal((await serve(request, env, cache)).status, 503)
  assert.equal((await env.FEEDS.get().fetch(request)).status, 503)
  assert.equal(upstream.mock.callCount(), 0)
  env.BART_ENABLED = 'true'
  for (const local of [cache, edge()]) {
    const response = await serve(request, env, local)
    assert.equal(response.headers.get('content-type'), 'application/x-protobuf')
    assert.deepEqual(new Uint8Array(await response.arrayBuffer()), bytes)
  }
  delete env.BART_ENABLED
  assert.equal((await serve(request, env, cache)).status, 503)
  assert.equal(upstream.mock.callCount(), 1)
})

test('asks for feeds in a way Cloudflare accepts and never uses a redirect', async t => {
  const { env } = cluster()
  env.BART_ENABLED = 'true'
  // Cloudflare throws on redirect 'error' at the date in wrangler.toml. Node accepts it, so say so here.
  const calls = t.mock.method(globalThis, 'fetch', async (url, options) => {
    if (options.redirect !== 'manual') throw new TypeError('Invalid redirect value')
    return url.includes('bart') ? new Response('moved', { status: 302, headers: { location: 'https://elsewhere.example' } }) : new Response('train')
  })
  const ask = path => worker.fetch(new Request('https://relay.example/v1/' + path), env)
  assert.equal((await ask('subway/gtfs-l')).status, 200)
  assert.equal((await ask('bart')).status, 502)
  assert.equal(calls.mock.callCount(), 2)
})

test('made-up bus stops cannot flood the MTA or touch the storage', async t => {
  let calls = 0
  t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_000 })
  t.mock.method(globalThis, 'fetch', async () => {
    calls += 1
    return Response.json({ Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: [] }] } } })
  })
  const { rows, state } = cluster()
  const feeds = new TransitFeeds(state, { BUS_KEY: 'test' })
  const get = path => feeds.fetch(new Request('https://relay.example' + path))
  for (let stop = 0; stop < 500; stop++) await get('/v1/bus/' + (300000 + stop))
  assert.equal(calls, 120)
  assert.equal(rows.size, 0, 'Trains and alerts need the free plan’s storage writes')
  assert.equal(feeds.stops.size, 120, 'A refused stop leaves nothing behind')
  assert.equal((await get('/v1/bus/300000')).status, 200, 'Stops already known still answer')
  assert.equal(calls, 120)
  assert.equal((await get('/v1/alerts')).status, 502, 'Trains and alerts have no such limit')
  assert.equal(calls, 121)

  t.mock.timers.tick(60_000)
  assert.equal((await get('/v1/bus/300400')).status, 200, 'The next minute starts afresh')
  t.mock.timers.tick(299_000)
  assert.equal((await get('/v1/bus/300401')).status, 200)
  assert.deepEqual([...feeds.stops.keys()], ['/v1/bus/300400', '/v1/bus/300401'], 'Old stops go')
})

test('one address cannot use up everyone’s live buses', async t => {
  t.mock.method(globalThis, 'fetch', async () =>
    Response.json({ Siri: { ServiceDelivery: { StopMonitoringDelivery: [{ MonitoredStopVisit: [] }] } } }))
  const { env } = cluster()
  env.BUS_KEY = 'test'
  const counts = new Map()
  env.BUS_LIMIT = { limit: async ({ key }) => {
    counts.set(key, (counts.get(key) ?? 0) + 1)
    return { success: counts.get(key) <= 2 }
  } }
  const cache = edge()
  const ask = async (path, ip) =>
    (await serve(new Request('https://relay.example/v1/' + path, { headers: { 'cf-connecting-ip': ip } }), env, cache)).status
  assert.equal(await ask('bus/300000', '203.0.113.9'), 200)
  assert.equal(await ask('bus/300000', '203.0.113.9'), 200, 'A shared copy is free')
  assert.equal(await ask('bus/300001', '203.0.113.9'), 200)
  assert.equal(await ask('bus/300002', '203.0.113.9'), 429)
  assert.equal(await ask('bus/300002', '198.51.100.1'), 200, 'Other riders still get buses')
  assert.equal(await ask('alerts', '203.0.113.9'), 502, 'Only buses are held back')
})

test('one home or phone counts as one address, however many IPv6 addresses it has', () => {
  assert.equal(network('203.0.113.9'), '203.0.113.9')
  assert.equal(network('2001:db8:1:2:aaaa:bbbb:cccc:dddd'), '2001:db8:1:2')
  assert.equal(network('2001:db8:1:2::7'), '2001:db8:1:2')
  assert.equal(network('2001:db8::7'), '2001:db8:0:0')
  assert.equal(network('2001:0db8::7'), '2001:db8:0:0')
  assert.equal(network(null), 'unknown')
})
