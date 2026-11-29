#!/bin/bash
# Fixture tests for device-watch.py. Uses a temp STATE_DIR; never posts to Gotify.
cd "$(dirname "$0")" || exit 1
export DRY_RUN=1 DRY_RUN_STATE=1 NO_SWEEP=1 SELF_MAC=70:32:17:a6:aa:d1
T=$(mktemp -d); export STATE_DIR=$T
SELF=$'70:32:17:a6:aa:d1\t5GHz\t390\t-60\t192.168.220.100'
pass=0; fail=0
run() { # name fixture-lines...
  local f=$T/fx; printf '%s\n' "$@" > "$f"; CLIENTS_FILE=$f timeout 40 ${WATCH:-./device-watch.sh} 2>"$T/err" >"$T/out"; }
alerts() { grep -c "^=== NOTIFY priority=8" "$T/out"; }
notes()  { grep -c "^=== NOTIFY priority=2" "$T/out"; }
check()  { if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1 (got '$2', want '$3')"; fail=$((fail+1)); fi; }
reset()  { rm -f $T/state.json $T/present-unknown.txt $T/device-watch.log; }

reset
run "$SELF" $'be:5e:e4:a2:2f:d1\t5GHz\t866\t-49\t192.168.220.251'
check "a known device, registered MAC: no alert" "$(alerts)/$(notes)" "0/0"

reset
run "$SELF" $'3a:11:22:33:44:55\t5GHz\t866\t-49\t192.168.220.251'
check "b S25 new random MAC, known IP: priority-2 note only" "$(alerts)/$(notes)" "0/1"
run "$SELF" $'3a:11:22:33:44:55\t5GHz\t866\t-49\t192.168.220.251'
check "b2 same new MAC next poll: note not repeated" "$(alerts)/$(notes)" "0/0"

reset
run "$SELF" $'6a:aa:bb:cc:dd:ee\t5GHz\t433\t-60\t192.168.220.150'
check "c stranger with IP .150: rich alert" "$(alerts)/$(notes)" "1/0"
echo "---- sample alert body:"; cat "$T/out"; echo "----"

reset
run "$SELF" $'6a:aa:bb:cc:dd:ee\t5GHz\t433\t-60\t'
check "d1 stranger, empty IP, run 1: no alert" "$(alerts)" "0"
run "$SELF" $'6a:aa:bb:cc:dd:ee\t5GHz\t433\t-60\t'
check "d2 stranger, empty IP, run 2: alert" "$(alerts)" "1"

reset
run "$SELF" $'6a:aa:bb:cc:dd:ee\t5GHz\t433\t-60\t192.168.220.150'
before=$(md5sum < $T/state.json)
run $'aa:aa:aa:aa:aa:aa\t5GHz\t10\t-60\t192.168.220.77'   # poll without own MAC
check "e own MAC missing: skipped, no alert" "$(alerts)" "0"
check "e2 own MAC missing: state untouched" "$(md5sum < $T/state.json)" "$before"

reset
M=$'6a:aa:bb:cc:dd:ee\t5GHz\t433\t-60\t192.168.220.150'
run "$SELF" "$M"; a1=$(alerts)
run "$SELF"; run "$SELF"                      # absent 2 polls
run "$SELF" "$M"; a2=$(alerts)                # returns inside window
check "f unknown vanishes 2 polls then returns: alert once, no re-alert" "$a1/$a2" "1/0"

reset
run "$SELF" $'6a:aa:bb:cc:dd:ee\t5GHz\t1\t-93\t192.168.220.150'
check "g ghost entry (rate 1, -93 dBm): ignored" "$(alerts)" "0"

reset
M=$'6a:aa:bb:cc:dd:ee\t5GHz\t433\t-60\t192.168.220.150'
run "$SELF" "$M"; a1=$(alerts)
run "$SELF"; run "$SELF"; run "$SELF"; run "$SELF"   # gone long enough to leave 'present'
run "$SELF" "$M"; a2=$(alerts)                         # returns, but inside 24h cooldown
check "h same MAC again within 24h: suppressed" "$a1/$a2" "1/0"
run "$SELF"; run "$SELF"; run "$SELF"; run "$SELF"   # leaves present again
NOW=$(( $(date +%s) + 90000 )) run "$SELF" "$M"
check "h2 after 25h: alerts again" "$(alerts)" "1"

echo; echo "passed=$pass failed=$fail"; rm -rf "$T"
