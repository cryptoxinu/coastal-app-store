#!/usr/bin/env bash
# Saves a test run's pictures for upload. ios.yml packs this file with the test build, because its test jobs have no checkout.
#
#   export_screenshots.sh <result.xcresult> <folder> <test step outcome> <job id>
#
# After a failed test it saves what there is. After a passing one, a failed export is an error, and so is a screen
# test job without a single picture: its review would have nothing to look at.
set -uo pipefail
result=$1 shots=$2 outcome=$3 job=$4

xcrun xcresulttool export attachments --path "$result" --output-path "$shots"
exported=$?
pictures=$(find "$shots" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.heic' \) 2>/dev/null | wc -l | tr -d ' ')
echo "$pictures screenshots saved"

problem=
if [ "$exported" -ne 0 ]; then
  problem="The screenshots could not be exported from the test results."
elif [ "$pictures" -eq 0 ]; then
  problem="These tests saved no screenshots."
fi
[ -n "$problem" ] || exit 0

# Unit tests and a hand-picked rerun may have nothing to show.
if [ "$outcome" = success ] && { [ "$exported" -ne 0 ] || [[ "$job" == ui-* ]]; }; then
  echo "::error::$problem"
  exit 1
fi
echo "::warning::$problem"
