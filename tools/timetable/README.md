# Regional schedules

Each file in [regions](regions) selects the service time zone, geographic bounds (west, south, east, north), feeds per CTT1 part, Pages path and separate source archive. The default remains New York at `v1/timetable`. San Francisco uses `sf/v1/timetable`. Each appends `manifest.json` and serves parts by digest.

- New York subway and local bus schedules come from the [MTA](https://www.mta.info/developers). [MTA terms](https://www.mta.info/developers/terms-and-conditions). Coastal serves the schedules independently. Service may change.
- San Francisco covers **BART only**. [Bay Area Rapid Transit schedules](https://www.bart.gov/schedules/developers/gtfs) come from its [keyless GTFS archive](https://www.bart.gov/dev/schedules/google_transit.zip). Under the [Developer License Agreement](https://www.bart.gov/schedules/developers/developer-license-agreement), BART retains the data rights. The data is provided as available, without warranty. Coastal credits Bay Area Rapid Transit in Plan and uses no official logo or system map. The December 2026 archive has an obsolete August end date in feed_info. The BART configuration takes dates from the service calendars and exceptions.
- No Muni data is included. The [SFMTA agreement](https://www.sfmta.com/reports/gtfs-transit-data) includes indemnity obligations, an application disclaimer and a required notice on derivatives. Before enabling a surface feed, secure approval and satisfy those terms. Add the authorized GTFS URL as a named feed in the SF configuration and reference it in the bus part. The app detects the bundled `sf-bus.ctt.z` and connects nearby stops to rail. Check route types, bundle size and real transfers before shipping.

To refresh the bundled BART part locally, use a fresh temporary cache. Omit `--bundle` to check a build without changing the app.

```sh
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
python3 -IB tools/timetable/compile.py --region sf --cache "$dir/cache" --out "$dir/out" --bundle shared/plan-data/timetable
python3 -IB tools/timetable/ctt.py verify "$dir/out" --today "$(TZ=America/Los_Angeles date +%Y%m%d)"
```

The daily Pages job checks each build before replacing its source archive in the existing transit-sources release. A failed compile keeps that region's published files. A new region can start without a previous archive. The release also keeps a backup of the last verified generation. If both copies are unavailable for an established region, deployment stops to prevent losing its files when Pages replaces the entire site.
