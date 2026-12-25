#!/bin/bash
# Run against an already booted iPhone simulator. No physical radio or app installation.
set -euo pipefail
cd "$(dirname "$0")/../.."
device="${1:?Pass a booted iPhone simulator UDID or --check}"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
output=(-o "$scratch/replay")
# Type checking alone misses unset values and data races, so go one step further.
if [[ "$device" == --check ]]; then output=(-wmo -emit-sil -o /dev/null); fi
xcrun --sdk iphonesimulator swiftc -swift-version 6 -sdk "$sdk" -target "$(uname -m)-apple-ios17.0-simulator" \
    -module-cache-path "$scratch/modules" -module-name CoastalReplay "${output[@]}" \
    Coastal/{BoardModel,BoardPhoto,Colors,SavedRecords,DeletedRides,FirstGarage,NamedWheels,GarageStore,BoardTransfer,BoardSession,PassiveCalibration,BoardStatus,LinkPhase,ConnectionDiagnostics,ConnectionPolicy,RemoteScanner,Protocol,BeamsTransaction,ModeTransaction,Mileage,RideExtras,Rides,RideGPS,RouteRecorder,RouteModel,RideLog,GPSCalibration,DemoRide,RideEnergy,RideEvents,RangeModel,BatteryHealth,PlanStreets,WatchRide,Telemetry,WatchPacket,HeartRate,HeartRateInbox,RideHeartRateAnalysis,TripCheckStore,FullBatteryWarning}.swift \
    Shared/BoardAdvertisement.swift Tools/RadioReplay/*.swift
if [[ "$device" == --check ]]; then exit 0; fi
# A failed scenario ends the process. Start again after it, so one run reports every failure.
last=''
failed=0
while :; do
    status=0
    SIMCTL_CHILD_REPLAY_AFTER="$last" xcrun simctl spawn "$device" "$scratch/replay" ${2:+"$2"} 2>&1 | tee "$scratch/log" || status=$?
    [[ $status == 0 ]] && break
    name=$(sed -n 's/^RUN  //p' "$scratch/log" | tail -1)
    if [[ -z "$name" || "$name" == "$last" ]]; then echo "The replay stopped before it could start a scenario."; exit 1; fi
    echo "FAIL $name"
    failed=$((failed + 1))
    last=$name
done
if [[ $failed != 0 ]]; then echo "$failed scenarios failed"; exit 1; fi
