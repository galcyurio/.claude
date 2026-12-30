#!/usr/bin/env bash
# PC를 껐다 켜거나 difit가 비정상 종료되어, Chat 탭은 열려 있는데 difit가 꺼진 리뷰를 같은 내용으로 다시 띄운다.
#
# 사용: bash difit-restore.sh
#
# detach.sh는 실행 정보(명령·환경 변수·작업 폴더·표준 입력·로그 경로)를 ~/.cache/difit-detach/<잡>.*에 남기고,
# 명령이 정상으로 끝나면 지운다. 재부팅으로 잡이 죽으면 이 파일이 그대로 남는다(2026-12-29 실측).
# 그래서 launchd에 없는 잡의 파일은 비정상 종료된 잡이다.
# - Chat 탭이 열려 있어도 리뷰가 끝났으면(묶음의 PR이 모두 머지·닫힘이거나 내가 승인한 뒤 재요청이 없으면) 띄우지 않고 파일만 지운다.
#   PR 상태를 조회하지 못하면 끝났는지 모르므로 복구한다.
# - Chat 탭이 열려 있는 difit 잡: 같은 명령으로 다시 띄우고 지킴이도 새로 붙인다. 브라우저에서 새로 단 코멘트는 복구되지 않는다.
# - 그 밖의 죽은 잡(탭이 닫힌 Chat, 터미널 세션, 지킴이): 파일만 지운다.
# 출력: 복구한 잡마다 "difit 복구: <Chat id> http://localhost:<port>", 끝난 리뷰는 "difit 복구 안 함: <Chat id> 리뷰 끝남",
#       실패하면 "difit 복구 오류: ..."
set -u

DIR="$HOME/.cache/difit-detach"
HERE=$(cd "$(dirname "$0")" && pwd)
DETACH="$HERE/detach.sh"
WATCHDOG="$HERE/difit-watchdog.sh"
TABS_DB="${ORCA_USER_DATA_PATH:-$HOME/Library/Application Support/orca}/agent-session-domain.db"

command -v sqlite3 >/dev/null || { echo "difit 복구 오류: sqlite3 없음"; exit 0; }

# 0: 열림, 1: 닫힘, 2: 조회 실패
tab_state() {
  local n
  n=$(sqlite3 -readonly "$TABS_DB" "select count(*) from agent_session_tabs where session_id = '$1'" 2>/dev/null) || return 2
  case $n in 0) return 1 ;; ''|*[!0-9]*) return 2 ;; *) return 0 ;; esac
}

# 리뷰가 끝났는지 본다. 0: 끝나지 않음, 1: 끝남, 2: 조회 실패
# Chat id → 묶음 키는 watch-review-requests의 sessions 기록에서 찾는다. 키가 Jira 키면 제목에 그 키가 든 PR을 검색한다.
# 내가 리뷰 요청을 받았거나 리뷰를 남긴 PR만 보고, 모두 머지·닫힘이거나 내가 승인한 뒤 재요청이 없으면 끝난 리뷰다.
REVIEW_SESSIONS=${REVIEW_SESSIONS:-$HOME/.claude/state/watch-review-requests/sessions}
review_state() {  # $1 Chat id
  local key prs pr repo n info mine st seen=0
  key=$(awk -F'\t' -v s="$1" '$3==s {k=$1} END {print k}' "$REVIEW_SESSIONS" 2>/dev/null)
  [ -n "$key" ] || return 2
  command -v gh >/dev/null || return 2
  me=${me:-$(gh api user --jq .login 2>/dev/null)}
  [ -n "$me" ] || return 2
  case $key in
    */*'#'[0-9]*) prs=$key ;;
    *) prs=$(gh api -X GET search/issues -f q="\"$key\" in:title org:PRNDcompany is:pr" \
         --jq '.items[] | (.repository_url | sub(".*/repos/"; "")) + "#" + (.number|tostring)' 2>/dev/null) || return 2 ;;
  esac
  for pr in $prs; do
    repo=${pr%#*}; n=${pr##*#}
    info=$(gh api "repos/$repo/pulls/$n" --jq "[.state, ([.requested_reviewers[].login] | index(\"$me\") != null)] | @tsv" 2>/dev/null) || return 2
    mine=$(gh api "repos/$repo/pulls/$n/reviews" --paginate \
      --jq "[.[] | select(.user.login == \"$me\" and .state != \"PENDING\") | .state] | @tsv" 2>/dev/null) || return 2
    st=${info%%$'\t'*}
    if [ "${info##*$'\t'}" = true ]; then seen=1; [ "$st" = open ] && return 0; continue; fi
    [ -n "$mine" ] || continue   # 내가 리뷰어가 아닌 PR
    seen=1
    [ "$st" = open ] || continue
    # 승인 여부는 COMMENTED를 건너뛴 마지막 판정으로 본다(DISMISSED면 승인이 취소된 것)
    [ "$(printf '%s\n' $mine | grep -v '^COMMENTED$' | tail -1)" = APPROVED ] || return 0
  done
  [ "$seen" = 1 ] && return 1 || return 2
}

session_of() { sed -n 's/^declare -x ORCA_AGENT_SESSION_ID="\([0-9a-f-]*\)"$/\1/p' "$1.env" 2>/dev/null | head -1; }

restore() {  # $1 잡 경로(확장자 없음), $2 Chat id
  local b=$1 sid=$2 cwd log port pid i in
  cwd=$(sed -n 's/^cd \(.*\) 2>\/dev\/null || cd "\$HOME"$/\1/p' "$b.sh" | head -1)
  log=$(sed -n 's/.* >> \(.*\) 2>&1$/\1/p' "$b.sh" | head -1)
  port=$(LC_ALL=C /usr/bin/grep -oE -- '--port [0-9]+' "$b.cmd" | tail -1 | awk '{print $2}')
  [ -n "$port" ] || { echo "difit 복구 오류: $sid 포트를 찾지 못함"; return 1; }
  if lsof -ti tcp:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "difit 복구 오류: $sid 포트 $port 를 다른 프로세스가 쓰는 중"; return 1
  fi
  in=/dev/null; [ -f "$b.stdin" ] && in="$b.stdin"
  (
    eval "log=$log; cwd=$cwd"
    [ "$log" = /dev/null ] || mkdir -p "$(dirname "$log")"
    source "$b.env"
    cd "$cwd" 2>/dev/null || cd "$HOME"
    eval "set -- $(cat "$b.cmd")"
    bash "$DETACH" "$@" < "$in" >> "$log" 2>&1
  )
  for i in $(seq 1 30); do
    pid=$(lsof -ti tcp:"$port" -sTCP:LISTEN 2>/dev/null | head -1)
    [ -n "$pid" ] && break
    sleep 0.5
  done
  [ -n "$pid" ] || { echo "difit 복구 오류: $sid difit 가 포트 $port 에서 뜨지 않음"; return 1; }
  # 지킴이는 Chat 탭만 보므로 claude pid 자리는 의미가 없다
  ( source "$b.env"; bash "$DETACH" bash "$WATCHDOG" "$port" "$pid" 1 < /dev/null > /dev/null 2>&1 )
  echo "difit 복구: $sid http://localhost:$port"
}

# --check <Chat id>: 잡은 건드리지 않고 리뷰가 끝났는지만 출력한다(확인용)
if [ "${1:-}" = --check ]; then
  review_state "$2"; case $? in 0) echo "끝나지 않음 → 복구" ;; 1) echo "끝남 → 복구 안 함" ;; *) echo "조회 실패 → 복구" ;; esac
  exit 0
fi

[ -d "$DIR" ] || exit 0
for cmd in "$DIR"/*.cmd; do
  [ -e "$cmd" ] || continue
  b=${cmd%.cmd}
  launchctl list "$(basename "$b")" >/dev/null 2>&1 && continue   # 실행 중
  [ -f "$b.sh" ] || continue
  sid=$(session_of "$b")
  if LC_ALL=C /usr/bin/grep -q 'difit-watchdog.sh' "$cmd"; then rm -f "$b".*; continue; fi
  if [ -z "$sid" ]; then rm -f "$b".*; continue; fi
  tab_state "$sid"
  case $? in
    1) rm -f "$b".* ;;
    0) review_state "$sid"
       if [ $? = 1 ]; then echo "difit 복구 안 함: $sid 리뷰 끝남"; rm -f "$b".*
       else restore "$b" "$sid" && rm -f "$b".*; fi ;;
  esac
done
exit 0
