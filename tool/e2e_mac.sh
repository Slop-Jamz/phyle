#!/bin/bash
# Opens the shipped Mac app, then transfers a file each way between a web
# browser and Phyle's own code, inside the same sandbox as the shipped app.
# Expects Phyle-macos.zip, peer.zip and settings.zip (see .github/workflows/mac-build.yml).
set -e
sw_vers -productVersion; uname -m
mkdir -p shots app peer
ditto -x -k Phyle-macos.zip app; ditto -x -k peer.zip peer
codesign --verify --deep --strict app/Phyle.app

open -n app/Phyle.app; sleep 15
pid=$(pgrep -f app/Phyle.app/Contents/MacOS/Phyle) || { echo "FAIL the app closed by itself"; cat ~/Library/Logs/DiagnosticReports/Phyle* 2>/dev/null | head -80; exit 1; }
screencapture -x shots/app.png || true
echo "PASS the app opens and stays open"
kill "$pid"; sleep 2

here=$(dirname "$0"); saved=~/Downloads/Phyle/photo.jpg; failed=0
rm -f "$saved"; head -c 20000000 /dev/urandom > photo.jpg
transfer() { # name, mode, file for the browser, extra
  code="TEST-$((RANDOM % 9000 + 1000))"
  PEER_MODE=$2 PEER_CODE=$code PEER_PATH=$5 peer/Phyle.app/Contents/MacOS/Phyle > "shots/$2.log" 2>&1 & peer=$!
  sleep 6
  ~/pw/bin/python "$here/e2e_browser_lan.py" "$code" "$3" chromium $4 || true
  sleep 3; screencapture -x "shots/$2.png" || true
  kill $peer 2>/dev/null || true
  grep '^peer:' "shots/$2.log" | cut -c1-300 || tail -20 "shots/$2.log"
  if cmp photo.jpg "$6"; then echo "PASS $1"; else echo "FAIL $1"; failed=1; fi
}
transfer "browser -> Mac, saved in Downloads/Phyle" receive photo.jpg "" downloads "$saved"
if grep -q 'remembers the folder: true' shots/receive.log; then echo 'PASS a chosen folder can be used again'; else echo 'FAIL a chosen folder can be used again'; failed=1; fi
[ -e "$saved" ] || { mkdir -p ~/Downloads/Phyle; cp photo.jpg "$saved"; }
transfer "Mac -> browser" share got.jpg get "$saved" got.jpg
ditto -x -k settings.zip settings
settings/Phyle.app/Contents/MacOS/Phyle > shots/settings.log 2>&1 || true
grep -E '^(PASS|FAIL|settings:|#[0-9])' shots/settings.log || true
if grep -q '^FAIL' shots/settings.log || ! grep -q 'settings: finished' shots/settings.log; then failed=1; tail -20 shots/settings.log; fi
exit $failed
