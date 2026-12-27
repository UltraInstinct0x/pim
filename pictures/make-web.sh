#!/bin/bash
# Makes the README's pictures and film of Pim on the web: from the home screen of a simulated iPhone, a new one and a
# new Pi with invented projects for each take, so nothing else can get into a picture.
#   PI_NODE=<node 26> PI_MODULES=<node_modules with Pi Roam's packages> pictures/make-web.sh [light] [dark] [film]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="${PIM_WORK:-$(mktemp -d)}"
server=""
simulator=""
clean() {
	[ -z "$server" ] || kill "$server" 2>/dev/null || true
	[ -z "$simulator" ] || xcrun simctl delete "$simulator" 2>/dev/null || true
	server="" simulator=""
}
trap 'clean; rm -rf "$work"' EXIT
ff() { ffmpeg -v error -y -nostdin "$@"; }

swiftc -suppress-warnings -o "$work/compose" "$root/pictures/compose.swift"
cp -Rc "$PI_MODULES" "$work/node_modules"
# The scripted models' names, in this copy alone.
find "$work/node_modules/@earendil-works/pi-roam/" -path "*faux-model-provider/contract.*s" -print0 |
	xargs -0 perl -pi -e 's/\bname: id\b/name: id === "faux-1" ? "Everyday" : "Deep thinker"/; s/^(\s*)name,$/$1name: id === "faux-1" ? "Everyday" : "Deep thinker",/'
grep -rq '"Everyday"' "$work/node_modules/@earendil-works/pi-roam/" --include="contract.*" || { echo "The scripted model could not be named"; exit 1; }
rsync -a --exclude app --exclude .git --exclude docs "$root/" "$work/plugin/"
(cd "$root/app" && xcodegen generate --quiet)

# take <light|dark> <test> <folder>: again from the start when the simulator gets stuck, as it does now and then.
take() { try "$@" || try "$@" || try "$@"; }
try() {
	clean
	rm -rf "$work/link" "$work/result.xcresult" "$work/times" "$work/recording" "${work:?}/$3"
	simulator="$(xcrun simctl create "Pim web pictures" "iPhone 17 Pro" "${PIM_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}")"
	xcrun simctl bootstatus "$simulator" -b >/dev/null
	xcrun simctl ui "$simulator" appearance "$1"
	xcrun simctl status_bar "$simulator" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 \
		--cellularMode active --cellularBars 4 --operatorName ""
	(cd "$work" && PIM_WEB=1 exec "$PI_NODE" --import @earendil-works/pi-roam/v1/testing/register plugin/pictures/showcase.ts "$work/link") &
	server=$!
	until [ -s "$work/link" ]; do sleep 1; done
	if [ "$3" = film ]; then
		xcrun simctl io "$simulator" recordVideo --codec h264 --force "$work/raw.mp4" 2>"$work/recording" &
		recorder=$!
		until grep -q "Recording started" "$work/recording"; do sleep 0.1; done
		python3 -c 'import time; print(time.time())' >"$work/began"
	fi
	(cd "$root/app" && TEST_RUNNER_ROAM_WEB_PICTURES=1 TEST_RUNNER_ROAM_TIMES="$work/times" TEST_RUNNER_ROAM_LINK="$(cat "$work/link")" \
		xcodebuild test -quiet -test-timeouts-enabled YES -maximum-test-execution-time-allowance 300 -project Roam.xcodeproj -scheme Roam -only-testing:"RoamUITests/WebPicturesUITests/$2" \
		-destination "platform=iOS Simulator,id=$simulator" -derivedDataPath "$work/build" -resultBundlePath "$work/result.xcresult") || return 1
	xcrun xcresulttool export attachments --path "$work/result.xcresult" --output-path "$work/$3" >/dev/null
	python3 - "$work/$3" <<'P'
import json, os, sys
folder = sys.argv[1]
for test in json.load(open(f"{folder}/manifest.json")):
    for it in test["attachments"]:
        name = it["suggestedHumanReadableName"].split("_")[0]
        os.rename(f"{folder}/{it['exportedFileName']}", f"{folder}/{name}.png")
P
}

export PIM_TITLE=$'Pi Roam\nin your pocket' PIM_LINE=$'An app inside Pi Roam, on your home\nscreen. No App Store, no Xcode.'
[ $# -gt 0 ] || set -- light dark film
for what in "$@"; do
	if [ "$what" = film ]; then
		take light testFilm film
		kill -INT "$recorder"
		wait "$recorder" || true
		read -r start end < <(python3 - "$work/began" "$work/times" <<'P'
import sys
began = float(open(sys.argv[1]).read())
times = [float(line) for line in open(sys.argv[2])]
print(times[0] - began + 0.3, times[-1] - began)
P
		)
		echo "The film: $start to $end"
		"$work/compose" "$work/stage.png" 520 900 light 0 840 "$(ls "$work/film/"w5*.png)"
		corner="if(lte(hypot(max(max(60-X\,X-325)\,0)\,max(max(60-Y\,Y-779)\,0))\,60)\,255\,0)"
		ff -i "$work/raw.mp4" -i "$work/stage.png" -filter_complex \
			"[0:v]trim=$start:$end,setpts=(PTS-STARTPTS)/1.35,fps=30,scale=386:840,format=rgba,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='$corner'[k];[1:v][k]overlay=67:30,format=yuv420p" \
			-movflags +faststart -crf 20 "$root/docs/web-demo.mp4"
		ff -i "$root/docs/web-demo.mp4" -filter_complex \
			"fps=12,scale=400:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
			"$root/docs/web-demo.gif"
	else
		take "$what" testPictures "$what"
		from="$work/$what"
		"$work/compose" "$root/docs/web-hero-$what.png" 2000 1000 "$what" 1 866 "$from/home.png" "$from/spaces.png"
		"$work/compose" "$root/docs/web-more-$what.png" 2000 1050 "$what" 0 900 "$from/chief.png" "$from/session.png" "$from/goal.png" "$from/select.png"
	fi
done
echo "Look at docs/ before you publish it, the film's last frames above all."
