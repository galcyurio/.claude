#!/bin/zsh
# 영상 여러 개에서 같은 시각의 프레임을 뽑아 행마다 한 영상씩 쌓은 비교 이미지를 만든다.
# usage: strip.sh <out.png> "<t1 t2 ...>" <video1> [video2 ...]
set -u
OUT=$1
TIMES=(${=2})
shift 2
TMP=$(mktemp -d)
rows=()
r=0
for v in "$@"; do
  r=$((r + 1))
  inputs=()
  for t in $TIMES; do
    f="$TMP/r${r}_${t}.png"
    ffmpeg -v error -y -ss "$t" -i "$v" -frames:v 1 -vf scale=160:-1 "$f" || exit 1
    inputs+=(-i "$f")
  done
  ffmpeg -v error -y $inputs -filter_complex "hstack=${#TIMES}" "$TMP/row$r.png" || exit 1
  rows+=(-i "$TMP/row$r.png")
done
if [ $r -eq 1 ]; then
  cp "$TMP/row1.png" "$OUT"
else
  ffmpeg -v error -y $rows -filter_complex "vstack=$r" "$OUT" || exit 1
fi
rm -rf "$TMP"
echo "STRIP: $OUT"
