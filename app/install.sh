#!/bin/bash
# Builds the app, signs it with your Apple account and installs it on your iPhone. The first run asks what it needs and
# keeps it in Local.xcconfig. With a free Apple account the app opens for 7 days: run this again, you stay signed in.
set -euo pipefail
cd "$(dirname "$0")"

stop() { printf '\n%s\n' "$1" >&2; exit 1; }
setting() { [ -f Local.xcconfig ] && sed -n "s/^$1 = //p" Local.xcconfig || true; }

xcodebuild -version >/dev/null 2>&1 || stop "Install Xcode from the App Store, open it once, then run this again."
if ! command -v xcodegen >/dev/null; then
	command -v brew >/dev/null || stop "Install Homebrew (https://brew.sh), then run this again."
	echo "Installing XcodeGen…"
	brew install --quiet xcodegen
fi

team="$(setting DEVELOPMENT_TEAM)"
bundle="$(setting ROAM_BUNDLE_ID)"
device="${1:-$(setting ROAM_DEVICE)}"

if [ -z "$team" ]; then
	teams="$(defaults export com.apple.dt.Xcode - | python3 -c '
import plistlib, sys
prefs = plistlib.loads(sys.stdin.buffer.read())
seen = set()
for teams in (prefs.get("IDEProvisioningTeams") or prefs.get("IDEProvisioningTeamByIdentifier") or {}).values():
    for team in teams:
        if team["teamID"] not in seen:
            seen.add(team["teamID"])
            print(team["teamID"], team["teamName"], sep="\t")')"
	[ -n "$teams" ] || stop "Add your Apple account in Xcode (Settings, Accounts; a free one will do), then run this again."
	if [ "$(wc -l <<<"$teams")" -gt 1 ]; then
		echo "Which team signs the app?"
		cat -n <<<"$teams"
		read -rp "Number: " number
		teams="$(sed -n "${number}p" <<<"$teams")"
	fi
	team="$(cut -f1 <<<"$teams")"
	[ -n "$team" ] || stop "No such team."
fi
# An app's id is one team's alone, so yours is its own.
[ -n "$bundle" ] || bundle="dev.pim-for-pi-roam.$(tr '[:upper:]' '[:lower:]' <<<"$team")"

if [ -z "$device" ]; then
	list="$(mktemp)"
	xcrun devicectl list devices --quiet --json-output "$list" >/dev/null
	phones="$(python3 - "$list" <<'P'
import json, sys
for device in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware = device["hardwareProperties"]
    if hardware.get("platform") == "iOS" and hardware.get("reality") == "physical":
        print(hardware["udid"], device["deviceProperties"]["name"], hardware.get("marketingName", ""), sep="\t")
P
)"
	rm -f "$list"
	[ -n "$phones" ] || stop "Connect your iPhone with a cable, unlock it, tap Trust, then run this again."
	if [ "$(wc -l <<<"$phones")" -gt 1 ]; then
		echo "Which iPhone?"
		cat -n <<<"$phones"
		read -rp "Number: " number
		phones="$(sed -n "${number}p" <<<"$phones")"
	fi
	device="$(cut -f1 <<<"$phones")"
	[ -n "$device" ] || stop "No such iPhone."
fi

# Written fresh each run: cleared App Group settings from a free-account run are not kept, so the build tries the App
# Group again (a paid account gets widgets back, and a passing build keeps it).
printf 'DEVELOPMENT_TEAM = %s\nROAM_BUNDLE_ID = %s\nROAM_DEVICE = %s\n' "$team" "$bundle" "$device" >Local.xcconfig

echo "Building… (a few minutes the first time)"
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
xcodegen generate --quiet
build_app() {
	xcodebuild -project Roam.xcodeproj -scheme Roam -configuration Release -destination generic/platform=iOS \
		-derivedDataPath "$build" -allowProvisioningUpdates -quiet build >"$build/build.log" 2>&1
}
if ! build_app; then
	# Widgets read the Home the app leaves, through an App Group; a free Apple account has none. Build without it: the
	# app works as before, and the widget only says to open Pim. The cleared settings stay for Xcode until the next run
	# of this script, which tries the App Group again (README, Troubleshooting).
	if grep -qiE 'application[-_ ]?groups|app groups|com\.apple\.security\.application[-_]groups' "$build/build.log"; then
		echo "A free Apple account can’t share data with widgets (App Groups). Building without that: widgets will say to open Pim."
		printf '// Free-account build: no App Group (widgets say to open Pim). Run ./app/install.sh again to retry the App Group.\nROAM_ENTITLEMENTS =\nROAM_WIDGET_ENTITLEMENTS =\nROAM_APP_GROUP =\n' >>Local.xcconfig
		if ! build_app; then
			cat "$build/build.log" >&2
			stop "The build failed: the lines above say why. The README's Troubleshooting may help."
		fi
	else
		cat "$build/build.log" >&2
		stop "The build failed: the lines above say why. The README's Troubleshooting may help."
	fi
fi
echo "Installing…"
xcrun devicectl device install app --device "$device" "$build/Build/Products/Release-iphoneos/Roam.app" >/dev/null ||
	stop "The app was built but not installed: unlock the iPhone, turn on Developer Mode (Settings, Privacy & Security), then run this again."
echo "Done: Pim is on your iPhone."
