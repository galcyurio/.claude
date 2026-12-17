#!/bin/bash
# 사용법: event-log.sh <기기 serial>
# prnd-library LogAnalyticsSdk가 debug 빌드에서 DLog(INFO)로 찍는 '이벤트 로그' 블록만 골라 출력한다.
serial="$1"

adb -s "$serial" logcat -T 1 -v time -s DLog:I | awk '
{ line = $0; sub(/^.*DLog *\( *[0-9]+\): /, "", line) }
/──── 이벤트 로그 ────/ { on = 1; print substr($0, 1, 18) " " prev }
on { print line; fflush() }
/─────────────────────$/ { if (on) { print ""; fflush() } on = 0 }
{ prev = line }
'
