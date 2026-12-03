#!/bin/bash
#
# Downloads the one ML Kit resource bundle the app needs: the Latin
# text-recognition model. Swift Package Manager cannot ship it inside the ML
# Kit framework, so the Xcode project (see the "MLKit Bundles" group in
# Runner.xcodeproj/project.pbxproj) copies it into the app from
# ios/mlkit_bundles. Without it the app builds, but scanned pages fail to read.
#
# Run it once before building on a Mac, and again if ML Kit's version changes:
#
#   ./ios/download_mlkit_bundles.sh [version]     # default: 9.0.3
#
# The bundle comes from the d-date/google-mlkit-swiftpm release that the
# google_mlkit_text_recognition plugin pins (see its Package.swift).

set -euo pipefail

VERSION="${1:-9.0.3}"
BUNDLE="LatinOCRResources.bundle"
URL="https://github.com/d-date/google-mlkit-swiftpm/releases/download/${VERSION}/${BUNDLE}.zip"
DEST_DIR="$(cd "$(dirname "$0")" && pwd)/mlkit_bundles"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

echo "Downloading ${BUNDLE} (ML Kit ${VERSION}) ..."
mkdir -p "${DEST_DIR}"
curl -fL --retry 3 -o "${TMP}/${BUNDLE}.zip" "${URL}"
rm -rf "${DEST_DIR:?}/${BUNDLE}"
unzip -q -o "${TMP}/${BUNDLE}.zip" -d "${DEST_DIR}"
test -d "${DEST_DIR}/${BUNDLE}"
echo "Done: ${DEST_DIR}/${BUNDLE}"
