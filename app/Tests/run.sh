#!/bin/bash
# Unit tests for the code the app and its widgets share, and for route building in PiClient. No simulator needed.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
# The GenuiWidget target's sources (genui-swift 0.6.0). The app pins the package with Swift Package Manager; here a
# checkout is compiled straight in, so the tests read the same reader/limits the widget extension links. Set
# GENUI_SWIFT to a genui-swift 0.6.0 checkout when it is not under ~/Developer or Xcode's SourcePackages.
genui="${GENUI_SWIFT:-}"
if [[ -z "$genui" ]]; then
	for candidate in "$HOME/Developer/genui-swift" "$HOME/code/genui-swift"; do
		if [[ -f "$candidate/Sources/GenuiWidget/GenuiWidgetValue.swift" ]]; then genui="$candidate"; break; fi
	done
fi
if [[ -z "$genui" ]] && [[ -d "$HOME/Library/Developer/Xcode/DerivedData" ]]; then
	genui="$(find "$HOME/Library/Developer/Xcode/DerivedData" -maxdepth 6 -type d -path '*SourcePackages/checkouts/genui-swift' 2>/dev/null | head -1 || true)"
fi
if [[ -z "$genui" ]] || [[ ! -f "$genui/Sources/GenuiWidget/GenuiWidgetValue.swift" ]]; then
	echo "run.sh: no genui-swift checkout with Sources/GenuiWidget found; set GENUI_SWIFT=/path/to/genui-swift (0.6.0)" >&2
	exit 1
fi
xcrun swiftc -swift-version 6 -o "$out/tests" \
	"$genui"/Sources/GenuiWidget/*.swift \
	Shared/Models.swift Shared/ImageRules.swift Shared/HomeLayout.swift Shared/SessionRules.swift Shared/PimLink.swift Shared/WidgetSnapshot.swift \
	Shared/WidgetImages.swift Shared/SessionWidgetSnapshot.swift Shared/WidgetSnapshots.swift Shared/WidgetTimerOverlay.swift \
	Shared/SessionWidgetIntent.swift Shared/WidgetCardRules.swift \
	Sources/PiClient.swift Sources/WidgetTimerMaskAudit.swift Tests/WidgetTests.swift
"$out/tests"
