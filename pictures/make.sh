#!/bin/bash
# Makes the README's pictures and film, and the app's icon, from the app itself, in a simulator made for it: nothing
# else is installed there, so nothing else can get into a picture.
#   PI_NODE=<node 26> PI_MODULES=<node_modules with Pi Roam's packages> pictures/make.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
server=""
SIMULATOR="$(xcrun simctl create "Pim pictures" "iPhone 17 Pro")"
finish() {
	[ -z "$server" ] || kill "$server" 2>/dev/null || true
	xcrun simctl shutdown "$SIMULATOR" 2>/dev/null || true
	xcrun simctl delete "$SIMULATOR" || true
	rm -rf "$work"
}
trap finish EXIT
ff() { ffmpeg -v error -y -nostdin "$@"; }

swiftc -suppress-warnings -o "$work/compose" "$root/pictures/compose.swift"
icons="$root/app/Sources/Assets.xcassets/AppIcon.appiconset"
"$work/compose" "$work/icon.png" 1024 1024 light 0 0
"$work/compose" "$work/icon-dark.png" 1024 1024 dark 0 0
for icon in icon icon-dark; do ff -i "$work/$icon.png" -pix_fmt rgb24 "$icons/$icon.png"; done

cp -Rc "$PI_MODULES" "$work/node_modules"
rsync -a --exclude app --exclude .git --exclude docs "$root/" "$work/plugin/"
(cd "$root/app" && xcodegen generate --quiet)
xcrun simctl bootstatus "$SIMULATOR" -b >/dev/null
xcrun simctl status_bar "$SIMULATOR" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 \
	--cellularMode active --cellularBars 4 --operatorName ""

# walk <test> <folder>: a new Pi with the invented projects, and the app led through it.
walk() {
	[ -z "$server" ] || kill "$server" 2>/dev/null || true
	rm -rf "$work/link" "$work/result.xcresult"
	(cd "$work" && exec "$PI_NODE" --import @earendil-works/pi-roam/v1/testing/register plugin/pictures/showcase.ts "$work/link") &
	server=$!
	until [ -s "$work/link" ]; do sleep 1; done
	(cd "$root/app" && TEST_RUNNER_ROAM_PICTURES=1 TEST_RUNNER_ROAM_LINK="$(cat "$work/link")" xcodebuild test -quiet \
		-project Roam.xcodeproj -scheme Roam -only-testing:"RoamUITests/PicturesUITests/$1" \
		-destination "platform=iOS Simulator,id=$SIMULATOR" -derivedDataPath "$work/build" \
		-resultBundlePath "$work/result.xcresult")
	xcrun xcresulttool export attachments --path "$work/result.xcresult" --output-path "$work/$2" >/dev/null
	python3 - "$work/$2" <<'P'
import json, os, sys
folder = sys.argv[1]
for test in json.load(open(f"{folder}/manifest.json")):
    for it in test["attachments"]:
        name = it["suggestedHumanReadableName"].split("_")[0]
        os.rename(f"{folder}/{it['exportedFileName']}", f"{folder}/{name}.png")
P
}

for look in light dark; do
	xcrun simctl ui "$SIMULATOR" appearance "$look"
	walk testPictures "$look"
	from="$work/$look"
	"$work/compose" "$root/docs/hero-$look.png" 2000 1000 "$look" 1 866 "$from/home.png" "$from/spaces.png"
	"$work/compose" "$root/docs/more-$look.png" 2000 1050 "$look" 0 900 "$from/chief.png" "$from/agents.png" "$from/goal.png" "$from/select.png"
done
"$work/compose" "$root/docs/social.png" 1280 640 light 1 554 "$work/light/home.png" "$work/light/spaces.png"

# The film, from the app's opening to its closing. By now the app may notify, so the system asks nothing in it.
xcrun simctl ui "$SIMULATOR" appearance light
# Read whole before it is searched: a search that stops early would make the list fail.
running() { local all; all="$(xcrun simctl spawn "$SIMULATOR" launchctl list 2>/dev/null)"; [[ "$all" == *"UIKitApplication:$app_id["* ]]; }
now() { python3 -c 'import time; print(time.time())'; }
app_id="$(sed -n 's/^ROAM_BUNDLE_ID = //p' "$root/app/Config.xcconfig" "$root/app/Local.xcconfig" 2>/dev/null | tail -1)"
xcrun simctl terminate "$SIMULATOR" "$app_id" 2>/dev/null || true
xcrun simctl io "$SIMULATOR" recordVideo --codec h264 --force "$work/raw.mp4" 2>"$work/recording" &
recorder=$!
until grep -q "Recording started" "$work/recording"; do sleep 0.1; done
began="$(now)"
(while :; do if running; then echo "$(now) 1"; else echo "$(now) 0"; fi; sleep 0.1; done) >"$work/seen" &
watcher=$!
walk testFilm film
kill "$watcher"
kill -INT "$recorder"
wait "$recorder" || true
# The longest time the app was open: the test opens it anew. It takes a moment to show its first screen, and closes a
# moment before it is gone.
read -r start end < <(python3 - "$work/seen" "$began" <<'P'
import sys
runs, run = [], []
for line in open(sys.argv[1]):
    at, on = line.split()
    if on == "1":
        run.append(float(at))
    elif run:
        runs.append(run)
        run = []
run = max(runs + [run], key=lambda it: it[-1] - it[0] if it else 0)
print(run[0] - float(sys.argv[2]) + 3.7, run[-1] - float(sys.argv[2]) - 1.2)
P
)
echo "The film: $start to $end"
"$work/compose" "$work/stage.png" 520 900 light 0 840 "$work/light/home.png"
corner="if(lte(hypot(max(max(60-X\,X-325)\,0)\,max(max(60-Y\,Y-779)\,0))\,60)\,255\,0)"
ff -i "$work/raw.mp4" -i "$work/stage.png" -filter_complex \
	"[0:v]trim=$start:$end,setpts=(PTS-STARTPTS)/1.35,fps=30,scale=386:840,format=rgba,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='$corner'[k];[1:v][k]overlay=67:30,format=yuv420p" \
	-movflags +faststart -crf 20 "$root/docs/demo.mp4"
ff -i "$root/docs/demo.mp4" -filter_complex \
	"fps=12,scale=400:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
	"$root/docs/demo.gif"
echo "Look at docs/ before you publish it, the film's last frames above all."
