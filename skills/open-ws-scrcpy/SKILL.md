---
name: open-ws-scrcpy
description: adb로 연결된 실기기·에뮬레이터 화면을 Orca 내장 브라우저 탭에 띄워 보면서 조작해야 할 때 사용한다. 사용자가 'open-ws-scrcpy', 'ws-scrcpy 띄워', '기기 화면 띄워줘', '폰 화면 orca에 띄워', '미러링 탭 열어', '실기기 화면 옆에 띄워' 등을 요청하면 이 스킬을 사용한다. 서버를 끄라는 요청('ws-scrcpy 꺼줘')에도 이 스킬을 사용한다. 기기를 명령으로 조작·캡처하는 요청에는 `verify-on-device`를, 일반 웹 페이지를 분할 창에 여는 요청에는 `orca-open-in-split`을 사용한다.
argument-hint: "[--direction right|left|down|up] [--stop] [기기 serial]"
allowed-tools: Bash
---

# Orca 탭에 ws-scrcpy 띄우기

`~/dev/ws-scrcpy` 서버(127.0.0.1:8765)를 띄우고, 기기 스트림 페이지를 현재 worktree의 Orca 브라우저 분할 창에 연다. 기본 방향은 오른쪽이다.

## 절차

1. 기기를 정한다. 사용자가 serial이나 기기 이름을 말했을 때만 serial 인자를 넘긴다. 방향은 사용자가 "왼쪽", "아래" 등을 말했을 때만 `--direction`으로 넘긴다.
2. 스크립트를 부른다.

```
bash ~/.claude/skills/open-ws-scrcpy/open-ws-scrcpy.sh [--direction <방향>] [serial]
```

3. 종료 코드로 다음 행동을 정한다.

| 종료 코드 | 의미 | 다음 행동 |
|---|---|---|
| 0 | 열림 | `서버:`·`탭:` 줄을 그대로 보고한다 |
| 2 | 기기가 여러 대 | stderr에 나온 기기 목록으로 `AskUserQuestion`을 띄우고, 고른 serial로 다시 부른다 |
| 1 | 그 밖의 실패 | `[오류]` 줄을 보고한다 |

서버를 끄라는 요청이면 `--stop`만 넘겨 부른다.

## 스크립트가 처리하는 것

- **서버는 LaunchAgent로 띄운다.** plist는 스킬 디렉터리의 `com.olaf.ws-scrcpy.plist`이고, `~/Library/LaunchAgents`에 두지 않아서 로그인 때 자동으로 켜지지 않는다. 스크립트가 필요할 때 `launchctl bootstrap`으로 올리며, 한 번 올라간 서버는 Claude 세션이 끝나도 유지된다. 재부팅하면 꺼지고 다음 호출 때 다시 켜진다. 로그는 `~/Library/Logs/ws-scrcpy.log`다.
- **같은 기기의 스트림 탭이 이미 있으면 새 탭을 만들지 않고 새로고침한다.**
- **분할 창 폭은 조절하지 않는다.** 사용자가 직접 맞춘다. Orca CLI에는 폭을 바꾸는 명령이 없고, 화면 드래그는 사용자의 마우스를 가져가기 때문이다.

## 출력이 이상할 때

- **화질이 낮다**: 스트림 페이지 오른쪽 막대의 `⋯` 메뉴에서 설정을 저장한 적이 있으면, 그 값이 브라우저에 남아 빌드 기본값(긴 변 1920px, 16Mbps, 60fps)보다 우선한다. 기본값은 `src/app/player/WebCodecsPlayer.ts`의 `preferredVideoSettings`다.
- **로그에 클립보드 `NoSuchMethodException`이 반복된다**: 번들된 scrcpy 1.19가 Android 16 클립보드 API를 지원하지 않아서 생긴다. 클립보드 동기화만 안 되고 화면과 조작은 정상이다.

## 설치가 없을 때

스크립트가 `ws-scrcpy 빌드가 없다`로 실패하면 사용자에게 설치할지 묻고, 승인하면 아래 순서로 설치한다. upstream은 `https://github.com/NetrisTV/ws-scrcpy`다.

1. `git clone --depth 1 https://github.com/NetrisTV/ws-scrcpy.git ~/dev/ws-scrcpy`
2. `build.config.override.json`을 아래 내용으로 쓴다. Node 26에서는 `node-pty` 0.10이 빌드되지 않으므로, 그 패키지가 필요한 ADB shell을 빼고 iOS·파일 목록·dev tools도 뺀다.

```json
{
  "INCLUDE_ADB_SHELL": false,
  "INCLUDE_APPL": false,
  "USE_QVH_SERVER": false,
  "INCLUDE_DEV_TOOLS": false,
  "INCLUDE_FILE_LISTING": false,
  "SCRCPY_LISTENS_ON_ALL_INTERFACES": false
}
```

3. `src/server/services/HttpServer.ts`의 `server.listen(port, () => {`를 `server.listen(port, '127.0.0.1', () => {`로 바꾼다. 원본은 모든 인터페이스에서 접속을 받아, 같은 네트워크의 다른 기기가 폰을 조작할 수 있다. 시작 로그의 `Listening on:`은 이 수정과 상관없이 모든 주소를 나열하므로, 실제 바인딩은 `lsof -nP -iTCP:8765 -sTCP:LISTEN`으로 확인한다.
4. `src/app/player/WebCodecsPlayer.ts`의 `preferredVideoSettings`를 `bitrate: 16000000`, `maxFps: 60`, `iFrameInterval: 2`, `bounds: new Size(1920, 1920)`으로 바꾼다. 원본 기본값(480px, 512kbps)은 글자를 읽을 수 없을 만큼 흐리다. 기기 원본 해상도로 올려도 Orca 분할 창이 다시 줄여 그리므로 화질 차이는 없고 GPU 부하만 는다.
5. `config.yaml`을 쓴다.

```yaml
runGoogTracker: true
runApplTracker: false
server:
  - secure: false
    port: 8765
```

6. `npm install --omit=optional --ignore-scripts && npm run dist && cd dist && npm install --omit=optional --ignore-scripts`
