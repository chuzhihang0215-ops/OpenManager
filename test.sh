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
for i in 1 2 3 4; do adb install -r -t apks/app-debug.apk && break; sleep 20; done; adb shell pm path $PKG | grep -q apk || fail install
adb shell settings put global hide_error_dialogs 1
for p in READ_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE POST_NOTIFICATIONS; do adb shell pm grant $PKG android.permission.$p >/dev/null 2>&1; done
adb shell appops set $PKG MANAGE_EXTERNAL_STORAGE allow

echo "=== App activity without root ==="
watch() { adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $MAIN --es SHOW_DEMO_DIALOG app_watch --es DEMO_WATCH_PACKAGE "$1" ${2:+--ez DEMO_WATCH_START true} >/dev/null 2>&1; for _ in 1 2 3 4 5 6; do sleep 4; quiet; case "$(texts)" in *"App activity"*) break ;; esac; done; }
echo "=== The plugin and its screen ==="
SCREEN=$PKG/me.zhanghai.android.files.extensions.OmPluginScreenActivity
if [ -f real.omplugin ]; then cp real.omplugin plugin.omplugin; else (cd mcp && cp ../code/code.jar . && zip -q ../plugin.omplugin manifest.json code.jar); fi; ls -l plugin.omplugin
adb shell mkdir -p /sdcard/om_tool /sdcard/om_mcp; adb push plugin.omplugin /sdcard/om_tool/ >/dev/null; adb shell 'echo true > /sdcard/om_tool/command.txt; echo 1 > /sdcard/om_tool/id.txt'
# Until it says that it did it: the first start of a slow emulator can miss it.
for _ in 1 2 3; do
    adb shell am start -W -n $MAIN --es SHOW_DEMO_DIALOG tool_run >/dev/null 2>&1; sleep 12; quiet
    adb logcat -d -s OMToolE2E | grep -q "run end" && break; echo "      the plugin was not installed yet"
done
adb logcat -d -s OMToolE2E | tail -5
screen() { adb shell am start -W -n $SCREEN --es "$EXTRA" org.openmanager.mcp >/dev/null 2>&1; sleep 4; quiet; }
EXTRA=$(cat extra.txt); screen; shot mcp_off; t=$(texts); case "$t" in *"Lets an AI"*"Turn on"*) pass "its screen opens" ;; *) fail "screen: $t" ;; esac
tap "Turn on"; sleep 4; shot mcp_add; t=$(texts); case "$t" in *"Add an assistant"*Terminal*) pass "it asks who will connect" ;; *) fail "add: $t" ;; esac
adb shell input swipe 500 1700 500 900 300; sleep 1; shot mcp_add_end; echo "      $(texts | cut -c1-700)"
tap OK; sleep 3; shot mcp_key; t=$(texts); case "$t" in *"Copy it now"*"adb forward"*"Copy for Claude Code"*) pass "the key is given once" ;; *) fail "key: $t" ;; esac
tap "Copy for Claude Code"; tap OK; sleep 2; shot mcp_on; t=$(texts); case "$t" in *"127.0.0.1:38765"*"Claude Code"*) pass "it is on" ;; *) fail "on: $t" ;; esac
adb shell ss -ltn 2>/dev/null | grep 38765
F=/data/data/$PKG/no_backup/om_mcp.json; adb pull $F out/store.json >/dev/null; grep -q '"key":"[0-9a-f]\{64\}"' out/store.json && ! grep -q '"om_' out/store.json && pass "only the hash of the key is kept" || fail "store: $(cat out/store.json)"
adb shell dumpsys notification | grep -A3 "pkg=$PKG" | head -8

echo "=== With root ==="
adb shell cp /system/xbin/su /data/local/tmp/realsu; adb shell setenforce 0; adb push su /data/local/tmp/omsu >/dev/null
cat > root.sh <<'R'
[ -f /system/xbin/su ] && cmp -s /system/xbin/su /data/local/tmp/omsu && exit 0
mount -t tmpfs -o mode=755 tmpfs /system/xbin && cp /data/local/tmp/omsu /system/xbin/su && chmod 755 /system/xbin/su
R
adb push root.sh /data/local/tmp/root.sh >/dev/null; adb shell am force-stop $PKG
adb shell sh /data/local/tmp/root.sh
adb shell 'for p in 1 $(pidof zygote64) $(pidof zygote); do nsenter -t $p -m -- /system/bin/sh /data/local/tmp/root.sh; done'
adb shell '/system/xbin/su --daemon >/data/local/tmp/su.log 2>&1 </dev/null &'; sleep 2
adb shell 'su -c id' | grep -q uid=0 || fail "the test su does not work"
# Four clients with keys that are known here.
python3 - > clients.json <<'P'
import hashlib, json
G = 'FILES APPS CODE DATA TERMINAL SYSTEM NETWORK KERNEL'.split()
def c(k, v, root, asks): return {'id': k, 'name': {'full': 'Claude Code', 'asks': 'OpenCode', 'see': 'Codex', 'noroot': 'Gemini CLI'}[k], 'key': hashlib.sha256(k.encode()).hexdigest(), 'access': {g: v for g in G}, 'root': root, 'asks': asks}
print(json.dumps({'network': False, 'clients': [c('asks', 'CHANGE', False, True), c('see', 'READ', False, True), c('full', 'CHANGE', True, False), c('noroot', 'CHANGE', False, False)]}))
P
u=$(adb shell stat -c %u:%g $F | tr -d '\r'); adb push clients.json /data/local/tmp/ >/dev/null; adb shell "cp /data/local/tmp/clients.json $F; chown $u $F"
adb push apks2/sample.apk /sdcard/om_mcp/ >/dev/null; python3 -c "
import sqlite3; d=sqlite3.connect('d.db'); d.execute('create table t(a integer,b text)'); d.executemany('insert into t values(?,?)',[(1,'xyz'),(2,'zz')]); d.commit()"; adb push d.db /sdcard/om_mcp/ >/dev/null
screen; tap "Turn on"; sleep 4; adb forward tcp:38765 tcp:38765
python3 mcp/client.py base files data code system many noroot || FAILED=1
echo "=== Official client ==="
(cd mcp && npm i --ignore-scripts --silent >/dev/null 2>&1; node official.mjs) || fail "official client"
echo "=== What is asked ==="
ask() { adb shell "echo x > /sdcard/om_mcp/$1.txt"; python3 mcp/client.py delete "/sdcard/om_mcp/$1.txt" > $1.out 2>&1 & sleep 5; }
there() { adb shell "[ -e /sdcard/om_mcp/$1.txt ] && echo yes" | grep -q yes; }
screen; ask one; shot mcp_ask; t=$(texts); case "$t" in *"wants to: delete"*one.txt*) pass "it is asked on its screen" ;; *) fail "ask: $t" ;; esac
tap Block; sleep 2; grep -q REFUSED one.out && there one && pass "blocked, it is not deleted" || fail "block: $(cat one.out)"
adb shell input keyevent KEYCODE_HOME; sleep 2; ask two; shot mcp_headsup; adb shell cmd statusbar expand-notifications; sleep 3; shot mcp_notification
tap Allow; sleep 3; grep -q ANSWER two.out && ! there two && pass "allowed from the notification, it is" || { fail "allow: $(cat two.out) $(texts | cut -c1-500)"; }
adb shell cmd statusbar collapse; screen; sleep 1; ask three; tap "Allow 15 min"; sleep 2; ask four; sleep 1; ! there three && ! there four && pass "15 minutes without asking" || fail "15 min: $(cat three.out four.out)"
echo "=== The end ==="
shot mcp_list; for i in 1 2 3; do adb shell input swipe 500 1900 500 400 300; sleep 1; done; shot mcp_log; t=$(texts); case "$t" in *" · Claude Code|"*"_"*Refresh*) pass "what was done is listed" ;; *) fail "list: $(echo "$t" | cut -c1-300)" ;; esac; echo "      $(texts | cut -c1-600)"
for i in 1 2 3 4 5 6 7 8; do adb shell input swipe 500 500 500 1900 100; done; sleep 1
adb shell dumpsys meminfo $PKG | grep -E 'TOTAL PSS|TOTAL:|TOTAL ' | head -2
tap "Allow Wi-Fi"; shot mcp_wifi; tap OK; sleep 4; t=$(texts); shot mcp_network; case "$t" in *"http://1"*":38765/mcp|Also from"*|*"http://1"*":38765/mcp"*"Also from"*) pass "from the network, once it is accepted" ;; *) fail "network: $(echo $t | cut -c1-300)" ;; esac
tap "Turn off"; sleep 2; shot mcp_ended; curl -s -m 3 -o /dev/null http://127.0.0.1:38765/mcp && fail "it still answers" || pass "off, nobody answers"
adb shell "ls -la /data/data/$PKG/cache | grep mcp; ls -la /data/data/$PKG/files | grep 'mcp_'"
adb logcat -d -b crash > out/crash.txt; grep -A12 "Process: $PKG" out/crash.txt && fail "the app crashed"
adb logcat -d | grep -E 'AndroidRuntime|NoSuchMethod|NoClassDef|VerifyError' | grep -v 'uiautomator\|com.android.commands' | head
[ $FAILED = 0 ] && echo "RESULT: ALL PASSED" || { echo "RESULT: FAILED"; exit 1; }
