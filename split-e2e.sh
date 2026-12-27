#!/usr/bin/env bash
# Split archives on a real Android: made here with 7-Zip, Info-ZIP and RAR, opened by a tap on one
# of their parts and extracted by the app. Needs p7zip-full (or 7zip), zip and rar.
#   bash tools/split-e2e.sh <output folder>
set -u
PKG=com.y.om; MAIN=$PKG/me.zhanghai.android.files.filelist.FileListActivity
OUT=${1:-split-e2e}; W=$(mktemp -d); D=/sdcard/om_split; mkdir -p "$OUT"; FAILED=0
log() { echo "$*" | tee -a "$OUT/split.txt"; }
pass() { log "PASS  $*"; }; fail() { log "FAIL  $*"; FAILED=1; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null; }
ui() { timeout 40 adb shell uiautomator dump /data/local/tmp/split.xml >/dev/null 2>&1; adb shell cat /data/local/tmp/split.xml 2>/dev/null; }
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
sums() { (cd "$1" 2>/dev/null && find . -type f -exec md5sum {} + | sort -k2 | md5sum | cut -c1-32); }

# The same tree for all: text that packs well, noise that does not, deep and non-ASCII names.
python3 - "$W/tree" <<'P'
import os, random, sys
root = sys.argv[1]; r = random.Random(7)
def put(name, data):
    path = os.path.join(root, name); os.makedirs(os.path.dirname(path), exist_ok=True); open(path, "wb").write(data)
put("readme.txt", b"split archives\n" * 5000)
put("noise.bin", r.randbytes(900_000))
put("a/b/c/deep.bin", r.randbytes(70_000))
put("ñandú/canción 日本.txt", "áéí\n".encode() * 100)
put("empty.dat", b"")
for i in range(400): put(f"many/{i:03}.txt", (f"file {i}\n" * (i % 50 + 1)).encode())
P
want=$(sums "$W/tree"); mkdir "$W/in"
(
    cd "$W/tree"
    7z a -bd -v200k "$W/in/seven.7z" . && 7z a -bd -tzip -v200k "$W/in/numbered.zip" . \
        && zip -q -r -s 200k "$W/in/disks.zip" . \
        && rar a -r -idq -v200k "$W/in/parts.rar" . && rar a -r -idq -s -v200k "$W/in/solid.rar" . \
        && rar a -r -idq -v200k "$W/old.rar" .
) >"$OUT/make.txt" 2>&1 || fail "the test archives could not be made (see make.txt)"
# RAR 7 no longer writes the old names (.rar, .r00, .r01…): the volumes are the same.
n=-1
for f in "$W"/old.part*.rar; do
    if [ $n -lt 0 ]; then mv "$f" "$W/in/old.rar"; else mv "$f" "$W/in/old.r$(printf %02d $n)"; fi; n=$((n + 1))
done
mkdir "$W/in/gone" "$W/in/short" "$W/in/tap"
cp "$W"/in/seven.7z.* "$W"/in/disks.z* "$W"/in/parts.part*.rar "$W/in/tap/"
cp "$W"/in/seven.7z.* "$W/in/gone/"; rm "$W/in/gone/seven.7z.002"
cp "$W"/in/parts.part*.rar "$W/in/short/"; rm "$(ls "$W"/in/short/*.rar | tail -1)"
(cd "$W/in" && ls -R) > "$OUT/files.txt"
first() { (cd "$W/in" && ls | grep -E "$1" | head -1); }
# A slow emulator: "Pixel Launcher is not responding" would cover the app.
adb shell settings put global hide_error_dialogs 1
adb shell rm -rf $D; adb push "$W/in" $D >/dev/null

answers() { adb logcat -d 2>/dev/null | grep -E "OMExtract *: engine=.*(code=0|onepass)|System.err.*: java.*(FileSystemException|IOException|ArchiveException):"; }
# extract <file>: the job of the menu's Extract; prints the engine's line or the error.
extract() {
    adb shell "rm -rf $D/out; mkdir -p $D/out"
    # logcat -c does not always clear: only a line after the ones already there counts.
    local before; before=$(answers | wc -l)
    adb shell am start -n "$MAIN" --es DEMO_EXTRACT "/storage/emulated/0/om_split/$1" --es DEMO_EXTRACT_TO "/storage/emulated/0/om_split/out" >/dev/null 2>&1
    local line
    for _ in $(seq 1 120); do
        line=$(answers | tail -n +$((before + 1)) | head -1)
        [ -n "$line" ] && break
        sleep 0.5
    done
    adb logcat -d -s OMExtract > "$OUT/log_$(basename "$1").txt"
    sleep 0.5
    echo "${line:-timeout}" | sed 's/.*\(OMExtract\|System.err\) *: //'
}
adb shell am start -W -n "$MAIN" >/dev/null 2>&1; sleep 6
for case in "seven.7z:^seven.*001" "numbered.zip:^numbered.*001" "disks.zip:^disks.z01" "disks.zip from its .zip:^disks.zip" \
            "parts.rar:^parts.*rar" "solid.rar:^solid.*rar" "old.rar from .r00:^old.r00" "old.rar:^old.rar"; do
    name=${case%%:*}; file=$(first "${case#*:}"); folder=$(echo "$name" | cut -d. -f1)
    line=$(extract "$file")
    rm -rf "$W/out"; adb pull $D/out "$W/out" >/dev/null 2>&1
    got=$(sums "$W/out/$folder")
    if [ "$got" = "$want" ]; then
        pass "split archive $name ($file): extracted to \"$folder\", every file identical ($line)"
    else
        fail "split archive $name ($file): $line · in out: $(ls "$W/out" 2>/dev/null | tr '\n' ' ') · $(find "$W/out" -type f 2>/dev/null | wc -l) files"
    fi
done
line=$(extract gone/seven.7z.001)
echo "$line" | grep -q "seven.7z.002" && [ -z "$(adb shell ls $D/out | tr -d '\r')" ] \
    && pass "a part is missing: the message names it and nothing is written ($line)" || fail "missing part: $line"
line=$(extract short/parts.part1.rar)
last=$(ls "$W/in/short" | tail -1); sleep 1; quiet; shot split_short
ui | tr '\n' ' ' | grep -q "the last one is $last" && pass "without its last part: the message says which is the last one found ($last)" \
    || fail "without its last part: $line"

# By hand: a tap on a part opens the archive like a folder.
open_part() { # open_part <file> <shot>: the texts of the screen after the tap
    adb shell am force-stop $PKG; sleep 1
    adb shell am start -W -n $MAIN -a android.intent.action.VIEW --es $PKG.extra.PATH_URI "file:///storage/emulated/0/om_split$1" >/dev/null 2>&1; sleep 6; quiet
    local p
    for _ in 1 2 3 4 5; do
        p=$(ui | python3 -c '
import re, sys
for n in re.findall(r"<node [^>]*>", sys.stdin.read()):
    if " text=\"%s\"" % sys.argv[1] in n:
        a, b, c, d = map(int, re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", n).groups()); print((a + c) // 2, (b + d) // 2); break
' "$2")
        [ -n "$p" ] && break; sleep 2
    done
    [ -n "$p" ] || { echo "not listed"; shot "$3"; return; }
    adb shell input tap $p; sleep 5; shot "$3"
    ui | grep -o ' text="[^"]*"' | cut -d'"' -f2 | grep . | tr '\n' '|'
}
for case in "seven.7z.001:open_7z" "disks.z01:open_z01" "$(first '^parts.*rar'):open_rar"; do
    texts=$(open_part /tap "${case%%:*}" "${case#*:}")
    case "$texts" in *readme.txt*) pass "a tap on ${case%%:*} opens the archive" ;; *) fail "a tap on ${case%%:*}: $texts" ;; esac
done
texts=$(open_part /gone seven.7z.001 open_missing)
case "$texts" in *seven.7z.002*) pass "opening it without a part says which one" ;; *) fail "opening without a part: $texts" ;; esac
adb shell rm -rf $D; adb shell am force-stop $PKG; rm -rf "$W"
[ $FAILED = 0 ]
