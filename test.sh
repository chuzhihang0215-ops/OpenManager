#!/usr/bin/env bash
set -u
PKG=com.y.om; MAIN=$PKG/me.zhanghai.android.files.filelist.FileListActivity
SDB=$PKG/me.zhanghai.android.files.appmanager.settingsdb.SettingsDatabaseActivity
mkdir -p out; FAILED=0
pass() { echo "PASS  $*"; }; fail() { echo "FAIL  $*"; FAILED=1; }
shot() { adb exec-out screencap -p > "out/$1.png"; }
ui() { adb shell "rm -f /data/local/tmp/ui.xml; for i in 1 2 3; do uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; [ -s /data/local/tmp/ui.xml ] && break; done"; adb shell cat /data/local/tmp/ui.xml 2>/dev/null; }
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
adb install -r shizuku.apk && adb install -r -t apks/app-debug.apk || fail install
adb shell settings put global hide_error_dialogs 1
for p in READ_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE POST_NOTIFICATIONS; do adb shell pm grant $PKG android.permission.$p >/dev/null 2>&1; done
adb shell appops set $PKG MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1
adb shell mkdir -p /sdcard/om_inst; adb push sample.apk /sdcard/om_inst/ >/dev/null
adb shell cp /system/xbin/su /data/local/tmp/realsu; adb shell setenforce 0; adb push su /data/local/tmp/omsu >/dev/null
cat > root.sh <<'R'
[ -f /system/xbin/su ] && cmp -s /system/xbin/su /data/local/tmp/omsu && exit 0
mount -t tmpfs -o mode=755 tmpfs /system/xbin && cp /data/local/tmp/omsu /system/xbin/su && chmod 755 /system/xbin/su
R
adb push root.sh /data/local/tmp/root.sh >/dev/null
adb shell sh /data/local/tmp/root.sh
adb shell 'for p in 1 $(pidof zygote64) $(pidof zygote); do nsenter -t $p -m -- /system/bin/sh /data/local/tmp/root.sh; done'
adb shell '/system/xbin/su --daemon >/data/local/tmp/su.log 2>&1 </dev/null &'; sleep 2
adb shell 'su -c id' | grep -q uid=0 || { fail "the test su does not work"; exit 1; }


# try <name> <expected>: opens the APK, taps Install and says which way it went, by the copy each one makes.
try() {
    adb shell pm uninstall lol.om.sample >/dev/null 2>&1
    adb shell am force-stop $PKG; sleep 1
    : > ways.txt; timeout 60 adb shell "while :; do ls /data/local/tmp | grep _install_; sleep 0.05; done" > ways.txt 2>/dev/null &
    local watcher=$!
    adb shell am start -W -n $MAIN -a android.intent.action.VIEW --es $PKG.extra.PATH_URI file:///storage/emulated/0/om_inst >/dev/null 2>&1; sleep 7; quiet
    tap sample.apk; sleep 5; shot "$1_dialog"; tap Install; sleep 9; shot "$1_after"
    kill $watcher 2>/dev/null; wait $watcher 2>/dev/null; local ways; ways=$(tr -d '\r' < ways.txt | sed 's/om_\([a-z]*\)_install.*/\1/' | sort -u | tr '\n' ' ')
    local there=no; adb shell pm list packages lol.om.sample | grep -q sample && there=yes
    [ "$ways" = "$2" ] && { [ "$there" = yes ] || [ -z "$2" ]; } && pass "$1: installed with ${2:-the system}" || fail "$1: went by '$ways', installed $there: $(texts | cut -c1-300)"
}
echo "=== Only root ==="
try only_root "root "
echo "=== Shizuku and root ==="
adb shell pm grant $PKG moe.shizuku.manager.permission.API_V23 && echo "      permission granted"
lib=$(adb shell pm path moe.shizuku.privileged.api | tr -d '\r' | sed -n 's/^package:\(.*\)\/base.apk/\1/p')
adb shell "/data/local/tmp/realsu 2000 $lib/lib/x86_64/libshizuku.so" 2>&1 | tail -4 | sed 's/^/      /'; sleep 4
adb shell ps -A | grep shizuku | sed 's/^/      /'
try both "shizuku "
echo "=== Both, with only Use root turned on in Settings ==="
adb shell am force-stop $PKG; f=/data/data/$PKG/shared_prefs/${PKG}_preferences.xml
adb shell "sed 's#</map>#<boolean name=\"key_use_root_install\" value=\"true\" /></map>#' $f > /data/local/tmp/p.xml && cat /data/local/tmp/p.xml > $f"; adb shell grep -c key_use_root_install $f
try prefers_root "root "
echo "=== Python ==="
printf 'with open("/sdcard/om_inst/out.txt", "w") as f:\n    f.write("PY " + str(6 * 7))\nwith open("/sdcard/om_inst/out.txt") as f:\n    print(f.read())\n' > hello.py; adb push hello.py /sdcard/om_inst/ >/dev/null
py=$(adb shell 'pm path com.y.om' | tr -d '\r' | sed -n 's/^package:\(.*\)\/base.apk/\1/p')/lib/x86_64/libom_py.so
adb shell "n=0; for i in \$(seq 1 300); do [ \"\$($py /sdcard/om_inst/hello.py 2>&1)\" = 'PY 42' ] || n=\$((n+1)); done; echo \$n" > py.txt; echo "      failures of 300: $(cat py.txt)"
[ "$(tr -d '\r\n' < py.txt)" = 0 ] && pass "300 runs of a script that writes a text file" || fail "Python: $(adb shell $py /sdcard/om_inst/hello.py 2>&1 | head -3)"
adb shell rm -rf /sdcard/om_inst
adb logcat -d > out/log.txt; adb logcat -d -b crash > out/crash.txt; grep -A12 "Process: $PKG" out/crash.txt && fail "the app crashed"
[ $FAILED = 0 ] && echo "RESULT: ALL PASSED" || { echo "RESULT: FAILED"; exit 1; }
