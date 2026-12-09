#!/usr/bin/env bash
# 웹 VS Code(code serve-web)를 Orca 터미널 탭에서 띄우고, 폴더를 Orca 브라우저 탭으로 연다.
# usage: open-vscode.sh [--port N] [--dry-run] [--file <path>[:line[:col]]]... [folder]
set -euo pipefail

port=8000
dry_run=false
folder=""
files=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --port) port="$2"; shift 2 ;;
    --dry-run) dry_run=true; shift ;;
    --file) files+=("$2"); shift 2 ;;
    *) folder="$1"; shift ;;
  esac
done
# path:line:col 에서 위치를 떼어 내고 절대 경로로 바꾼다. targets[i]는 "절대경로:줄:열" 형태다
targets=()
for f in ${files[@]+"${files[@]}"}; do
  if [[ "$f" =~ ^(.*[^0-9:])((:[0-9]+){1,2})$ ]]; then fp="${BASH_REMATCH[1]}"; pos="${BASH_REMATCH[2]}"; else fp="$f"; pos=""; fi
  [[ -f "$fp" ]] || { echo "실패: 파일이 없음 ($fp)"; exit 1; }
  targets+=("$(cd "$(dirname "$fp")" && pwd)/$(basename "$fp")$pos")
done
file_path=""; [[ ${#targets[@]} -gt 0 ]] && file_path="${targets[0]}"
if [[ -z "$folder" ]]; then
  # 파일을 지정했으면 그 파일이 속한 저장소를 연다(서브모듈이면 상위 저장소)
  start_dir="$(pwd)"; [[ -n "$file_path" ]] && start_dir="$(dirname "${file_path%%:*}")"
  folder="$(cd "$start_dir" && { sp="$(git rev-parse --show-superproject-working-tree 2>/dev/null)"; [[ -n "$sp" ]] && echo "$sp" || git rev-parse --show-toplevel 2>/dev/null || pwd; })"
fi
folder="$(cd "$folder" && pwd)"
base="http://127.0.0.1:${port}"

is_up() { [[ "$(curl -s -o /dev/null -w '%{http_code}' "$base/" || true)" == "200" ]]; }

# 1. 서버: 이미 떠 있으면 재사용, 아니면 Orca 터미널 탭에서 띄운다(Claude 세션과 수명을 분리)
if is_up; then
  echo "서버: 재사용 ($base)"
elif $dry_run; then
  echo "서버: 꺼져 있음 (dry-run이라 띄우지 않음)"
elif [[ "$port" == "8000" && -f "$HOME/Library/LaunchAgents/com.olaf.vscode-serve-web.plist" ]]; then
  # LaunchAgent가 내려가 있으면 다시 올리고, 올라가 있으면 재시작한다
  label="gui/$(id -u)/com.olaf.vscode-serve-web"
  launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.olaf.vscode-serve-web.plist" 2>/dev/null \
    || launchctl kickstart -k "$label"
  for _ in $(seq 1 60); do is_up && break; sleep 1; done
  is_up || { echo "실패: LaunchAgent를 올렸지만 $base 가 응답하지 않음. ~/Library/Logs/vscode-serve-web.log 확인"; exit 1; }
  echo "서버: LaunchAgent로 다시 띄움 ($base)"
else
  orca terminal create --worktree "path:$folder" --title "VS Code (serve-web)" \
    --command "code serve-web --host 127.0.0.1 --port $port --without-connection-token --accept-server-license-terms" >/dev/null
  for _ in $(seq 1 60); do is_up && break; sleep 1; done
  is_up || { echo "실패: 60초 안에 $base 가 응답하지 않음. Orca의 'VS Code (serve-web)' 탭 출력을 확인"; exit 1; }
  echo "서버: 새로 띄움 ($base, Orca 터미널 탭 'VS Code (serve-web)')"
fi

# 2. 확장: serve-web 전용 확장 디렉터리에 kotlin-server를 설치하고 intellij-server 충돌을 확인
server_bin="$(ls -t ~/.vscode/cli/serve-web/*/bin/code-server 2>/dev/null | head -1 || true)"
if [[ -z "$server_bin" ]]; then
  echo "확장: 서버 바이너리를 찾지 못함 (웹 화면 Extensions에서 'Kotlin by JetBrains' 직접 설치)"
else
  exts="$("$server_bin" --list-extensions 2>/dev/null || true)"
  if grep -qx 'jetbrains.kotlin-server' <<<"$exts"; then
    echo "확장: jetbrains.kotlin-server 설치돼 있음"
  elif $dry_run; then
    echo "확장: jetbrains.kotlin-server 없음 (dry-run이라 설치하지 않음)"
  else
    "$server_bin" --install-extension jetbrains.kotlin-server >/dev/null
    echo "확장: jetbrains.kotlin-server 설치함"
  fi
  if grep -qx 'jetbrains.intellij-server' <<<"$exts"; then
    echo "경고: jetbrains.intellij-server가 설치돼 있음 (라이선스 오류 원인, 제거 필요)"
  fi
fi

# 3. Orca 브라우저 탭으로 폴더와 파일을 연다. 사용자 화면은 VS Code 탭으로 넘기지 않는다
#    - 같은 폴더 탭이 있고 serve-web 창이 하나뿐이면: 원격 CLI로 그 창에 파일을 추가한다(다시 로드 없음)
#    - 그 밖에는: 첫 파일을 URL payload로 열고(기존 탭은 이동, 없으면 새 탭), 창이 하나뿐일 때 나머지를 원격 CLI로 추가한다
url="$base/?folder=$folder"
if [[ -n "$file_path" ]]; then
  payload="$(python3 -c 'import json,sys,urllib.parse; a,p=sys.argv[1:]; print(urllib.parse.quote(json.dumps([["openFile","vscode-remote://"+a+p],["gotoLineMode","true"]])))' "127.0.0.1:${port}" "$file_path")"
  url="$url&payload=$payload"
fi
existing="$(orca tab list --worktree all --json 2>/dev/null | python3 -c '
import json,sys,urllib.parse
want=sys.argv[1]
for t in json.load(sys.stdin).get("result",{}).get("tabs",[]):
    u=urllib.parse.urlparse(t.get("url") or "")
    if u.netloc==want.split("/")[2] and urllib.parse.parse_qs(u.query).get("folder")==[want.split("folder=",1)[1]]:
        print(t["browserPageId"], t["worktreeId"]); break
' "$base/?folder=$folder" || true)"

# serve-web 창(확장 호스트)이 정확히 하나일 때만 그 창의 IPC 소켓을 출력한다. 창이 여럿이면 어느 소켓이 어느 폴더인지 알 수 없다
single_window_socket() {
  local pids; pids="$(pgrep -f 'serve-web/.*type=extensionHost' || true)"
  [[ -n "$pids" && "$(wc -l <<<"$pids" | tr -d ' ')" == "1" ]] || return 1
  lsof -a -p "$pids" -U 2>/dev/null | grep -o '/[^ ]*vscode-ipc-[^ ]*\.sock' | head -1
}
open_via_cli() {  # $1=소켓, 나머지=대상
  local sock="$1"; shift
  local cli; cli="$(ls -t ~/.vscode/cli/serve-web/*/bin/remote-cli/code | head -1)"
  local args=(); for t in "$@"; do args+=(-g "$t"); done
  VSCODE_IPC_HOOK_CLI="$sock" "$cli" -r "${args[@]}"
}

if $dry_run; then
  echo "탭: dry-run (${existing:+기존 탭 재사용, }$url)"
  [[ ${#targets[@]} -gt 0 ]] && printf '파일: dry-run %s\n' "${targets[@]}"
  exit 0
fi

rest=()
if [[ -n "$existing" && -n "$file_path" ]] && sock="$(single_window_socket)" && [[ -n "$sock" ]]; then
  open_via_cli "$sock" "${targets[@]}"
  echo "탭: 기존 탭에 파일 추가 ($base/?folder=$folder)"
else
  if [[ -n "$existing" ]]; then
    page="${existing%% *}"; wt="${existing#* }"
    [[ -n "$file_path" ]] && orca goto --page "$page" --worktree "id:$wt" --url "$url" >/dev/null
    echo "탭: 기존 탭 사용 ($base/?folder=$folder)"
  else
    orca tab create --url "$url" >/dev/null
    echo "탭: 열림 ($base/?folder=$folder)"
  fi
  rest=("${targets[@]:1}")
fi
if [[ ${#rest[@]} -gt 0 ]]; then
  sock=""
  for _ in $(seq 1 30); do sock="$(single_window_socket || true)"; [[ -n "$sock" ]] && break; sleep 1; done
  if [[ -n "$sock" ]]; then
    open_via_cli "$sock" "${rest[@]}"
  else
    printf '경고: 열린 VS Code 창이 여러 개라 이 파일은 열지 못함: %s\n' "${rest[@]}"
  fi
fi
[[ ${#targets[@]} -gt 0 ]] && printf '파일: %s\n' "${targets[@]}"
true
