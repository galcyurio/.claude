#!/bin/zsh
# 원본 영상을 정해진 구간으로 잘라 mp4로 남기고, PR에 넣을 GIF도 함께 만든다.
# usage: finalize.sh <raw.mp4> <start_sec> <length_sec> <out.mp4> [out.gif]
set -u
RAW=$1
START=$2
LEN=$3
OUT=$4
GIF=${5:-}
END=$(python3 -c "print(f'{$START + $LEN:.2f}')")

# fps 필터를 거쳐야 정지 구간에 프레임이 없는 원본도 정확히 잘린다.
# zsh에서 "$START:end"는 :e 수식어로 해석되므로 반드시 중괄호로 감싼다.
ffmpeg -v error -y -i "$RAW" \
  -vf "fps=30,trim=start=${START}:end=${END},setpts=PTS-STARTPTS" \
  -c:v libx264 -crf 18 -pix_fmt yuv420p -an "$OUT" || exit 1
echo "MP4: $OUT ($(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUT")s)"

if [ -n "$GIF" ]; then
  # GitHub PR 본문은 android-pr-assets의 mp4 링크를 재생하지 않으므로 GIF로 넣는다.
  ffmpeg -v error -y -i "$OUT" \
    -vf "fps=12,scale=360:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=bayer:bayer_scale=4" \
    "$GIF" || exit 1
  echo "GIF: $GIF"
fi
