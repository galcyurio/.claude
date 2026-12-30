# difit 공유 계약

`review-by-self` · `review-by-agents`가 공통으로 따르는 difit 뷰어 실행·수명·회수 계약이다. 각 스킬은 difit를 다루는 단계에서 이 파일을 Read해 아래를 따르고, 스킬 고유 부분(`--comment` 프리로드·게이트·회수 해석)은 각 SKILL.md가 정의한다.

## `<difit-command>` 선택

- `command -v difit` 성공 → `difit`
- 실패 → `npx difit`
- 샌드박스에서 네트워크 권한이 없어 `npx difit` 실행이 막히면, 권한 상승을 요청하고 사용자 승인 후 실행한다.

## 실행 — nohup detach (포그라운드 호출)

- `nohup bash ~/.claude/skills/review-by-self/detach.sh <difit-command> <인자…> > <스크래치패드>/difit-<N>.log 2>&1 &` 형태로 **평범한 포그라운드 Bash 호출 안에서 detach**한다. **하니스 백그라운드(`run_in_background`)를 쓰지 않는다.**
- 이유: `run_in_background` + `--keep-alive`는 **끝나지 않는 하니스 태스크**를 남긴다. 그 잡이 exit하는 순간은 회수 후 우리가 kill할 때뿐이라, 리뷰가 준비된 뒤에도 `/tasks`·Tasks 패인에 계속 `running`으로 남아 **사용자가 리뷰 준비 완료를 인지할 수 없다**. `nohup … &`는 호출 셸이 끝나면 `PPID=1`로 재부모화돼 살아남으므로(실측: 호출 종료 후는 물론 **턴 경계를 넘긴 다음 턴에도** HTTP 200 · `comment get` 정상), 추적 태스크 없이 서버가 턴을 넘어 유지된다. 단 `nohup`만 쓰면 `PGID`가 호출 셸 그룹에 남는데, Orca 봇 Chat은 약 30분 idle 뒤 claude를 내리면서 그 그룹을 함께 정리해 탭이 열려 있어도 difit가 꺼진다(2026-12-10 실측). 그래서 `detach.sh`로 띄운다. 처음에는 `setsid`로 그룹만 분리했지만, evict는 그룹·세션과 관계없이 Chat이 띄운 프로세스를 정리해 difit가 여전히 꺼졌다(2026-12-16~17 실측: `setsid`로 띄운 difit·python 서버·node 프로세스는 모두 꺼지고 launchd가 띄운 difit만 살아남음). 지금의 `detach.sh`는 명령을 `launchctl submit`으로 launchd에 맡긴다. 호출 시점의 환경 변수·작업 디렉토리·stdin 파일 리다이렉트·stdout 로그 파일을 그대로 넘기고, 명령이 끝나면 래퍼가 `launchctl remove`로 자기 잡을 지운다(submit 잡은 끝나면 launchd가 다시 띄우기 때문이다). 그래서 difit나 지킴이를 `kill`로 끄면 잡과 임시 파일(`~/.cache/difit-detach/`)도 함께 정리된다. stdin은 일반 파일일 때만 넘기며, 파이프는 넘길 수 없다.
- **difit 자체 `--background` 플래그는 쓰지 않는다.** 실측으로 확인된 두 가지 결함이 있다:
  - `--background`는 자식을 `stdio: ['ignore', …]`로 spawn하고 **부모가 stdin을 읽기 전에** 넘긴다 → **stdin diff가 조용히 무시되고 `HEAD^..HEAD`로 대체된다.** 6파일 stdin diff를 파이프했는데 데몬은 2파일 리비전 diff(`b25d03b...1159a8e`)를 렌더했다. PR 모드가 **엉뚱한 diff를 리뷰하게 되므로 치명적**이다.
  - `--port`가 점유되면 stdout에 `Port <N> is busy, trying <N+1>...` 한 줄만 나오고 **JSON이 나오지 않아** URL·pid를 확정할 수 없다.
- **stdin으로 diff를 넣는 모드(PR 등)는 파이프가 아니라 파일 리다이렉트로 준다.** detach된 프로세스에 파이프를 물릴 수 없으므로 diff를 스크래치패드 파일에 먼저 받고 `< <patch 파일>`로 넣는다(실측: `commit label: stdin diff` · 파일 수 일치).
- **`--no-open`을 붙인다.** difit가 브라우저를 직접 열지 않고 **사용자가 URL을 열게** 한다. 이렇게 하면 브라우저가 difit의 자식 프로세스가 아니므로, 회수 후 서버를 안전하게 종료할 수 있다(아래 "회수 후 종료" 참고).
- **`--keep-alive`를 붙인다.** 사용자가 브라우저를 닫아도 difit가 자가 종료하지 않고 서버·코멘트를 메모리에 유지한다. 회수 트리거는 브라우저 닫힘이 아니라 **사용자의 반영 요청이나 종료 신호**다(아래 "회수" 참고). 이 플래그를 빼면 브라우저 탭이 닫힐 때 difit가 코멘트를 stdout에 덤프하고 자가 종료하지만, 그 트리거가 heartbeat SSE 연결 끊김이라 **새로고침이나 페이지 이동에도 서버가 죽는다**(`server.js`의 `/api/heartbeat` → `outputFinalComments()` → `process.exit(0)`). 리뷰 도중 세션이 끊기는 편이 더 나쁘므로 `--keep-alive`를 유지하고, 세션 종료 시 정리는 아래 "세션 종료 자동 정리 — 지킴이"에 맡긴다.
- **URL·pid 확정은 로그 파일로 한다.** 런치 1~3초 후 로그를 읽어 `🚀 difit server started on http://localhost:<port>` 배너에서 **실제 바인딩 포트**를 확인한다(`--port <N>`이 점유되면 difit가 다음 포트로 옮기고 배너에 그 포트가 찍힌다). pid는 `lsof -ti tcp:<port> -sTCP:LISTEN`으로 얻어 기록한다 — "회수 후 종료"에 쓴다. **`-sTCP:LISTEN`을 빼면 접속 중인 브라우저 pid까지 섞여 들어온다**(아래 "회수 후 종료" 참고). 배너가 아직 없으면 다시 읽는다.
- **같은 로그의 `📋 Reviewing:` 줄로 diff 방향을 확인한다.** 이 줄은 **첫 인자를 그대로** 찍는다. 두 인자로 브랜치를 비교할 때 여기에 **base 브랜치 이름이 보이면 인자가 뒤집힌 것**이다(정상이면 `HEAD` 또는 작업 브랜치 이름). 뒤집힌 채로 띄우면 추가한 코드가 전부 삭제로 렌더되므로, **사용자에게 URL을 안내하기 전에** 그 서버를 끄고 순서를 바로잡아 다시 띄운다. 확신이 서지 않으면 `/api/diff`의 `commit`을 본다 — `<base 커밋>...<리뷰할 커밋>` 순서여야 한다. (2026-09-22 실측: `difit <base> HEAD` → `Reviewing: <base>` · `commit: af51d8e...94bca14` · 전 파일 `+0/-N`; `difit HEAD <base>` → `Reviewing: HEAD` · `commit: 94bca14...af51d8e` · `+N/-0`)

## 세션 종료 자동 정리 — 지킴이

`nohup … &`로 detach했으므로 difit는 **클로드 세션이 끝나도 혼자 계속 켜져 있다.** 하니스가 정리해 주지 않으므로, 리뷰 결과에 반영할 것이 없어 사용자가 곧바로 세션을 닫으려는 상황에서 **오직 서버를 끄게 하려고 "리뷰 완료"를 알려야 하는 불필요한 왕복**이 생긴다.

그래서 difit를 띄운 직후 **이 세션을 감시하는 지킴이(`~/.claude/skills/review-by-self/difit-watchdog.sh`)를 함께 detach로 띄운다.** 지킴이도 `detach.sh`로 띄워야 evict 뒤에 살아남는다. 세션이 사라지면 지킴이가 difit를 대신 종료한다.

- Bash 도구가 실행하는 셸의 `$PPID`가 **이 세션의 `claude` 프로세스**다(실측: `ps -o pid,ppid,command -p $PPID` → `claude`, 그 위가 로그인 셸과 터미널 앱). 터미널 탭을 닫으면 이 프로세스가 사라진다.
- **Orca 봇 Chat은 탭을 닫아도 `claude` 프로세스가 남는다**(2026-11-24 실측: 닫은 Chat의 difit가 계속 떠 있었다). `orca agent list`도 실행 중인 Chat을 계속 보여 주므로 신호가 되지 못한다. 열린 Chat 탭은 Orca DB(`$ORCA_USER_DATA_PATH/agent-session-domain.db`)의 `agent_session_tabs` 테이블에만 남으므로, 지킴이는 `ORCA_STRUCTURED_SESSION=1`이면 `ORCA_AGENT_SESSION_ID`가 이 테이블에서 연속 2회 빠졌을 때 Chat이 닫힌 것으로 본다(2.5초 간격이라 닫은 뒤 5초 안에 정리된다). 조회가 실패하면 판단을 보류한다.
- 런치 배너로 포트를 확정하고 `lsof`로 difit pid를 얻은 **직후**, 같은 Bash 호출 안에서 띄운다. 환경 변수는 지킴이에 그대로 상속된다.

```bash
DIFIT_PID=$(lsof -ti tcp:<N> -sTCP:LISTEN)
nohup bash ~/.claude/skills/review-by-self/detach.sh bash ~/.claude/skills/review-by-self/difit-watchdog.sh <N> "$DIFIT_PID" "$PPID" >/dev/null 2>&1 &
```

- `$PPID`와 `$DIFIT_PID`는 **바깥 셸에서 전개**되어 감시 대상이 값으로 넘어간다.
- **pid와 포트를 함께 확인한 뒤 죽인다.** difit가 이미 정상 종료되어 pid가 재사용되고 그 포트를 다른 프로세스가 점유한 상황에서 무관한 프로세스를 죽이지 않기 위한 조건이다.
- **감시 조건에 difit pid도 넣는다**(지킴이 루프는 `kill -0 $DIFIT_PID`가 성공하는 동안만 돈다). 이것이 없으면 6-D 회수 경로로 difit를 먼저 끈 뒤에도 지킴이가 세션이 끝날 때까지 빈 루프를 돌고, 한 세션에서 리뷰를 여러 번 하면 그만큼 쌓인다. 두 조건을 함께 보면 **difit가 먼저 사라진 경우 지킴이도 곧바로 물러난다**(실측: difit를 먼저 kill하면 5초 내 지킴이 자가 종료, 잔존 프로세스 0개).
- 루프를 빠져나온 뒤 포트를 다시 확인하므로, difit가 먼저 죽은 경우에는 pid가 일치하지 않아 아무것도 죽이지 않는다.
- 세션이 **강제 종료되거나 다운되어도 동작한다.** `kill -0` 폴링이라 종료 신호를 받을 필요가 없다.
- 정리 지연은 최대 5초다. 즉시 정리가 필요하면 회수 경로("회수 후 종료")를 쓴다.

### 재부팅 뒤 복구 — `difit-restore.sh`

PC를 끄면 difit와 지킴이도 함께 꺼지지만, `detach.sh`의 실행 정보(`~/.cache/difit-detach/<잡>.*`)는 정상 종료 때만 지워지므로 남는다(2026-12-29 실측). `difit-restore.sh`는 launchd에 없는 잡 중 **Chat 탭이 아직 열린 difit 잡**을 같은 명령·환경·stdin으로 다시 띄우고 지킴이를 새로 붙인다. 다만 탭이 열려 있어도 리뷰가 끝났으면 띄우지 않는다. 끝난 리뷰는 `watch-review-requests`의 `sessions` 기록으로 Chat의 묶음 키를 찾고, 그 키가 제목에 든 PR 중 내가 리뷰어인 PR이 모두 머지·닫힘이거나 내가 승인한 뒤 재요청이 없는 경우다. PR 상태를 조회하지 못하면 복구한다. 판정만 보려면 `difit-restore.sh --check <Chat id>`를 쓴다. 나머지 죽은 잡의 파일은 지운다. `watch-review-requests.sh --bot`이 확인할 때마다 먼저 실행하므로, 출근 뒤 따라잡기 자동화(평일 9시, 놓치면 Orca 시작 때)가 돌면 복구된다. 프리로드 코멘트는 돌아오지만, 브라우저에서 새로 단 코멘트는 서버 메모리에만 있었으므로 돌아오지 않는다.

이 지킴이가 있으므로 **사용자에게 종료를 위한 신고를 요구하지 않는다.** 안내는 "반영할 것이 있으면 알려달라"까지이고, 반영할 것이 없으면 사용자는 아무 말 없이 세션을 닫으면 된다(아래 "회수" 참고).

## 코멘트 영속과 세션 격리 — `--clean`

difit는 리뷰 코멘트를 **브라우저 localStorage에 영속**하며, 이 저장소는 **origin(`localhost:<port>`) 단위**다. 클라이언트는 로드 시 그 origin에 쌓인 이전 코멘트를 모두 복원하므로, 같은 포트로 difit를 다시 띄우면 **이전 세션·다른 PR의 코멘트가 이번 diff에 섞여** 나타난다(회수 시에도 그대로 포함된다).

- 매 리뷰를 깨끗한 상태로 시작하려면 **`--clean`을 붙인다.** 서버가 `/api/diff` 응답에 `clearComments:true`를 실어 보내고, 클라이언트가 로드 시 `clearAllComments()`로 localStorage를 비운다.
- `--clean` 없이 세션을 열면 leak이 발생한다. **프리로드·회수를 쓰는 스킬은 `--clean`을 기본으로 한다.**
- `--clean`은 해당 origin의 **모든** 저장 코멘트를 지운다(현재 diff/PR 한정 아님). 의도적으로 이전 코멘트를 이어서 볼 때만 생략한다.

## 회수 — 사용자의 반영 요청 + `comment get`

difit는 코멘트를 **서버 메모리에 보관**한다(브라우저가 코멘트를 실시간으로 서버에 저장하고, `--comment` 프리로드도 세션에 담긴다). `--keep-alive`로 띄웠으므로 브라우저를 닫아도 서버·코멘트가 남아, **실행 중 서버에서** 코멘트를 조회할 수 있다.

- 회수 트리거는 **사용자가 반영을 요청하거나 리뷰가 끝났다고 알리는 것**이다. detach 실행이므로 **기다릴 하니스 잡이 아예 없고, 브라우저 닫힘을 폴링하지도 않는다.** 런치 후에는 사용자에게 "브라우저를 열어 리뷰하고, **반영할 것이 있으면** 알려달라"고 안내한 뒤 턴을 종료한다.
- **반영할 것이 없어 사용자가 아무 말 없이 세션을 닫는 경로가 정상이다.** 이때 회수는 일어나지 않고 지킴이가 서버만 정리한다. 서버를 끄기 위한 신고를 요구하지 않는다(위 "세션 종료 자동 정리 — 지킴이" 참고).
- 신호를 받으면 `difit comment get --port <N> --format text`로 실행 중 서버에서 코멘트를 회수한다. 출력은 아래 포맷이다(difit 내부의 동일한 `formatCommentsOutput` 결과).

```
📝 Comments from review session:
==================================================
<file>:L<line>
<첫 메시지 본문>
Reply <N> (<author>)
<답글 본문>
==================================================
Total comments: <N>
```

- thread는 `==================================================` 구분선 사이에 `<file>:L<line>`(범위면 `L<start>-L<end>`) + 첫 메시지 본문으로 나온다. thread가 여러 개면 thread 사이는 짧은 `=====` 구분선으로 나뉜다.
- 사용자 답글은 그 아래 `Reply <N> (<author>)` 라벨 + 본문으로 붙는다.
- 마지막 줄은 `Total comments: <N>`. 블록이 없거나 `Total comments: 0`이면 남긴 코멘트 없음이다.
- 구조화 파싱이 필요하면 `--format json`으로 `{version, threads:[…]}` 형태를 받는다.

## 회수 후 종료

`--no-open`으로 띄웠으므로 브라우저는 difit의 자식 프로세스가 아니다. 따라서 코멘트를 회수한 뒤 **우리가 이번에 띄운 그 서버 프로세스를 종료**해 정리한다. 지킴이가 세션 종료 시점을 받치고 있지만 그것은 최대 5초 지연되는 백스톱이므로, **회수를 한 경우에는 이 자리에서 즉시 종료한다.**

- **반드시 `comment get`으로 회수를 먼저 끝낸 뒤 종료한다.** 종료가 먼저면 코멘트를 잃는다.
- 종료는 **우리가 쓴 그 포트를 LISTEN하는 프로세스에 한정해** 한다: `kill $(lsof -ti tcp:<우리 포트> -sTCP:LISTEN)`. 종료할 하니스 잡이 없으므로 잡 종료로는 정리되지 않는다.
- **`-sTCP:LISTEN`을 빼면 사용자의 브라우저가 함께 종료된다.** `lsof -ti tcp:<port>`는 그 포트를 LISTEN하는 서버뿐 아니라 **그 포트로 연결을 맺고 있는 클라이언트 프로세스의 pid까지 반환한다**(실측: 서버 pid와 접속 중인 클라이언트 pid가 함께 출력됨). difit 탭을 열어 둔 브라우저가 바로 그 클라이언트이므로, 필터 없이 kill하면 소켓을 쥔 브라우저 프로세스가 죽어 **브라우저 창 전체가 닫힌다.** `-sTCP:LISTEN`을 붙이면 LISTEN 소켓을 가진 difit 서버만 남는다(실측 확인).
- `pkill difit`처럼 포트를 특정하지 않고 무관한 difit 서버(다른 세션·다른 리뷰)까지 죽이는 명령은 **쓰지 않는다.**

## 시크릿 금지

토큰·비밀번호·API 키·개인키·PII 등 자격증명류를 `--comment` 본문이나 명령줄 인자에 **절대 복사하지 않는다.**
