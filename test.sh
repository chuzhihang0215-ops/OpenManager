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
adb install -r -t apks/app-debug.apk || fail install
adb shell settings put global hide_error_dialogs 1
for p in READ_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE POST_NOTIFICATIONS; do adb shell pm grant $PKG android.permission.$p >/dev/null 2>&1; done
adb shell appops set $PKG MANAGE_EXTERNAL_STORAGE allow

echo "=== App activity without root ==="
watch() { adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $MAIN --es SHOW_DEMO_DIALOG app_watch --es DEMO_WATCH_PACKAGE "$1" ${2:+--ez DEMO_WATCH_START true} >/dev/null 2>&1; for _ in 1 2 3 4 5 6; do sleep 4; quiet; case "$(texts)" in *"App activity"*) break ;; esac; done; }
APP=com.android.settings
watch $APP; shot watch_intro; t=$(texts); case "$t" in *"Press Start"*) pass "it explains what it does" ;; *) fail "intro: $t" ;; esac
tap Start; sleep 5; shot watch_noroot; t=$(texts); case "$t" in *"It needs root"*) pass "without root it says so" ;; *) fail "no root: $t" ;; esac

echo "=== With root ==="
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

engine() { adb shell 'ps -A | grep -c libomkernel' | tr -d '\r'; }
probes() { adb shell 'cat /sys/kernel/tracing/kprobe_events /sys/kernel/debug/tracing/kprobe_events 2>/dev/null | grep -c aya_' | tr -d '\r'; }
# The clock is an app of its own user: nobody else is in its list.
CLOCK=$(adb shell pm list packages | tr -d '\r' | sed -n 's/^package:\(com.*deskclock\)$/\1/p' | head -1); echo "      clock: $CLOCK"
watch $CLOCK start; sleep 6; t=$(texts); echo "      $(echo "$t" | cut -c1-300)"
case "$t" in *Watching*) pass "with root it is watching" ;; *) fail "not watching: $t" ;; esac
[ "$(engine)" = 1 ] && pass "one engine is running" || fail "engines: $(engine)"
tap "Open app"; sleep 10; shot clock
# Back with the recents button twice, as a person does.
adb shell "input keyevent KEYCODE_APP_SWITCH; sleep 1.5; input keyevent KEYCODE_APP_SWITCH"; sleep 4; quiet; t=$(texts)
shot watch_all; echo "      all: $(echo "$t" | cut -c1-900)"
tap Files; sleep 2; shot watch_files; echo "      files: $(texts | cut -c1-600)"
tap Services; sleep 2; shot watch_services; t=$(texts); echo "      services: $(echo "$t" | cut -c1-900)"
case "$t" in *IActivityManager.*|*IPackageManager.*|*IActivityTaskManager.*|*IWindowSession.*|*IServiceManager.*) pass "its services have their names" ;; *) fail "no services" ;; esac
echo "$t" | grep -oE 'I[A-Za-z]+\.[a-z][A-Za-z]+' | sort -u | head -5 | sed 's/^/      method: /' | grep . && pass "and their methods" || fail "no names of methods"; adb pull /system/framework/framework.jar out/ >/dev/null 2>&1; python3 -c "import zipfile;print([(i.filename,i.compress_type) for i in zipfile.ZipFile(\"out/framework.jar\").infolist() if \"dex\" in i.filename])"; rm -f out/framework.jar
tap Processes; sleep 2; shot watch_processes; echo "      processes: $(texts | cut -c1-500)"
tap Network; sleep 2; shot watch_network; echo "      network: $(texts | cut -c1-300)"
tap All; tap Stop; sleep 5; shot watch_stopped; t=$(texts); case "$t" in *"Stopped."*) pass "it stops" ;; *) fail "stop: $(echo "$t" | cut -c1-300)" ;; esac
[ "$(engine)" = 0 ] && [ "$(probes)" = 0 ] && pass "no engine and no probe left" || fail "left: $(engine) engines, $(probes) probes"
tap Files; tap Search; adb shell input text $CLOCK; sleep 2; shot watch_search; t=$(texts); case "$t" in *"/data/"*"$CLOCK"*Opens*) pass "its files are listed and can be searched" ;; *) fail "no files of the clock: $(echo "$t" | cut -c1-400)" ;; esac
# A known file, by an app of its own, with an app that is killed meanwhile.
u=$(adb shell pm list packages -U $CLOCK | tr -d '\r' | sed -n "s/^package:$CLOCK uid://p" | head -1)
# Started by hand: after the restart the file list would repeat the order to start of the test.
watch $CLOCK; tap Start; sleep 6; adb shell input keyevent KEYCODE_HOME; sleep 2; adb shell "kill -9 \$(pidof $PKG)"; sleep 1
adb shell pidof $PKG >/dev/null && echo "      (the app is alive again)"
adb shell "/data/local/tmp/realsu $u sh -c 'echo | nc -w 2 10.0.2.2 9797; cat /data/local/tmp/om-known-file; mkdir /data/local/tmp/om-known-folder'" >/dev/null 2>&1; sleep 2
f=/data/data/$PKG/no_backup/om_app_watch.jsonl; adb shell ls -l $f; adb shell cat $f > out/watch.jsonl
grep -q '"path":"/data/local/tmp/om-known-file"' out/watch.jsonl && grep -q '"kind":"create_folder","path":"/data/local/tmp/om-known-folder"' out/watch.jsonl && pass "a known file and folder are seen" || fail "known file: $(head -c 600 out/watch.jsonl)"
python3 - out/watch.jsonl <<'P' && pass "only that app is in the list, and all of it is JSON" || fail "others in the list"
import json,sys
v=[json.loads(l) for l in open(sys.argv[1])]; print('     ',len(v),'lines, cannot see:',[k for k,x in v[0]['can_see'].items() if not x['seen']])
raise SystemExit(len({e['uid'] for e in v if 'uid' in e})!=1)
P
adb shell am start -W -n $MAIN --es SHOW_DEMO_DIALOG app_watch --es DEMO_WATCH_PACKAGE $CLOCK >/dev/null 2>&1; sleep 7; quiet; tap Files; sleep 2; shot watch_again; t=$(texts)
case "$t" in *Watching*om-known-folder*) pass "with the app killed meanwhile, it goes on and nothing is lost" ;; *) fail "after being killed: $(echo "$t" | cut -c1-400)" ;; esac
tap Network; sleep 2; shot watch_net; t=$(texts); case "$t" in *"10.0.2.2:9797|Connects"*) pass "a known connection is in Network" ;; *) fail "network: $(echo "$t" | cut -c1-400)"; grep connect out/watch.jsonl | head -3 ;; esac
adb shell input keyevent KEYCODE_BACK; from=$(date +%s); while [ "$(engine)" != 0 ] || adb shell "[ -e $f ]"; do [ $(($(date +%s) - from)) -lt 25 ] || break; sleep 0.3; done; took=$(($(date +%s) - from)); shot watch_left
[ "$(engine)" = 0 ] && ! adb shell "[ -e $f ]" && [ $took -le 12 ] && pass "leaving the screen stops it and deletes the list ($took s)" || { fail "after leaving, $took s: $(engine) engines, $(adb shell ls $f)"; adb shell dumpsys activity activities | grep -E 'Hist |mFinishing|state=' | head -20; }
[ "$(probes)" = 0 ] && pass "no probe left" || fail "probes left"
echo "=== Terminal from inside an archive ==="
python3 -c "import zipfile; zipfile.ZipFile('t.zip','w').writestr('a.txt','a')"; adb shell mkdir -p /sdcard/om_term; adb push t.zip /sdcard/om_term/ >/dev/null
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $MAIN -a android.intent.action.VIEW --es $PKG.extra.PATH_URI file:///storage/emulated/0/om_term >/dev/null 2>&1; sleep 6; quiet
tap t.zip; sleep 4; texts | grep -q a.txt || { tap "open|view"; sleep 3; }; shot term_archive; echo "      $(texts | cut -c1-200)"
adb shell input tap 80 $(ui | python3 -c "
import re,sys
m=re.search(r'content-desc=\"[^\"]*(?:drawer|menu|navigation)[^\"]*\"[^>]*bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]',sys.stdin.read(),re.I); print((int(m[2])+int(m[4]))//2 if m else 140)"); sleep 2
tap Terminal; sleep 6; shot term_open; t=$(texts); case "$t" in *PID*) pass "the terminal opens" ;; *) fail "terminal: $(echo "$t" | cut -c1-300)" ;; esac
adb shell rm -rf /sdcard/om_term /data/local/tmp/om-known-folder
adb logcat -d -b crash > out/crash.txt; grep -A12 "Process: $PKG" out/crash.txt && fail "the app crashed"
[ $FAILED = 0 ] && echo "RESULT: ALL PASSED" || { echo "RESULT: FAILED"; exit 1; }
