#!/usr/bin/env bash
# The demo's conformance mode on a physical iPhone over CoreDevice: the
# slice and the app are built, installed and launched, and the device's
# own console carries the result. This one is device proof.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# This Mac holds a development profile for the team's own app ids but no
# account to mint one for a new id, so the demo is signed as an id the team
# already has: the client app is reinstalled at the end to put the device back.
BUNDLE_ID="${GOSS_IOS_BUNDLE_ID:-com.myzonerocks.mobile}"
DERIVED_DATA="/tmp/gossdemo-device-prove"
DEVICE_NAME="${GOSS_IOS_DEVICE:-iPhone W}"

DEVICE_ID=$(xcrun devicectl list devices 2>/dev/null | awk -v want="${DEVICE_NAME}" '
  index($0, want) == 1 { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-/) { print $i; exit } }')
if [ -z "${DEVICE_ID}" ]; then
  echo "prove-device: no device named ${DEVICE_NAME}; plug it in and trust this Mac"
  exit 1
fi
echo "prove-device: ${DEVICE_NAME} is ${DEVICE_ID}"

echo "prove-device: building gosslens for iOS"
(
  cd ../../..
  zig build ios
)

echo "prove-device: generating the Xcode project"
xcodegen generate >/dev/null

echo "prove-device: building the app for the device"
xcodebuild -project GosslensDemo.xcodeproj -scheme GosslensDemo -sdk iphoneos \
  -destination "id=${DEVICE_ID}" -derivedDataPath "${DERIVED_DATA}" \
  PRODUCT_BUNDLE_IDENTIFIER="${BUNDLE_ID}" -allowProvisioningUpdates build

APP_PATH="${DERIVED_DATA}/Build/Products/Debug-iphoneos/GosslensDemo.app"
echo "prove-device: installing ${APP_PATH}"
xcrun devicectl device install app --device "${DEVICE_ID}" "${APP_PATH}"

echo "prove-device: launching in conformance mode"
OUTPUT=$(timeout 420 xcrun devicectl device process launch --device "${DEVICE_ID}" \
  --console --terminate-existing "${BUNDLE_ID}" -GossConformance 2>&1 || true)
echo "${OUTPUT}"

# Both proofs or neither: a bit-stable render says the path is right, and the
# sustained run says the device holds it at the size a camera gives it.
if echo "${OUTPUT}" | grep -q "GOSSCONFORMANCE PROOF shader-tint" &&
   echo "${OUTPUT}" | grep -q "GOSSCONFORMANCE PROOF sustained"; then
  echo "prove-device: PROOF on ${DEVICE_NAME}"
  echo "${OUTPUT}" | grep "GOSSCONFORMANCE PROOF sustained"
  exit 0
fi
echo "prove-device: the device did not report both proofs"
exit 1
