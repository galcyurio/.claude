#!/bin/bash
# 사용법: open-event-log.sh [--restart] [--filter <글자>] [기기 serial]
set -euo pipefail

TITLE="이벤트 로그"
SCRIPT="$(cd "$(dirname "$0")" && pwd)/event-log.py"

restart=false
filter=""
serial=""

while [ $# -gt 0 ]; do
  case "$1" in
    --restart) restart=true; shift ;;
    --filter) filter="$2"; shift 2 ;;
    -*) echo "[오류] 알 수 없는 옵션: $1" >&2; exit 1 ;;
    *) serial="$1"; shift ;;
  esac
done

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

existing=$(orca terminal list --worktree active --include-visual-layouts --json | python3 -c "
import json, sys
title = sys.argv[1]

def walk(node):
    if isinstance(node, dict):
        if node.get('type') == 'terminal' and node.get('handle'):
            yield node['handle']
        for value in node.values():
            yield from walk(value)
    elif isinstance(node, list):
        for value in node:
            yield from walk(value)

def tabs(node):
    if isinstance(node, dict):
        if 'tabId' in node and 'panes' in node:
            yield node
        for value in node.values():
            yield from tabs(value)
    elif isinstance(node, list):
        for value in node:
            yield from tabs(value)

for layout in json.load(sys.stdin)['result'].get('visualLayouts') or []:
    for tab in tabs(layout.get('root')):
        if tab.get('title') == title:
            print(' '.join(walk(tab['panes'])))
            sys.exit(0)
" "$TITLE")

if [ -n "$existing" ] && ! $restart; then
  echo "탭: 기존 '$TITLE' 탭 재사용 (터미널 $existing)"
  [ -n "$filter" ] && echo "안내: 기존 탭에는 --filter가 적용되지 않는다. 탭에서 f 키로 필터를 건다"
  exit 0
fi

for handle in $existing; do
  orca terminal close --terminal "$handle" --json >/dev/null
done

handle=$(orca terminal create --worktree active --title "$TITLE" \
  --command "python3 -I '$SCRIPT' '$serial' --filter '$filter'" --json \
  | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['terminal']['handle'])")

if [ -n "$existing" ]; then
  echo "탭: '$TITLE' 탭 다시 엶 ($serial, 터미널 $handle)"
else
  echo "탭: '$TITLE' 탭 새로 엶 ($serial, 터미널 $handle)"
fi
