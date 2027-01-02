#!/bin/bash
# Unit tests for the code the app and its widgets share, and for route building in PiClient. No simulator needed.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun swiftc -swift-version 6 -o "$out/tests" \
	Shared/Models.swift Shared/ImageRules.swift Shared/HomeLayout.swift Shared/SessionRules.swift Shared/PimLink.swift Shared/WidgetSnapshot.swift \
	Shared/GenuiWidgetModel.swift Shared/SessionWidgetSnapshot.swift Shared/SessionWidgetIntent.swift Shared/WidgetCardRules.swift \
	Sources/PiClient.swift Tests/WidgetTests.swift
"$out/tests"
