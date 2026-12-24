#!/bin/bash
# What the trip search shows for a fixed set of trips, and how fast, on the bundled timetables.
# Builds the timetable reader, router, live matching and ranking alone, optimized. Shims.swift stands in for the rest of
# the app. Runs on a Mac without a simulator, or on Linux with Swift and zlib, where Compression is stood in for too.
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/src"
cp Coastal/{Timetable,TimetableAPI,TransitRouter,TransitSearch,PlanTransit,PlanStreets,PlanLive,PlanEngine,PlanWater,PlanWhen}.swift Tools/TransitBench/*.swift "$scratch/src/"
flags=(-O -swift-version 6 -module-name CoastalBench)
if [ "$(uname)" = Linux ]; then
    mkdir "$scratch/zlib"
    printf '#include <zlib.h>\n' > "$scratch/zlib/shim.h"
    printf 'module CZlib { header "shim.h" link "z" export * }\n' > "$scratch/zlib/module.modulemap"
    # Networking is its own module off Apple platforms, and one of its settings can't be changed there.
    { echo 'import FoundationNetworking'; grep -v 'waitsForConnectivity = ' Coastal/PlanLive.swift; } > "$scratch/src/PlanLive.swift"
    swiftc -O -parse-as-library -emit-library -static -emit-module -module-name Compression -I "$scratch/zlib" \
        -emit-module-path "$scratch/Compression.swiftmodule" -o "$scratch/libCompression.a" Tools/TransitBench/linux/Compression.swift
    flags+=(-I "$scratch" -I "$scratch/zlib" -L "$scratch" -lCompression -lz)
else
    flags+=(-sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macos15.0")
fi
swiftc "${flags[@]}" -module-cache-path "$scratch/modules" -o "$scratch/bench" "$scratch"/src/*.swift
"$scratch/bench" "$PWD/.." "$scratch"
