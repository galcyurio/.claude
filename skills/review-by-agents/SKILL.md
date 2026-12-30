---
name: review-by-agents
description: "코드 변경사항을 여러 에이전트 관점(Logic, Convention, Security, Architecture)에서 병렬 리뷰하는 스킬. 사용자가 'review-by-agents', '코드 리뷰', '에이전트 리뷰', 'code review', '리뷰해줘', 'PR 리뷰해줘', '변경사항 리뷰', '코드 검토', '멀티 에이전트 리뷰', '병렬 리뷰' 등 코드/PR 리뷰를 요청할 때 이 스킬을 사용해야 한다. 단순 PR 조회나 보안 전용 리뷰(security-review 스킬 사용)에는 사용하지 않는다. 리뷰 결과를 골라 자동으로 반영하라는 요청('리뷰하고 알아서 반영해', '반영할 게 없을 때까지 리뷰 반영해')에도 `--apply`·`--apply-loop` 옵션으로 이 스킬을 사용한다."
argument-hint: "[PR URL(여러 개 가능), PR 번호, 파일 경로, 또는 생략(현재 변경사항)] [--apply | --apply-loop]"
---

# Review by Agents - 병렬 에이전트 코드 리뷰

코드 변경사항을 여러 에이전트 관점에서 동시에 리뷰하는 스킬이다. 기본은 읽기 전용이라 코드를 수정하지 않고, 발견된 이슈는 제안으로만 제공한다. `--apply`·`--apply-loop`를 받았을 때만 지적을 골라 반영하고 로컬 커밋한다(아래 "반영 옵션").

diff 모드(PR · 현재 변경사항)에서 **이슈가 1건 이상**이면 리뷰 결과를 difit 뷰어에 인라인 코멘트로 프리로드해 띄우고(상세는 difit에서 확인), 터미널에는 인덱스와 판정만 압축 출력한다. **이슈가 0건(깨끗한 리뷰)이거나** difit를 띄울 수 없으면(파일 모드 · 미설치 · 실패) difit를 띄우지 않고 터미널에만 결과를 출력한다.

difit를 띄운 경우, 사용자는 difit에서 직접 리뷰하며 내 코멘트에 답글을 달거나 새 코멘트를 남길 수 있다. **사용자가 반영을 요청하거나 리뷰를 끝냈다고 알리면** `difit comment get`으로 실행 중 서버에서 코멘트를 회수해 사용자 추가분만 정리 보고하고(6-D), 회수 후 그 difit 서버를 종료한다. **회수는 읽기 전용**이다(코멘트를 보고만 하고 코드를 수정하지 않는다). 반영할 것이 없어 사용자가 아무 말 없이 세션을 닫는 것도 정상 경로이며, 그때는 런치 때 함께 띄운 지킴이가 difit를 정리한다 — **서버를 끄기 위한 신고를 요구하지 않는다.**

## 입력 형태

| 입력 형태 | 처리 |
|-----------|------|
| 인자 없음 | 현재 브랜치의 base 대비 diff (base 브랜치 자동 감지) |
| PR URL | `gh pr diff <PR-URL>` |
| PR URL 여러 개 | 아래 "다중 PR 입력"을 따른다 |
| 파일 경로 | 해당 파일 전체 리뷰 |

PR URL이 하나뿐이어도 실행 위치가 그 PR의 레포가 아니면, 아래 "레포 루트" 규칙으로 레포 루트를 정한다.

### 반영 옵션 (`--apply` · `--apply-loop`)

| 옵션 | 동작 |
|------|------|
| `--apply` | 리뷰 후 지적마다 반영할 가치를 판단해 골라 반영하고 로컬 커밋한다 |
| `--apply-loop` | `--apply`를 반복한다. 반영으로 바뀐 코드를 다시 리뷰하고, 반영할 지적이 없어지면 멈춘다 |

- 현재 변경사항 모드(대상 인자 없음)에서만 받는다. PR URL·PR 번호·파일 경로와 함께 오면 사유를 보고하고 중단한다. 옵션은 1단계 `extract-diff.js`에 넘기지 않는다.
- 옵션이 있으면 **1단계 전에 `~/.claude/skills/review-by-agents/apply.md`를 Read**하고, 그 문서의 시작 점검을 거친 뒤 1~5단계를 수행한다. 아래 두 곳이 달라진다.
  - 4-2: ①(포매팅·취향 제거)만 적용하고 ②~③의 5건 cap은 적용하지 않는다. 5건 cap은 사람이 읽을 분량을 줄이는 장치라 반영 판단에는 쓰지 않는다.
  - 6단계: difit와 터미널 리뷰 출력을 건너뛰고 `apply.md`의 반영·커밋·반복·보고 절차를 따른다.
- push·PR·PR 코멘트는 하지 않는다. 로컬 커밋까지 한다.

### 다중 PR 입력

같은 이슈를 나눠 올린 PR처럼 PR URL이 공백으로 여러 개 들어오면, 아래 차이만 적용하고 나머지는 단일 PR 워크플로우를 PR마다 그대로 따른다. PR들은 서로 다른 레포에 있어도 된다.

- **레포 루트**: PR마다 그 PR 레포의 로컬 클론을 레포 루트로 정한다. 실행 위치가 그 레포면 실행 위치를, 아니면 실행 위치 바로 아래의 `<레포 이름>` 디렉토리를 쓴다. 클론이 없으면 diff만으로 리뷰하고 최종 출력에 그 사실을 적는다. 실행 위치가 그 레포가 아니면 레포 루트의 `CLAUDE.md`와 프로젝트 규칙 문서를 finder가 직접 읽도록 CONTEXT에 경로를 적는다.

- **1단계**: `extract-diff.js`를 PR마다 실행하고 `--out`을 `<스크래치패드>/review-diff-<레포 이름>-<PR번호>.patch`로 나눈다. 비었거나(`empty`) 실패한 PR은 그 PR만 제외하고 계속한다.
- **2단계**: PR마다 본문과 외부 링크를 수집한다. 같은 링크는 한 번만 조회한다. 각 PR의 CONTEXT에 `## CONTEXT — 함께 리뷰하는 PR` 블록을 더해 나머지 PR의 레포·번호·제목·변경 파일을 적고, 다른 PR에서 처리한 부분이 이 PR에 없다는 이유만으로 이슈를 보고하지 말라고 명시한다.
- **3단계**: 모든 PR의 finder(와 Designer)를 **한 응답에서 함께** 스폰한다. 결과 디렉토리는 `<스크래치패드>/review-results/<레포 이름>-<PR번호>/`로 PR마다 나누고, 3-C 대기는 모든 PR의 기대 파일을 한 목록으로 기다린다. fast-path 판정도 PR마다 따로 한다.
- **4~5단계**: 병합·선별·판정을 PR마다 따로 한다. PR끼리 이슈를 합치거나 판정을 합치지 않는다.
- **6단계**: PR마다 difit를 서로 다른 포트로 띄우고, 터미널에는 PR별 `# 코드 리뷰 결과 — <레포 이름>#N <PR 제목>` 블록을 레포 이름 순서로 이어 출력한다. 6-D 회수 신호를 받으면 띄운 difit를 모두 회수해 PR별로 보고하고 종료한다.

---

## 워크플로우

### 1단계: 입력 파싱 및 diff 추출

입력 파싱·base 감지·diff 추출·빈/대용량 가드를 **한 번의 호출**로 처리하는 헬퍼 스크립트를 실행한다(여러 shell 왕복을 한 번으로 접는다).

```
node ~/.claude/skills/review-by-agents/extract-diff.js [<인자>] --out <스크래치패드>/review-diff.patch
```

- `<인자>`: 사용자가 준 PR URL·PR 번호·파일 경로. 인자 없으면 생략(현재 변경사항 모드).
- `--out`: diff 본문을 저장할 경로. **세션 스크래치패드 경로**를 준다(생략 시 `os.tmpdir()`로 폴백).
- 스크립트는 **stdout에 단일 JSON**만 출력하고, diff 본문은 `diffFile`에 쓴다(거대 diff로 컨텍스트가 오염되는 것을 방지).
- base 감지는 스크립트 내부에서 처리한다: 연결된 PR의 base → `origin/HEAD` 심볼릭 참조(오프라인) → `git remote show origin`(네트워크) → 관습 기본 브랜치.

반환 JSON:

| 키 | 의미 |
|----|------|
| `mode` | `pr` \| `file` \| `diff` |
| `targetDesc` | 리뷰 대상 설명(`<repo>#N` / `PR #N` / 파일 경로 / `<base>...HEAD`) |
| `base` | diff 모드의 base 브랜치 (6단계 difit `--merge-base`에 사용) |
| `prNumber` | PR 모드 번호 (2단계 PR 본문·6단계 difit에 사용) |
| `prTitle` | PR 모드 제목 (탭 제목·6단계 출력 제목에 사용, 조회 실패 시 `null`) |
| `changedFiles` | 변경 파일 경로 배열 (3단계 finder CONTEXT) |
| `diffLines` | diff/파일 라인 수 |
| `empty` | `true`면 리뷰 대상 없음 |
| `oversized` | `true`면 diff가 3000행 초과 |
| `diffFile` | 전체 diff/파일 내용을 담은 파일 경로 |
| `error` | 실패 사유(있으면 수동 diff 추출로 전환 판단) |

JSON을 파싱해 분기한다:

- `error`가 비어 있지 않으면(PR 조회 실패·base 미감지·인자 해석 불가 등) 사유를 보고하고 중단하거나, 판단에 따라 수동 diff 추출(`gh pr diff`·`git diff` 직접 실행)로 전환한다.
- `empty === true` → "리뷰할 변경사항이 없습니다"를 출력하고 종료한다.
- `oversized === true` → 사용자에게 파일 단위 분할 리뷰를 `AskUserQuestion`으로 제안하고 진행 여부를 확인한다.
- PR 모드에서 `prTitle`이 있으면 `bash ~/.claude/skills/review-by-agents/rename-review-tab.sh <targetDesc> <prTitle>`로 Orca 탭 제목을 PR 제목으로 바꾼다. 다중 PR이면 남은 PR마다 `<targetDesc> <prTitle>` 쌍을 이어 붙여 한 번만 호출한다. Orca 밖이거나 실패해도 스크립트가 조용히 넘어가므로 리뷰를 계속한다.
- 정상이면 `diffFile`을 Read해 diff 텍스트를 확보한다. 이 텍스트가 3단계 finder 프롬프트의 REVIEW SCOPE가 되고, `changedFiles`·`targetDesc`·`base`·`prNumber`는 이후 단계로 그대로 전달한다.

### 2단계: 외부 링크 컨텍스트 수집 (PR 모드만)

`gh pr view <PR-URL> --json body`로 PR 본문을 가져온다.

본문에서 외부 링크를 추출하고, `~/.claude/references/external-links.md` 규칙에 따라 각 링크에서 관련 정보를 수집한다.

수집된 정보를 요약하여 에이전트 프롬프트의 CONTEXT에 전달한다.

Figma 링크(`figma.com/design/`)가 포함되어 있으면 Designer 에이전트를 스폰할 대상으로 표시한다.

**디자인 변경 감지 시 Figma 링크 확보**: diff가 있는 모드(PR·현재 변경사항)에서 diff에 **디자인 관련 변경**(색상·간격·크기·레이아웃·타이포·컴포넌트 등 시각 요소의 신규·변경)이 있는데 PR 본문에서 Figma 링크를 확보하지 못했으면, fallback 체인으로 확보한다: **0** 이슈정보·epic_key → **1** feature-memory frame 좁히기(최우선) → **2** Jira 페이지 링크 → **3** 사용자 요청. **frame 단위 링크를 페이지 단위보다 우선**하고, 하나라도 확정하면 즉시 중단한다. 순수 로직·데이터 변경만이면 "디자인 변경 없음"으로 보고 건너뛴다. **상세 절차·MCP 호출은 `~/.claude/skills/review-by-agents/figma-fallback.md`를 Read한다.**

확보 결과를 다음 단계에 넘긴다:

- Figma 링크 확보(출처 무관) → Designer 스폰 대상으로 표시한다. **frame 단위로 좁혀진 경우(1번)** 페이지가 아닌 그 frame 링크를, 페이지 단위(2번·사용자 제공)면 그 링크를 그대로 전달한다.
- 디자인 변경 있음 + 사용자가 "링크 없이 진행" 선택 → `디자인 변경 감지됨 · Figma 없음`으로 기록한다(3·6단계에서 사용).

**TODO·후속 작업·시리즈 PR 컨텍스트 추출**:

diff와 PR 본문에서 아래 신호들을 추출해 에이전트 프롬프트의 CONTEXT 섹션에 별도 블록으로 정리해 전달한다. 에이전트가 "보고 제외 기준"을 정확히 적용할 수 있도록 미리 사실관계를 명시해주는 단계다.

- diff 내 `// TODO`, `// FIXME` 주석에 포함된 후속 이슈 ID·PR 번호
- PR 본문의 "후속 PR", "다음 PR", "후속 이슈", "이번 PR은 …, …는 다음 PR에서" 같은 문구
- 시리즈 PR 표시 ("분할 PR의 N번째", "후속 PR로 완성", base 브랜치가 `feature-base/…`처럼 통합 브랜치인 경우)
- production 경로(`default()`, ViewModel 초기값 등)에 mock/sample 데이터가 들어 있고 그 옆에 후속 작업이 명시된 케이스

이 블록은 에이전트 프롬프트에 다음 형식으로 들어간다:

```
## CONTEXT — TODO / 후속 작업 / 시리즈 정보
- TODO 후속 이슈: HDA-XXXXX (파일:라인, "데이터 연결" 등 요지)
- PR 본문 명시: "실제 데이터 연결은 HDA-XXXXX 후속 PR" 등 원문 인용
- 시리즈 PR: base 브랜치 feature-base/... — 통합 브랜치 머지, 메인 직접 머지 아님
- production 경로 mock 데이터: MarketHomeUiState.default()에 PreviewMarketCarPreviewProvider 사용 → HDA-XXXXX로 정리 예정
```

이 컨텍스트가 명시되면 에이전트는 해당 항목을 "보고 제외 기준"에 따라 issue로 올리지 않아야 한다. 동일한 항목을 그래도 보고하려면 "면제 예외(빌드/보안취약점/데이터 유실)"에 정확히 해당함을 issue 본문에 근거로 적어야 한다.

### 3단계: 리뷰 에이전트 병렬 스폰

코드 리뷰 finder(Code Reviewer·Architecture)와 디자인 리뷰(Designer, Figma 확보 시)를 메인 스레드에서 **한 응답에 병렬로 Agent 스폰**한다. 서로 독립이므로 같은 블록에서 동시에 띄운다.

**3-0. 저위험 변경 fast-path 판정 (3-A 진입 전 게이트)**

**기본은 3-A finder fan-out이다.** 변경이 **Track A(기계적 제거/리네임)** 또는 **Track B(additive DTO/매퍼)** 중 하나의 **공통 조건 + 트랙 조건 + 강제 게이트를 전부** 충족할 때만 fan-out을 생략하고 오케스트레이터가 직접 검증으로 대체할 수 있다. 어느 트랙에도 깔끔히 맞지 않거나 판단이 흔들리면 정규 fan-out(3-A). **트랙별 조건·게이트·출력 형태 상세는 `~/.claude/skills/review-by-agents/fast-path.md`를 Read한다.**

**fast-path가 대체하는 것은 3-A fan-out뿐이다.** 2단계 외부 링크/컨텍스트 수집(Slack API 스펙·Notion API 명세 등 서버-클라 계약의 원천)은 **생략 대상이 아니며 반드시 수행한다**(Track B는 이 계약이 검증의 1차 기준). 3-B 디자인 리뷰도 Figma 링크 확보 시 그대로 진행한다.

**3-A. 코드 리뷰 — finder 병렬 스폰**

| finder | 관점 | 스폰 방식 |
|--------|------|----------|
| Code Reviewer | Logic + Convention + Security | `subagent_type: "Reviewer"` |
| Architecture | Architecture | `subagent_type: "Reviewer"` |

**두 finder는 같은 에이전트를 쓰고 PERSPECTIVE 체크리스트만 다르다.** `Reviewer`는 리뷰 전용 에이전트다(opus·effort medium). `Oracle`을 finder로 쓰지 않는다 — Oracle은 설계 자문용이고, 리뷰 관점은 아래 프롬프트의 PERSPECTIVE가 결정한다.

각 finder 프롬프트는 아래 골격을 따른다. PERSPECTIVE의 체크리스트만 finder별로 갈아끼우고 나머지 섹션은 공통이다.

````
## REVIEW SCOPE
[1단계 diff 전문 (파일 모드면 파일 내용). diff가 크면 diffFile 경로를 주고 Read시켜도 된다]

## PERSPECTIVE
[finder별 체크리스트 — 아래 "finder 체크리스트" 표]

## CONTEXT
변경 파일: [changedFiles]
[2단계에서 수집한 외부 링크/Jira 컨텍스트 요약]
[레포 루트 경로 — finder가 변경 파일과 주변 코드를 직접 Read할 수 있게 명시]

## CONTEXT — TODO / 후속 작업 / 시리즈 정보
[2단계에서 정리한 블록]

## CONTEXT — 이미 판정한 지적 (`--apply-loop`의 2라운드부터만)
[apply.md ledger의 항목을 한 줄씩: `file:line` — issue — 판정(반영/부분 반영/미반영) — 사유]
위 지적은 이미 판정을 마쳤다. 같은 위치·같은 취지의 지적은 다시 보고하지 않는다. 단 그 뒤로 코드가 바뀌어 사유가 더는 성립하지 않으면 그 근거를 issue에 적고 보고한다.

## 보고 제외 기준
다음에 해당하면 명백한 문제처럼 보여도 issue로 보고하지 않는다(의도된 임시 상태 + 후속 작업 보장):
- TODO/FIXME 주석 + 후속 작업(이슈/PR 번호) 명시
- 명시적 placeholder/stub + "추후 구현" 의도 표시
- 시리즈 PR의 중간 단계임이 본문에 명시
- production 경로 mock/sample 데이터 + 후속 데이터 연결 작업 명시
단, 다음은 면제에서 제외하고 정상 보고한다:
- 주석이 모호하거나 후속 위치가 명시되지 않은 경우
- 머지 순간 빌드/테스트가 깨지거나, 시크릿/PII/공격표면이 외부 노출되거나, DB/사용자 자산 데이터 유실·손상이 발생하는 경우(이때 mergeBlocking=true)

## LINE 규칙
각 finding의 line은 변경 후(post-change) 파일의 절대 라인 번호다. diff 헤더 @@ -a,b +c,d @@ 의 +c 를 시작으로 추가(+)·문맥(공백) 라인을 세어 산출하며, diff 텍스트 안에서의 위치나 삭제(-) 라인 번호가 아니다. 삭제된 코드를 지적할 때만 변경 전 라인을 쓰고 issue에 "(삭제 라인)"을 명시한다.

## OUTPUT
아래 JSON 배열 형식으로만 출력하라. 이슈가 없으면 빈 배열 [].
[{
  "severity": "critical|warning|info",
  "perspective": "Logic|Convention|Security|Architecture",
  "file": "레포 상대 경로",
  "line": 라인번호(정수 — LINE 규칙 참조),
  "issue": "이슈 설명 (한 문장)",
  "mergeBlocking": true|false,
  "problem_code": "문제가 되는 원본 코드 스니펫 (1~5줄, 코드펜스 없이 본문만, 개행은 \n)",
  "language": "코드블록 언어 식별자 (예: ts, kt). 파일 확장자에서 추론하라.",
  "suggestion": "수정 제안 (한 문장 텍스트)",
  "suggestion_code": "선택 — 수정안 코드 스니펫 (코드펜스 없이 본문만). 불필요하면 빈 문자열."
}]

**발견한 이슈를 전부 보고하라. 개수 하드캡도, 보고 문턱도 없다.** 중요도가 낮아 보이거나 보고할지 망설여지는 것도 severity를 낮춰(`info`) 넣는다 — 무엇을 최종 출력에 올릴지는 오케스트레이터가 4단계에서 별도로 선별하므로, 네가 미리 걸러낼 필요가 없다. 스스로 판단해 보고를 줄이면 실제 이슈가 사라진다.

severity는 정확히 태깅한다: 실제 버그·취약점·구조 결함·사용자 영향은 그에 맞는 severity로, 재사용/단순화/효율/추상화 레벨(Convention) 개선은 개선 효과 크기에 따라 warning 또는 info로, 순수 포매팅·개인 취향 수준은 info로 둔다. `mergeBlocking`은 "머지 순간 빌드/보안/데이터에 실제 영향"일 때만 true로 둔다.

다음은 severity 하한을 정해 둔다. 확신이 서지 않을 때도 하한보다 낮추지 않는다.
- 레이아웃 동작 변경: 화면 배치가 실제로 달라지면 critical, 달라지는지 확인하지 못했으면 warning
- 사소한 문제 때문에 공통 코드의 기본 동작을 바꾼 수정: warning. 이 PR의 핵심 문제로 보고한다
- 해결하려는 문제에 비해 과한 코드량: warning
- 함께 쓰면 안 되는 매개변수 조합을 막지 않는 공개 API: warning (지금 그 조합을 쓰는 곳이 없어도 같다)
- 역할이 드러나지 않거나 동작과 어긋나는 이름: 공개 API이면 warning, 내부 이름이면 info

## RESULT FILE
**마지막 동작으로** 위 JSON 배열을 Bash에서 따옴표 친 heredoc(`cat > <결과디렉토리>/<finder명>.json.tmp <<'EOF'` … `EOF`)으로 쓰고 `mv`로 `<결과디렉토리>/<finder명>.json`으로 옮긴다. 그다음 같은 JSON 배열을 최종 응답으로 출력한다.
````

- finder 결과가 malformed(JSON 아님·필수 필드 누락)면 해당 finder의 결과 파일을 지운 뒤 **1회 재프롬프트**하고, 그 파일에 대해 3-C 대기를 다시 수행한다. 재시도도 실패하면 해당 관점을 "미검토"로 기록하고 최종 출력 요약 라인에 표기한다.
- finder에는 판정(OKAY/REJECT)을 요청하지 않는다 — 이슈 보고까지만 담당한다.

**3-B. 디자인 리뷰 — Designer 스폰**

Figma 링크가 확보됐을 때(출처: PR 본문 / Jira 이슈 / feature-memory / 사용자 제공)만 `subagent_type: "Designer"`로 스폰한다(Figma MCP 필요). 3-A finder와 같은 블록에서 병렬로 띄운다. 디자인 변경이 감지됐으나 사용자가 "링크 없이 진행"을 택한 경우는 스폰하지 않는다.

Designer에 전달하는 프롬프트는 아래 4섹션 구조를 따른다. `--apply-loop`의 2라운드부터는 CONTEXT 섹션 끝에 finder와 같은 `## CONTEXT — 이미 판정한 지적` 블록을 Design 지적만 골라 넣는다.

```
## REVIEW SCOPE
[diff 내용 또는 파일 내용]

## PERSPECTIVE
Figma 디자인과 구현의 시각적 일치 여부 (컴포넌트, 레이아웃, 색상, 간격)

## CONTEXT
[외부 링크에서 수집한 정보 요약 + Figma 링크]
[변경 파일의 import, 함수 시그니처 등 주변 코드]

## OUTPUT FORMAT
아래 JSON 배열 형식으로만 출력하라. 이슈가 없으면 빈 배열 [].
[{
  "severity": "critical|warning|info",
  "perspective": "Design",
  "file": "파일 경로",
  "line": 라인번호(변경 후 파일의 절대 라인, diff 텍스트 위치 아님),
  "issue": "이슈 설명 (한 문장)",
  "problem_code": "문제가 되는 원본 코드 스니펫 (1~5줄, 코드펜스 없이 본문만, 개행은 \n)",
  "language": "코드블록 언어 식별자 (예: ts, kt). 파일 확장자에서 추론하라.",
  "suggestion": "수정 제안 (한 문장 텍스트)",
  "suggestion_code": "선택 — 수정안 코드 스니펫 (코드펜스 없이 본문만). 불필요하면 생략/빈 문자열."
}]

Designer는 **개수 제한 없음**. Figma 디자인과 구현의 모든 시각적 불일치를 보고하라.

## RESULT FILE
**마지막 동작으로** 위 JSON 배열을 Bash에서 따옴표 친 heredoc(`cat > <결과디렉토리>/designer.json.tmp <<'EOF'` … `EOF`)으로 쓰고 `mv`로 `<결과디렉토리>/designer.json`으로 옮긴다. 그다음 같은 JSON 배열을 최종 응답으로 출력한다.
```

**3-C. 결과 대기 — 턴을 끝내지 않는다**

호스트는 메인 턴이 끝날 때마다 사용자에게 완료 알림을 보낼 수 있다. 에이전트는 백그라운드로 돌기 때문에, 스폰 직후나 결과가 하나씩 도착할 때 턴을 끝내면 알림이 여러 번 간다. 따라서 **스폰부터 6단계 최종 출력까지를 한 턴 안에서 진행하고, 중간에 텍스트 응답으로 턴을 끝내지 않는다.**

1. 스폰 블록보다 앞선 별도 Bash 호출로 `<결과디렉토리>`(`<스크래치패드>/review-results`)를 비우고 새로 만든다: `D=<결과디렉토리>; rm -rf "${D:?}" && mkdir -p "$D"`. finder명은 `code-reviewer`, `architecture`로 정하고 프롬프트의 `<결과디렉토리>`·`<finder명>`을 실제 값으로 치환한다.
2. 스폰한 응답의 **바로 다음 동작**으로, 기대하는 결과 파일이 모두 생길 때까지 포그라운드 Bash로 기다린다(`run_in_background` 금지, `timeout: 600000`):
   ```bash
   D=<결과디렉토리>; start=$(date +%s)
   missing() { for f; do [ -f "$D/$f" ] || return 0; done; return 1; }
   while missing <기대 파일 목록>; do
     sleep 5; [ $(( $(date +%s)-start )) -ge 570 ] && break
   done; ls "$D"
   ```
   `<기대 파일 목록>`은 이번에 실제로 스폰한 에이전트의 결과 파일만 담는다. 3-A finder를 띄웠으면 `code-reviewer.json architecture.json`, Designer를 띄웠으면 `designer.json`을 넣는다.
3. 파일이 덜 모인 채 루프가 끝났으면, 그사이 도착한 완료 알림을 확인한다. 아직 실행 중인 에이전트가 있으면 같은 대기 명령을 다시 실행하되 **최대 3회**까지만 반복하고, 그래도 오지 않은 관점은 "미검토"로 기록한 뒤 진행한다. 결과 파일이 정본이고, 이미 완료됐는데 파일이 없는 에이전트만 hand-back 메시지로 받은 응답을 그 결과로 쓴다.
4. 모든 결과가 모이면 결과 파일을 읽어 4단계로 넘어간다. 대기 중에 받은 완료 알림과 hand-back 메시지에는 따로 답하지 않는다.

#### finder 체크리스트

- **Code Reviewer**
  - Logic: 버그, null safety, 경계 조건, 에러 핸들링 누락, 레이스 컨디션, 레이아웃 동작 변경(`fillMaxSize()` 같은 크기·배치 modifier가 빠지거나 바뀌어 화면 배치가 달라지는 것). 레이아웃 동작 변경은 Convention이 아니라 Logic(기능 문제)으로 보고한다
  - Convention: 네이밍 일관성, 프로젝트 패턴, 코드 중복, 매직 넘버, 재사용(표준 API·기존 유틸 대신 재구현), 단순화 여지(불필요하게 복잡한 로직), 효율(비효율 자료구조·알고리즘), 추상화 레벨(altitude — 너무 저수준/고수준)
    - 역할이 드러나는 이름: 이름만 보고 역할을 알 수 있는가. 여러 조건이 모두 끝난 상태라면 그 사실이 이름에 드러나야 한다(`isSettledExpanded` → `isExpandedAndSettled`). 함수의 동작이 바뀌었다면 이름도 함께 바뀌었는가, 이름이 실제 개념과 다른 의미를 담고 있지 않은가
    - 코드와의 연관이 드러나지 않는 설명 주석은 문구를 고치라고 하지 말고 지우라고 제안한다
    - 람다 타입에 이름을 붙일 때는 `typealias`보다 `fun interface`를 쓰고, 호출 형태는 같은 말이 반복되지 않게 `invoke()`로 한다
    - 테스트: 이 PR에서 고친 컴포넌트에 상태별(비활성, 선택+비활성 등) 스냅샷 테스트가 빠져 있으면, 이전부터 빠져 있던 것이라도 보고한다. 테스트 케이스 하나가 3~4초 이상 걸리면 너무 느린 것으로 본다
  - Security: 인젝션(SQL/XSS/SSRF), 인증/인가 우회, 민감정보 노출, 안전하지 않은 API 사용
- **Architecture**: 의존성 방향 위반, 레이어 위반, 단일 책임 위반, 불필요한 결합 도입
  - 변경 규모: PR의 코드량이 해결하려는 문제에 비해 과하지 않은가. 과하면 개별 결함과 별도로 PR 전체를 대상으로 한 건 보고하고, 더 작은 해법이 있으면 제시한다
  - 수정 범위: 사소한 문제를 고치려고 여러 곳에서 쓰는 공통 코드(라이브러리·공용 함수)의 기본 동작을 바꾸고 호출처를 모두 고치지 않았는가. 그렇다면 문제가 난 쪽에서만 고치는 대안을 제시한다
  - 잘못된 조합을 막지 않는 API: 함께 쓰면 안 되는 매개변수 조합을 호출하는 쪽에서 만들 수 있는가(예: 툴팁의 `showOnAnchorClick = true` + `dismissible = false`는 사용자가 닫을 수 없는 툴팁이 된다). 그렇다면 그 조합을 타입으로 막는 방법(enum, sealed 타입, 별도 오버로드)을 제시한다
- **Designer**: Figma 디자인과 구현의 시각적 일치 여부 (컴포넌트, 레이아웃, 색상, 간격)

각 finder는 `mergeBlocking`(머지 순간 빌드/보안/데이터 영향 여부)을 포함해 **발견한 이슈를 전부** 보고하며, severity만 정확히 태깅한다. 보고 문턱을 두지 않는다 — 선별은 4단계(병합)에서 오케스트레이터가 수행한다.

### 4단계: 결과 병합

finder 결과를 오케스트레이터가 직접 정리한다(3-0 fast-path로 fan-out을 생략한 경우 fast-path 직접 검증 이슈가 finder 결과를 대신해 이 단계에 들어온다). 순서: 중복 제거 → 선별·정렬.

**4-1. 중복 제거 (코드 이슈)**

Code Reviewer + Architecture 결과를 합치고, 같은 `file:line`은 높은 severity만 남긴다.

**4-2. 선별·정렬**

- **코드 이슈**: ① 순수 포매팅·개인 취향 수준의 지적을 버린다(finder는 문턱 없이 전량 보고하므로 **이 걸러내기는 여기서만** 일어난다. 단 재사용/단순화/효율/추상화 레벨 개선은 취향이 아니므로 버리지 않는다) ② `critical` 또는 머지차단 `warning`인 finding **전량 보존(cap 없음)** ③ 나머지 warning/info는 합쳐서 **최대 5건**만 남긴다 ④ severity 내림차순 → `file` → `line` 오름차순 정렬. (머지차단 warning이 5-cap에 밀리면 5단계 REJECT 게이트를 우회하게 되므로 critical과 함께 전량 보존한다.)
- **반영 옵션이 있으면** ①만 적용하고 ②~③의 cap을 적용하지 않은 전체 목록을 `apply.md`의 반영 판단에 넘긴다.
- **디자인 이슈**: Designer가 반환한 JSON 배열. **개수 제한 없음**. 같은 `file:line` 중복만 높은 severity로 정리하고 severity → `file` → `line` 순 정렬한다. 별도 섹션으로 출력한다.

### 5단계: 오케스트레이터 판정

병합된 결과를 종합해 오케스트레이터(스킬 호출자)가 **OKAY** 또는 **REJECT**를 결정한다. 판정 입력은 4단계에서 병합·선별된 **코드 이슈**와 Designer가 보고한 **디자인 이슈**다.

**판정 규칙**:

- **❌ REJECT** — 다음 중 하나라도 해당:
  - Critical 이슈가 1건 이상 존재 (관점 무관: Logic/Convention/Security/Architecture/Design)
  - 머지차단(`mergeBlocking`) Warning 이슈가 존재 (노출된 시크릿, 깨진 빌드, 데이터 유실 등)
- **✅ OKAY** — 위에 해당하지 않음.

판정 근거를 한~두 문장으로 정리해 출력에 포함한다. 어떤 이슈가 판정을 좌우했는지(또는 차단 이슈가 없었다는 점)를 구체적으로 적는다.

### 6단계: difit 프리로드 + 최종 출력

**반영 옵션이 있으면 이 단계 전체를 건너뛰고** `apply.md`의 반영 판단으로 간다.

**difit 런치 게이트 (이 단계 진입 시 먼저 판정)**: difit는 **diff 모드 + 병합된 이슈(코드+디자인)가 1건 이상**일 때만 띄운다. 아래 중 하나라도 해당하면 difit를 띄우지 않고 6-C(터미널 출력)로 간다:

- **이슈 0건** (깨끗한 리뷰 — 프리로드할 코멘트가 없어 difit를 띄우지 않는다)
- **파일 모드** (diff 없음)
- **difit 미설치 · 런치 실패**

게이트를 통과하면(이슈 ≥1 & diff 모드 & difit 사용 가능) 리뷰 결과를 difit 인라인 코멘트로 프리로드하고(6-A), 터미널에는 게이트용 요약만 출력한다(6-B).

**이모지 매핑** (6-A·6-B·6-C 공통):

- 심각도: Critical = 🔴, Warning = 🟡, Info = 🔵
- 관점: Logic = 🧠, Convention = 📏, Security = 🛡️, Architecture = 🏛️, Design = 🎨

#### 6-A. difit 프리로드 및 런치 (diff 모드: PR / 현재 변경사항)

병합된 코드 이슈와 디자인 이슈를 difit `--comment`로 변환해 difit를 띄운다. **이 단계는 6단계 게이트를 통과한 경우(이슈 ≥1 & diff 모드)에만 진입한다. 이슈 0건·파일 모드는 difit를 띄우지 않고 6-C로 간다.**

> **difit 실행·수명·회수·회수 후 종료는 `~/.claude/skills/review-by-self/difit-contract.md` 계약을 따른다** (6-A/6-D 진입 시 Read). 아래는 이 스킬 고유 부분(프리로드 · 게이트 · 프리로드 대조)만 정의한다.

이 스킬이 계약 위에 얹는 런치 옵션:

- `--no-open`(계약)이라 브라우저가 자동으로 열리지 않으므로, 터미널 게이트(6-B)를 먼저 보여주고 **사용자가 URL을 클릭해 연다.**
- 포트는 `--port <N>`으로 희망값을 주어 다른 세션 difit와의 충돌을 피한다. 점유 시 difit가 다음 포트로 이동하므로 **실제 바인딩 포트는 런치 로그 배너에서 확인한다**(계약의 "실행").
- **`--clean`을 반드시 붙인다** — difit는 코멘트를 브라우저 localStorage(origin=`localhost:<port>`)에 영속하고 로드 시 이전 세션·타 PR 코멘트를 복원하므로, 없으면 잔존 코멘트가 이번 리뷰의 게이트(6-B)와 6-D 회수를 오염시킨다. `--clean`을 붙이면 클라이언트가 로드 시 localStorage를 비워 **회수가 프리로드 + 사용자 추가분만** 담게 된다(상세: 계약의 "코멘트 영속과 세션 격리").

**모드별 diff 소스**:

| 모드 | difit diff 소스 |
|------|--------------|
| PR 모드 | `gh pr diff <PR-URL> > <스크래치패드>/pr.patch` 로 받아 `<difit-command> … < <스크래치패드>/pr.patch` 로 **stdin 리다이렉트**한다(detach 실행에는 파이프를 물릴 수 없다 — 계약의 "실행"). **`--pr`를 쓰지 않는다**: `--pr`는 diff와 함께 GitHub PR 리뷰 코멘트를 무조건 가져와(difit `getPrCommentImports`, 끄는 플래그 없음) 내 프리로드 코멘트 앞에 prepend하고, 그 코멘트들이 6-D 회수 덤프에 섞여 baseline 대조를 오염시킨다. `gh pr diff`는 `--pr`가 내부적으로 쓰는 것과 같은 명령이므로, stdin으로 같은 diff를 **PR 코멘트 import 없이** 얻는다 |
| 현재 변경사항 모드 | `<difit-command> HEAD <base> --merge-base` — merge-base(`<base>`, HEAD)부터의 diff(three-dot). `<base>`는 1단계에서 감지한 base 브랜치 |

> **`--merge-base` 필수(현재 변경사항 모드)**: 없이 `difit HEAD <base>`는 **two-dot 직접 비교**(`git diff <base> HEAD`)라, base 브랜치가 fork 이후 앞으로 이동하면 그 사이 base에 병합된 커밋들이 diff에 전부 섞여 나온다. 1단계 에이전트 입력은 `git diff <base>...HEAD`(three-dot)이므로 `--merge-base`를 붙여 difit도 fork point 기준으로 맞춰야 **에이전트가 검토한 diff와 difit 렌더가 일치**한다. base가 빠르게 움직이는 레포(예: PRND develop)에서 특히 중요하다. `--merge-base`는 Git revision 모드 전용이며 **stdin 입력(PR 모드)에서는 difit가 거부**하므로 PR 모드에는 붙이지 않는다(`gh pr diff`가 이미 PR의 병합 기준 diff를 준다).

PR 모드의 `gh pr diff`나 `npx difit`는 네트워크가 필요하므로 샌드박스에서는 계약의 네트워크 권한 규칙을 따른다.

**finding → `--comment` 조립 (헬퍼 스크립트)**:

병합된 코드·디자인 이슈를 하나의 findings 배열로 스크래치패드에 쓰고, `build-difit-comments.js`로 difit 주입용 JSON을 생성한다. **손으로 `--comment` JSON을 조립하지 않는다**(JSON 이스케이프·개행 오류 방지).

1. 병합된 이슈 배열을 `<스크래치패드>/review-findings.json`에 Write한다. 각 항목:
   - `severity`·`perspective`·`file`·`line`·`issue`, 선택 `suggestion`·`suggestion_code`·`language`.
   - `line`은 **변경 후 파일의 절대 라인**이어야 한다. 에이전트가 diff 상대 위치를 반환했으면 보정한 뒤 넣는다.
   - **삭제된 코드**를 지적하는 이슈만 `"side":"old"`를 넣는다(기본 `"new"`).
   - **`problem_code`·시크릿은 넣지 않는다** — `problem_code`는 body에서 제외되고(코멘트가 해당 라인에 부착돼 diff에서 바로 보임), 자격증명류는 계약의 "시크릿 금지"를 따른다.
2. `node ~/.claude/skills/review-by-agents/build-difit-comments.js --findings <스크래치패드>/review-findings.json --out <스크래치패드>` 를 실행한다.
3. 스크립트는 `{count, commentsFile, baselineFile}`을 stdout JSON으로 반환한다:
   - `commentsFile`: difit `--comment` 주입용 thread 배열(아래 런치에서 `"$(cat <commentsFile>)"`로 사용).
   - `baselineFile`: 6-D 대조용 `[{file,line,body}]` 프리로드 baseline.

스크립트의 body 조립 규칙(참고): `[<심각도 이모지> <심각도> · <관점 이모지> <관점>] <issue>` → (suggestion 있으면) 빈 줄 + `제안: …` → (suggestion_code 있으면) 빈 줄 + 코드펜스(언어 `language`). `problem_code`는 넣지 않는다.

**런치**:

- 모드별 런치 형태를 **포그라운드 Bash 호출 안에서 nohup detach**로 실행한다 (계약의 "실행" — `run_in_background` 금지 · difit `--background` 금지 · `--no-open`·`--keep-alive`·`--clean`). 6-D 회수 트리거는 **사용자의 반영 요청이나 종료 신호**이며, 반영할 것이 없어 사용자가 아무 말 없이 세션을 닫는 경로도 정상이다(그때는 지킴이가 서버만 정리한다):
  - **현재 변경사항 모드**:

    ```bash
    nohup bash ~/.claude/skills/review-by-self/detach.sh <difit-command> HEAD <base> --merge-base --comment "$(cat <commentsFile>)" \
      --clean --no-open --keep-alive --port <N> > <스크래치패드>/difit-<N>.log 2>&1 &
    ```

  - **PR 모드**: PR diff를 파일로 먼저 받고 stdin 리다이렉트로 넣는다. diff가 stdin으로 들어오므로 target 인자·`--merge-base`를 붙이지 않는다.

    ```bash
    gh pr diff <PR-URL> > <스크래치패드>/pr.patch
    nohup bash ~/.claude/skills/review-by-self/detach.sh <difit-command> --comment "$(cat <commentsFile>)" --clean --no-open --keep-alive \
      --port <N> < <스크래치패드>/pr.patch > <스크래치패드>/difit-<N>.log 2>&1 &
    ```

- `--comment`는 JSON **배열**을 받으므로 `commentsFile`(thread 배열) 하나로 모든 프리로드 코멘트가 주입된다. 셸이 `"$(cat …)"`로 파일 내용을 넣으므로 JSON을 명령줄에 손으로 적지 않는다.
- 런치 1~3초 후 `<스크래치패드>/difit-<N>.log`에서 `🚀 difit server started on http://localhost:<port>` 배너를 읽어 **실제 바인딩 포트로 URL을 확정**하고, `curl -s -o /dev/null -w '%{http_code}' http://localhost:<port>/`로 `200`을 한 번 확인한다. 배너가 없으면 다시 읽고, 배너 없이 URL을 성급히 안내하지 않는다. pid는 `lsof -ti tcp:<port> -sTCP:LISTEN`으로 얻어 기록한다(6-D 종료에 쓴다).
- **포트·pid를 확정한 직후 같은 Bash 호출에서 지킴이를 띄운다** (계약의 "세션 종료 자동 정리 — 지킴이"). 이 세션의 `claude` 프로세스(`$PPID`)가 사라지거나 Orca 봇 Chat 탭이 닫히면 지킴이가 difit를 대신 종료하므로, 사용자가 서버를 끄기 위해 종료를 신고할 필요가 없어진다.

  ```bash
  DIFIT_PID=$(lsof -ti tcp:<N> -sTCP:LISTEN)
  nohup bash ~/.claude/skills/review-by-self/detach.sh bash ~/.claude/skills/review-by-self/difit-watchdog.sh <N> "$DIFIT_PID" "$PPID" >/dev/null 2>&1 &
  ```

- 하니스 태스크를 남기지 않으므로 리뷰 결과를 출력하면 **그 턴이 완료 처리된다**. 서버는 detach된 채 사용자가 리뷰를 마칠 때까지 유지되고, 사용자가 반영을 요청하면 6-D에서 정리하며 그대로 세션이 닫히면 지킴이가 정리한다.
- **프리로드 baseline**: `build-difit-comments.js`가 `baselineFile`에 각 프리로드 `{file, line, body}`를 이미 기록해 뒀다. 6-D 회수(`comment get`)는 프리로드 코멘트도 함께 돌려주므로, 이 파일과 대조해 사용자 추가분(새 코멘트·답글)을 가려낸다(프리로드 0건이면 빈 배열).
- 6-A 진입 시점에 프리로드할 이슈는 항상 1건 이상이다(0건이면 6단계 게이트에서 6-C로 빠진다). 따라서 difit는 최소 1개 코멘트를 프리로드한 상태로 뜬다.
- difit 실행이 실패하면 6-C 폴백으로 전환한다.

#### 6-B. 터미널 출력 — difit 런치 성공 시 (게이트)

상세(문제 코드·제안 코드)는 difit 코멘트에 있으므로 터미널은 **인덱스 + 판정**만 압축 출력한다.

````markdown
# 코드 리뷰 결과 — {PR 모드면 targetDesc와 PR 제목}

리뷰 대상: {설명 — PR #N, `base...HEAD`} · 변경 파일 N개 · difit 프리로드 (코멘트 M건)

## 📌 핵심 이슈 (N건)

- [🔴 Critical · 🧠 Logic] `src/foo.ts:42` — 세션 null 미체크
- [🔴 Critical · 🛡️ Security] `src/auth.ts:18` — SQL 인젝션
- [🟡 Warning · 🎨 Design] `src/Btn.tsx:30` — 버튼 높이 불일치

상세 코드·제안은 difit 코멘트에서 확인.

## ✅ 이상 없음

🏛️ Architecture

## 🧑‍⚖️ 판정: ❌ REJECT

Critical Logic(`src/foo.ts:42` 세션 null 미체크)이 머지 시 로그인 흐름을 깨뜨려 차단한다.

difit: http://localhost:4966

반영할 것이 있으면 알려주세요 — 코멘트를 회수해 정리합니다. 없으면 그대로 닫으셔도 difit는 알아서 종료됩니다.
````

- **제목 라인**: PR 모드면 `# 코드 리뷰 결과 — heydealer-android#13073 HDA-23793 [고객] ...`처럼 targetDesc 뒤에 PR 제목을 원문 그대로 붙인다. `prTitle`이 `null`이면 targetDesc만 붙이고, PR 모드가 아니면 `# 코드 리뷰 결과`만 쓴다. 6-C도 같다.
- **요약 라인**: `리뷰 대상: {설명} · 변경 파일 N개 · difit 프리로드 (코멘트 M건)`. (6-C의 `에이전트: …` 목록은 difit 런치 시 생략한다.)
- **핵심 이슈**: 선별된 코드 이슈(Critical·머지차단 Warning 전량 + 나머지 non-critical 최대 5건)와 디자인 이슈(개수 제한 없음)를 **한 목록**에 컴팩트 한 줄씩 출력한다. 형식: `- [<심각도 이모지> <심각도> · <관점 이모지> <관점>] \`file:line\` — <issue 한 문장>`. 정렬은 severity 내림차순 → file → line. 이슈가 0건이면 이 섹션을 생략한다.
- **이상 없음 · 판정**: 6-C와 동일 규칙을 따른다. 판정은 이슈가 0건이어도 항상 출력한다.
- **디자인 미검토 경고**: 디자인 변경이 감지됐으나 Figma 링크가 없어 Designer를 스폰하지 못한 경우, 판정 섹션 바로 위에 `⚠️ 디자인 변경이 감지됐으나 Figma 링크가 없어 디자인 정합성은 검토하지 못했습니다` 한 줄을 둔다.
- 마지막 줄에 `difit: {URL}`을 둔다. (6-B는 이슈 ≥1일 때만 도달하므로 프리로드 코멘트는 항상 1건 이상이다.)
- **readback 진입 안내**: `difit: {URL}` 다음 줄에 사용자에게 **URL을 열어 리뷰하고, 반영할 것이 있으면 알려달라**는 안내를 한 줄 둔다. **종료를 위한 신고는 요구하지 않는다** — 반영할 것이 없으면 그대로 닫아도 지킴이가 difit를 정리한다는 점을 같은 줄에 덧붙인다. 안내 후 **턴을 종료한다**. 사용자가 반영을 요청하거나 리뷰 완료를 알리면 그때 회수한다(6-D). `--keep-alive`라 브라우저를 닫아도 서버는 유지되므로, 브라우저 닫힘을 폴링하지 않는다(detach 실행이라 기다릴 하니스 잡도 없다).

#### 6-C. 터미널 출력 — difit 미런치 시 (전체 상세)

**이슈 0건(깨끗한 리뷰) · 파일 모드 · difit 미설치 · 런치 실패** 중 하나면 difit 없이 터미널에 결과를 출력한다. **이슈 0건이면** 핵심 이슈·디자인 섹션이 모두 생략되어 `이상 없음` + `✅ OKAY` 판정만 남는다(이 경우가 "깨끗한 리뷰" 출력이다). 형식·규칙은 아래와 같다.

최종 출력 형식:

````markdown
# 코드 리뷰 결과 — {PR 모드면 targetDesc와 PR 제목}

리뷰 대상: {설명 — PR #N, 파일 경로, 또는 `base...HEAD` diff} · 변경 파일 N개 · 에이전트: Code Reviewer, Architecture{, Designer}

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

## 📌 핵심 이슈 (N건)

### 1. [🔴 Critical · 🧠 Logic] `src/foo.ts:42` — {한 문장 요약}

{이슈 설명을 한~두 문장으로 풀어 쓴다}.

**문제 코드**:

```ts
const session = await getUserSession(req)
return { email: session.email }
```

**제안**: {수정 제안 한 문장}.

```ts
if (session == null) return redirect('/login')
return { email: session.email }
```

### 2. [🟡 Warning · 🛡️ Security] `src/auth.ts:18` — {한 문장 요약}

{이슈 설명}.

**문제 코드**:

```ts
const sql = `SELECT * FROM users WHERE id = '${userId}'`
```

**제안**: Prepared statement 사용.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

## 🎨 디자인 검토 (N건)

> Figma 디자인과 구현의 시각적 일치 여부. Figma 링크가 PR 본문에 포함되어 Designer가 스폰된 경우에만 렌더링한다.

### 1. [🟡 Warning · 🎨 Design] `src/Button.tsx:30` — 버튼 높이 불일치

Figma(48px) 대비 구현이 40px로 다르다.

**문제 코드**:

```tsx
<button className="h-10 px-4 ...">
```

**제안**: `h-12` (48px)로 수정.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

## ✅ 이상 없음

🛡️ Security · 🎨 Design

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

## 🧑‍⚖️ 판정: ❌ REJECT

Critical Logic 이슈(`src/foo.ts:42` 세션 null 미체크)가 머지 시 사용자 로그인 흐름을 깨뜨릴 수 있어 차단한다.
````

**포맷 규칙**:

- **요약 라인**: 표를 사용하지 않고 한 줄로 압축한다. 형식: `리뷰 대상: {설명} · 변경 파일 N개 · 에이전트: {목록}`.
- **핵심 이슈 섹션**: Code Reviewer + Architecture 결과만 포함한다 (Logic/Convention/Security/Architecture). Critical·머지차단 Warning 전량 + 나머지 non-critical 최대 5건. 이슈가 0개면 섹션 전체를 생략한다.
- **디자인 검토 섹션**: Designer 결과만 포함한다. Figma 링크가 없고 디자인 변경도 없어 Designer를 스폰하지 않은 경우 섹션 전체를 생략한다. Designer가 스폰됐지만 이슈가 0건이면 섹션 대신 "이상 없음"에 `🎨 Design`만 표시한다. **디자인 변경은 감지됐으나 사용자가 "링크 없이 진행"을 택해 Designer를 스폰하지 못한 경우**, 디자인 검토 섹션 대신 판정 섹션 바로 위에 `⚠️ 디자인 변경이 감지됐으나 Figma 링크가 없어 디자인 정합성은 검토하지 못했습니다` 한 줄을 남긴다.
- 각 이슈는 표 없이 헤딩 한 줄 + 본문 형식으로 구성한다 (위 마크다운 예시 참고). 헤딩은 다음 순서로 구성한다: 순번 `N.`, 공백, 대괄호로 묶은 메타 `[심각도 이모지+이름 · 관점 이모지+이름]`, 공백, 백틱으로 감싼 `파일:라인`, ` — `, 한 문장 요약.
  - 디자인 검토에서도 동일 헤딩 형식을 쓴다. 관점은 항상 `🎨 Design`이다.
- 헤딩 다음 줄에 빈 줄 1개, 그 아래에 이슈 설명을 한~두 문장으로 풀어 쓴다.
- 그 다음 줄에 빈 줄 1개, 그 아래에 `**문제 코드**:` 한 줄, 빈 줄 1개, 언어 지정 코드블록(1~5줄)을 배치한다. JSON의 `problem_code`를 그대로 코드블록에 넣고 언어는 `language` 필드를 사용한다. 코드는 이슈 핵심 라인을 컴팩트하게 잘라낸다.
- 그 다음 줄에 빈 줄 1개, 그 아래에 `**제안**: {수정 제안 한 문장}.` 형태로 작성한다.
- 제안 코드 예시가 필요한 경우 (JSON의 `suggestion_code`가 비어 있지 않을 때) 제안 줄 다음에 빈 줄 1개를 두고 언어 지정 코드블록을 배치한다. `suggestion_code`가 없거나 빈 문자열이면 코드블록을 두지 않는다.
- 이슈 사이에는 빈 줄 1개만 둔다. 각 섹션 헤딩 바로 위에는 Unicode 구분선 `━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━` 한 줄을 둔다 (첫 섹션 포함, 단 `# 코드 리뷰 결과` 상단에는 두지 않는다).
- **섹션 헤딩 prefix 이모지**: `## 📌 핵심 이슈`, `## 🎨 디자인 검토`, `## ✅ 이상 없음`, `## 🧑‍⚖️ 판정`.
- **이모지 매핑**: 6단계 상단 공통 표를 따른다.
- **"이상 없음" 섹션**: 이슈가 없었던 관점만 `{이모지} {이름}` 형태로 한 줄에 ` · `로 구분해 나열한다 (예: `🛡️ Security · 🎨 Design`). 모든 관점에 이슈가 있으면 이 섹션은 생략한다.
- **"판정" 섹션** (항상 출력, 가장 마지막):
  - 헤딩은 `## 🧑‍⚖️ 판정: ✅ OKAY` 또는 `## 🧑‍⚖️ 판정: ❌ REJECT` 형태로 결과를 한 줄에 표시한다.
  - 헤딩 다음 줄에 빈 줄 1개, 그 아래에 판정 근거를 한~두 문장으로 적는다. 판정에 결정적이었던 이슈가 있다면 `파일:라인`을 백틱으로 인용한다.
  - 이슈가 0건이어도 이 섹션은 생략하지 않고 `✅ OKAY`로 출력한다.

#### 6-D. difit 답변 readback (difit 런치 성공 시 항상)

6-A에서 difit를 띄운 모든 경우(PR · 현재 변경사항 모드)에 **항상** 적용한다. 6-C 폴백(difit 미런치)은 회수할 서버가 없으므로 적용하지 않는다.

difit 수명·회수는 계약을 따른다: readback 트리거는 **사용자의 반영 요청이나 리뷰 완료 알림**이고, 신호를 받으면 `difit comment get`으로 실행 중 서버에서 코멘트를 회수한 뒤 그 difit 서버를 종료한다. 신호 없이 세션이 닫히면 이 절차는 실행되지 않고 지킴이가 서버만 정리한다. 아래는 이 스킬 고유의 **프리로드 대조**를 더한 절차다.

**절차**:

1. **회수 신호 대기** — 6-B에서 "URL을 열어 리뷰하고, 반영할 것이 있으면 알려달라"고 안내한 뒤 **턴을 종료한다**. 사용자가 반영을 요청하거나 리뷰 완료를 알릴 때까지 기다린다. `--keep-alive`라 브라우저 닫힘으로 서버가 죽지 않으므로, 먼저 kill하지 않는다(detach 실행이라 기다릴 하니스 잡도 없다). **신호가 오지 않고 세션이 닫히는 것도 정상 경로다** — 반영할 것이 없다는 뜻이고, 지킴이가 서버를 정리하므로 6-D는 아예 실행되지 않는다.
2. **회수 + 파싱** — 신호를 받으면 `difit comment get --port <N> --format text`로 실행 중 서버에서 코멘트를 회수하고, 출력의 `📝 Comments from review session:` 블록을 계약의 "회수" 포맷대로 파싱한다(thread별 `file:Lline` + 첫 메시지 + `Reply N` 답글, 끝에 `Total comments: N`). 블록이 없거나 `Total comments: 0`이면 남긴 코멘트 없음으로 본다.
3. **사용자 추가분 식별 (content 대조 — id 없음)** — 6-A의 `baselineFile`(`build-difit-comments.js`가 쓴 `[{file,line,body}]`)을 Read해 프리로드 본문과 대조한다. `comment get`은 프리로드 코멘트도 함께 돌려주므로 대조가 필요하다:
   - **답글(`Reply N (author)`)**: 프리로드는 답글을 달지 않으므로 **모든 답글은 사용자 추가분**이다.
   - **새 코멘트**: 첫 메시지 본문이 baseline의 어떤 프리로드 본문과도 매칭되지 않는 thread → **사용자가 새로 남긴 코멘트**.
   - 첫 메시지 본문이 프리로드 본문과 매칭되고 답글도 없는 thread → 내가 넣은 것 그대로이므로 **보고에서 제외**한다.
4. **보고** — 사용자 추가분을 `file:line`별로 정리해 출력한다(아래 형식). **읽기 전용**: 코멘트 내용을 보고만 하고 코드를 수정하지 않는다. 후속 반영이 필요하면 사용자가 별도로 지시한다(예: 리뷰 지적을 골라 반영하려면 `--apply`·`--apply-loop`로 다시 리뷰, PR 코멘트를 반영하려면 `apply-pr-feedback`).
5. **회수 후 종료** — 계약의 "회수 후 종료"를 따른다. `comment get`으로 회수를 끝낸 뒤 **우리가 쓴 그 포트를 LISTEN하는 프로세스에 한정해** `kill $(lsof -ti tcp:<port> -sTCP:LISTEN)`로 종료한다. `-sTCP:LISTEN`을 빼면 그 포트에 접속 중인 브라우저 pid까지 함께 죽는다. 지킴이가 세션 종료 시점을 받치고 있지만 최대 5초 지연되는 백스톱이므로 회수한 경우에는 이 자리에서 즉시 종료하고, `pkill difit`처럼 포트를 특정하지 않는 명령은 쓰지 않는다.

**회수 보고 형식**:

````markdown
## 💬 difit 답변 회수 (N건)

- `a.txt:2` (답글) — "확인함, 의도된 변경 맞음"
- `b.kt:40` (신규 코멘트) — "여기 네이밍 BarViewModel로 바꿔주세요"

difit 서버는 회수 후 종료됨.
````

- 사용자 추가분이 0건이면 `## 💬 difit 답변 회수` 아래 `남긴 답변 없음` 한 줄만 출력한다(회수 후 difit 서버는 종료).
- `(답글)`/`(신규 코멘트)` 구분은 3단계 식별 결과를 따른다. 내 원본 코멘트 맥락이 필요하면 같은 thread의 프리로드 본문(첫 메시지)을 함께 인용한다.
- 회수 트리거는 사용자의 반영 요청이나 리뷰 완료 알림이다. `comment get`은 실행 중 서버에서 조회하므로, 신호를 받은 뒤 회수하고 곧바로 우리가 띄운 서버를 종료한다.

---

## 주의사항

- **읽기 전용**: 반영 옵션이 없으면 코드를 수정하지 않는다
- **어드바이저리**: 반영 옵션이 없으면 결과는 제안이며 자동 수정하지 않는다. 반영 옵션이 있으면 `apply.md`의 판단 표를 통과한 지적만 고치고 로컬 커밋까지만 한다
- **저위험 fast-path (2트랙)**: **Track A**(기계적 제거/리네임 — 새 로직 없음 + PR head grep 잔존 참조 0건 + 동작 지점 ≤3 각각 직접 Read) 또는 **Track B**(additive DTO/매퍼 — 계약 1:1 대조 + 매퍼 왕복 대칭 확인 + 새 sealed subtype의 exhaustive `when` 커버 grep)의 공통 조건(보안 표면 0 등)+트랙 조건+게이트를 **전부** 충족할 때만 3-A fan-out을 생략할 수 있다. 미충족·모호하면 정규 fan-out. 상세는 3-0·`fast-path.md`.
- **이슈 제한**:
  - Code Reviewer + Architecture(코드 이슈): finder는 **문턱 없이 전량 보고**하고, 오케스트레이터가 4단계에서 선별한다. **Critical·머지차단 Warning은 전량 보존**하고, 나머지 warning/info는 합쳐서 최대 5개만 남긴다. 순수 포매팅·취향 수준의 지적은 4단계 선별에서 버리되, 재사용/단순화/효율/추상화 레벨(altitude) 개선은 취향이 아니므로 info/warning으로 남긴다
  - Designer: **개수 제한 없음**. 발견된 모든 시각적 불일치를 보고하며, 코드 이슈 선별 제한과 완전히 별개 섹션으로 출력한다
- **서브에이전트로 리뷰 결과를 재검증하지 않는다**: finder가 보고한 finding을 다시 판별시키려고 별도 검증 에이전트를 스폰하지 않는다. 신뢰도 판단은 오케스트레이터가 4단계에서 직접 내리고, 확신이 서지 않는 finding은 severity를 낮춰 보고한다.
- **판정은 오케스트레이터의 책임**: OKAY/REJECT 결정은 에이전트가 아닌 오케스트레이터가 직접 내린다. 에이전트 프롬프트에는 판정을 요청하지 않으며, finder는 이슈 보고까지만 담당한다. 판정 규칙은 5단계를 따른다.
- **difit 출력**: diff 모드(PR · 현재 변경사항)에서 **이슈가 1건 이상일 때만** finding을 difit 인라인 코멘트로 프리로드한다(6단계). **이슈 0건(깨끗한 리뷰)이면 difit를 띄우지 않고 터미널 출력(6-C)만 한다.** difit는 로컬 뷰어이며 **PR 모드라도 원격 GitHub에 코멘트를 달지 않는다**. 시크릿·토큰·키·PII는 difit 코멘트 본문·명령줄 인자에 복사하지 않는다.
- **difit 수명·회수·종료**: `~/.claude/skills/review-by-self/difit-contract.md` 계약을 따른다(nohup detach 실행 → 하니스 태스크를 남기지 않아 리뷰 출력과 함께 턴이 완료 처리된다, `--no-open`·`--keep-alive` → 브라우저 닫혀도 서버 유지, **사용자의 반영 요청** = 6-D 트리거, `comment get`으로 회수 후 그 포트의 서버만 종료). **런치 직후 지킴이를 함께 띄워** 세션이 닫히면 difit가 따라 정리되게 하고, 사용자에게 종료를 위한 신고를 요구하지 않는다.
