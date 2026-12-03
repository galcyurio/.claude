# 반영 모드 (`--apply` · `--apply-loop`)

`review-by-agents`가 `--apply` 또는 `--apply-loop`를 받았을 때 따르는 절차다. 리뷰(1~5단계)는 SKILL.md 그대로 하고, 6단계(difit·터미널 출력) 대신 아래 A~F를 수행한다.

- `--apply`: 리뷰 1회 → 지적마다 반영 판단 → 반영 → 로컬 커밋.
- `--apply-loop`: 위 라운드를 반복하고, 반영할 지적이 없어지면 멈춘다.

push, PR 생성, PR 코멘트는 하지 않는다. 로컬 커밋까지 하고 멈춘다(`rules/git.md`).

## A. 시작 점검 (1단계 전에 한 번)

```bash
git status --porcelain                  # 비어 있어야 한다
git rev-parse --abbrev-ref HEAD         # main·master·develop·feature-base/* 가 아니어야 한다
git fetch origin
```

- 반영 모드는 현재 변경사항 모드(대상 인자 없음)에서만 동작한다. PR URL·PR 번호·파일 경로와 함께 오면 사유를 보고하고 중단한다.
- working tree가 깨끗하지 않으면 시작하지 않고 보고한다. 반영 커밋에 사용자 작업이 섞이지 않게 하려는 것이다.
- 1단계 `extract-diff.js` 결과의 `base`로 `BASE=$(git merge-base HEAD origin/<base>)`를 기억한다. `empty`면 리뷰할 변경이 없다고 보고하고 끝낸다.
- push 경계: `git rev-parse --verify -q origin/<현재 브랜치>`가 있으면 그 SHA를 `PUSHED`로 기억한다. 없으면 모든 커밋이 미push다. 반영 모드는 push하지 않으므로 `PUSHED`는 끝까지 그대로다.
- 이슈 ID는 브랜치명의 `[A-Z]+-[0-9]+`에서 얻는다. 없으면 커밋 메시지에 넣지 않는다.
- `<스크래치패드>/review-apply/`를 비우고 새로 만들어 `ledger.json`(빈 배열)을 둔다. 항목은 `round`·`file`·`line`·`issue`·`verdict`·`reason`·`commit`(대상 커밋 제목)이다.

## B. 반영 판단

4-2에서 cap을 적용하지 않은 전체 지적(코드 + 디자인)을 대상으로, 지적마다 사실인지 직접 확인하고 사실이라도 고칠 필요가 있는지 따진다. 해당 줄의 현재 코드, 그 코드가 호출하는 함수와 호출처, 관련 프로젝트 규칙을 읽고 판정한다. finder가 말했다는 이유만으로 반영하지 않는다.

| 판정 | 기준 | 처리 |
|---|---|---|
| 반영 | 지적이 현재 코드와 맞고, 고칠 필요가 있으며, 고치는 것이 이 브랜치의 작업 범위 안이다 | C |
| 부분 반영 | 문제는 맞지만 finder가 제시한 근거나 해법 일부를 확인할 수 없다 | 확인된 부분만 고친다. 확인되지 않은 내용을 단정하는 코드·문구를 넣지 않는다 |
| 미반영 | 이미 처리돼 있다 · 사실이 아니다 · 근거를 확인할 수 없다 · 작업 범위 밖이다 · 맞는 지적이지만 고칠 필요가 없다(드문 경우를 위해 복잡도만 늘린다, 효과가 작다, 취향 차이다) | 고치지 않는다 |

- 판정과 사유를 지적마다 `ledger.json`에 추가한다. 다음 라운드 finder에 "이미 판정한 지적"으로 넘어가는 근거이므로, 사유는 코드 위치를 들어 구체적으로 적는다.
- 사용자 메모리와 프로젝트 규칙이 금지한 것(설명성 주석 추가, 요청 밖 부가 작업, 미세 픽셀 보정 등)을 요구하는 지적은 미반영이다.

## C. 반영과 커밋

반영·부분 반영 지적을 고친 뒤 **지적 하나(또는 같은 원인을 가리키는 지적 묶음 하나)마다** 커밋한다. 커밋할 때마다 그 지적의 파일만 `git add`한다.

대상 커밋은 고칠 줄을 수정 전 상태에서 `git blame -L <start>,<end> <file>`로 찾고 `git log --oneline $BASE..HEAD -- <file>`로 확인한다. 그다음 아래로 커밋 방식을 정한다.

| 조건 | 커밋 방식 |
|---|---|
| 대상 커밋이 `BASE..HEAD` 안에 있고 미push다(`PUSHED`가 없거나 `git merge-base --is-ancestor <sha> $PUSHED`가 실패) · 고친 결과가 그 커밋 메시지의 의도 안에 들어간다 | `git commit --fixup=<sha>` |
| 대상 커밋이 이미 push됐다 | 새 커밋 |
| 대상이 애매하다(여러 커밋에 걸침, 기존 줄이 아닌 새 줄 추가, base 이전 코드) 또는 기존 커밋 메시지로 설명되지 않는 변경이다 | 새 커밋 |

- 새 커밋 메시지는 `~/.claude/references/commit-rules.md`를 Read한 뒤 쓴다. 커밋 훅이 명령 문자열에서 메시지를 읽으므로 heredoc에 메시지와 trailer를 그대로 적는다(`git commit -F - <<'EOF'`).
- 라운드 안에서 **fixup 커밋을 먼저 모두 만들고 D의 autosquash를 돌린 뒤** 새 커밋을 만든다. 둘을 섞어 쌓으면 autosquash가 순서를 바꾸며 충돌할 수 있다.
- ledger의 `commit`에는 SHA가 아니라 대상 커밋 제목(fixup) 또는 새 커밋 제목을 적는다. autosquash가 SHA를 바꾸기 때문이다.

## D. autosquash와 검증

이번 라운드에 fixup 커밋이 있을 때만 수행한다. rebase 범위의 시작은 `PUSHED`가 있으면 `PUSHED`, 없으면 `BASE`다. push된 커밋은 다시 쓰지 않는다.

```bash
GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash <PUSHED 또는 BASE>
git diff --stat ORIG_HEAD HEAD                                                # 출력이 없어야 한다
git log -p <PUSHED 또는 BASE>..HEAD | grep -nE '^\+(<{7}|={7}|>{7})( |$)'     # 출력이 없어야 한다
```

- 충돌이 나면 `git rebase --abort`로 되돌리고 멈춘다. 충돌이 단순해 보여도 해결하지 않는다.
- 두 검사 중 하나라도 출력이 있으면 멈춘다.
- 그다음 C에서 미뤄 둔 새 커밋을 만든다.

## E. 빌드 검증

이번 라운드에 고친 파일이 속한 모듈을, 그 레포의 `CLAUDE.md`·프로젝트 규칙이 정한 방식으로 컴파일 검증한다(예: Android는 해당 모듈의 `compileDebugKotlin`, 테스트 소스를 고쳤으면 `compileDebugUnitTestKotlin`). 정한 방식이 없으면 생략하고 보고에 "빌드 검증 생략"으로 적는다.

실패하면 커밋을 되돌리지 않고 멈춘다. 실패한 명령과 에러 요약을 보고한다.

## F. 반복 (`--apply-loop`일 때만)

`--apply`면 G로 간다. `--apply-loop`면 라운드 번호를 1 늘리고 SKILL.md 1단계(diff 추출)부터 다시 수행한다. 이때 3단계 finder와 Designer 프롬프트에 `ledger.json`을 "이미 판정한 지적" 블록으로 넣는다. 다음 라운드로 가기 전에, 또 새 라운드의 B 판정 전에 아래 종료 조건을 확인한다.

| 종료 조건 | 성격 |
|---|---|
| 이번 라운드의 반영·부분 반영이 0건이다(지적이 없거나 전부 미반영) | 정상 종료(수렴) |
| 새 라운드 지적 중에 이전 라운드에서 **반영**한 지적과 같은 `file`·같은 취지인 것이 있다 | 진동. 그 지적은 반영하지 않고 멈춘다 |
| 5라운드를 채웠다 | 상한 도달 |
| 충돌 · autosquash 검증 실패 · 빌드 검증 실패 · 1단계 오류 | 중단 |

루프는 외부 이벤트를 기다리지 않으므로 Monitor·ScheduleWakeup 없이 한 턴 안에서 돈다. 라운드 사이에 텍스트 응답으로 턴을 끝내지 않는다.

## G. 보고

SKILL.md 6단계 출력 대신 아래를 출력한다. 멈춘 이유(`--apply`면 "1회 반영 완료"), 라운드 수, 빌드 검증 여부를 한 줄씩 적고 `ledger.json`을 바탕으로 표를 둔다.

```markdown
| 라운드 | 지적 | 판정 | 커밋 · 사유 |
|---|---|---|---|
| 1 | `SearchScreen.kt:88` 말줄임 누락 | 반영 | fixup → feat: 검색 결과 목록을 보여준다 |
| 1 | `SearchViewModel.kt:42` collectLatest 필요 | 미반영 | 이미 42행에서 collectLatest를 쓰고 있다 |
| 2 | `SearchRepository.kt:17` 예외 미처리 | 반영 | 새 커밋 → fix: 검색 실패 시 빈 목록을 보여준다 |
```

그 아래에 `git log --oneline $BASE..HEAD`를 붙이고, push하지 않았다는 점과 fixup으로 다시 쓴 범위에 push된 커밋이 없다는 점을 한 줄로 밝힌다.

## 하지 않는 것

| 하고 싶어지는 이유 | 실제 |
|---|---|
| "finder가 critical이라 했으니 고친다" | severity와 무관하게 현재 코드와 맞는지 확인한 지적만 반영한다 |
| "미반영 지적이 또 나왔으니 이번엔 반영한다" | 근거가 바뀌지 않았으면 미반영을 유지하고, 같은 지적이 거듭되면 보고에 적는다 |
| "push된 커밋도 fixup하면 히스토리가 깔끔하다" | push된 커밋은 새 커밋으로만 고친다. force push가 필요해지는 변경을 만들지 않는다 |
| "충돌이 인접한 두 줄뿐이라 합치면 된다" | abort 후 멈춘다 |
| "끝났으니 push까지 한다" | push·PR은 사용자 지시로만 한다 |
| "반영하는 김에 근처 코드도 정리한다" | 판정한 지적의 범위만 고친다 |
