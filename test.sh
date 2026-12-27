#!/usr/bin/env bash
set -u
PKG=com.y.om; MAIN=$PKG/me.zhanghai.android.files.filelist.FileListActivity
SDB=$PKG/me.zhanghai.android.files.appmanager.settingsdb.SettingsDatabaseActivity
mkdir -p out; FAILED=0
pass() { echo "PASS  $*"; }; fail() { echo "FAIL  $*"; FAILED=1; }
shot() { adb exec-out screencap -p > "out/$1.png"; }
ui() { adb shell uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; adb shell cat /data/local/tmp/ui.xml 2>/dev/null; }
# The launcher of a slow emulator hangs and its dialog covers the app: closed, as a person would.
quiet() {
    for _ in 1 2 3; do
        local p; p=$(ui | python3 -c '
import re, sys
s = sys.stdin.read()
if "responding" in s:
    m = re.search(r"text=\"Close app\"[^>]*bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", s)
    if m: a, b, c, d = map(int, m.groups()); print((a + c) // 2, (b + d) // 2)
')
        [ -n "$p" ] || return 0
        adb shell input tap $p; sleep 2
    done
}
texts() { ui | grep -o ' text="[^"]*"' | cut -d'"' -f2 | grep . | tr '\n' '|'; }
tap() { local p; p=$(ui | python3 -c '
import re,sys
for n in re.findall(r"<node [^>]*>", sys.stdin.read()):
    if re.search(r" text=\"(?:%s)\"" % sys.argv[1], n, re.I):
        a,b,c,d=map(int,re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"",n).groups()); print((a+c)//2,(b+d)//2); break
' "$1"); [ -n "$p" ] && adb shell input tap $p && sleep 1.5; }
adb root; adb wait-for-device; sleep 3
adb install -r -t apks/app-debug.apk || fail install
adb shell settings put global hide_error_dialogs 1
for p in READ_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE POST_NOTIFICATIONS; do adb shell pm grant $PKG android.permission.$p >/dev/null 2>&1; done
adb shell appops set $PKG MANAGE_EXTERNAL_STORAGE allow
bash split-e2e.sh out/split || FAILED=1

echo "=== Settings database without root ==="
open_db() { adb shell am force-stop $PKG; sleep 1; adb logcat -c; adb shell am start -W -n $MAIN --es SHOW_DEMO_DIALOG settings_database "$@" >/dev/null 2>&1; sleep 7; quiet; }
open_db; shot sdb_readonly; t=$(texts)
case "$t" in *"Read only"*) pass "without root: read only, and it says why" ;; *) fail "without root: $t" ;; esac
echo "      $(echo "$t" | cut -c1-400)"

echo "=== With root ==="
adb shell setenforce 0; adb push su /data/local/tmp/omsu >/dev/null
cat > root.sh <<'R'
[ -f /system/xbin/su ] && cmp -s /system/xbin/su /data/local/tmp/omsu && exit 0
mount -t tmpfs -o mode=755 tmpfs /system/xbin && cp /data/local/tmp/omsu /system/xbin/su && chmod 755 /system/xbin/su
R
adb push root.sh /data/local/tmp/root.sh >/dev/null
adb shell sh /data/local/tmp/root.sh
adb shell 'for p in 1 $(pidof zygote64) $(pidof zygote); do nsenter -t $p -m -- /system/bin/sh /data/local/tmp/root.sh; done'
adb shell '/system/xbin/su --daemon >/data/local/tmp/su.log 2>&1 </dev/null &'; sleep 2
adb shell 'su -c id' | grep -q uid=0 || { fail "the test su does not work"; exit 1; }
open_db; tap "request root"; sleep 4; shot sdb_root; t=$(texts)
case "$t" in *"Read only"*) fail "with root it is still read only: $t" ;; *) pass "with root it can be changed" ;; esac
db() { # db <extra> <value>: the line that the change leaves in the log
    local b; adb shell am force-stop $PKG; sleep 1; b=$(adb logcat -d -s OMSettingsDb | grep -c "write ")
    adb shell "am start -n $MAIN --es SHOW_DEMO_DIALOG settings_database --es DEMO_SDB_TAB '$3' --es $1 '$2'" >/dev/null 2>&1
    for _ in $(seq 1 30); do [ "$(adb logcat -d -s OMSettingsDb | grep -c "write ")" -gt "$b" ] && break; sleep 0.5; done
    adb logcat -d -s OMSettingsDb | grep "write " | tail -1 | sed 's/.*write //' | tr -d '\r'
}
get() { adb shell settings get $1 $2 | tr -d '\r'; }
before=$(get system screen_off_timeout)
l=$(db DEMO_SDB_SET system/screen_off_timeout=123000 system); echo "      $l"
[ "$(get system screen_off_timeout)" = 123000 ] && pass "a system setting changes ($before -> 123000)" || fail "system: $l"
l=$(db DEMO_SDB_SET "secure/om_test=it is \$(id) \`id\` ; a=b  ñ" secure); echo "      $l"
[ "$(get secure om_test)" = 'it is $(id) `id` ; a=b  ñ' ] && pass "a new setting with symbols of the shell is written as it is" || fail "secure: $(get secure om_test) · $l"
l=$(db DEMO_SDB_SET "global/om_multi=x" global); adb shell "settings put global om_multi 'one
two=2 three
four'"
adb shell am force-stop $PKG; sleep 1
adb shell am start -n $MAIN --es SHOW_DEMO_DIALOG settings_database --es DEMO_SDB_TAB changed >/dev/null 2>&1; sleep 7; quiet; shot sdb_changed; t=$(texts)
echo "      changed: $t"
case "$t" in *screen_off_timeout*) [[ $t == *om_test* && $t == *"$before"* ]] && pass "Changed lists them with the value before" || fail "changed: $t" ;; *) fail "changed: $t" ;; esac
l=$(db DEMO_SDB_RESTORE system/screen_off_timeout system); echo "      $l"
[ "$(get system screen_off_timeout)" = "$before" ] && [[ $l == *original=false* ]] && pass "restored to $before" || fail "restore: $l"
l=$(db DEMO_SDB_RESTORE secure/om_test secure); echo "      $l"
adb shell settings list secure | grep -q om_test && fail "om_test is still there" || pass "restoring a setting that did not exist deletes it"
# By hand: search, tap, type and save.
adb shell am force-stop $PKG; sleep 1
adb shell am start -n $MAIN --es SHOW_DEMO_DIALOG settings_database --es DEMO_SDB_TAB system --es DEMO_SDB_QUERY timeout >/dev/null 2>&1; sleep 7; quiet
shot sdb_search; tap screen_off_timeout; tap "i understand"; shot sdb_edit
adb shell input keyevent KEYCODE_MOVE_END; for _ in 1 2 3 4 5 6 7 8 9 10; do adb shell input keyevent KEYCODE_DEL; done
adb shell input text 45000; sleep 1; shot sdb_typed; tap "save"; sleep 3; shot sdb_saved
[ "$(get system screen_off_timeout)" = 45000 ] && pass "typed by hand: search, tap, 45000, Save" || fail "by hand: $(get system screen_off_timeout) · $(texts)"
adb logcat -d -b crash > out/crash.txt; grep -A12 "Process: $PKG" out/crash.txt && fail "the app crashed"
[ $FAILED = 0 ] && echo "RESULT: ALL PASSED" || { echo "RESULT: FAILED"; exit 1; }
