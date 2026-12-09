---
name: open-vscode
description: VS Code를 Orca 탭 안에 띄워 코드를 보거나 kotlin-lsp로 탐색해야 할 때 사용한다. 사용자가 'open-vscode', 'vscode 띄워', 'vscode 열어줘', 'orca에 vscode', 'orca 탭에 vscode', '웹 vscode', 'code serve-web', 'vscode에서 이 파일 열어줘', 'X 클래스 vscode로 열어' 등을 요청하면 이 스킬을 사용한다. 데스크톱 VS Code 앱으로 여는 요청에는 `code <경로>`를, 일반 웹 페이지를 Orca에 띄우는 요청에는 `orca-open-in-split`을 사용한다.
argument-hint: "[--port N] [--file <경로>[:줄[:열]]]... [폴더 경로]"
allowed-tools: Bash
---

# Orca 탭에 웹 VS Code 띄우기

`code serve-web`으로 띄운 웹 VS Code를 Orca 내장 브라우저 탭에서 연다. 기본 포트는 8000, 기본 폴더는 현재 git 저장소 루트다.

## 절차

1. 열 대상을 정한다.
   - 사용자가 특정 파일(클래스·함수 위치 포함)을 열어 달라고 하면 그 파일 경로를 찾아 `--file <경로>[:줄[:열]]`로 넘긴다. 파일이 여러 개면 `--file`을 파일마다 반복해 한 번에 부른다(스크립트를 파일마다 따로 부르지 않는다). 폴더는 넘기지 않아도 파일이 속한 저장소(서브모듈이면 상위 저장소)로 정해진다.
   - 사용자가 폴더나 저장소를 지목했을 때만 폴더 인자를 넘긴다.
2. 스크립트를 부른다.

```
bash ~/.claude/skills/open-vscode/open-vscode.sh [--port N] [--file <경로>[:줄[:열]]]... [폴더]
```

3. 출력의 `서버:`·`확장:`·`탭:` 줄을 그대로 보고한다. `경고:` 줄이 있으면 그 내용을 함께 전한다.
4. 처음 연 폴더라면 사용자에게 남은 수동 단계를 알린다.
   - 상태 표시줄 왼쪽 방패 아이콘(Restricted Mode)을 눌러 폴더를 신뢰한다. 웹 VS Code의 신뢰 상태는 브라우저에 따로 저장되므로 데스크톱에서 신뢰했어도 다시 해야 한다. 신뢰하지 않으면 Kotlin 확장이 꺼진 채로 있다.
   - Kotlin 확장의 온보딩(리전 선택, git 저장소 신뢰)을 마치면 Gradle import가 시작된다.

## 스크립트가 처리하는 것

- **서버는 평소 LaunchAgent(`~/Library/LaunchAgents/com.olaf.vscode-serve-web.plist`)가 로그인 시 띄워 둔다.** 포트가 응답하면 스크립트는 서버를 재사용하고 폴더 탭만 추가한다. 응답하지 않으면 LaunchAgent를 다시 올리거나(`bootout`으로 내린 경우) 재시작한다. plist가 없거나 8000이 아닌 포트일 때만 Orca 터미널 탭('VS Code (serve-web)')에서 띄운다. Claude 백그라운드 작업으로 띄우면 세션이 끝날 때 서버도 같이 꺼지므로 쓰지 않는다.
- 서버 로그는 `~/Library/Logs/vscode-serve-web.log`, 재시작은 `launchctl kickstart -k gui/$(id -u)/com.olaf.vscode-serve-web`이다.
- 시스템 설정 > 일반 > 로그인 항목 및 확장 프로그램 > '백그라운드에서 허용'에서 이 LaunchAgent는 `code-tunnel`이 아니라 **'Visual Studio Code.app'으로 표시된다.** macOS가 실행 파일이 든 앱 번들 이름으로 보여 주기 때문이다. 이 스위치를 끄면 로그인 시 서버가 자동으로 켜지지 않는다. 등록 상태는 `sfltool dumpbtm | grep -A8 vscode-serve-web`의 `Disposition`으로 확인한다.
- **확장은 서버 전용 디렉터리에 설치한다.** 웹 VS Code는 데스크톱과 확장 목록이 다르므로(`~/.vscode-server/extensions`), `~/.vscode/cli/serve-web/<commit>/bin/code-server`로 `jetbrains.kotlin-server`를 확인·설치한다.
- **`jetbrains.intellij-server`가 있으면 경고한다.** 두 확장이 서버 인스턴스를 공유해서 "No active JetBrains license" 알림이 뜬다.
- **사용자가 보고 있는 화면을 VS Code 탭으로 넘기지 않는다.** `orca tab switch`나 `--focus`를 쓰지 않는다.
- **같은 폴더의 VS Code 탭이 Orca에 이미 있으면 새 탭을 만들지 않는다.** 열린 serve-web 창이 하나뿐이면 VS Code 원격 CLI(`bin/remote-cli/code -r -g`, `VSCODE_IPC_HOOK_CLI`=그 창 확장 호스트의 `vscode-ipc-*.sock`)로 파일을 추가한다. 창을 다시 로드하지 않으므로 이미 열린 에디터 탭이 유지된다.
- 창이 여러 개면 소켓이 어느 폴더의 창인지 알 수 없다. 이때는 첫 파일을 URL `payload`(`[["openFile","vscode-remote://127.0.0.1:8000<절대경로>:줄"],["gotoLineMode","true"]]`)로 열고(기존 탭은 이동하면서 다시 로드됨, 없으면 새 탭), 나머지 파일은 `경고:` 줄로 열지 못했다고 알린다. 탭이 없을 때도 첫 파일은 URL로 열고, 새 창이 유일한 창이면 나머지를 원격 CLI로 추가한다.
- **Orca는 Cmd+W(`tab.close`) 같은 자기 단축키를 브라우저 페이지보다 먼저 처리한다.** 단축키 적용 범위가 global/workspace뿐이라 VS Code 탭에서만 풀어 줄 수 없으므로, 충돌하는 키는 VS Code 쪽에서 옮긴다(현재 `ctrl+w`=에디터 닫기, `ctrl+t`=심볼 검색). 웹 VS Code의 사용자 설정·키바인딩은 서버 디렉터리(`~/.vscode-server/data/User`)가 아니라 브라우저 IndexedDB(`vscode-web-db` > `vscode-userdata-store` > `/User/keybindings.json`)에 저장된다. 고칠 때는 VS Code에서 'Preferences: Open Keyboard Shortcuts (JSON)'을 연다.
- **UI 언어는 영어로 고정한다.** 서버는 `vscode.nls.locale` 쿠키, 없으면 `Accept-Language`(Orca 브라우저는 `ko`)로 번역 파일을 고르는데, vscode-unpkg의 한국어 번역이 서버 커밋과 맞지 않아 메뉴에 엉뚱한 문구와 `{0}` 같은 자리표시자가 그대로 보인다. 페이지에서 `document.cookie='vscode.nls.locale=en; path=/; max-age=315360000; samesite=lax'`를 실행한 뒤 다시 로드하면 영어로 나온다. localStorage `vscode.nls.locale`는 효과가 없다.
- 서버는 `127.0.0.1`에만 바인딩한다. 토큰 없이 띄우므로 외부에 열면 안 된다.

## import가 실패할 때

`~/Library/Caches/JetBrains/IntelliJServer/instances/<hash>/system/log/intellij-server.log`에서 `Successfully imported`/`Workspace import cycle failed`로 결과를 판별한다. heydealer 계열 저장소는 다음 두 가지가 갖춰져 있어야 import가 성공한다.

- `~/.gradle/init.d/kotlin-lsp-android-workaround.gradle` (`prepareKotlinIdeaImport` 태스크를 건너뛴다)
- `prnd-library/.projectignore`의 `plugins` 줄 (prnd-library PR #4234)
