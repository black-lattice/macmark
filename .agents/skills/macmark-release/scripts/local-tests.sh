#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
bash scripts/prepare-sparkle.sh

# Build the repository's tests with a private AppKit pasteboard, without editing the checkout.
stage=$(mktemp -d "$PWD/.build/isolated-tests.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/.build" "$stage/Tests"
ln -s "$PWD/.build/sparkle-sdk" "$stage/.build/sparkle-sdk"
ln -s "$PWD/Sources" "$PWD/scripts" "$stage/"
ln -s "$PWD"/Tests/*.swift "$stage/Tests/"
cat > "$stage/Tests/PrivatePasteboard.swift" <<'SWIFT'
import AppKit

enum NSPasteboard {
    static let general = AppKit.NSPasteboard.withUniqueName()
}
SWIFT

cd "$stage"
MACMARK_INTERACTIVE_TESTS=0 bash scripts/test.sh
