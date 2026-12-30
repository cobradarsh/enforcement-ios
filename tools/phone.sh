#!/bin/bash
# Drives Enforcement on the jailbroken iPhone over SSH (host alias "iphone-root", TrollStore installed).
#
#   phone.sh install <Enforcement.ipa>   copy the IPA over and install it with TrollStore's helper
#   phone.sh container              print the app's data container
#   phone.sh enable | disable       create / remove the marker file that turns the test hooks on
#   phone.sh launch | quit          open the app / close it (leaves the demo data)
#   phone.sh diag <command?query>   run a test hook, e.g. `diag state` (the phone must be unlocked)
#   phone.sh log [n]                last n lines of the hook log (default 40)
#   phone.sh snap <name> [wait]     picture of the app window, copied to ./shots/<name>.png
#
# The hooks never print the owner's own pictures, notes or key: `state` gives counts, and `demo` shows invented
# data without touching what is saved (quit the app to leave it).
set -u
SSHIN="${ENFORCEMENT_SSH:-ssh -o BatchMode=yes -o ConnectTimeout=12 -o ServerAliveInterval=15 ${ENFORCEMENT_PHONE:-iphone-root}}"
SSH="$SSHIN -n"   # no stdin: a waiting ssh must not hang on an open pipe
BID=com.cobradarsh.enforcement
ROOT="${ENFORCEMENT_ROOT-/rootfs}"    # the real file system, as a RootHide shell sees it; "" on other jailbreaks
OUT="${ENFORCEMENT_SHOTS:-./shots}"
META=.com.apple.mobile_container_manager.metadata.plist

container() {
    # ENFORCEMENT_CONTAINER (set by phone_pass.sh) saves the slow search through every app's data folder.
    if [ -n "${ENFORCEMENT_CONTAINER:-}" ]; then echo "$ENFORCEMENT_CONTAINER"; return; fi
    $SSH "for f in $ROOT/var/mobile/Containers/Data/Application/*/$META; do \
            if grep -q -a '$BID' \"\$f\"; then dirname \"\$f\"; break; fi; done"
}

case "${1:-}" in
    install)
        [ -f "${2:-}" ] || { echo "usage: phone.sh install <Enforcement.ipa>"; exit 2; }
        $SSHIN "cat > $ROOT/var/tmp/Enforcement.ipa" < "$2" || exit 1
        # TrollStore's helper is not a jailbreak binary, so it gets the path as the real file system has it.
        $SSH "HELPER=\$(ls -d $ROOT/var/containers/Bundle/Application/*/TrollStore.app/trollstorehelper | head -1); \
              \"\$HELPER\" install /var/tmp/Enforcement.ipa 2>&1 | tail -3; echo helper-exit=\$?; \
              rm -f $ROOT/var/tmp/Enforcement.ipa; ls -d $ROOT/var/containers/Bundle/Application/*/Enforcement.app"
        ;;
    container) container ;;
    enable)
        C="$(container)"; [ -n "$C" ] || { echo "no data container yet: open the app once first"; exit 1; }
        $SSH "mkdir -p '$C/Library/Caches' && touch '$C/Library/Caches/en-diag' && chown mobile:mobile '$C/Library/Caches/en-diag' && ls '$C/Library/Caches/'"
        ;;
    disable)
        C="$(container)"; [ -n "$C" ] || exit 1
        $SSH "cd '$C/Library/Caches' && rm -f en-diag en-diag.log en-diag-cmd && find . -maxdepth 1 -name 'en-snap-*.png' -delete; ls"
        ;;
    launch) $SSH "uiopen 'enforcement://'; echo uiopen-exit=\$?" ;;
    quit) $SSH "killall -9 Enforcement 2>/dev/null; echo quit" ;;
    diag) $SSH "uiopen 'enforcement://_diag/$2'; echo uiopen-exit=\$?" ;;
    log) C="$(container)"; $SSH "tail -n ${2:-40} '$C/Library/Caches/en-diag.log' 2>/dev/null" ;;
    snap)
        C="$(container)"; mkdir -p "$OUT"
        $SSH "rm -f '$C/Library/Caches/en-snap-$2.png'; uiopen 'enforcement://_diag/snapshot?name=$2'" >/dev/null
        sleep "${3:-3}"
        $SSH "cat '$C/Library/Caches/en-snap-$2.png'" > "$OUT/$2.png" && $SSH "rm -f '$C/Library/Caches/en-snap-$2.png'"
        ls -la "$OUT/$2.png"
        ;;
    *) sed -n '2,14p' "$0"; exit 2 ;;
esac
