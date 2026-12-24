#!/bin/bash
set -euo pipefail

# Boots an iPhone Simulator, builds the app and opens it through XCTest, so that the UI tests start
# on a Simulator that is ready. Takes the Simulator UDID and an absolute derived data path.
#
# On a cold Simulator the first launch took 29 to 43 seconds. In validation runs 50464926556 and
# 50765572967 it took longer than XCTest allows and the first two or three tests failed. The app was
# already on screen in the first of these runs, so a launch through simctl does not show that
# XCTest is ready as well.
UI_DEVICE="$1"
UI_OPTIONS=(
    -project ivLyrics-IOS.xcodeproj
    -scheme ivLyrics-IOS
    -configuration Debug
    -destination "platform=iOS Simulator,id=$UI_DEVICE"
    -derivedDataPath "$2"
)

cd "$(dirname "${BASH_SOURCE[0]}")/.."
export IVLYRICS_LLAMA_STUB=1
xcrun simctl bootstatus "$UI_DEVICE" -b
xcodebuild "${UI_OPTIONS[@]}" CODE_SIGNING_ALLOWED=NO build-for-testing

# This short test only shows that XCTest can open the app. Its result does not count. The caller
# runs every test afterwards, including this one, and a failure there fails the job.
for attempt in 1 2 3; do
    if xcodebuild "${UI_OPTIONS[@]}" \
        -parallel-testing-enabled NO \
        -only-testing:ivLyrics-IOSUITests/SettingsLayoutUITests/testPinnedPreviewLeavesRoomForSettings \
        CODE_SIGNING_ALLOWED=NO \
        test-without-building; then
        exit 0
    fi
    echo "XCTest could not open the app in attempt $attempt of 3."
done
echo "::warning::XCTest could not open the app during the warm-up. The UI tests run anyway."
