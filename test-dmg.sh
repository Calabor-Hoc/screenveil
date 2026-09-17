#!/bin/bash

# Build and verify the local ScreenVeil review DMG without uploading it.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

VERSION=$(sed -n 's/^VERSION="\([^"]*\)"/\1/p' build.sh)
./release.sh "$VERSION"

echo
echo "DMG ready for manual review:"
echo "  $SCRIPT_DIR/dist/$VERSION/ScreenVeil-v$VERSION.dmg"
