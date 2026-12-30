#!/bin/bash
# 나에게 온 리뷰 요청을 주기적으로 확인해, 같은 Jira 키의 PR 을 레포와 상관없이 묶어 Orca 리뷰 세션을 열고 /review-by-agents 를 보낸다.
# 이 터미널을 점유한다. Enter 를 누르면 바로 확인하고, 끄려면 Ctrl+C 또는 탭을 닫는다.
#
#   watch-review-requests                  1분 간격으로 모니터링
#   watch-review-requests --interval 300   간격(초) 지정
#   watch-review-requests --once           한 번만 확인하고 끝낸다. 모니터가 떠 있으면 모니터에 맡기고 바로 끝낸다
#   watch-review-requests --bot <이름>     터미널 탭 대신 그 Orca 봇의 Chat 에서 리뷰한다. 묶음마다 Chat 하나를 이어 쓴다
set -uo pipefail

INTERVAL=60
ONCE=0
BOT=${WATCH_REVIEW_REQUESTS_BOT:-}
while [ $# -gt 0 ]; do
  case $1 in
    --interval) INTERVAL=$2; shift 2 ;;
    --once) ONCE=1; shift ;;
    --bot) BOT=$2; shift 2 ;;
    -h|--help) sed -n 2,8p "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "알 수 없는 옵션: $1" >&2; exit 1 ;;
  esac
done

ORG=PRNDcompany
WORKSPACE=~/dev
STATE=~/.claude/state/watch-review-requests
DISPATCHED=$STATE/dispatched   # 세션에 보낸 PR. 줄마다 "repo#n"
DISPATCHED_AT=$STATE/dispatched_at   # 보낸 시각. 줄마다 "repo#n<TAB>epoch초". 재요청 판단에 쓴다
SESSIONS=$STATE/sessions       # 묶음 → 리뷰 세션. 줄마다 "묶음키<TAB>ptyId<TAB>claude 세션 id". 묶음키는 Jira 키, 없으면 repo#n
LOG=$STATE/watch.log
DEFERRED=$STATE/deferred       # 이번 확인에서 못 보낸 PR 과 사유. 줄마다 "repo#n<TAB>사유"
TAB_TITLE="📡 리뷰 모니터"
# 이 시간 안에 출력이 있던 세션은 응답 중이거나 내가 입력 중일 수 있어 다음 확인으로 미룬다
BUSY_MS=30000

mkdir -p "$STATE"
touch "$DISPATCHED" "$DISPATCHED_AT" "$SESSIONS" "$DEFERRED"

LOCK=$STATE/lock
if ! mkdir "$LOCK" 2>/dev/null; then
  pid=$(cat "$LOCK/pid" 2>/dev/null)
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    [ "$ONCE" = 1 ] && { echo "이미 실행 중 (pid $pid). 그쪽에서 확인한다"; exit 0; }
    echo "이미 실행 중 (pid $pid)" >&2; exit 1
  fi
  rm -rf "$LOCK"; mkdir "$LOCK"
fi
echo $$ > "$LOCK/pid"
rename_tab() {
  [ "$ONCE" = 0 ] && [ -n "${ORCA_TERMINAL_HANDLE:-}" ] || return 0
  orca terminal rename --terminal "$ORCA_TERMINAL_HANDLE" ${1:+--title "$1"} --json >/dev/null 2>&1 || true
}
trap 'rm -rf "$LOCK"; echo; log "종료"; exit 0' INT TERM
trap 'rm -rf "$LOCK"; rename_tab; [ -t 1 ] && printf '"'"'\e[?25h'"'"'' EXIT

# 화면은 확인마다 다시 그려지므로 기록은 파일에만 남긴다
log() { echo "$(date '+%m-%d %H:%M') $*" >> "$LOG"; }

for cmd in gh jq orca; do
  command -v $cmd >/dev/null || { echo "$cmd 없음" >&2; exit 1; }
done

ME=$(gh api user --jq .login) || { echo "gh 로그인 확인 실패" >&2; exit 1; }

# 리뷰 세션을 띄울 Orca 작업 공간. 이 탭이 떠 있는 곳을 그대로 쓴다
WORKTREE_SELECTOR=${WATCH_REVIEW_REQUESTS_WORKTREE:-}
if [ -z "$WORKTREE_SELECTOR" ] && [ -n "${ORCA_TERMINAL_HANDLE:-}" ]; then
  wid=$(orca terminal show --terminal "$ORCA_TERMINAL_HANDLE" --json 2>/dev/null | jq -r '.. | .worktreeId? // empty' | head -1)
  [ -n "$wid" ] && WORKTREE_SELECTOR="id:$wid"
fi
[ -n "$BOT" ] && WORKTREE_SELECTOR="bot:$BOT"
[ -n "$WORKTREE_SELECTOR" ] || { echo "Orca 터미널 안에서 실행하거나 WATCH_REVIEW_REQUESTS_WORKTREE 를 지정" >&2; exit 1; }

# 개인으로 지정된 요청만. 팀 단위 요청은 user-review-requested 에 걸리지 않는다
fetch_requests() {
  gh api -X GET search/issues \
    -f q="org:$ORG is:pr is:open draft:false archived:false user-review-requested:@me" \
    -f per_page=100 \
    --jq '.items[]
      | select((.title | test("^release [0-9]"; "i")) | not)
      | select((.title | test("피처 레퍼런스 문서\\s*$")) | not)
      | [(.repository_url | sub(".*/repos/"; "")), (.number|tostring), .html_url, .title] | @tsv'
}

# 손으로 리뷰를 시작해 초안만 남겨 둔 PR 에 세션을 또 띄우지 않으려고 본다
has_my_pending_review() {  # $1 repo, $2 number
  local n
  n=$(gh api "repos/$1/pulls/$2/reviews" --paginate \
    --jq "[.[] | select(.user.login == \"$ME\" and .state == \"PENDING\")] | length" 2>/dev/null)
  [ "${n:-0}" -gt 0 ] 2>/dev/null
}

# 보낸 PR 을 기록한다. 보낸 시각은 재요청 판단에 쓴다
mark_dispatched() {  # $1.. repo#n
  local id now; now=$(date +%s)
  for id in "$@"; do
    echo "$id" >> "$DISPATCHED"
    { awk -F'\t' -v k="$id" '$1!=k' "$DISPATCHED_AT"; printf '%s\t%s\n' "$id" "$now"; } > "$DISPATCHED_AT.tmp"
    mv "$DISPATCHED_AT.tmp" "$DISPATCHED_AT"
  done
}

# 보낸 뒤에 내가 리뷰를 제출했는데 요청이 다시 와 있으면 재요청이다.
# 리뷰 제출은 자동화를 깨우지 않아서, 제출과 재요청 사이에 확인이 한 번도 없으면 목록에서 빠진 것을 보지 못한다
rerequested_after_review() {  # $1 repo, $2 number
  local at last
  at=$(awk -F'\t' -v k="$1#$2" '$1==k {print $2}' "$DISPATCHED_AT" | tail -1)
  last=$(gh api "repos/$1/pulls/$2/reviews" --paginate \
    --jq "[.[] | select(.user.login == \"$ME\" and .state != \"PENDING\" and .submitted_at != null) | .submitted_at | fromdateiso8601] | max // 0" 2>/dev/null \
    | sort -n | tail -1)
  [ "${last:-0}" -gt "${at:-0}" ] 2>/dev/null
}

ticket_of() {  # $1 title, $2 fallback
  local k; k=$(printf '%s' "$1" | grep -oE '[A-Z][A-Z0-9]+-[0-9]+' | head -1)
  printf '%s' "${k:-$2}"
}

# handle 은 PTY 가 다시 붙을 때마다 새로 발급되므로, 세션 탭은 바뀌지 않는 ptyId 로 찾는다
# claude 가 떠 있는 터미널만. 줄마다 "ptyId<TAB>handle<TAB>lastOutputAt"
live_terminals() {
  orca terminal list --json 2>/dev/null \
    | jq -r '.result.terminals[] | select(.connected and .agentIdentity == "claude")
        | [.ptyId, .handle, (.lastOutputAt // 0 | tostring)] | @tsv'
}

session_of() { awk -F'\t' -v k="$1" '$1==k {print $2"\t"$3}' "$SESSIONS" | tail -1; }

set_session() {  # $1 repo#n, $2 ptyId, $3 claude 세션 id
  { awk -F'\t' -v k="$1" '$1!=k' "$SESSIONS"; printf '%s\t%s\t%s\n' "$1" "$2" "$3"; } > "$SESSIONS.tmp"
  mv "$SESSIONS.tmp" "$SESSIONS"
}

quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# Jira 키 묶음은 나중에 다른 레포의 PR 이 합류할 수 있으므로 클론들이 모인 작업 폴더에서, PR 하나짜리 묶음은 그 레포 클론에서 세션을 띄운다
# claude --resume 은 처음 띄운 폴더에서만 대화를 찾으므로, 묶음키마다 폴더가 바뀌지 않아야 한다
# 이미 세션이 있는 묶음이면 그 세션 탭에 보내고, 탭이 닫혔으면 같은 claude 대화를 이어 새 탭을 연다
# $1 묶음키(Jira 키 또는 repo#n), $2 공백으로 이은 url. 성공하면 0
# 봇 Chat 으로 보낼 때. 봇 Chat 의 작업 폴더는 봇 홈이므로, 봇 홈 아래에 ~/dev 레포 클론 링크가 있어야 리뷰가 주변 코드를 읽는다
# 묶음마다 Chat 하나를 쓴다. 기록된 Chat 에 보내지 못하면(닫혔으면) 새 Chat 을 연다. sessions 줄은 "묶음키<TAB>chat<TAB>Chat id"
dispatch_bot() {  # $1 묶음키, $2 공백으로 이은 url. 성공하면 0
  local key=$1 urls=$2 title body kind col chat out
  title="🔍 리뷰 · ${key#*/}"
  body="Skill 도구로 review-by-agents 스킬을 인자 '$urls' 로 실행하세요. 레포 클론은 이 폴더 바로 아래 레포 이름의 링크에 있습니다. 스킬 절차를 그대로 따르고, GitHub 에는 아무것도 남기지 마세요. 끝나면 스킬의 최종 보고를 답하되, PR별 보고 안에 있는 \`difit: <URL>\` 줄은 빼고 보고 맨 아래에 PR마다 모아 적으세요. 한 줄에 붙이지 말고 PR 링크와 difit 링크를 각각 다른 줄에 적습니다(형식: 첫 줄 PR: <PR URL>, 다음 줄 difit: <difit URL>. difit를 띄우지 않은 PR은 PR 줄만). 반영 안내 문장은 그 목록 바로 위에 한 번만 두세요."
  IFS=$'\t' read -r col chat <<< "$(session_of "$key")"
  if [ "$col" = chat ] && [ -n "$chat" ] && orca orchestration send --to "bot:$BOT" --chat "$chat" --type handoff \
      --subject "$title" --body "$body" >/dev/null 2>&1; then
    orca bot chats open "$chat" --bot "$BOT" >/dev/null 2>&1 || log "  $key 기존 Chat 탭 열기 실패"
    log "  $key → 기존 Chat $urls"; return 0
  fi
  out=$(orca orchestration send --to "bot:$BOT" --chat new --type handoff --subject "$title" --body "$body" --json 2>&1) \
    || { DEFER_REASON="봇 Chat 열기 실패"; log "  $key 봇 Chat 열기 실패: $(printf '%s' "$out" | head -1)"; return 1; }
  chat=$(printf '%s' "$out" | grep -oE '"chat(Id)?"[^"]*"(chat:)?[0-9a-f-]{36}' | grep -oE '[0-9a-f-]{36}' | head -1)
  [ -n "$chat" ] || chat=$(orca bot chats --bot "$BOT" 2>/dev/null | awk -v t="\"$title\"" 'index($0, t) {print $1; exit}' | sed 's/^chat://')
  set_session "$key" chat "${chat:--}"
  log "  $key → 새 Chat ${chat:-?} $urls"
}

dispatch() {
  local key=$1 urls=$2 prompt pty sid live handle last now repo dir claude_args kind
  [ -z "$BOT" ] || { dispatch_bot "$key" "$urls"; return; }
  prompt="/review-by-agents $urls"
  case $key in
    */*) repo=${key%#*}; dir=$WORKSPACE/${repo#*/}
         [ -d "$dir/.git" ] || [ -f "$dir/.git" ] || { DEFER_REASON="레포 클론 없음 실패"; log "  $key $dir 클론이 없음"; return 1; } ;;
    *) dir=$WORKSPACE ;;
  esac
  IFS=$'\t' read -r pty sid <<< "$(session_of "$key")"
  live=$([ -n "$pty" ] && printf '%s\n' "$LIVE" | awk -F'\t' -v p="$pty" '$1==p {print $2"\t"$3}' | head -1)
  if [ -n "$live" ]; then
    IFS=$'\t' read -r handle last <<< "$live"
    now=$(( $(date +%s) * 1000 ))
    if [ $(( now - last )) -lt $BUSY_MS ]; then
      DEFER_REASON="세션 응답 중"; log "  $key 세션이 응답 중이라 다음 확인으로 미룸"; return 1
    fi
    orca terminal send --terminal "$handle" --text "$prompt" --enter --json >/dev/null 2>&1 \
      || { DEFER_REASON="기존 세션에 보내기 실패"; log "  $key 기존 세션에 보내기 실패"; return 1; }
    log "  $key → 기존 세션 $urls"; return 0
  fi
  # 탭은 못 찾았는데 대화가 아직 떠 있으면, 같은 대화를 두 곳에서 이어 쓰지 않도록 기다린다
  if [ -n "$sid" ] && pgrep -f -- "$sid" >/dev/null; then
    DEFER_REASON="기존 세션 탭을 찾지 못함"; log "  $key 세션 $sid 은 떠 있지만 탭을 찾지 못해 다음 확인으로 미룸"; return 1
  fi
  if [ -n "$sid" ] && [ -n "$(find ~/.claude/projects -name "$sid.jsonl" -print -quit 2>/dev/null)" ]; then
    claude_args="--resume $sid"; kind="이어 받은 세션"
  else
    sid=$(uuidgen | tr '[:upper:]' '[:lower:]'); claude_args="--session-id $sid"; kind="새 세션"
  fi
  handle=$(orca terminal create --worktree "$WORKTREE_SELECTOR" --title "🔍 리뷰 · ${key#*/}" \
      --command "cd $(quote "$dir") && claude $claude_args $(quote "$prompt")" --json 2>&1 \
    | grep -oE 'term_[0-9a-f-]+' | head -1)
  [ -n "$handle" ] || { DEFER_REASON="세션 띄우기 실패"; log "  $key 세션 띄우기 실패"; return 1; }
  pty=$(orca terminal show --terminal "$handle" --json 2>/dev/null | jq -r '.result.terminal.ptyId // empty')
  set_session "$key" "${pty:--}" "$sid"   # ptyId 를 못 얻어도 칸이 밀리지 않게 자리를 채운다
  command -v terminal-notifier >/dev/null && terminal-notifier -title "🔍 리뷰 세션 시작" \
    -subtitle "$key" -message "$urls" -sound Glass >/dev/null 2>&1 &
  log "  $key → $kind $urls"
}

check() {
  local reqs total new=0 sent=0
  : > "$DEFERRED"   # 못 보낸 요청은 매번 다시 시도하므로 사유도 매번 새로 쓴다
  # PC 를 껐다 켜서 꺼진 difit 를, Chat 탭이 열려 있는 리뷰만 같은 내용으로 다시 띄운다
  [ -z "$BOT" ] || bash ~/.claude/skills/review-by-self/difit-restore.sh 2>&1 | while IFS= read -r l; do log "  $l"; done
  if ! reqs=$(fetch_requests 2>&1); then
    log "확인 실패: $(printf '%s' "$reqs" | head -1)"; return
  fi
  total=$(printf '%s' "$reqs" | grep -c . || true)

  # 리뷰를 제출하거나 요청이 풀리면 목록에서 빠진다. 지워 둬야 재요청을 새 요청으로 잡는다
  printf '%s\n' "$reqs" > "$STATE/requests.tsv"
  printf '%s\n' "$reqs" | awk -F'\t' 'NF {print $1"#"$2}' | sort -u > "$STATE/current"
  local gone; gone=$(sort -u "$DISPATCHED" | comm -23 - "$STATE/current")
  [ -z "$gone" ] || printf '%s\n' "$gone" | while read -r id; do log "  $id 요청 해제 (리뷰 제출 또는 요청 취소)"; done
  sort -u "$DISPATCHED" | comm -12 - "$STATE/current" > "$DISPATCHED.tmp"; mv "$DISPATCHED.tmp" "$DISPATCHED"
  awk -F'\t' 'NR==FNR {keep[$1]=1; next} keep[$1]' "$DISPATCHED" "$DISPATCHED_AT" > "$DISPATCHED_AT.tmp"; mv "$DISPATCHED_AT.tmp" "$DISPATCHED_AT"

  # 아직 안 보낸 요청. 줄마다 "묶음키<TAB>repo#n<TAB>url"
  local pending; pending=$(printf '%s\n' "$reqs" | while IFS=$'\t' read -r repo n url title; do
    [ -n "$repo" ] || continue
    if grep -qxF "$repo#$n" "$DISPATCHED"; then
      rerequested_after_review "$repo" "$n" || continue
      grep -vxF "$repo#$n" "$DISPATCHED" > "$DISPATCHED.tmp"; mv "$DISPATCHED.tmp" "$DISPATCHED"
      log "  $repo#$n 리뷰 제출 뒤 재요청이라 다시 보냄"
    fi
    if has_my_pending_review "$repo" "$n"; then
      mark_dispatched "$repo#$n"; log "  $repo#$n 내 pending review 가 있어 리뷰 중으로 넘김"; continue
    fi
    printf '%s\t%s\t%s\n' "$(ticket_of "$title" "$repo#$n")" "$repo#$n" "$url"
  done)

  if [ -n "$pending" ]; then
    new=$(printf '%s\n' "$pending" | grep -c .)
    LIVE=$(live_terminals)
    local key
    for key in $(printf '%s\n' "$pending" | cut -f1 | sort -u); do
      local urls ids
      urls=$(printf '%s\n' "$pending" | awk -F'\t' -v k="$key" '$1==k {print $3}' | tr '\n' ' ' | sed 's/ $//')
      ids=$(printf '%s\n' "$pending" | awk -F'\t' -v k="$key" '$1==k {print $2}')
      DEFER_REASON=""
      if dispatch "$key" "$urls"; then
        mark_dispatched $ids; sent=$((sent + 1))
      else
        printf '%s\n' "$ids" | while read -r id; do printf '%s\t%s\n' "$id" "$DEFER_REASON"; done >> "$DEFERRED"
      fi
    done
  fi
  log "확인 · 요청 ${total}건 · 새 ${new}건 · 보냄 ${sent}건"
}

truncate() { perl -CSA -e 'my $s = $ARGV[0]; print length($s) > $ARGV[1] ? substr($s, 0, $ARGV[1]) . "\x{2026}" : $s' "$1" "$2"; }

C_RESET=$'\e[0m'; C_DIM=$'\e[2m'; C_BOLD=$'\e[1m'
C_GREEN=$'\e[32m'; C_YELLOW=$'\e[33m'; C_RED=$'\e[31m'; C_GRAY=$'\e[90m'; C_CYAN=$'\e[36m'
SEP=$''   # agnoster 와 같은 powerline 구분자

# 배경색 · 글자색 쌍을 받아 이어 붙인 powerline 띠를 그린다. 인자: "bg fg 텍스트" …
segments() {
  local prev="" seg bg fg text
  for seg in "$@"; do
    bg=${seg%% *}; seg=${seg#* }; fg=${seg%% *}; text=${seg#* }
    [ -z "$prev" ] || printf '\e[38;5;%sm\e[48;5;%sm%s' "$prev" "$bg" "$SEP"
    printf '\e[48;5;%sm\e[38;5;%sm %s ' "$bg" "$fg" "$text"
    prev=$bg
  done
  printf '\e[0m\e[38;5;%sm%s\e[0m\n' "$prev" "$SEP"
}

status_of() {  # $1 repo#n
  local reason
  reason=$(awk -F'\t' -v id="$1" '$1==id {print $2}' "$DEFERRED" | tail -1)
  if [ -n "$reason" ]; then
    case $reason in
      *실패*) printf '%s● 세션 실패%s' "$C_RED" "$C_RESET" ;;
      *) printf '%s● 세션 대기 중%s' "$C_YELLOW" "$C_RESET" ;;
    esac
  elif grep -qxF "$1" "$DISPATCHED"; then
    printf '%s● 리뷰 중%s' "$C_GREEN" "$C_RESET"
  fi
}

render() {
  local count
  count=$(grep -c . "$STATE/requests.tsv" 2>/dev/null || true)
  clear
  segments "24 255 $TAB_TITLE" "238 250 요청 ${count:-0}건" "236 245 확인 $(date '+%H:%M')" \
    "234 242 다음 $(date -v+"${INTERVAL}"S '+%H:%M') · $((INTERVAL / 60))분 간격"
  echo
  if [ "${count:-0}" = 0 ]; then
    printf '  %s리뷰 요청 없음%s\n' "$C_DIM" "$C_RESET"
  else
    while IFS=$'\t' read -r repo n url title; do
      [ -n "$repo" ] || continue
      local key label
      key=$(ticket_of "$title" "$repo#$n")
      label=$key; [ "$key" != "$repo#$n" ] || label="-"
      printf '  %s%-10s%s %-36s %s\n' "$C_BOLD$C_CYAN" "$label" "$C_RESET" "${repo#*/}#$n" "$(status_of "$repo#$n")"
      printf '  %-10s %s%s%s\n' "" "$C_DIM" "$(truncate "${title#"$label "}" 50)" "$C_RESET"
    done < "$STATE/requests.tsv"
  fi
  printf '\n  %sEnter 바로 확인 · Ctrl+C 종료%s\n' "$C_DIM" "$C_RESET"
}

# 한 번만 확인할 때는 화면을 그리지 않고, 이번 확인에서 남긴 기록만 출력한다
if [ "$ONCE" = 1 ]; then
  from=$(( $(wc -l < "$LOG" 2>/dev/null || echo 0) + 1 ))
  log "한 번 확인 · 세션 위치 $WORKTREE_SELECTOR"
  check
  tail -n +"$from" "$LOG"
  exit 0
fi

rename_tab "$TAB_TITLE"
[ -t 1 ] && printf '\e[?25l'   # 대시보드라 입력 커서를 숨긴다. 끝날 때 되돌린다
log "시작 · ${INTERVAL}초 간격 · 세션 위치 $WORKTREE_SELECTOR"
while :; do
  [ -t 1 ] && printf '\r\e[2K  %s⏳ 확인 중…%s' "$C_YELLOW" "$C_RESET"
  check
  render
  if [ -t 0 ]; then
    read -rs -t "$INTERVAL" _ && log "수동 확인"
  else
    sleep "$INTERVAL"
  fi
done
