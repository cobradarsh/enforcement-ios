#!/bin/bash
# On a build machine (.github/workflows/live.yml): checks every new commit on main with that commit's own
# tools/live_step.sh and publishes what it left in out/ as the only commit of the branch log-<machine>.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
MACHINE="${MACHINE:-mac}"
END=$((SECONDS + ${MINUTES:-60} * 60))
git config user.name "build machine"
git config user.email "actions@users.noreply.github.com"
publish() { # files in out/ -> branch log-<machine>
    local dir="$RUNNER_TEMP/log"
    rm -rf "$dir" && mkdir -p "$dir" && cp -R out/. "$dir/"
    (cd "$dir" && git init -q -b log && git config user.name "build machine" && git config user.email "actions@users.noreply.github.com" &&
        git add -A && git commit -qm "$1" && git push -qf "https://x-access-token:$TOKEN@github.com/$GITHUB_REPOSITORY.git" "log:log-$MACHINE")
}
TOKEN="$(git config --get http.https://github.com/.extraheader | sed 's/.*basic //' | base64 -d | cut -d: -f2)"
export -f publish
export TOKEN ROOT MACHINE
LAST=""
while [ $SECONDS -lt $END ]; do
    git fetch -q origin main 2>/dev/null || { sleep 5; continue; }
    NOW="$(git rev-parse origin/main)"
    if [ "$NOW" != "$LAST" ]; then
        LAST="$NOW"
        git checkout -qf --detach origin/main
        rm -rf out && mkdir -p out
        echo "commit $NOW" > out/live.txt
        bash tools/live_step.sh >> out/live.txt 2>&1
        echo "finished ($?) $(date -u +%H:%M:%S)" >> out/live.txt
        publish "$NOW" || echo "could not publish"
        tail -5 out/live.txt
    fi
    sleep 4
done
