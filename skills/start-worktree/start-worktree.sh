#!/usr/bin/env bash
# start-worktree.sh
# Jira 이슈 하나를 worktree에서 착수한다. 유휴 worktree를 재사용하거나 새로 만들고,
# 브랜치를 끊고, 현재 claude 세션을 그 자리로 옮긴 뒤 원래 탭을 닫는다.
# 스크립트를 부른 자리 자체가 유휴 조건을 만족하면 거기서 브랜치만 끊고, 세션 이사와
# 탭 닫기를 건너뛴 채 탭 제목만 이슈 키로 바꾼다.
# 에픽의 상위 base 자리(접미사 없는 feature-base/* 를 문 worktree)에서 불리면 그 세션은
# 에픽 전체를 보는 오케스트레이터이므로 옮기지 않는다. 자리만 준비하고 그 자리에 새 세션을
# 띄워 --handoff 내용을 넘긴 뒤, 이 탭은 그대로 둔다.
#
# 사용법: start-worktree.sh <JIRA-KEY> [옵션]
#   --base <ref>      작업 브랜치를 끊을 지점 (기본: 에픽의 feature-base, 없으면 develop)
#   --pool <ref>      유휴 worktree를 찾는 기준 base (기본: --base 값)
#   --slot <접미사>   유휴 자리를 찾을 슬롯 계열 (기본: 숫자 접미사 슬롯만)
#   --branch <name>   작업 브랜치 이름을 직접 지정
#   --summary <제목>  탭 제목에 붙일 이슈 제목 (대괄호 prefix를 뗀 핵심 제목)
#   --library         자리의 prnd-library 서브모듈에도 같은 이름의 작업 브랜치를 끊는다
#   --new             유휴 worktree를 찾지 않고 새로 만든다
#   --no-move         세션을 옮기지 않는다 (자리만 준비)
#   --handoff <내용>  오케스트레이터 자리에서 불렸을 때 새 세션에 넘길 작업 인계 내용 (그 자리에선 필수)
#   --move            오케스트레이터 자리에서도 이 세션째 옮긴다 (사용자가 명시했을 때만)
#   --dry-run         파괴적 동작 없이 계획만 출력
set -euo pipefail

die() { echo "[오류] $*" >&2; exit 1; }
warn() { echo "[경고] $*" >&2; }
info() { echo "$*"; }

# orca 카드 이름에 쓰는 앱 이름. start-feature.sh의 같은 함수와 값을 맞춘다.
app_label() {
  case "$1" in
    heydealer-android) echo "고객" ;;
    heydealer-for-dealer-android) echo "딜러" ;;
    heydealer-call-android) echo "딜러-콜" ;;
    heydealer-inspector-android) echo "평가사" ;;
    heydealer-inspector-call-android) echo "평가사-콜" ;;
    revolt-android) echo "리볼트" ;;
    techbay-reconditioning-android) echo "테크베이-공업사" ;;
    techbay-admin-android) echo "테크베이-어드민" ;;
    techbay-call-android) echo "테크베이-콜" ;;
    *) echo "$1" ;;
  esac
}

# 세션 이사 함수는 move-worktree와 함께 쓴다.
source "$(dirname "$0")/session-move.sh"

# 이 스크립트가 실행된 자리의 worktree 경로. git worktree list가 내는 표기를 그대로
# 돌려주므로 다른 경로 값과 문자열로 비교할 수 있다. 심볼릭 링크 때문에 표기가 달라질
# 수 있어 -ef 로 같은 디렉토리인지 확인한 뒤 목록 쪽 표기를 택한다.
current_worktree_path() {
  local top wt
  top="$(git rev-parse --path-format=absolute --show-toplevel 2>/dev/null || true)"
  [ -n "$top" ] || return 0
  while IFS= read -r wt; do
    [ -n "$wt" ] || continue
    if [ "$wt" -ef "$top" ]; then printf '%s' "$wt"; return 0; fi
  done < <(git worktree list --porcelain | awk '/^worktree /{print $2}')
}

# 브랜치를 물고 있는 worktree 경로. 비어 있으면 어느 자리도 물고 있지 않다.
branch_holder() {
  git worktree list --porcelain | awk -v b="branch refs/heads/$1" '
    /^worktree /{p=substr($0,10)}
    $0==b{print p}'
}

# 자리 선점 표시. 유휴 자리를 고른 뒤 그 자리에 작업 브랜치를 checkout하기까지 fetch·pull이
# 끼어 수 초가 걸리는데, 그 사이 동시에 돈 다른 실행도 같은 자리를 유휴로 판정해 두 세션이
# 한 자리에 겹쳤다. 고르는 순간 mkdir로 원자적으로 표시를 남겨 다른 실행이 그 자리를 건너뛰게 한다.
# 표시는 자리 이름 단위이며 새로 만들 자리의 번호에도 같은 표시를 쓴다.
#
# 표시는 PID 주인이 사라졌거나 CLAIM_TTL초가 지나면 남은 것으로 보고 회수한다. 정상 경로는
# checkout 직후와 EXIT trap에서 지우지만, 강제 종료나 PID 재사용으로 표시가 영영 남아 그 자리가
# 후보에서 계속 빠지는 일을 시간 제한으로 막는다.
CLAIM_TTL=600
claims_dir="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)/start-worktree-claims"

# 선점에 성공하면 0을 돌려준다. 명령 치환의 서브셸에서 불려도 $$는 이 스크립트의 PID다.
claim_slot() {
  local d="$claims_dir/$(basename "$1")" pid age
  mkdir -p "$claims_dir"
  if mkdir "$d" 2>/dev/null; then echo $$ > "$d/pid"; return 0; fi
  pid="$(cat "$d/pid" 2>/dev/null || true)"
  age=$(( $(date +%s) - $(stat -f %m "$d" 2>/dev/null || echo 0) ))
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ "$age" -lt "$CLAIM_TTL" ]; then
    return 1
  fi
  rm -rf "$d"
  mkdir "$d" 2>/dev/null || return 1
  echo $$ > "$d/pid"
}

# 이 실행이 남긴 선점 표시를 모두 지운다. 표시는 서브셸에서 만들어지므로 경로를 변수로
# 들고 오지 않고 PID로 찾는다.
release_claims() {
  local f
  for f in "$claims_dir"/*/pid; do
    [ -f "$f" ] && [ "$(cat "$f" 2>/dev/null)" = "$$" ] && rm -rf "$(dirname "$f")"
  done
  return 0
}
trap release_claims EXIT

# 새 자리 이름의 stem. 자리 이름 끝의 번호와 그 자리가 물 base 사본의 접미사가 짝을
# 이뤄야 하므로(release-worktree가 그 대응으로 되돌아갈 사본을 찾는다), 풀 base를 그대로
# 물고 있는 상위 자리 이름을 stem으로 쓴다. 풀 base가 develop이면 메인 worktree가 그
# 자리다. 상위 자리가 없으면 이름만으로 짓는다 — 계열을 지목받았으면 <repo>-<계열>,
# 에픽 base면 <repo>-<에픽키>, 그 외에는 <repo> 자체다.
#
# 이슈키를 stem으로 쓰면 안 된다. <repo>-<이슈키> 자리는 에픽 슬롯 계열에서 벗어나
# 다음 착수의 유휴 후보에서 빠지고, 접미사에 짝이 될 base 사본이 없어 release-worktree가
# 되돌아갈 자리를 찾지 못한다. 2026-09-10 HDA-22895에서 이 자리가 반납될 때
# feature-base/HDA-22882-activity-reward-HDA-22895 라는 엉뚱한 사본이 만들어졌다.
worktree_stem() {
  local pool="$1" slot="${2:-}" parent_wt="${3:-}" repo key rest
  if [ -n "$parent_wt" ]; then basename "$parent_wt"; return; fi
  repo="$(basename "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")")"
  if [ -n "$slot" ]; then printf '%s' "$repo-$slot"; return; fi
  case "$pool" in
    feature-base/*)
      key="${pool#feature-base/}"
      rest="${key#*-}"
      printf '%s' "$repo-${key%%-*}-${rest%%-*}"
      ;;
    *) printf '%s' "$repo" ;;
  esac
}

# 메인 worktree 옆에 <stem>-N 형식으로 비어 있는 자리를 정한다. stem 자리(메인이거나
# start-feature가 만든 상위 base 자리)는 이미 있거나 그 스킬이 만들 몫이므로, 여기서
# 만드는 자리에는 항상 번호가 붙는다.
# 번호는 자리 디렉토리와 base 사본 브랜치가 함께 비어 있는 값을 고른다. 둘이 어긋나면
# 자리 이름으로 사본을 찾을 수 없다.
next_worktree_path() {
  local stem_name="$1" pool_base="$2" parent stem n=2
  parent="$(dirname "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")")"
  stem="$parent/$stem_name"
  # 선점한 뒤에 비어 있는지를 다시 본다. 다른 실행이 자리를 만들고 표시를 이미 지웠을 수 있다.
  while [ -e "$stem-$n" ] || [ -n "$(branch_holder "$pool_base-$n")" ] \
    || ! claim_slot "$stem-$n" \
    || [ -e "$stem-$n" ] || [ -n "$(branch_holder "$pool_base-$n")" ]; do
    n=$((n+1))
  done
  printf '%s-%s' "$stem" "$n"
}

# 자리에서 작업 브랜치를 끊는다. 분기 지점이 그 자리가 물고 있는 풀 base와 같으면 그
# 브랜치를 최신화한 뒤 끊고, 다르면(형제 이슈 브랜치 위에 얹는 경우) 자리가 문 브랜치는
# 그대로 두고 base의 원격 tip 커밋에서 끊는다. start-point로 커밋 id를 주면 원격 ref를
# 붙이지 않으므로 upstream이 자동으로 걸리지 않는다(rules/git.md).
cut_work_branch() {
  local wt="$1" base="$2" branch="$3" pool="$4" start_commit
  if [ "$base" = "$pool" ]; then
    git -C "$wt" fetch origin "$base"
    git -C "$wt" pull --ff-only \
      || die "자리가 물고 있는 브랜치가 원격과 갈라졌습니다. 강제로 맞추지 않고 중단합니다."
    git -C "$wt" checkout -b "$branch"
    return
  fi
  git -C "$wt" fetch origin "$base" \
    || warn "원격에서 $base 를 가져오지 못했습니다. 로컬 ref로 진행합니다."
  start_commit="$(git -C "$wt" rev-parse --verify --quiet "refs/remotes/origin/$base" || true)"
  [ -n "$start_commit" ] \
    || start_commit="$(git -C "$wt" rev-parse --verify --quiet "refs/heads/$base" || true)"
  [ -n "$start_commit" ] || die "base를 찾지 못했습니다: $base"
  git -C "$wt" checkout -b "$branch" "$start_commit"
}

# 자리의 라이브러리 서브모듈 경로. 서브모듈이 없는 저장소면 비어 있다.
library_path() {
  git -C "$1" config --file .gitmodules --get submodule.prnd-library.path 2>/dev/null || true
}

# 자리의 라이브러리 서브모듈에서 앱과 같은 이름의 작업 브랜치를 끊는다. 앱과 라이브러리를
# 한 저장소처럼 다루려는 것이다 — 라이브러리 코드는 전용 클론이 아니라 이 서브모듈에서
# 고쳐야 앱 Gradle이 push 없이 그 트리를 그대로 컴파일한다.
#
# 시작점은 앱이 따르는 base와 같은 이름을 라이브러리 원격에서 찾는다. 형제 이슈 브랜치
# 위에 얹는 경우(분기 지점), 에픽 feature-base(풀 base), develop 순서로 처음 있는 것을 쓴다.
# 포인터 커밋에 이름만 붙이면 포인터가 release 브랜치에 있을 때 develop보다 뒤처져 PR에
# 남의 차이가 섞인다. start-point로 커밋 id를 주므로 upstream은 걸리지 않는다(rules/git.md).
#
# 포인터 bump와 .gitmodules branch 갱신은 git-submodule-update 스킬의 몫이라 손대지 않는다.
#
# 앱과 라이브러리의 에픽 base는 이름이 다를 수 있다. 2026-10-13에 라이브러리 base는 market
# 없이 feature-base/HDA-23273-installment-calculator 로 만들어졌고, 리볼트 에픽 HDA-23292는
# 다른 에픽 키인 그 base를 함께 쓴다. 그래서 풀 base와 같은 이름이 없으면 두 단서를 차례로 본다.
#   1. 앱 풀 base의 .gitmodules가 추적하는 라이브러리 브랜치 — feature-base/* 일 때만.
#      에픽이 라이브러리 base를 따르기로 했다는 기록이라 키가 달라도 맞는다.
#      release/* 는 아직 라이브러리 base로 bump하지 않은 상태라 시작점으로 쓰지 않는다.
#   2. 같은 에픽 키의 feature-base — 하나일 때만.
library_epic_base() {
  local lib="$1" ref="$2" wt="${3:-}" key rest found tracked
  case "$ref" in feature-base/*) ;; *) return 1 ;; esac
  if [ -n "$wt" ]; then
    tracked="$(git -C "$wt" config --blob "origin/$ref:.gitmodules" \
      --get submodule.prnd-library.branch 2>/dev/null || true)"
    case "$tracked" in
      feature-base/*) printf '%s' "$tracked"; return 0 ;;
    esac
  fi
  rest="${ref#feature-base/}"
  key="${rest%%-*}-$(printf '%s' "${rest#*-}" | cut -d- -f1)"
  found="$(git -C "$lib" for-each-ref --format='%(refname:short)' \
    "refs/remotes/origin/feature-base/$key" "refs/remotes/origin/feature-base/$key-*")"
  [ -n "$found" ] && [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" = 1 ] || return 1
  printf '%s' "${found#origin/}"
}

library_note=""
cut_library_branch() {
  local wt="$1" base="$2" branch="$3" pool="$4" sub lib ref start_commit=""
  sub="$(library_path "$wt")"
  if [ -z "$sub" ]; then
    warn "라이브러리 서브모듈이 없는 저장소라 라이브러리 브랜치를 건너뜁니다."
    return 0
  fi
  lib="$wt/$sub"
  # 유휴 자리를 재사용하면 pull이 포인터를 옮겼을 수 있으므로 앱 브랜치가 기록한 커밋에 먼저 맞춘다.
  git -C "$wt" submodule update --init -- "$sub" \
    || die "서브모듈을 앱 브랜치 기준으로 맞추지 못했습니다. 앱 브랜치 $branch 는 이미 만들어졌습니다."
  [ -z "$(git -C "$lib" status --porcelain --untracked-files=no)" ] \
    || die "서브모듈에 미커밋 변경이 있어 라이브러리 브랜치를 끊지 않습니다: $lib (앱 브랜치 $branch 는 이미 만들어졌습니다)"
  git -C "$lib" fetch origin \
    || warn "라이브러리 원격을 가져오지 못했습니다. 로컬 ref로 진행합니다."
  for ref in "$base" "$pool" "$(library_epic_base "$lib" "$pool" "$wt" || true)" develop; do
    [ -n "$ref" ] || continue
    start_commit="$(git -C "$lib" rev-parse --verify --quiet "refs/remotes/origin/$ref^{commit}" || true)"
    if [ -n "$start_commit" ]; then break; fi
  done
  [ -n "$start_commit" ] || die "라이브러리 원격에서 시작점을 찾지 못했습니다 ($base, $pool, develop)."
  git -C "$lib" checkout -b "$branch" "$start_commit"
  library_note="라이브러리도 $sub 에서 $branch (base origin/$ref)를 물었다"
  info "  라이브러리 브랜치: $lib ($branch, base origin/$ref)"
}

# 새로 만든 자리를 orca 보드에서 어느 자리 밑에 붙일지 정한다.
# 기준은 풀 base(계열을 지목받았으면 <풀 base>-<계열>) 브랜치를 그대로 물고 있는 자리다.
# start-feature가 만든 상위 base worktree가 여기 해당하고, 풀 base가 develop으로
# 내려가면 develop을 문 메인 worktree가 부모가 된다. 실제 등록 상태도 그렇게 되어 있어
# develop-2·develop-3 자리는 메인을, develop-AGP-10-migration-2 자리는 계열의 상위 자리를
# 부모로 물고 있다(2026-09-09 실측).
parent_worktree_path() {
  local pool="$1" slot="${2:-}" ref wt br
  ref="$pool${slot:+-$slot}"
  while IFS= read -r wt; do
    [ -n "$wt" ] || continue
    br="$(git -C "$wt" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
    if [ "$br" = "$ref" ]; then printf '%s' "$wt"; return 0; fi
  done < <(git worktree list --porcelain | awk '/^worktree /{print $2}')
}


issue_key=""
opt_base=""
opt_pool=""
opt_slot=""
opt_branch=""
opt_summary=""
opt_new=0
opt_library=0
opt_no_move=0
opt_move=0
opt_handoff=""
opt_dry_run=0

while [ $# -gt 0 ]; do
  case "$1" in
    --base) opt_base="${2:-}"; shift 2 ;;
    --pool) opt_pool="${2:-}"; shift 2 ;;
    --slot) opt_slot="${2:-}"; shift 2 ;;
    --branch) opt_branch="${2:-}"; shift 2 ;;
    --summary) opt_summary="${2:-}"; shift 2 ;;
    --new) opt_new=1; shift ;;
    --library) opt_library=1; shift ;;
    --no-move) opt_no_move=1; shift ;;
    --move) opt_move=1; shift ;;
    --handoff) opt_handoff="${2:-}"; shift 2 ;;
    --dry-run) opt_dry_run=1; shift ;;
    -*) die "알 수 없는 옵션: $1" ;;
    *) issue_key="$1"; shift ;;
  esac
done

# 라이브러리 서브모듈 안에서 불렸으면 앱 저장소로 올라간다. 그대로 두면 git-common-dir가
# .git/[worktrees/<자리>/]modules/prnd-library 를 가리켜, 라이브러리 저장소를 기준으로 자리를
# 찾고 그 저장소의 worktree를 엉뚱한 위치에 새로 만든다.
superproject="$(git rev-parse --show-superproject-working-tree 2>/dev/null || true)"
if [ -n "$superproject" ]; then
  info "서브모듈 안에서 불렸으므로 앱 저장소 기준으로 진행합니다: $superproject"
  cd "$superproject"
fi

[ -n "$issue_key" ] || die "Jira 키가 필요합니다. 사용법: start-worktree.sh <JIRA-KEY>"
[ -n "$opt_base" ] || die "base 브랜치가 필요합니다. SKILL.md가 --base로 넘깁니다."
[ -n "$opt_branch" ] || die "작업 브랜치 이름이 필요합니다. SKILL.md가 --branch로 넘깁니다."
base_ref="$opt_base"
# 유휴 자리를 찾는 기준. 지정하지 않으면 분기 지점과 같다 — 에픽 base에서 그대로
# 끊는 통상적인 경우다.
pool_ref="${opt_pool:-$opt_base}"
slot_name="$opt_slot"
work_branch="$opt_branch"
# 탭 제목. 이슈 키만 있으면 보드와 탭 목록에서 어떤 작업인지 읽히지 않으므로 제목을
# 함께 붙인다. 제목을 넘겨받지 못하면 키만 쓴다 — 스킬 밖에서 손으로 부르는 경우다.
tab_title="$issue_key${opt_summary:+ $opt_summary}"

# 오케스트레이터 판정. 스크립트를 부른 자리가 풀 base 그 자체(접미사 없는 feature-base/*)를
# 물고 있으면 에픽의 상위 base 자리이고, 거기서 도는 세션은 하위 이슈들을 지휘하는
# 오케스트레이터다. 이 세션을 하위 자리로 옮기면 에픽의 지휘 세션이 사라지므로(2026-11-19
# HDA-23929 착수 때 실제로 옮겨져 되돌렸다) 기본 동작을 "새 세션 열기"로 바꾼다.
# 새 세션은 대화 이력이 없으므로 인계 내용이 없으면 자리를 만들기 전에 멈춘다.
#
# 슬롯 계열을 쓰는 에픽(풀 base가 develop)은 계열의 기준 자리(develop-<계열>)가 상위 자리다.
# 2026-11-30 HDA-23915 착수 때 develop-HDA-23524 자리의 오케스트레이터가 이 판정에서 빠져
# 하위 자리로 옮겨졌다.
#
# 에픽이 없어 풀 base가 develop인 이슈는 develop을 문 메인 자리가 상위 자리다.
# 2026-12-04 HDA-24206 착수 때 --slot 없이 불려 메인 자리의 세션이 하위 자리로 옮겨졌다.
orchestrator=0
caller_branch="$(git symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
if [ "$caller_branch" = "$pool_ref" ]; then
  orchestrator=1
elif [ -n "$slot_name" ] && [ "$caller_branch" = "$pool_ref-$slot_name" ]; then
  orchestrator=1
fi
if [ "$orchestrator" = 1 ] && [ "$opt_move" = 0 ] && [ "$opt_no_move" = 0 ] && [ -z "$opt_handoff" ]; then
  die "오케스트레이터 자리($caller_branch)에서 불렸습니다. 이 세션은 옮기지 않고 새 세션을 띄우므로, 새 세션에 넘길 작업 내용을 --handoff 로 주세요. (이 세션째 옮기려면 --move)"
fi

# 재사용할 수 있는 자리인지 판정하는 조건을 여기에 모아 둔다.
# 조건: 메인이 아니고, 브랜치가 <pool>-<접미사>, upstream이 origin/<pool>,
#       미커밋 변경 없음.
#
# 여기서 쓰는 기준은 작업 브랜치를 끊을 지점(--base)이 아니라 그 자리가 속한 에픽
# base(--pool)다. 형제 이슈 브랜치 위에 얹으려고 --base를 그 브랜치로 지정하더라도
# 자리를 찾는 기준은 바뀌지 않아야 한다. 두 개념을 한 값으로 묶으면 에픽의 유휴
# 자리가 후보에서 빠져 매번 새 worktree가 생긴다.
#
# 메인 제외가 핵심이다. heydealer-android와 revolt-android 같은 메인 worktree도
# develop을 물고 upstream이 origin/develop이며 대개 깨끗해서, 이 조건이 없으면
# 메인이 후보로 잡혀 그 위에 작업 브랜치가 만들어진다(spec 3절).
#
# 접미사가 없는 <base> 자체도 같은 이유로 뺀다. 그 자리는 start-feature가 만든 상위
# base worktree여서, 재사용하면 에픽의 기준 자리가 작업 브랜치로 덮여 사라진다.
# 하위 작업용 자리는 <base>-2, <base>-3처럼 접미사를 달고 upstream만 origin/<base>를
# 가리키므로, 브랜치 이름의 접미사 유무로 상위와 하위가 갈린다.
#
# 접미사는 두 성격으로 갈리며 섞이면 안 된다. 숫자 접미사(develop-2, develop-3)는 어느
# 이슈나 받는 범용 슬롯이고, 이름 접미사(develop-AGP-10-migration)는 특정 에픽 전용으로
# 만들어 둔 슬롯이다. 두 번째 인자로 계열 이름을 받아 후보를 그 계열로 한정하며, 비어
# 있으면 범용 슬롯만 후보가 된다. 이 구분이 없으면 원격 feature-base가 없는 에픽에서
# 풀 base가 develop으로 내려가는 순간 두 성격이 한 후보군에 섞이고, 최종 선택이 디렉토리
# mtime 1초 차이에 좌우된다(2026-09-08 실측: 후보 4자리의 mtime이 2초 안에 몰려 있었다).
#
# 계열 안에서도 상위와 하위가 갈린다. develop-AGP-10-migration 자리는 그 계열의 상위 base
# worktree이므로 접미사 없는 <base> 자리와 똑같이 후보에서 빼고, develop-AGP-10-migration-2
# 처럼 숫자 사본을 문 자리만 받는다. 상위 자리를 작업 브랜치로 덮으면 그 계열의 기준
# 자리가 사라지고 release-worktree가 되돌아갈 사본도 없어진다.
#
# 순회로 고르는 자리와 "지금 서 있는 자리"가 같은 기준으로 걸러져야 하므로 이 조건을
# 함수 하나로 묶고 두 경로에서 함께 쓴다.
is_idle_candidate() {
  local wt="$1" pool="$2" slot="${3:-}" main_wt="$4" br up suffix sub sub_br
  [ -n "$wt" ] || return 1
  [ "$wt" != "$main_wt" ] || return 1
  br="$(git -C "$wt" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
  [ -n "$br" ] || return 1
  case "$br" in "$pool"-*) ;; *) return 1 ;; esac
  suffix="${br#"$pool"-}"
  if [ -n "$slot" ]; then
    # 지목받은 계열의 숫자 사본만 받는다. 접미사가 계열 이름뿐인 자리는 상위 base다.
    case "$suffix" in
      "$slot"-[0-9]|"$slot"-[0-9][0-9]) ;;
      *) return 1 ;;
    esac
  else
    # 범용 슬롯만 받는다. 이름 접미사 자리는 지목받을 때만 쓴다.
    case "$suffix" in
      [0-9]|[0-9][0-9]) ;;
      *) return 1 ;;
    esac
  fi
  up="$(git -C "$wt" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)"
  [ "$up" = "origin/$pool" ] || return 1
  [ -z "$(git -C "$wt" status --porcelain --untracked-files=no --ignore-submodules=all)" ] || return 1
  # 라이브러리 서브모듈이 작업 브랜치를 물고 있으면 반납이 덜 된 자리다. base 이름
  # (develop, release/*, feature-base/*)을 문 것은 작업 흔적이 아니므로 그대로 받는다.
  sub="$(library_path "$wt")"
  if [ -n "$sub" ]; then
    sub_br="$(git -C "$wt/$sub" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
    case "$sub_br" in
      ""|develop|main|master|release/*|feature-base/*) ;;
      *) return 1 ;;
    esac
  fi
  return 0
}

find_idle_worktree() {
  local pool="$1" slot="${2:-}" main_wt wt n cur
  main_wt="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")"

  # 스킬을 부른 자리가 그대로 후보 자격을 갖추면 다른 후보를 보지 않고 그 자리를 쓴다.
  # 하위 worktree에서 착수하는 경우인데, 이미 서 있는 자리를 두고 옆자리로 세션을 옮기면
  # 지금 자리가 유휴로 남고 사람만 이동하게 된다. 자격 판정 기준은 순회와 완전히 같으므로
  # 조건이 하나라도 어긋나면 아래 순회로 내려가 상위에서 부른 것과 똑같이 동작한다.
  cur="$(current_worktree_path)"
  if is_idle_candidate "$cur" "$pool" "$slot" "$main_wt" && claim_slot "$cur"; then
    printf '%s' "$cur"; return
  fi

  # 번호가 작은 자리부터 선점을 시도한다. 선점한 뒤에 자격을 다시 보는 이유는, 다른 실행이 그
  # 자리에 작업 브랜치를 끊고 표시를 이미 지웠다면 처음 판정이 낡은 결과이기 때문이다.
  while IFS=' ' read -r n wt; do
    [ -n "$wt" ] || continue
    claim_slot "$wt" || continue
    if is_idle_candidate "$wt" "$pool" "$slot" "$main_wt"; then printf '%s' "$wt"; return; fi
  done < <(
    git worktree list --porcelain | awk '/^worktree /{print $2}' | while IFS= read -r wt; do
      is_idle_candidate "$wt" "$pool" "$slot" "$main_wt" || continue
      n="${wt##*-}"
      [[ "$n" =~ ^[0-9]+$ ]] || n=999999
      printf '%s %s\n' "$n" "$wt"
    done | sort -n
  )
}

# orca 보드에서 새 자리를 상위 base 자리 밑에 붙인다. 연결하지 않으면 카드가 최상위로
# 떠서 어느 피처의 자리인지 보드에서 읽히지 않는다. 상위 자리가 없으면(풀 base를 문
# 자리가 하나도 없는 경우) 연결하지 않고 넘어간다.
# 부모 selector는 path:<경로>를 쓴다. worktree set 은 worktree:<id> 형식을 받지 않아
# selector_not_found로 실패한다(worktree create 의 selector 목록과 다르다).
# 카드 이름도 start-feature가 만든 하위 자리와 같은 `<앱> <번호>`로 고정한다. 이름을
# 두지 않으면 카드가 연결된 Jira 제목을 대신 보여 주고, 그 제목은 착수 시점 값에 머문다.
link_parent_worktree() {
  local wt="$1" parent="$2" wt_id label
  if [ -z "$parent" ] || [ "$parent" = "$wt" ]; then
    info "  상위 worktree가 없어 부모 연결을 건너뜁니다 (풀 base: $pool_ref${slot_name:+-$slot_name})"
    return 0
  fi
  label="$(app_label "$(basename "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")")") ${wt##*-}"
  if wt_id="$(wait_orca_worktree "$wt")"; then
    info "  상위 worktree 연결: $parent (카드 이름: $label)"
    "$ORCA" worktree set --worktree "id:$wt_id" \
      --parent-worktree "path:$parent" --display-name "$label" --json > /dev/null \
      || warn "orca 부모 연결에 실패했습니다. 앱에서 직접 연결해 주세요: $parent"
  else
    warn "orca가 아직 인식하지 못해 부모 연결을 건너뜁니다: $wt"
  fi
}

# orca 카드에 Jira 이슈를 붙인다. orca는 브랜치 이름으로 Jira를 찾아 주지 않고, 공식
# 흐름은 worktree create 때 이슈를 넘기는 것인데 이 스크립트는 git worktree add로 자리를
# 만들므로 여기서 따로 붙인다.
# 전체 URL로 넣으면 Jira 조회 없이 linkedItems에만 저장돼 카드에 표시되지 않는다. 키를
# 넘겨야 연결된 Jira 사이트에서 조회해 제목까지 채운다(실측).
# 재사용한 자리에는 앞선 이슈의 링크가 남아 있으므로, 다른 Jira 링크는 먼저 떼어 낸다.
link_jira_issue() {
  local wt="$1" key="$2" wt_id url
  if ! wt_id="$(wait_orca_worktree "$wt")"; then
    warn "orca가 아직 인식하지 못해 Jira 연결을 건너뜁니다: $wt"
    return 0
  fi
  "$ORCA" reference list --worktree "id:$wt_id" 2>/dev/null \
    | awk -F '\t' -v key="$key" '$2 ~ /^\["jira"/ && $1 !~ ("/browse/" key "$") {print $1}' \
    | while IFS= read -r url; do
        "$ORCA" reference remove "$url" --worktree "id:$wt_id" > /dev/null \
          || warn "앞선 Jira 링크를 떼지 못했습니다: $url"
      done
  info "  Jira 연결: $key"
  "$ORCA" reference add "$key" --worktree "id:$wt_id" > /dev/null \
    || warn "orca에 Jira 링크를 붙이지 못했습니다. 직접 실행해 주세요: orca reference add $key --worktree path:$wt"
}

# 작업 브랜치를 물고 있는 worktree 경로. 없으면 비어 있다.
worktree_with_branch() {
  git worktree list --porcelain | awk -v ref="refs/heads/$1" '
    /^worktree /{wt=substr($0, 10)}
    $0 == "branch " ref {print wt; exit}'
}

target_worktree=""
# 고른 자리가 지금 서 있는 자리와 같은지를 뒤의 세션 이사 단계까지 들고 간다.
reused_current=0
# 작업 브랜치가 이미 있으면 새 자리를 고르지 않는다. 앞선 착수가 브랜치를 끊은 뒤 중단되면
# (2026-10-30 실측: init.sh의 서브모듈 clone 도중 중단) 그 자리는 작업 브랜치를 물어 유휴
# 판정에서 빠지므로, 확인 없이 진행하면 새 자리를 하나 더 만든 뒤 checkout -b에서야 실패하고
# 새 자리가 고아로 남는다. 브랜치를 문 자리가 있으면 그 자리에서 남은 단계를 이어 가고,
# 브랜치만 있고 자리가 없으면 어느 쪽이 맞는지 판단할 수 없으므로 멈춘다.
resumed=0
if git rev-parse --verify --quiet "refs/heads/$work_branch" > /dev/null; then
  target_worktree="$(worktree_with_branch "$work_branch")"
  [ -n "$target_worktree" ] \
    || die "작업 브랜치 $work_branch 가 이미 있지만 물고 있는 worktree가 없습니다. 브랜치를 지우거나 다른 이름으로 다시 실행하세요."
  resumed=1
  [ "$target_worktree" != "$(current_worktree_path)" ] || reused_current=1
fi
if [ "$resumed" = 0 ] && [ "$opt_new" = 0 ]; then
  target_worktree="$(find_idle_worktree "$pool_ref" "$slot_name")"
  if [ -n "$target_worktree" ] && [ "$target_worktree" = "$(current_worktree_path)" ]; then
    reused_current=1
  fi
fi

if [ "$resumed" = 1 ]; then
  pick_reason="중단된 착수가 남긴 자리를 이어 썼다"
  info "[1/3] 작업 브랜치를 이미 문 자리를 이어 씁니다: $target_worktree ($work_branch)"
  if [ "$opt_dry_run" = 1 ]; then
    info "[dry-run] 실제로는 init.sh와 상위 연결을 다시 수행합니다."
    exit 0
  fi
  release_claims
  # 중단 지점을 알 수 없으므로 브랜치 이후 단계를 모두 다시 밟는다. init.sh는 재실행해도
  # 기존 항목을 덮어쓰지 않는다.
  bash "$(dirname "$0")/init.sh" "$target_worktree"
  if [ "$opt_library" = 1 ]; then
    lib_sub="$(library_path "$target_worktree")"
    if [ -n "$lib_sub" ] && ! git -C "$target_worktree/$lib_sub" rev-parse --verify --quiet "refs/heads/$work_branch" > /dev/null; then
      cut_library_branch "$target_worktree" "$base_ref" "$work_branch" "$pool_ref"
    fi
  fi
  link_parent_worktree "$target_worktree" "$(parent_worktree_path "$pool_ref" "$slot_name")"
elif [ -n "$target_worktree" ]; then
  if [ "$reused_current" = 1 ]; then
    pick_reason="스킬을 부른 자리가 유휴여서 그대로 썼다"
    info "[1/3] 지금 서 있는 자리를 그대로 사용: $target_worktree ($(git -C "$target_worktree" symbolic-ref --short HEAD) -> $work_branch, base: $base_ref)"
  else
    pick_reason="유휴 worktree를 재사용했다"
    info "[1/3] 유휴 worktree 재사용: $target_worktree ($(git -C "$target_worktree" symbolic-ref --short HEAD) -> $work_branch, base: $base_ref)"
  fi
  if [ "$opt_dry_run" = 0 ]; then
    cut_work_branch "$target_worktree" "$base_ref" "$work_branch" "$pool_ref"
    # 작업 브랜치를 문 자리는 유휴 판정에서 빠지므로 여기서부터는 표시가 필요 없다.
    release_claims
    [ "$opt_library" = 0 ] || cut_library_branch "$target_worktree" "$base_ref" "$work_branch" "$pool_ref"
    # 재사용한 자리도 카드 이름을 고정한다. 고정한 적 없는 자리는 붙인 Jira 제목을 그대로 보여 준다.
    link_parent_worktree "$target_worktree" "$(parent_worktree_path "$pool_ref" "$slot_name")"
  elif [ "$opt_library" = 1 ]; then
    info "[dry-run] 라이브러리 서브모듈에도 $work_branch 를 끊습니다 (시작점: origin/$base_ref, origin/$pool_ref, origin/develop 중 처음 있는 것)"
  fi
else
  # 계열을 지목받았는데 그 안에 빈 자리가 없으면 새 자리를 만들지 않고 멈춘다. 새로
  # 만들면 이름이 <repo>-<이슈키>가 되어 지목받은 계열에서 벗어나므로, 계열을 넓힐지는
  # 사용자가 결정할 일이다.
  if [ -n "$slot_name" ] && [ "$opt_new" = 0 ]; then
    echo "[오류] $slot_name 계열에 유휴 자리가 없습니다 (풀 base: $pool_ref)." >&2
    echo "  계열 브랜치와 점유 상태:" >&2
    git branch --list "$pool_ref-$slot_name" "$pool_ref-$slot_name-*" >&2
    git worktree list >&2
    echo "  자리를 새로 만들려면 --new, 범용 슬롯을 쓰려면 --slot 없이 다시 실행하세요." >&2
    exit 1
  fi
  if [ "$opt_new" = 1 ]; then
    pick_reason="--new 지시에 따라 새로 만들었다"
  else
    pick_reason="재사용할 자리가 없어 새로 만들었다"
  fi
  info "[1/3] 재사용할 자리가 없어 새로 만듭니다 (base: $base_ref)"
  # 자리 이름 끝의 번호와 그 자리가 물 base 사본의 접미사를 짝지어 만든다. 사본 없이
  # 자리만 만들면 그 자리는 슬롯 계열에 편입되지 않아 다음 착수의 유휴 후보에서 빠지고,
  # release-worktree가 되돌아갈 사본도 찾지 못한다.
  pool_base="$pool_ref${slot_name:+-$slot_name}"
  parent_path="$(parent_worktree_path "$pool_ref" "$slot_name")"
  target_worktree="$(next_worktree_path \
    "$(worktree_stem "$pool_ref" "$slot_name" "$parent_path")" "$pool_base")"
  pool_copy="$pool_base-${target_worktree##*-}"
  info "  새 자리: $target_worktree (base 사본: $pool_copy)"
  [ "$opt_library" = 0 ] || info "  라이브러리 서브모듈에도 $work_branch 를 끊습니다"
  if [ "$opt_dry_run" = 1 ]; then
    info "[dry-run] 자리 이름까지만 확인했습니다. 이후 단계는 실제 경로가 있어야 진행합니다."
    exit 0
  fi
  git fetch origin "$pool_ref" \
    || warn "원격에서 $pool_ref 를 가져오지 못했습니다. 로컬 ref로 진행합니다."
  if git rev-parse --verify --quiet "refs/heads/$pool_copy" > /dev/null; then
    # 자리는 지워졌는데 사본 브랜치만 남아 있던 경우다. 그 사본을 그대로 다시 문다.
    git worktree add "$target_worktree" "$pool_copy" \
      || die "worktree를 만들지 못했습니다: $target_worktree"
  else
    git worktree add -b "$pool_copy" "$target_worktree" "origin/$pool_ref" \
      || die "worktree를 만들지 못했습니다: $target_worktree"
  fi
  # upstream은 사본이 아니라 풀 base를 가리켜야 한다. 유휴 자리 판정이 이 값을 본다.
  git -C "$target_worktree" branch --set-upstream-to="origin/$pool_ref" "$pool_copy" \
    || die "upstream을 걸지 못했습니다. 풀 base가 원격에 올라가 있어야 합니다."
  cut_work_branch "$target_worktree" "$base_ref" "$work_branch" "$pool_ref"
  release_claims
  bash "$(dirname "$0")/init.sh" "$target_worktree"
  # 서브모듈은 init.sh가 초기화한 뒤에야 브랜치를 끊을 수 있다.
  [ "$opt_library" = 0 ] || cut_library_branch "$target_worktree" "$base_ref" "$work_branch" "$pool_ref"

  link_parent_worktree "$target_worktree" "$parent_path"
fi

[ "$opt_dry_run" = 1 ] || link_jira_issue "$target_worktree" "$issue_key"

if [ "$opt_no_move" = 1 ]; then
  info "--no-move 이므로 세션을 옮기지 않습니다. 자리: $target_worktree${library_note:+ / $library_note}"
  exit 0
fi

# 오케스트레이터 자리에서 불렸으면 이 세션은 남기고, 준비한 자리에 새 세션을 띄운다.
if [ "$orchestrator" = 1 ] && [ "$opt_move" = 0 ]; then
  spawn_prompt="$issue_key 작업을 시작한다. 작업 자리는 $target_worktree ($work_branch, base $base_ref)이고 $pick_reason.${library_note:+ $library_note.} 에픽 오케스트레이터 세션이 넘긴 인계 내용은 다음과 같다: $opt_handoff 착수 여부나 진행 방향을 다시 묻지 말고, 인계 내용대로 곧바로 작업에 들어간다."
  spawn_session "$target_worktree" "$tab_title" "$spawn_prompt" "$opt_dry_run" "[2/3]" "[3/3]"
  info "[3/3] 이 탭(오케스트레이터)은 그대로 둡니다.${library_note:+ $library_note}"
  # 하위 세션이 일을 넘겨받았으니 오케스트레이터 카드는 Standby로 세워 둔다. 상태 훅은 Standby 카드를 옮기지 않는다.
  if [ "$opt_dry_run" = 0 ] && [ -n "${ORCA_WORKTREE_ID:-}" ]; then
    "$ORCA" worktree set --worktree "id:$ORCA_WORKTREE_ID" --workspace-status status-5 --json > /dev/null 2>&1 \
      || info "오케스트레이터 카드를 Standby로 옮기지 못했습니다."
  fi
  exit 0
fi

# 이미 목적지에 서 있으면 옮길 세션도, 닫을 탭도 없다. 같은 자리로 이사하면 세션
# jsonl을 자기 자신 위에 복사하게 되고, 새 탭을 띄운 뒤 이 탭을 닫는 절차도 탭만 한 번
# 갈아 끼우는 헛일이 된다. 탭 제목만 이슈 키로 맞추고 끝낸다.
if [ "$reused_current" = 1 ]; then
  info "[2/3] 이미 이 자리에 있으므로 세션을 옮기지 않습니다."
  if [ "$opt_dry_run" = 1 ]; then
    info "[dry-run] 실제로는 탭 제목을 $tab_title 로 바꾸고 여기서 끝냅니다."
    exit 0
  fi
  handle="$(orca_terminal_handle)"
  if [ -n "$handle" ]; then
    "$ORCA" terminal rename --terminal "$handle" --title "$tab_title" --json > /dev/null \
      || warn "탭 제목을 바꾸지 못했습니다. 직접 바꿔 주세요."
  else
    warn "터미널 핸들을 찾지 못해 탭 제목은 그대로 둡니다."
  fi
  info "[3/3] 착수 준비 완료, 탭을 닫지 않습니다: $target_worktree ($work_branch, base $base_ref)${library_note:+ / $library_note}"
  exit 0
fi

# 어느 자리를 골랐는지는 이 프롬프트로만 전달된다. 옛 탭의 stdout은 곧 닫혀 사라지고,
# jsonl 복사는 이 실행 도중에 일어나 이 스크립트의 출력이 새 세션에 실리지 않는다(spec 4.2-4).
# 마지막 문장은 새 세션이 착수 여부를 되묻지 않게 하려고 넣는다. 이 문장이 없으면 이사한 세션이
# 대화 이력을 읽고 나서 시작할지 다시 확인하는데, 자리 이동 자체가 이미 착수 지시다.
first_prompt="$issue_key 작업을 이어서 시작한다. 작업 자리는 $target_worktree ($work_branch, base $base_ref)이고 $pick_reason.${library_note:+ $library_note.} 착수 여부나 진행 방향을 다시 묻지 말고, 이전 대화에서 합의된 내용대로 곧바로 작업에 들어간다."

move_session "$target_worktree" "$tab_title" "$first_prompt" "$opt_dry_run" "[2/3]" "[3/3]"
