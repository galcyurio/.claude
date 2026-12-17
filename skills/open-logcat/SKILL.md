---
name: open-logcat
description: 기기 logcat을 원하는 조건으로 걸러 실시간으로 보는 Orca 터미널 탭이 필요할 때 사용한다. 앱 패키지·태그·로그 레벨·정규식으로 거를 수 있고, PRND 앱 debug 빌드의 애널리틱스 이벤트 블록만 보는 모드도 있다. 사용자가 'open-logcat', 'logcat 탭 열어', '로그 탭 띄워줘', '에러 로그만 보여줘', '이 태그 로그만 보여줘', '이벤트 로그 탭 열어', '이벤트 로그만 보여줘', '애널리틱스 로그 탭', '이벤트 로그 다시 켜줘' 등을 요청하면 이 스킬을 사용한다. 기기 화면을 함께 띄우는 요청에는 `open-ws-scrcpy`를 이어서 사용한다.
argument-hint: "[--events] [--package <패키지>] [--tag <TAG[:LEVEL]>]... [--level <V|D|I|W|E|F>] [--grep <정규식>] [--exclude <정규식>] [--title <탭 제목>] [--restart] [기기 serial]"
allowed-tools: Bash
---

# Orca 탭에 logcat 띄우기

현재 worktree에 터미널 탭을 열고, 기기 logcat에서 조건에 맞는 줄만 골라 출력한다.

## 절차

1. 사용자가 보려는 로그를 아래 매개변수로 옮긴다. 조건을 하나도 주지 않으면 기기의 모든 로그가 나온다.
2. 기기를 정한다. 사용자가 serial이나 기기 이름을 말했을 때만 serial 인자를 넘긴다.
3. 사용자가 탭을 "다시" 켜 달라고 했거나, 로그가 멈췄거나, 이미 열린 탭의 조건을 바꿔야 하면 `--restart`를 넘긴다.
4. 스크립트를 부른다.

```
bash ~/.claude/skills/open-logcat/open-logcat.sh [매개변수...] [serial]
```

5. 종료 코드로 다음 행동을 정한다.

| 종료 코드 | 의미 | 다음 행동 |
|---|---|---|
| 0 | 열림 또는 재사용 | `탭:` 줄을 그대로 보고하고, 아래 키 사용법을 알린다 |
| 2 | 기기가 여러 대 | stderr에 나온 기기 목록으로 `AskUserQuestion`을 띄우고, 고른 serial로 다시 부른다 |
| 1 | 그 밖의 실패 | `[오류]` 줄을 보고한다 |

## 매개변수

| 매개변수 | 거르는 방식 | 예 |
|---|---|---|
| `--package <패키지>` | 그 앱의 uid가 남긴 로그만 본다(`logcat --uid`). pid가 아니라 uid로 거르므로 앱을 재시작해도 출력이 끊기지 않는다 | `--package kr.co.prnd.techbay.call.debug` |
| `--tag <TAG[:LEVEL]>` | 그 태그만 본다. 여러 번 줄 수 있다. 레벨을 생략하면 `--level` 값, 그것도 없으면 `V`다 | `--tag OkHttp --tag DLog:I` |
| `--level <레벨>` | 레벨은 V·D·I·W·E·F 중 하나이고, 이 레벨 이상만 본다. `--tag`가 없으면 모든 태그에 적용한다 | `--level E` |
| `--grep <정규식>` | 줄(이벤트 모드에서는 블록 전체)에서 정규식이 맞는 것만 남긴다. Python `re` 문법이다 | `--grep 'Exception'` |
| `--exclude <정규식>` | 정규식이 맞는 줄·블록을 뺀다 | `--exclude chatty` |
| `--events` | 애널리틱스 이벤트 블록만 본다(아래 "이벤트 모드"). `--tag`·`--level`과 함께 쓸 수 없다 | `--events --grep car_detail` |
| `--title <탭 제목>` | 탭 제목. 기본값은 `--events`면 `이벤트 로그`, 아니면 `logcat`이다 | `--title '녹음 매핑'` |
| `--restart` | 같은 제목의 탭이 있으면 닫고 새 조건으로 다시 연다 | |

- 조건이 다른 탭을 여러 개 띄우려면 `--title`을 다르게 준다.
- `--package`는 기기에 설치된 패키지여야 한다. 앱을 지우고 다시 설치하면 uid가 바뀔 수 있으므로 `--restart`로 다시 연다.

## 탭 안에서 쓰는 키

탭을 끄지 않고 터미널에 포커스를 둔 채 누른다. 맨 위 줄에 적용한 조건과 키 안내가 보인다.

| 키 | 동작 |
|---|---|
| `c` | 화면과 스크롤백을 지운다. 이후 로그는 계속 쌓인다 |
| `Ctrl-C` | 탭의 로그 수집을 끝낸다 |

## 스크립트가 처리하는 것

- **탭을 연 시점 이후의 로그만 나온다** (`logcat -T 1`). 형식은 `logcat -v time`이고 W·E·F 레벨 줄에는 색을 입힌다.
- **같은 제목의 탭이 이미 있으면 새로 만들지 않고 조건도 바꾸지 않는다.** `--restart`일 때만 기존 탭의 터미널을 닫고 다시 연다.
- **이벤트 모드**: prnd-library `LogAnalyticsSdk`는 debug 빌드에서만 이벤트마다 `DLog` 태그(INFO)로 `──── 이벤트 로그 ────`부터 `─────────────────────`까지의 블록을 찍는다. `logcat.py`는 이 블록만 출력하고, 블록 바로 앞 줄의 호출 위치(`[CarDetailViewModel::... (파일:줄)]`)를 시각과 함께 머리줄로 붙인다. release·qa 빌드는 이 로그를 찍지 않으므로 아무것도 나오지 않는다. `--package` 없이 열면 같은 기기의 다른 PRND debug 앱 이벤트도 함께 나온다.

## 출력 확인

탭이 제대로 거르는지 확인할 때는 기기 로그에 가짜 줄을 직접 쓴다. 쓴 줄이 탭에 그대로 남으므로, 사용자에게 테스트 로그를 썼다고 알린다. `adb shell log`로 쓴 줄은 shell uid라서 `--package`로 연 탭에는 나오지 않는다.

```
# 이벤트 모드
for m in '[Test::check (Test.kt:1)]' '──── 이벤트 로그 ────' 'name : test_d' '─────────────────────'; do
  adb -s <serial> shell log -t DLog -p i "\"$m\""
done

# 일반 모드
adb -s <serial> shell log -t OpenLogcatTest -p e '"test error"'
```
