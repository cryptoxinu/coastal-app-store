#!/bin/bash
# Run against an already booted iPhone simulator. No physical radio or app installation.
set -euo pipefail
cd "$(dirname "$0")/../.."
device="${1:?Pass a booted iPhone simulator UDID or --check}"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
output=(-o "$scratch/replay")
if [[ "$device" == --check ]]; then output=(-typecheck); fi
xcrun --sdk iphonesimulator swiftc -swift-version 6 -sdk "$sdk" -target "$(uname -m)-apple-ios17.0-simulator" \
    -module-cache-path "$scratch/modules" -module-name CoastalReplay "${output[@]}" \
    Coastal/{BoardModel,BoardPhoto,Colors,SavedRecords,GarageStore,BoardTransfer,BoardSession,PassiveCalibration,BoardStatus,LinkPhase,ConnectionDiagnostics,ConnectionPolicy,RemoteScanner,Protocol,BeamsTransaction,ModeTransaction,Mileage,RideExtras,Rides,RideGPS,RouteRecorder,RouteModel,RideLog,GPSCalibration,DemoRide,RideEnergy,RideEvents,RangeModel,PlanStreets,WatchRide,Telemetry,WatchPacket,HeartRate,RideHeartRateAnalysis,TripCheckStore,FullBatteryWarning}.swift \
    Shared/BoardAdvertisement.swift Tools/RadioReplay/*.swift
if [[ "$device" == --check ]]; then exit 0; fi
xcrun simctl spawn "$device" "$scratch/replay" ${2:+"$2"}
