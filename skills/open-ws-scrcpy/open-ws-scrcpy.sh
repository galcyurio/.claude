#!/bin/bash
# 사용법: open-ws-scrcpy.sh [--direction right|left|down|up] [--stop] [기기 serial]
set -euo pipefail

PORT=8765
WS_DIR="$HOME/dev/ws-scrcpy"
LABEL="com.olaf.ws-scrcpy"
PLIST="$(cd "$(dirname "$0")" && pwd)/$LABEL.plist"
DOMAIN="gui/$(id -u)"
LOG="$HOME/Library/Logs/ws-scrcpy.log"

direction="right"
stop=false
serial=""

while [ $# -gt 0 ]; do
  case "$1" in
    --direction) direction="$2"; shift 2 ;;
    --stop) stop=true; shift ;;
    -*) echo "[오류] 알 수 없는 옵션: $1" >&2; exit 1 ;;
    *) serial="$1"; shift ;;
  esac
done

server_up() {
  curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$PORT/"
}

if $stop; then
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null && echo "서버: 종료함" || echo "서버: 실행 중이 아님"
  exit 0
fi

if [ ! -f "$WS_DIR/dist/index.js" ] || [ ! -d "$WS_DIR/dist/node_modules" ]; then
  echo "[오류] ws-scrcpy 빌드가 없다: $WS_DIR/dist (SKILL.md의 '설치가 없을 때' 참고)" >&2
  exit 1
fi

if [ -z "$serial" ]; then
  devices=$(adb devices | awk 'NR > 1 && $2 == "device" { print $1 }')
  count=$(printf '%s' "$devices" | grep -c . || true)
  if [ "$count" -eq 0 ]; then
    echo "[오류] adb에 연결된 기기가 없다" >&2
    exit 1
  fi
  if [ "$count" -gt 1 ]; then
    echo "[기기 선택 필요] 연결된 기기가 여러 대다:" >&2
    adb devices -l | awk 'NR > 1 && $2 == "device"' >&2
    exit 2
  fi
  serial="$devices"
fi

if server_up; then
  echo "서버: 재사용 (127.0.0.1:$PORT)"
else
  if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    launchctl kickstart -k "$DOMAIN/$LABEL"
  else
    launchctl bootstrap "$DOMAIN" "$PLIST"
  fi
  for _ in $(seq 1 20); do
    server_up && break
    sleep 0.5
  done
  if ! server_up; then
    echo "[오류] 서버가 127.0.0.1:$PORT에서 응답하지 않는다. 로그: $LOG" >&2
    exit 1
  fi
  echo "서버: 시작함 (127.0.0.1:$PORT, 로그 $LOG)"
fi

ws=$(python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=''))" \
  "ws://127.0.0.1:$PORT/?action=proxy-adb&remote=tcp%3A8886&udid=$serial")
url="http://127.0.0.1:$PORT/#!action=stream&udid=$serial&player=webcodecs&ws=$ws"

existing=$(orca tab list --worktree active --json | python3 -c "
import json, sys
url = sys.argv[1]
for tab in json.load(sys.stdin)['result']['tabs']:
    if tab.get('url') == url:
        print(tab['browserPageId'])
        break
" "$url")

if [ -n "$existing" ]; then
  orca reload --page "$existing" --json >/dev/null
  echo "탭: 기존 탭 새로고침 ($serial, page $existing)"
else
  page=$(orca tab create --worktree active --url "$url" --split "$direction" --focus --json \
    | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['browserPageId'])")
  echo "탭: 새로 엶 ($serial, split $direction, page $page)"
fi
