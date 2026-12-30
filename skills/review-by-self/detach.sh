#!/usr/bin/env bash
# 인자로 받은 명령을 launchd에 맡겨 실행한다(launchctl submit).
# Orca 봇 Chat은 약 30분 idle이면 claude를 내리고(evict), 그 Chat이 띄운 프로세스를 프로세스 그룹·세션과 관계없이 함께 정리한다.
# setsid로 그룹을 분리해도 꺼졌고, launchd가 띄운 프로세스만 evict 뒤에도 살아남았다(2026-12-17 실측).
#
# 사용: nohup bash detach.sh <명령> [인자…] [< 입력 파일] > <로그> 2>&1 &
# - 호출 시점의 환경 변수·작업 디렉토리·표준 입력(파일 리다이렉트)·표준 출력(로그 파일)을 그대로 넘긴다.
# - submit 잡은 끝나면 launchd가 다시 띄우므로, 명령이 끝나면 래퍼가 자기 잡을 지운다(launchctl remove).
set -u
[ "$#" -ge 1 ] || { echo "usage: detach.sh <command> [args...]" >&2; exit 2; }

DIR="$HOME/.cache/difit-detach"
mkdir -p "$DIR"
LABEL="local.detach.$$.$RANDOM"
BASE="$DIR/$LABEL"

# 표준 출력: 호출자가 로그 파일로 돌렸으면 그 파일에 이어 쓴다.
OUT=$(lsof -a -p $$ -d 1 -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)
[ -n "$OUT" ] && [ -f "$OUT" ] || OUT=/dev/null

# 표준 입력: 파일 리다이렉트로 받은 diff 등은 복사해 넘긴다(launchd 잡에는 파이프를 물릴 수 없다).
# 일반 파일일 때만 읽는다. Bash 도구의 셸은 `&`로 띄워도 stdin이 열린 파이프로 남아 cat이 끝나지 않는다(2026-12-17 실측).
if [ "$(stat -L -f %HT /dev/fd/0 2>/dev/null)" != "Regular File" ]; then
  IN=/dev/null
else
  IN="$BASE.stdin"
  cat > "$IN"
fi

export -p > "$BASE.env"
printf '%q ' "$@" > "$BASE.cmd"

cat > "$BASE.sh" <<EOF
#!/bin/bash
source $(printf '%q' "$BASE.env")
cd $(printf '%q' "$PWD") 2>/dev/null || cd "\$HOME"
eval "\$(cat $(printf '%q' "$BASE.cmd"))" < $(printf '%q' "$IN") >> $(printf '%q' "$OUT") 2>&1
rm -f $(printf '%q' "$BASE").*
exec /bin/launchctl remove $(printf '%q' "$LABEL")
EOF

exec /bin/launchctl submit -l "$LABEL" -- /bin/bash "$BASE.sh"
