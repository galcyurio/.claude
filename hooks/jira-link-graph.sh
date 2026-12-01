#!/bin/sh
# PostToolUse(Bash) — acli 로 Jira 블록 링크를 걸거나 뗀 직후, 에픽 오케스트레이터 세션에
# 한해 에픽 그래프를 다시 뽑아 모델 컨텍스트로 넣는다. 그래프 출력 형식은
# order-jira-issues 스킬이 정한다.
#
# 오케스트레이터 판정: cwd 가 접미사 없는 feature-base/<에픽키>-* 브랜치를 물고, 그 upstream 이
# 같은 이름의 원격 브랜치다. 하위 자리의 base 사본(<base>-2 등)은 upstream 이 원본 base 라서
# 이름이 달라 걸러진다. 하위 작업 세션(feature/*)도 걸러진다.
set -u

input="$(cat)"
cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // ""')"
cwd="$(printf '%s' "$input" | jq -r '.cwd // ""')"

case "$cmd" in
  *"acli jira workitem link create"*|*"acli jira workitem link delete"*) ;;
  *) exit 0 ;;
esac
case "$cmd" in *"--help"*) exit 0 ;; esac
[ -n "$cwd" ] && [ -d "$cwd" ] || exit 0

branch="$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null)" || exit 0
upstream="$(git -C "$cwd" rev-parse --abbrev-ref '@{u}' 2>/dev/null)" || exit 0
[ "$upstream" = "origin/$branch" ] || exit 0
epic="$(printf '%s' "$branch" | sed -nE 's#^feature-base/([A-Z]+-[0-9]+)(-.*)?$#\1#p')"
[ -n "$epic" ] || exit 0

out="$(python3 "$HOME/.claude/skills/order-jira-issues/jira-deps.py" "$epic" 2>/dev/null)" || exit 0
graph="$(printf '%s\n' "$out" | sed '/^## 설명/,$d')"
[ -n "$graph" ] || exit 0

# 명령에 이슈 키가 있는데 하나도 이 에픽 그래프에 없으면 다른 에픽의 링크다.
keys="$(printf '%s' "$cmd" | grep -oE '[A-Z]+-[0-9]+' | sort -u)"
if [ -n "$keys" ]; then
  hit=0
  for k in $keys; do
    printf '%s' "$graph" | grep -q "\[$k\]" && { hit=1; break; }
  done
  [ "$hit" = 1 ] || exit 0
fi

ctx="Jira 블록 링크가 바뀌어 에픽 $epic 의 그래프를 다시 뽑았다. 이번 응답에 아래 \`## 그래프\` 본문(제목 줄 제외, 범례 줄까지)을 order-jira-issues 스킬의 보고 형식대로 코드블록 없이 그대로 붙이고, 달라진 점과 지금 착수할 이슈를 결론으로 덧붙인다.

$graph"

jq -n --arg ctx "$ctx" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $ctx}}'
