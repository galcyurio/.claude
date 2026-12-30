#!/bin/sh
# Orca 워크스페이스 카드 상태를 전이시킨다. 규칙 본문은 ~/.claude/references/orca-status.md 를 따른다.
# usage: orca-workspace-status.sh <in-progress|my-turn|resume|in-review|completed|start> [--dry-run]
#   my-turn  사용자가 볼 차례(턴 종료, 권한 승인·질문 대기)로 넘긴다
#   start    세션이 열린 순간 Idle로 넘기되, 확인 필요 카드는 그대로 둔다. Orca가 앱을 다시 열며 세션을 복원해도 볼 차례를 잃지 않게 한다
#   resume   확인 필요 카드만 In progress로 되돌린다. 도구 호출마다 불리므로 Orca를 조회하기 전에 캐시로 거른다
#   In review와 관제 카드는 사용자가 프롬프트를 보낼 때만 옮긴다. 그 밖에 관제 카드에 볼 차례가 오면 읽지 않음 표시만 붙인다

set -u

# Orca 보드에서 열을 추가할 때 만들어진 id. 열 이름을 바꿔도 id는 그대로다.
MY_TURN_STATUS="status-4"
STANDBY_STATUS="status-5"

target="${1:-}"
dry_run="${2:-}"

case "$target" in
  in-progress | in-review | completed) status="$target" ;;
  start) status="completed" ;;
  my-turn) status="$MY_TURN_STATUS" ;;
  resume) status="in-progress" ;;
  *) exit 0 ;;
esac

# 훅 페이로드를 비우지 않으면 호출한 쪽이 파이프에서 막힐 수 있다.
payload=$(cat 2>/dev/null || printf '')

# Orca가 관리하는 세션이 아니면 아무것도 하지 않는다.
[ -n "${ORCA_WORKTREE_ID:-}" ] || exit 0

# 훅을 띄운 claude 프로세스를 부모를 따라 올라가며 찾는다.
agent_pid() {
  pid=$PPID
  for _ in 1 2 3 4; do
    case "$(ps -o comm= -p "$pid" 2>/dev/null)" in
      *claude) printf '%s' "$pid"; return 0 ;;
    esac
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    [ -n "$pid" ] && [ "$pid" -gt 1 ] || return 1
  done
  return 1
}

# Bash 백그라운드 작업은 셸 스냅샷을 불러오는 claude의 자식 셸로 돈다. 턴이 끝난 시점에 남아 있으면 아직 실행 중이다.
has_background_task() {
  ap=$(agent_pid) || return 1
  ps -axo ppid=,command= | awk -v p="$ap" '$1 == p && /shell-snapshots\/snapshot-/' | grep -q .
}

# 백그라운드 서브에이전트는 claude 프로세스 안에서 돌아 자식 셸로 보이지 않으므로 Stop 페이로드의 background_tasks로 확인한다.
has_background_agent() {
  printf '%s' "$payload" \
    | jq -e 'any(.background_tasks[]?; .type == "subagent" and .status == "running")' > /dev/null 2>&1
}

# 턴이 끝났어도 백그라운드 작업을 기다리는 중이면 사용자가 볼 차례가 아니다. 작업이 끝나 이어지는 턴이 마치면 그때 확인 필요로 온다.
# 사용자가 말을 건 것이 아니므로 in-progress와 구분해, In review와 관제 카드는 옮기지 않는다.
if [ "$target" = "my-turn" ] \
  && printf '%s' "$payload" | grep -Eq '"hook_event_name"[[:space:]]*:[[:space:]]*"Stop"' \
  && { has_background_task || has_background_agent; }; then
  target="waiting"
  status="in-progress"
fi

# 이 스크립트가 마지막으로 넣은 상태를 워크트리별로 기억한다.
cache_dir="${TMPDIR:-/tmp}/orca-workspace-status"
cache_file="$cache_dir/$(printf '%s' "$ORCA_WORKTREE_ID" | cksum | cut -d' ' -f1)"

if [ "$target" = "resume" ]; then
  [ "$(cat "$cache_file" 2>/dev/null)" = "$MY_TURN_STATUS" ] || exit 0
fi

# 리뷰어에게 리뷰를 요청한 명령이 실행된 경우에만 리뷰 대기로 넘긴다. PR만 만들고 리뷰어를 지정하지 않았으면 넘기지 않는다.
# 모든 Bash 호출에서 불리므로 로그를 남기기 전에 거른다.
requests_review() {
  # 명령을 &&·||·;·|·줄바꿈 단위로 나눠, gh로 시작하는 명령만 본다. 스크립트 본문에 문자열로 들어 있는 경우는 넘기지 않는다.
  segments=$(printf '%s\n' "$1" | sed -e 's/&&/\n/g' -e 's/||/\n/g' -e 's/[;|]/\n/g' | sed -e 's/^[[:space:]]*//')
  printf '%s\n' "$segments" | grep -Eq '^gh[[:space:]]+pr[[:space:]]+create(.*[[:space:]])?(--reviewer|-r)([[:space:]=]|$)' && return 0
  printf '%s\n' "$segments" | grep -Eq '^gh[[:space:]]+pr[[:space:]]+edit(.*[[:space:]])?--add-reviewer([[:space:]=]|$)' && return 0
  printf '%s\n' "$segments" | grep -E '^gh[[:space:]]+api[[:space:]].*requested_reviewers' | grep -Eq '(--method|-X)[[:space:]=]*POST' && return 0
  return 1
}

if [ "$target" = "in-review" ]; then
  command=$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null)
  requests_review "$command" || exit 0
fi

# 어떤 이벤트가 이 스크립트를 깨웠는지 추적한다.
printf '%s target=%s payload=%s\n' "$(date +%T)" "$target" \
  "$(printf '%s' "$payload" | tr -d '\n' | cut -c1-200)" \
  >> "${TMPDIR:-/tmp}/orca-workspace-status.log" 2>/dev/null || :

ORCA="${ORCA_CLI_COMMAND:-orca}"
command -v "$ORCA" > /dev/null 2>&1 || exit 0

# 세션이 사라진 뒤에는 cwd로 워크트리를 찾지 못하므로 id 셀렉터를 쓴다.
selector="id:$ORCA_WORKTREE_ID"

current=$("$ORCA" worktree show --worktree "$selector" --json 2>/dev/null \
  | sed -n 's/.*"workspaceStatus"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
  | head -1)

remember() {
  mkdir -p "$cache_dir" 2>/dev/null && printf '%s' "$1" > "$cache_file" 2>/dev/null || :
}

# 이미 목표 상태면 호출하지 않는다.
if [ "$current" = "$status" ]; then
  remember "$status"
  exit 0
fi

# 사용자가 카드를 직접 옮겼으면 resume은 건드리지 않는다.
if [ "$target" = "resume" ] && [ "$current" != "$MY_TURN_STATUS" ]; then
  remember "$current"
  exit 0
fi

# 세션이 새로 열려도 사용자가 아직 확인하지 않은 확인 필요 카드는 Idle로 묻지 않는다.
if [ "$target" = "start" ] && [ "$current" = "$MY_TURN_STATUS" ]; then
  remember "$current"
  exit 0
fi

# PR이 리뷰를 기다리는 카드와 사용자가 세워 둔 관제 카드는 사용자가 다시 말을 걸 때만 옮긴다.
# 그러면 In progress를 거쳐 턴이 끝날 때 확인 필요로 온다.
# 말을 걸지 않았는데 관제 카드에 볼 차례가 오면 열은 그대로 두고 사이드바에 읽지 않음 표시만 붙인다.
if { [ "$current" = "in-review" ] || [ "$current" = "$STANDBY_STATUS" ]; } && [ "$target" != "in-progress" ]; then
  if [ "$current" = "$STANDBY_STATUS" ] && [ "$target" = "my-turn" ] && [ "$dry_run" != "--dry-run" ]; then
    "$ORCA" worktree set --worktree "$selector" --unread --json > /dev/null 2>&1 || :
  fi
  remember "$current"
  exit 0
fi

if [ "$dry_run" = "--dry-run" ]; then
  printf 'dry-run: %s -> %s\n' "${current:-unknown}" "$status"
  exit 0
fi

"$ORCA" worktree set --worktree "$selector" --workspace-status "$status" --json > /dev/null 2>&1 || exit 0
remember "$status"
