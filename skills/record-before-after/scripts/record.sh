#!/bin/zsh
# 시나리오 한 벌을 uinput으로 주입하면서 화면을 녹화해 원본 영상을 남긴다.
# usage: record.sh <scenario.txt> <out_raw.mp4> [WxH]
set -u
SCENARIO=$1
OUT=$2
SIZE=${3:-$(adb shell wm size | awk '/Override/{o=$3} /Physical/{p=$3} END{print (o!="")?o:p}')}
CONVERTER=$HOME/.claude/skills/verify-on-device/uinput_scenario.py
TMP=$(mktemp -d)

python3 "$CONVERTER" "$SIZE" < "$SCENARIO" > "$TMP/touch.json" || exit 1
adb push "$TMP/touch.json" /data/local/tmp/touch.json >/dev/null || exit 1
adb shell pkill -INT screenrecord
adb shell rm -f /sdcard/rec.mp4

adb shell screenrecord --time-limit 120 --bit-rate 6000000 /sdcard/rec.mp4 &
REC=$!
for i in $(seq 20); do adb shell pidof screenrecord >/dev/null && break; sleep 0.2; done
if ! adb shell pidof screenrecord >/dev/null; then
  echo "녹화가 시작되지 않았다" >&2
  exit 1
fi

adb shell 'uinput - < /data/local/tmp/touch.json'

adb shell pkill -INT screenrecord
wait $REC 2>/dev/null
sleep 1
adb pull /sdcard/rec.mp4 "$OUT" >/dev/null || exit 1
adb shell 'rm -f /data/local/tmp/touch.json /sdcard/rec.mp4'
rm -rf "$TMP"
echo "RAW: $OUT ($(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUT")s)"
