---
name: record-before-after
description: 같은 화면 조작을 변경 전 빌드와 변경 후 빌드에서 각각 녹화해 비교 영상 2개를 만들어야 할 때 사용한다. 사용자가 'record-before-after', 'before after 녹화', '전후 비교 영상', '변경 전후 영상', 'before, after 비교하고 싶어', '같은 순서로 두 번 녹화해', 'PR에 before/after 영상' 등을 요청할 때 이 스킬을 사용한다. 한 빌드만 조작·캡처하는 요청에는 `verify-on-device`를, Preview 이미지 비교에는 `capture-preview-screenshot`을 사용한다.
argument-hint: "[before 기준 ref] [시나리오 설명]"
---

# Record Before After

## Overview

변경 전(before)과 변경 후(after) 빌드에서 **같은 데이터, 같은 시작 화면, 같은 시나리오 파일, 같은 길이**로 녹화한다. 네 가지 중 하나라도 다르면 리뷰어는 차이가 코드에서 왔는지 녹화 조건에서 왔는지 구분하지 못한다.

녹화 방식(uinput 주입, 터치 표시, 저장 위치 규칙)은 `verify-on-device` 스킬을 따른다. 이 스킬은 그 위에 "빌드 두 벌을 같은 조건으로 맞추는 절차"만 더한다. 스크립트는 `<SKILL_DIR>/scripts/`에 있다.

| 스크립트 | 하는 일 |
|---|---|
| `zsh <SKILL_DIR>/scripts/record.sh <scenario.txt> <raw.mp4>` | 시나리오를 주입하며 원본을 녹화한다 |
| `zsh <SKILL_DIR>/scripts/strip.sh <out.png> "<t1 t2 ...>" <영상>...` | 같은 시각 프레임을 영상마다 한 행씩 쌓는다 |
| `zsh <SKILL_DIR>/scripts/finalize.sh <raw.mp4> <start> <len> <out.mp4> [out.gif]` | 같은 구간으로 자르고 PR용 GIF를 만든다 |

## 1. 기준과 데이터 정하기

- **after**는 현재 브랜치 HEAD, **before**는 그 브랜치가 올라탄 base 커밋(`git merge-base origin/<base> HEAD`)이다. 사용자가 ref를 지정하면 그것을 쓴다.
- 시작 전에 `git status --short`가 비어 있는지 확인하고 현재 브랜치 이름을 기록한다. 변경이 있으면 커밋하거나 사용자에게 묻는다.
- 두 빌드는 **같은 계정·같은 테스트 데이터**로 찍는다. 녹화 대상 화면에 닿는 데이터가 없으면 Windmill QA 플로우로 만들 수 있는지 사용자에게 확인한다. 계정의 진행 중 차량을 만료시키는 옵션은 켜지 않는다.
- before(PrdQa)와 after(DevDebug)는 패키지가 달라 로그인 계정과 서버 설정을 따로 저장한다. 두 앱이 같은 서버에 같은 계정으로 로그인돼 있는지 화면으로 확인하고, 다르면 사용자에게 맞춰 달라고 요청한다.

## 2. 빌드 설치 순서

before는 **PrdQa**, after는 **DevDebug**로 설치한다. 패키지가 달라(`<applicationId>.qa`, `<applicationId>.debug`) 두 앱이 기기에 함께 남으므로, 둘 다 설치한 뒤 녹화해도 된다.

| 구분 | 소스 | 설치 태스크 | 패키지 |
|---|---|---|---|
| before | `<before-ref>` (detached) | `:app:installPrdQa` | `<applicationId>.qa` |
| after | 현재 브랜치 | `:app:installDevDebug` | `<applicationId>.debug` |

before를 먼저 설치하고, 설치가 끝나면 **바로 브랜치로 돌아온다.** detached 상태로 다른 작업을 이어가지 않는다.

```bash
git checkout -q --detach <before-ref>
git submodule update
./gradlew :app:installPrdQa --quiet
git checkout -q <브랜치>
git submodule update
./gradlew :app:installDevDebug --quiet
```

checkout할 때마다 `git submodule update`로 서브모듈(`prnd-library` 등)을 그 ref의 포인터에 맞춘다. 이 단계를 빼면 두 ref의 라이브러리 포인터가 다를 때 before 빌드에 after의 라이브러리가 섞인다.

앱은 패키지마다 런처 Activity를 찾아 `am start -n <패키지>/<Activity>`로 띄운다. debug 패키지에는 LeakCanary 런처도 함께 잡히므로 `monkey`로 띄우지 않는다.

```bash
adb shell cmd package query-activities -a android.intent.action.MAIN -c android.intent.category.LAUNCHER <패키지> | grep "name=" | grep -v Application
```

설치가 끝날 때마다 앱을 띄우고 `adb logcat -d -b crash`로 크래시를 확인한다(`adb logcat -b crash -c`로 먼저 비운다).

- 크래시가 나면 재설치를 반복하지 않는다. 스택과 `adb logcat -b events -d`의 `am_crash` 직전 Activity를 확인해, 변경과 무관한 base 쪽 회귀인지 먼저 가린다.
- 무관한 회귀라면 사용자에게 보고하고 진행 방식을 묻는다. 로컬 임시 수정으로 우회하기로 했다면 before와 after 둘 다 같은 임시 수정을 얹어 빌드하고, 커밋하지 않으며, 녹화가 끝나면 `git restore --source=HEAD -- <파일>`로 원복한다.
- 임시 수정을 얹은 채로 checkout을 할 수 있는 것은 그 파일이 두 ref에서 같을 때뿐이다. `git diff --quiet <before-ref> <브랜치> -- <파일>`로 먼저 확인한다. 파일이 다르면 checkout 전에 원복하고, checkout한 뒤 같은 수정을 다시 얹는다.
- 증분 빌드에서 크래시가 안 났다는 사실을 정상의 근거로 삼지 않는다. 데이터에 따라 문제 화면을 지나치지 않았을 수 있다.

## 3. 시작 화면 맞추기

앱 첫 화면은 서버의 초기 이동 규칙 때문에 빌드마다, 실행마다 달라질 수 있다. 런처 Activity를 `am start -n`으로 띄운 뒤 스크린샷으로 현재 화면을 확인하고, 다르면 뒤로 가기·목록 탭으로 대상 화면까지 직접 들어간다. 팝업이 뜨면 닫는다.

시스템 보안 창(Google 계정 본인 인증, 생체 인증, 권한 요청 등)이 앱을 가리면 탭하거나 닫지 않는다. 계정이나 기기 보안에 관한 결정이므로 사용자에게 처리를 요청하고, 창이 사라진 뒤 스크린샷으로 다시 확인한 다음 진행한다.

녹화 직전 화면은 두 빌드에서 **같은 스크롤 위치**여야 한다. 같은 `adb shell input swipe` 명령으로 맞추고, 두 스크린샷에서 탭할 요소의 y좌표가 같은지 확인한다.

## 4. 시나리오 하나로 두 번 녹화하기

시나리오 파일은 한 개만 만들어 두 녹화에 그대로 쓴다. 비교하려는 동작이 모두 담기게 순서를 짠다. 예를 들어 닫기 동작이 바뀌었다면 열기 → 바깥 탭 → 뒤로 가기 → 버튼 순으로 넣는다. 마지막 조작 뒤에는 시작 화면으로 돌아와 있어야 한다.

```
tap 540 1410 300
wait 3000
tap 540 250 300
wait 2000
key BACK
wait 2500
tap 540 2063 300
wait 2000
```

빌드마다 녹화 전에 `adb shell input tap`으로 한 번 걸어 보며 좌표를 확인한다. 변경 때문에 버튼 위치가 달라졌을 수 있다. 확인한 뒤에는 열린 화면을 닫아 3번의 시작 화면으로 되돌린다.

## 5. 같은 구간으로 자르기

상태 표시줄 변화 때문에 원본 프레임은 처음부터 끊이지 않으므로, 첫 프레임 시각으로 첫 조작을 찾을 수 없다. `strip.sh`로 0.8~2.0초 구간을 0.3초 간격으로 뽑아 첫 탭이 보이는 시각을 눈으로 찾는다(보통 1.5초 전후, register 대기 때문).

- `start`는 첫 탭보다 0.5초 앞, `len`은 시나리오 `wait`과 hold 합계에 0.5초를 더한 값이다.
- **두 영상의 `len`은 같아야 한다.** 첫 탭 시각이 조금 다르면 `start`만 각자 맞춘다.

```bash
zsh <SKILL_DIR>/scripts/finalize.sh raw_before.mp4 1.0 12.5 ~/Downloads/hda12345_before_after/01_before.mp4 <scratchpad>/hda12345_01_before.gif
zsh <SKILL_DIR>/scripts/finalize.sh raw_after.mp4  1.0 12.5 ~/Downloads/hda12345_before_after/02_after.mp4  <scratchpad>/hda12345_02_after.gif
```

결과물은 `~/Downloads/{티켓ID}_before_after/`에 `01_before.mp4`, `02_after.mp4`로 둔다. GIF는 PR에 올릴 때만 쓰므로 scratchpad에 둔다.

## 6. 검증

```bash
zsh <SKILL_DIR>/scripts/strip.sh <scratchpad>/compare.png "0.3 1.2 4.0 6.0 8.5 10.8 12.3" 01_before.mp4 02_after.mp4
```

시각은 시나리오의 각 조작 직후로 고른다. Read로 열어 두 행의 같은 열이 같은 단계인지 확인한다. 어긋나면 `start`를 다시 정해 자르고, 조작이 빠졌으면 다시 녹화한다.

두 행에서 다르게 보이는 점(내비게이션 바 색, 애니메이션 속도 등)은 빠짐없이 보고한다. 리뷰어가 의도한 변경인지 판단해야 하는 정보다.

## 7. 마무리

- `git status --short`와 현재 브랜치를 1번에서 기록한 상태와 대조한다.
- PR 본문에 넣으라는 요청이 있으면 GIF 두 개를 `upload-pr-image`로 올리고 아래 표로 넣는다. android-pr-assets의 mp4 링크는 PR 본문에서 재생되지 않는다.

```markdown
미션 탭 → 바깥 영역 탭 → 뒤로 가기 → 확인 버튼 순서로 조작했습니다.

| Before | After |
| --- | --- |
| <img width="280" alt="HDA-12345 before" src="{before GIF URL}"> | <img width="280" alt="HDA-12345 after" src="{after GIF URL}"> |
```

## Common Mistakes

| 실수 | 결과 | 대신 |
|---|---|---|
| before·after 시나리오를 따로 작성 | 조작 순서·대기 시간이 달라 비교가 안 된다 | 시나리오 파일 하나를 두 번 쓴다 |
| 두 영상을 각자 길이로 자름 | 나란히 재생하면 단계가 어긋난다 | `len`을 같게, `start`만 각자 맞춘다 |
| 앱 실행 직후 화면을 확인하지 않고 녹화 | 빌드마다 다른 차량·다른 화면에서 시작한다 | 스크린샷으로 시작 화면을 대조한다 |
| before 설치 후 detached 상태로 작업 계속 | 브랜치 밖에서 수정·커밋이 생긴다 | 설치 직후 브랜치로 돌아온다 |
| before도 DevDebug로 설치 | after 설치가 before를 덮어써 앱을 오갈 수 없다 | before는 PrdQa, after는 DevDebug로 설치한다 |
| 녹화할 때 패키지를 바꾸지 않음 | before 녹화에 after 앱이 찍힌다 | 3번에서 띄우는 패키지를 빌드마다 확인한다 |
| 크래시에 재설치·clean을 반복 | 원인을 모른 채 시간만 쓴다 | crash·events 로그로 원인과 범위를 먼저 가린다 |
| 우회용 임시 수정을 커밋하거나 원복을 빠뜨림 | 범위 밖 변경이 PR에 섞인다 | 커밋하지 않고 녹화 후 `git restore`로 원복한다 |
| zsh에서 `"$START:end"`로 ffmpeg 필터 작성 | `:e` 수식어로 해석돼 필터 파싱이 실패한다 | `${START}`처럼 중괄호로 감싼다 (`finalize.sh` 사용) |
| PR 본문에 mp4 링크를 넣음 | 재생되지 않고 링크만 보인다 | GIF로 바꿔 올린다 |
