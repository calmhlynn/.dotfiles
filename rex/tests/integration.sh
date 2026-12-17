#!/usr/bin/env bash
set -euo pipefail
umask 077
here=$(cd "$(dirname "$(realpath "$0")")/.." && pwd)
tmp=$(mktemp -d)
cd "$tmp"
export HOME=$tmp XDG_RUNTIME_DIR=$tmp XDG_CONFIG_HOME=$tmp/config XDG_STATE_HOME=$tmp/state XDG_DATA_HOME=$tmp/data
export REX_SERVER=unix://$tmp/rex-runtime/rex/server.sock REX_DAILY_DIR=$tmp
unset REX_SESSION REX_BLOCK REX_WINDOW REX_CLIENT
unset REX_CONFIG
export XDG_RUNTIME_DIR="$tmp/rex-runtime"
mkdir -p "$XDG_RUNTIME_DIR/rex"
mkdir -p "$XDG_CONFIG_HOME/rex"
ln -s "$here"/* "$XDG_CONFIG_HOME/rex/"
echo 'require("main")' >"$XDG_CONFIG_HOME/rex/init.lua"
rex server run --listen "$REX_SERVER" >server.log 2>&1 &
server=$!
cleanup() {
    kill "$server" 2>/dev/null || true
    wait "$server" || true
    pkill -f -- "--output $tmp/" || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
for i in {1..50}; do [[ -S rex-runtime/rex/server.sock ]] && break; sleep .1; done
[[ -S rex-runtime/rex/server.sock ]] || { cat server.log; exit 1; }
r() { rex --autostart=false -S "$REX_SERVER" "$@"; }
rex config check >check.log
test "$(rex --autostart=false keymap | grep -c "keys\.lua")" = 43
r config reload
r new --shell=none base -- /usr/bin/perl -e '$|=1; print qq(start); sleep 2; print qq(sensitive); sleep 30'
r do "$here/daily.lua" --all --fail-fast --for 7s mode=watch host=dev screens=perl interval=1 quiet=1 >watch.log 2>&1 &
watcher=$!
sleep .7
r new --shell=none --keep-open probe -- /bin/sh -c '
for state in idle working working blocked done; do
    printf "\033]7501;state=%s:app=demo\033\\" "$state"
    sleep .1
done'
r run -s base --shell=none --wait --keep-open -- /bin/false || test "$?" = 1
wait "$watcher" || { cat watch.log; exit 1; }
cat watch.log
r do "$here/daily.lua" hosts=dev,absent >digest
cat digest
grep -q '"working":1' digest
grep -q '"blocked":1' digest
grep -q '"done":1' digest
grep -q '"exit_code":1' digest
grep -q '"screen_changed":1' digest
grep -q 'absent' digest
! grep -q 'sensitive' dev-*.jsonl || exit 1
r do "$here/daily.lua" host=dev mode=timeline app=demo limit=1 >detail
grep -q '"omitted":2' detail
grep -q '"state":"done"' detail
r do daily_failures host=dev | grep '"exit_code":1'
r do daily_digest hosts=dev,absent | grep '"working":1'
r do daily_timeline host=dev app=demo limit=1 | grep '"omitted":2'
block=$(r block ls -s probe -q --short=false)
r do daily_inspect host=dev block="$block" | grep '"app":"demo"'
rex hosts add lab1 "$REX_SERVER"
rex hosts add lab2 "$REX_SERVER"
r actions >actions
test "$(grep -c '^daily_' actions)" = 7
grep -q '^agent_focus ' actions
seed() {
    local stamp
    stamp=$(date -d "$1" '+%F %T')
    printf '{"app":"%s","block":"block:seeded","state":"%s","time":"%s"%s}\n' \
        "$2" "$3" "${stamp#* }" "${4:-}" >>"seed-${stamp% *}.jsonl"
}
report=$(date -d '1 minute ago' +%F).md
report_at=$(date -d '1 minute ago' +%H:%M)
seed '25 hours ago' stale done
seed '23 hours ago' demo done ',"elapsed":90'
seed '3 minutes ago' demo done ',"elapsed":3600'
seed '2 minutes ago' demo child_exit ',"exit_code":3'
seed 'now' later done
r do "$here/daily.lua" mode=monitor hosts=seed report_at="$report_at" seconds=1
cat "$report"
grep -q '| demo |.*| 1h 1m | 2 | 1 | child_exit |' "$report"
grep -q 'demo: child_exit (exit 3)' "$report"
! grep -qE 'stale|later' "$report" || exit 1
for time in 24:00 9:60 noon; do
    ! r do daily_start hosts=lab1 report_at="$time" 2>error || exit 1
    grep -q 'report_at=HH:MM' error
done
r do daily_status | grep '"state":"stopped"'
start_monitor() {
    r do daily_start hosts=lab1,lab2 report_at=7:05 | grep '"report_at":"07:05"'
    sleep 1.2
    r do daily_status | grep '"next_report":"[0-9-]* 07:05".*"state":"running"'
    r do daily_start hosts=lab1 | grep '"state":"running"'
}
stop_monitor() {
    r do daily_stop | grep '"state":"stopping"'
    sleep 2
    r do daily_status | grep '"state":"stopped"'
}
start_monitor
r new --shell=none --keep-open sample -- /usr/bin/printf '\033]7501;state=done:app=example\033\\'
sleep .5
r do daily_digest hosts=lab1,lab2 app=example | grep '"events":2'
stop_monitor
start_monitor
stop_monitor
python3 "$here/tests/test_review.py"
echo PASS
