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

The daily Pages job checks each build before saving its sources in the existing transit-sources release. Each region's archive is uploaded under a new dated name and compared with what was sent, then the older one is deleted. If a run stops in between, the next one starts from the newest archive that opens. A failed compile keeps that region's published files. A new region can start without a previous archive. The release also keeps a backup of the last verified generation. If both copies are unavailable for an established region, deployment stops to prevent losing its files when Pages replaces the entire site.

## Schedule health

Schedules runs on the default branch at 09:23 UTC. Enable Issues and allow the workflow's health job to write issues. It maintains one bot issue when a regional refresh fails, compilation or publication fails, or any staged part has ten days or less left in its service time zone. A healthy publication closes it. Subscribe to the issue for updates. Also check Actions for failed runs if reporting itself fails.

[GitHub can disable scheduled workflows in an inactive public repository after 60 days](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule). A stopped workflow cannot alert anyone. Set a recurring calendar reminder every 45 days to check the most recent successful Schedules publication and both Pages manifests. If disabled, [enable the workflow in Actions](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), then run it manually on main and check the dates. No keepalive commits are needed.

For the New York bus schedule ending January 2, 2027, the first ten-day check is December 23, 2026 at 04:23 EST. Keep the job running daily, including after the changeover. The app checks on opening Plan and on foregrounding with a regional warning (seven days remaining or less), subject to a daily interval shortened to 12 hours near expiry and retries after failure. New York uses v1/timetable/manifest.json. The compiler joins overlapping service periods. The phone verifies each changed part before activation, retains its previous copy and bundled fallback, and stops offering expired times. An offline or unopened phone may need to reconnect and reopen before new times appear.

Before publishing a full build the compiler checks adjacent stop times against straight-line distances at 150 km/h. Buses get 15 seconds of rounding tolerance because the source sometimes gives adjacent stops the same time. It rejects shorter coverage and service below half the previous trip count on any remaining date, using the prior median for the same weekday beyond the old calendar. These are Coastal thresholds. Investigate rejected schedule changes against the agency source before changing them. A rejection follows the same regional fallback and issue path as a failed download.
