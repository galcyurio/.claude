#!/bin/bash
# 사용법: open-logcat.sh [--events] [--package <패키지>] [--tag <TAG[:LEVEL]>]... [--level <V|D|I|W|E|F>]
#                       [--grep <정규식>] [--exclude <정규식>] [--title <탭 제목>] [--restart] [기기 serial]
set -euo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/logcat.py"

restart=false
events=false
serial=""
package=""
level=""
grep_re=""
exclude_re=""
title=""
tags=()

fail() { echo "[오류] $1" >&2; exit 1; }

need_value() { [ $# -ge 2 ] && [ -n "$2" ] || fail "$1에 값이 필요하다"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --restart) restart=true; shift ;;
    --events) events=true; shift ;;
    --package) need_value "$@"; package="$2"; shift 2 ;;
    --tag) need_value "$@"; tags+=("$2"); shift 2 ;;
    --level) need_value "$@"; level="$2"; shift 2 ;;
    --grep) need_value "$@"; grep_re="$2"; shift 2 ;;
    --exclude) need_value "$@"; exclude_re="$2"; shift 2 ;;
    --title) need_value "$@"; title="$2"; shift 2 ;;
    -*) fail "알 수 없는 옵션: $1" ;;
    *) serial="$1"; shift ;;
  esac
done

if [ -n "$level" ] && [[ ! "$level" =~ ^[VDIWEF]$ ]]; then
  fail "--level은 V·D·I·W·E·F 중 하나다: $level"
fi
if $events && { [ ${#tags[@]} -gt 0 ] || [ -n "$level" ]; }; then
  fail "--events는 DLog 태그만 읽으므로 --tag·--level과 함께 쓸 수 없다"
fi
for re in "$grep_re" "$exclude_re"; do
  [ -z "$re" ] && continue
  python3 -I -c 'import re, sys; re.compile(sys.argv[1])' "$re" 2>/dev/null \
    || fail "정규식이 올바르지 않다: $re"
done

if [ -z "$serial" ]; then
  devices=$(adb devices | awk 'NR > 1 && $2 == "device" { print $1 }')
  count=$(printf '%s' "$devices" | grep -c . || true)
  if [ "$count" -eq 0 ]; then
    fail "adb에 연결된 기기가 없다"
  fi
  if [ "$count" -gt 1 ]; then
    echo "[기기 선택 필요] 연결된 기기가 여러 대다:" >&2
    adb devices -l | awk 'NR > 1 && $2 == "device"' >&2
    exit 2
  fi
  serial="$devices"
fi

uid=""
if [ -n "$package" ]; then
  uid=$(adb -s "$serial" shell pm list packages -U "$package" \
    | awk -v pkg="package:$package" '$1 == pkg { sub("uid:", "", $2); print $2 }' | tr -d '\r' | cut -d, -f1)
  [ -n "$uid" ] || fail "기기에 설치되지 않은 패키지다: $package"
fi

specs=()
for tag in ${tags[@]+"${tags[@]}"}; do
  if [[ "$tag" == *:* ]]; then
    specs+=("$tag")
  else
    specs+=("$tag:${level:-V}")
  fi
done
if [ ${#specs[@]} -eq 0 ] && [ -n "$level" ]; then
  specs+=("*:$level")
fi

if [ -z "$title" ]; then
  if $events; then title="이벤트 로그"; else title="logcat"; fi
fi

summary=$($events && echo "이벤트 로그" || echo "logcat")
[ -n "$package" ] && summary+=" · $package"
[ ${#specs[@]} -gt 0 ] && summary+=" · ${specs[*]}"
[ -n "$grep_re" ] && summary+=" · grep /$grep_re/"
[ -n "$exclude_re" ] && summary+=" · exclude /$exclude_re/"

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
" "$title")

if [ -n "$existing" ] && ! $restart; then
  echo "탭: 기존 '$title' 탭 재사용 (터미널 $existing). 필터는 바뀌지 않았다"
  exit 0
fi

for handle in $existing; do
  orca terminal close --terminal "$handle" --json >/dev/null
done

py_args=(--serial "$serial" --summary "$summary")
$events && py_args+=(--events)
[ -n "$uid" ] && py_args+=(--uid "$uid")
for spec in ${specs[@]+"${specs[@]}"}; do py_args+=(--spec "$spec"); done
[ -n "$grep_re" ] && py_args+=(--grep "$grep_re")
[ -n "$exclude_re" ] && py_args+=(--exclude "$exclude_re")

command=$(python3 -I -c 'import shlex, sys; print(shlex.join(sys.argv[1:]))' python3 -I "$SCRIPT" "${py_args[@]}")

handle=$(orca terminal create --worktree active --title "$title" --command "$command" --json \
  | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['terminal']['handle'])")

if [ -n "$existing" ]; then
  echo "탭: '$title' 탭 다시 엶 ($serial, $summary, 터미널 $handle)"
else
  echo "탭: '$title' 탭 새로 엶 ($serial, $summary, 터미널 $handle)"
fi
