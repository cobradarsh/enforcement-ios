#!/bin/bash
# Builds Enforcement for the iOS Simulator, shows the invented demo library and photographs every screen (and the eight
# themes), brings in made-up books of many formats, and runs the app's real request paths against the stand-in API of
# tests/mock_api.py. Meant for the build machine; nothing real is sent anywhere.
# Results: build-sim/shots/*.png, build-sim/en-diag.log, build-sim/mock.log, build-sim/crashes/.
#
#   bash tools/sim_test.sh                          the oldest iOS from 16 up on this machine, on a Pro Max
#   ENFORCEMENT_SIM=newest bash tools/sim_test.sh   the newest iOS here, with the iPhone 18 code compiled in (IOS27)
#   ENFORCEMENT_PART=screens|themes|books|requests|picker  one part only (comma-separated for several)
set -uo pipefail
cd "$(dirname "$0")/.."

PART="${ENFORCEMENT_PART:-all}"
part() { [ "$PART" = all ] || [[ ",$PART," == *",$1,"* ]]; }

BID=com.cobradarsh.enforcement
OUT=build-sim
APP="$OUT/Enforcement.app"
SHOTS="$OUT/shots"
rm -rf "$OUT"
mkdir -p "$APP" "$SHOTS" "$OUT/crashes"

echo "== build for the simulator ($PART)"
set -e
ARCH="$(uname -m)"
SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
MIN_IOS=16.0
FLAGS=()
if [ "${ENFORCEMENT_SIM:-}" = newest ]; then
    MIN_IOS=27.0
    FLAGS=(-D IOS27)
fi
bash tools/libs.sh iphonesimulator "$ARCH" "$MIN_IOS" > "$OUT/libs.log" 2>&1 || { tail -30 "$OUT/libs.log"; exit 1; }
# shellcheck disable=SC2046
xcrun --sdk iphonesimulator swiftc -target "$ARCH-apple-ios$MIN_IOS-simulator" -sdk "$SDK" \
    -swift-version 5 -Onone -j 4 -parse-as-library -module-name Enforcement ${FLAGS[@]+"${FLAGS[@]}"} \
    -I App/Native/include -L "build-libs/iphonesimulator-$ARCH" -lbooknative -lc++ \
    $(find App -name '*.swift' | sort) -o "$APP/Enforcement" 2>&1 | grep -E "error|warning: var|undefined|Undefined" || true
[ -f "$APP/Enforcement" ] || { echo "the simulator build failed"; exit 1; }
xcrun actool App/Assets.xcassets --compile "$APP" --platform iphonesimulator \
    --minimum-deployment-target "$MIN_IOS" --target-device iphone \
    --app-icon AppIcon --output-partial-info-plist "$OUT/assets-info.plist" \
    --errors --output-format human-readable-text > /dev/null
cp App/Info.plist "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Merge $OUT/assets-info.plist" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :UIRequiredDeviceCapabilities" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleSupportedPlatforms:0 iPhoneSimulator" "$APP/Info.plist"
if [ "$MIN_IOS" = 27.0 ]; then
    /usr/libexec/PlistBuddy -c "Delete :UIBackgroundModes" -c "Merge App/Info-ios27.plist" -c "Set :MinimumOSVersion $MIN_IOS" "$APP/Info.plist"
fi
codesign --force --sign - --timestamp=none "$APP"

echo "== simulator device"
# A device that is already awake (tools/live.sh) is used again.
DEV="$(xcrun simctl list devices booted -j | python3 -c '
import json, sys
print(next((d["udid"] for v in json.load(sys.stdin)["devices"].values() for d in v if d["state"] == "Booted"), ""))')"
if [ -z "$DEV" ]; then
    DEV="$(WHICH="${ENFORCEMENT_SIM:-oldest}" python3 - <<'PY'
import json, os, re, subprocess
def simctl(*a):
    return json.loads(subprocess.check_output(["xcrun", "simctl", "list", *a, "-j"]))
newest = os.environ["WHICH"] == "newest"
runtimes = [(tuple(int(p) for p in r["version"].split(".")), r["identifier"]) for r in simctl("runtimes")["runtimes"]
            if r.get("isAvailable") and ".iOS-" in r["identifier"]]
runtimes = sorted((r for r in runtimes if r[0] >= (16, 0)), reverse=newest)
types = [t for t in simctl("devicetypes")["devicetypes"] if t["name"].startswith("iPhone")]
wanted = [t for t in types if "Pro Max" in t["name"]]
number = lambda t: int((re.findall(r"\d+", t["name"]) or ["0"])[0])
wanted.sort(key=number, reverse=newest)
if not newest:
    wanted = [t for t in wanted if number(t) >= 14] + wanted
for _, runtime in runtimes:
    for t in wanted:
        p = subprocess.run(["xcrun", "simctl", "create", "enforcement-check", t["identifier"], runtime], capture_output=True, text=True)
        if p.returncode == 0:
            print(p.stdout.strip())
            raise SystemExit
PY
)"
    [ -n "$DEV" ] || { echo "no simulator device"; xcrun simctl list devices available; exit 1; }
    xcrun simctl bootstatus "$DEV" -b > /dev/null
    xcrun simctl ui "$DEV" appearance dark || true
fi
xcrun simctl list devices | grep -B40 "$DEV" | grep -E "^-- |$DEV" | tail -2 | tee "$OUT/device.txt"
xcrun simctl status_bar "$DEV" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 2>/dev/null || true
xcrun simctl uninstall "$DEV" "$BID" 2>/dev/null || true
xcrun simctl install "$DEV" "$APP"
set +e
DATA="$(xcrun simctl get_app_container "$DEV" "$BID" data)"
[ -d "$DATA" ] || { echo "the app has no data container"; exit 1; }
mkdir -p "$DATA/Library/Caches"
touch "$DATA/Library/Caches/en-diag"       # turns the test hooks on; the app looks for it when it starts
LOG="$DATA/Library/Caches/en-diag.log"
CMD="$DATA/Library/Caches/en-diag-cmd"
launch() { SIMCTL_CHILD_TZ=Asia/Kolkata xcrun simctl launch "$DEV" "$BID" -AppleLocale en_IN -AppleLanguages "(en-IN)" > /dev/null; }
launch
for _ in $(seq 1 100); do grep -q launch "$LOG" 2>/dev/null && break; sleep 0.3; done
sleep 2

# A slow machine can photograph the screen before it has changed: a picture equal to the one before is taken again.
LAST=""
shot() {
    local f="$SHOTS/$1.png"
    sleep "${2:-1.2}"
    for _ in 1 2 3; do
        xcrun simctl io "$DEV" screenshot "$f" >/dev/null 2>&1 || echo "screenshot $1 failed"
        { [ -n "$LAST" ] && cmp -s "$LAST" "$f"; } || break
        sleep 1
    done
    LAST="$f"
}
enc() { python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"; }
loglines() { if [ -f "$LOG" ]; then wc -l < "$LOG" | tr -d ' '; else echo 0; fi; }
diag() {
    local before i
    before="$(loglines)"
    printf '%s\n' "$1" > "$CMD.new"
    mv "$CMD.new" "$CMD"
    for i in $(seq 1 100); do [ -e "$CMD" ] || break; sleep 0.2; done
    for i in $(seq 1 100); do [ "$(loglines)" -gt "$before" ] && break; sleep 0.1; done
    sleep "${2:-0.4}"
}
# Waits for a new line that matches, counted from where the log stood at `mark`.
MARK=0
mark() { MARK="$(loglines)"; }
waitlog() { local i; for i in $(seq 1 "${2:-120}"); do tail -n "+$((MARK + 1))" "$LOG" 2>/dev/null | grep -qE "$1" && return 0; sleep 0.5; done; echo "NEVER LOGGED: $1"; return 1; }
expect() { tail -n "+$((MARK + 1))" "$LOG" | grep -E "$1" | tail -1 | sed 's/^/   ok: /' | grep . || echo "NOT FOUND: $1"; }

if part screens; then
    echo "== an empty app"
    diag machine; diag secretcheck; diag keystate
    shot 01-library-empty
    diag "tab?name=situations"; shot 02-situations-empty
    diag "tab?name=enforce"; shot 03-enforce-empty
    diag "tab?name=me"; shot 04-me-empty
    diag "tab?name=library"
fi

echo "== demo library"
diag "demo?tab=library"
diag state
if part screens; then
    diag estimate
    shot 10-library 2
    diag "open?kind=book&index=0"; shot 11-book 2
    diag "scroll?to=concepts"; shot 12-book-concepts
    diag "scroll?to=chapters"; shot 13-book-chapters
    diag "progress?index=0"; diag "scroll?to=top"; shot 14-book-running
    diag "progress?index=0&on=0"
    diag "open?kind=retention&index=0"; shot 15-retention 3
    diag "scroll?to=modes"; shot 16-retention-picture 2
    diag "open?kind=ask&index=0"; shot 17-ask 2
    diag "sheet?name=run"; shot 18-run-sheet 2; diag dismiss 1
    diag "sheet?name=situation"; shot 19-new-situation 2; diag dismiss 1
    diag "tab?name=situations"; shot 20-situations
    diag "open?kind=situation&index=0"; shot 21-plan 2
    diag "scroll?to=moves"; shot 22-plan-moves
    diag "open?kind=situation&index=1"; shot 23-plan-review 2
    diag "open?kind=situation&index=2"; shot 23b-wrong-book 2; diag "scroll?to=books"; shot 23c-better-books 1.5
    diag "open?kind=situation&index=3"; diag "scroll?to=books"; shot 23d-better-books-ask 2
    diag "sheet?name=another&s=2"; shot 23e-another-book 2; diag dismiss 1
    diag "open?kind=cue&index=0"; shot 24-cue-card 2; diag dismiss 1
    diag "sheet?name=outcome"; shot 25-outcome 2; diag dismiss 1
    diag "sheet?name=enforce"; shot 26-enforce-sheet 2; diag dismiss 1
    diag "sheet?name=remind"; shot 27-remind 2; diag dismiss 1
    diag "tab?name=enforce"; shot 28-enforce
    diag "open?kind=reader&index=0&page=2&quote=$(enc 'Count to five before you answer any offer, and let the first breath belong to them.')"; shot 30-reader-quote 2.5; diag dismiss 1
    diag "turn?how=turn"; diag "open?kind=reader&index=0&page=6"; shot 31-reader-turn 1; shot 31b-reader-alone 3.5; diag dismiss 1; diag "turn?how="
    diag "sheet?name=looks"; shot 32-looks 2; diag dismiss 1
    diag "open?kind=test&index=0"; shot 33-test 2; diag dismiss 1
    diag "tab?name=me"; shot 34-me; diag "scroll?to=models"; shot 35-me-models; diag "scroll?to=move"; shot 36-me-move
    diag icons; shot 37-icons 2; diag close 1
    diag "tab?name=library"
fi

if part themes; then
    echo "== eight themes"
    diag "open?kind=book&index=0" 1
    for th in oled kindle paper sepia sage slate ember night; do
        diag "theme?id=$th" 1
        diag "tab?name=library"; shot "40-$th-library" 1.5
        diag "open?kind=book&index=0"; shot "41-$th-book" 1.5
        diag "open?kind=reader&index=0&page=3"; shot "42-$th-reader" "$([ "$th" = kindle ] && echo 4.5 || echo 2)"; diag dismiss 1
    done
    diag "theme?id=kindle"; diag "open?kind=retention&index=0"; shot 43-kindle-retention 2.5
    diag "theme?id=oled"; diag "open?kind=situation&index=0"; shot 44-oled-plan 2; diag icons; shot 45-oled-icons 2; diag close 1
    diag "theme?id=kindle"; diag icons; shot 46-kindle-icons 2; diag close 1
    diag "theme?id=night"
fi

if part books; then
    echo "== books of many kinds"
    mkdir -p "$OUT/samples"
    python3 tests/make_samples.py "$OUT/samples" && xcrun swift tests/make_pdfs.swift "$OUT/samples" 2>&1 | tail -3
    ( cd "$OUT/samples" && for f in docx doc odt rtf webarchive; do textutil -convert $f book.html -output "book.$f" 2>&1 | head -2; done )
    ls "$OUT/samples"
    n=0
    for f in "$OUT/samples"/*; do
        b="$(basename "$f")"
        case "$b" in *.html|locked*) continue ;; esac
        cp "$f" "$DATA/Library/Caches/$b"
        n=$((n + 1)); mark
        diag "import?file=$b"
        waitlog "import done|import failed" 120
        diag "book?index=0"
        echo "$b: $(tail -n "+$((MARK + 1))" "$LOG" | grep -E "import failed|book 0|book title" | cut -c22-330 | tr '\n' ' ')"
    done
    shot 50-library-imported
    echo "== a locked PDF"
    cp "$OUT/samples/locked.pdf" "$DATA/Library/Caches/locked.pdf"
    mark; diag "import?file=locked.pdf"; waitlog "import done|import failed" 60; expect "import failed"; shot 51-locked 1.5
    echo "== photographed pages"
    mark; diag "scan?n=2"; waitlog "import done|import failed" 240; diag "book?index=0"; expect "book 0"
    diag "open?kind=reader&index=0&page=1"; shot 52-scan-reader 2.5; diag dismiss 1
fi

if part requests; then
    echo "== the request paths, against the stand-in"
    PORT=18765
    python3 tests/mock_api.py "$PORT" > "$OUT/mock.log" 2>&1 &
    MOCK=$!
    for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/health" && break; sleep 0.1; done
    diag "demo?tab=library"
    diag "base?url=$(enc "http://127.0.0.1:$PORT")"
    diag "setkey?value=sk-ant-test-0000-ok"
    mark; diag checkkey; waitlog "checkkey" 20; expect checkkey
    echo "-- a whole analysis with a situation and the pictures"
    mark
    diag "analyse?index=1&situation=$(enc 'I ask for a raise on Friday and talk too much when it goes quiet.')"
    diag "open?kind=book&index=1"; shot 60-running 1
    waitlog "job done|job failed" 240; expect "job done"
    diag "book?index=1"; diag "plan?index=0"; diag state
    expect "book 1"; expect "plan 0"
    shot 61-analysed 2
    diag "open?kind=retention&index=1"; diag "scroll?to=modes"; shot 62-drawn 3
    echo "-- what happened"
    mark; diag "review?index=0"; waitlog "job done|job failed" 90; expect "job done"; diag "plan?index=0"; expect "plan 0"
    echo "-- the wrong book: three better ones, with the plan and for a plan that has none"
    mark; diag "analyse?index=1&retention=0&situation=$(enc 'I want to learn to swim at forty.')"; waitlog "job done|job failed" 240; expect "job done"; diag "plan?index=0"; expect "plan 0"
    diag "open?kind=situation&index=0"; diag "scroll?to=books"; shot 62b-better-books 2
    mark; diag "books?index=5"; waitlog "books suggested|books failed" 60; expect "books "; diag "plan?index=5"; expect "plan 5"
    echo "-- a question"
    mark; diag "open?kind=ask&index=1"; diag "ask?index=1&text=$(enc 'When should I stay silent?')"; waitlog "asked:|ask failed" 60; expect "asked:|ask failed"; shot 63-answer 1.5
    echo "-- servers that push back"
    for s in ramp keyheader busy misfit streamerror nofallback notitles; do
        diag "setkey?value=sk-ant-test-0000-$s"
        mark; diag "analyse?index=2&retention=0"; waitlog "job done|job failed" 90; echo "$s: $(tail -n "+$((MARK + 1))" "$LOG" | grep -E "job (done|failed)" | tail -1 | cut -c22-200)"
    done
    echo "-- a refused key, a refusal, an answer cut off"
    for s in bad refuse cutoff; do
        diag "setkey?value=sk-ant-test-0000-$s"
        mark; diag "analyse?index=2&retention=0"; waitlog "job done|job failed" 90; echo "$s: $(tail -n "+$((MARK + 1))" "$LOG" | grep -E "job (done|failed)" | tail -1 | cut -c22-260)"
        [ "$s" = bad ] && { diag "open?kind=book&index=2"; shot 64-refused-key 1.5; }
        diag stop
    done
    echo "-- move between phones"
    mark; diag pack; waitlog "pack " 60; expect "pack "
    kill $MOCK 2>/dev/null
fi

if part picker; then
    # Last, because it installs the app afresh. (The refusal that a shared certificate brings can't be made here: a
    # simulator doesn't start an app whose signature names another app ID. This shows that the chooser works.)
    mkdir -p "$OUT/samples"
    python3 tests/make_samples.py "$OUT/samples" > /dev/null
    STORE="$(xcrun simctl get_app_container "$DEV" com.apple.DocumentsApp groups 2>/dev/null | awk -F'\t' '/FileProvider.LocalStorage/ {print $NF}')"
    [ -d "$STORE" ] || echo "no folder On My iPhone: $(xcrun simctl get_app_container "$DEV" com.apple.DocumentsApp groups 2>&1 | head -5)"
    mkdir -p "$STORE/File Provider Storage"
    cp "$OUT/samples/harbour.epub" "$STORE/File Provider Storage/Tapped Book.epub"
    echo "== upload with a finger"
    xcrun simctl terminate "$DEV" "$BID" 2>/dev/null
    xcrun simctl uninstall "$DEV" "$BID"
    xcrun simctl install "$DEV" "$APP"
    DATA="$(xcrun simctl get_app_container "$DEV" "$BID" data)"
    LOG="$DATA/Library/Caches/en-diag.log"
    CMD="$DATA/Library/Caches/en-diag-cmd"
    mkdir -p "$DATA/Library/Caches"
    touch "$DATA/Library/Caches/en-diag"
    launch
    finger() {  # one test of tests/ui, its steps and its pictures
        rm -rf "$OUT/ui.xcresult" "$OUT/ui-shots"
        xcodebuild test -project tests/ui/UITests.xcodeproj -scheme UITests -destination "id=$DEV" -derivedDataPath "$OUT/ui" \
            -only-testing:"UITests/UITests/$1" -resultBundlePath "$OUT/ui.xcresult" CODE_SIGNING_ALLOWED=NO > "$OUT/ui-$1.log" 2>&1
        echo "$1: exit $?"
        grep -E "^ *STEP|error:|^ *no |Test Case.*(passed|failed)" "$OUT/ui-$1.log" | cut -c1-200 | head -20
        xcrun xcresulttool export attachments --path "$OUT/ui.xcresult" --output-path "$OUT/ui-shots" > /dev/null 2>&1
        python3 - "$OUT/ui-shots" "$SHOTS" <<'PY'
import json, pathlib, re, shutil, sys
src, shots = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
listing = src / "manifest.json"
for test in json.loads(listing.read_text()) if listing.exists() else []:
    for a in test.get("attachments", []):
        name = re.sub(r"_\d+_[0-9A-Fa-f-]{36}.*$|\.\w+$", "", a.get("suggestedHumanReadableName", "picture"))
        shutil.copy(src / a["exportedFileName"], shots / ("70-" + re.sub(r"[^A-Za-z0-9]+", "-", name) + ".png"))
PY
    }
    finger testUpload
    grep -E "files|import" "$LOG" | cut -c22-220
    echo "== better books with a finger, against the stand-in"
    PORT=18767
    python3 tests/mock_api.py "$PORT" > "$OUT/mock-finger.log" 2>&1 &
    MOCK=$!
    for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/health" && break; sleep 0.1; done
    launch
    diag "demo?tab=situations"
    diag "base?url=$(enc "http://127.0.0.1:$PORT")"
    diag "setkey?value=sk-ant-test-0000-ok"
    diag "open?kind=situation&index=3"
    mark; finger testBetterBooks; expect "books suggested|books failed"
    echo "== the situation with another book: one from the library, one that is uploaded"
    diag dismiss 1; diag "open?kind=situation&index=2"
    mark; finger testAnotherBook; waitlog "job done|job failed" 120; expect "job done|job failed"; diag state; expect state
    diag dismiss 1; diag "open?kind=situation&index=3"
    mark; finger testAnotherUpload; expect "situation carried"; diag state; expect state
    # A picture with a page of text on it, as if photographed.
    diag dismiss 1; diag "demo?tab=situations"; diag "open?kind=reader&index=0&page=1"; sleep 2
    xcrun simctl io "$DEV" screenshot "$OUT/page.png" > /dev/null 2>&1
    xcrun simctl addmedia "$DEV" "$OUT/page.png" || echo "the picture did not go into Photos"
    diag dismiss 1; diag "open?kind=situation&index=2"
    mark; finger testAnotherPhoto; expect "situation carried"; expect "import"; diag state; expect state
    kill $MOCK 2>/dev/null
fi

diag machine
cp "$LOG" "$OUT/en-diag.log"
grep -E "CRASH|memory warning" "$LOG" && echo "THE APP CRASHED OR RAN OUT OF MEMORY"
find ~/Library/Logs/DiagnosticReports -name "Enforcement*" -newer "$OUT/device.txt" -exec cp {} "$OUT/crashes/" \; 2>/dev/null
xcrun simctl spawn "$DEV" launchctl list 2>/dev/null | grep -c "$BID" | sed 's/^/app still running: /'
ls "$SHOTS" | wc -l | sed 's/^/pictures: /'
