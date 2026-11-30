#!/bin/bash
# iPhone で講演音声をマイク入力と同じ処理で実時間で流し、字幕の遅延と要約を表示する。
# 使い方: scripts/bench-ios.sh [モデル名] [--no-summary]
#   例: scripts/bench-ios.sh openai_whisper-small.en_217MB
# 遅延が増え続けるなら、その端末とモデルでは実時間に追いつかない。
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/ios-device.sh

MODEL="${1:-openai_whisper-large-v3-v20240930_turbo_632MB}"
EXTRA_ARGS=()
[ "${2:-}" = "--no-summary" ] && EXTRA_ARGS=(-noSummary YES)

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
say -v Samantha -r 165 -f scripts/fixtures/rehearsal-talk.txt -o "$WORK/talk.aiff"
afconvert -f m4af -d aac "$WORK/talk.aiff" "$WORK/rehearsal-talk.m4a"

DEVICE_ID=$(device_id)
copy_to_app "$DEVICE_ID" "$WORK/rehearsal-talk.m4a" "Documents/rehearsal-talk.m4a"

echo "iPhone で再生中（約 3 分半）: $MODEL"
DEVICECTL_CHILD_WHISPER_MODEL="$MODEL" xcrun devicectl device process launch --device "$DEVICE_ID" --console \
  --terminate-existing "$BUNDLE_ID" -- -rehearsal rehearsal-talk.m4a ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"} > "$WORK/log.txt" 2>&1 &
LAUNCH_PID=$!
until grep -qE '停止しました|エラー|ERROR' "$WORK/log.txt" 2>/dev/null; do
  kill -0 "$LAUNCH_PID" 2>/dev/null || break
  sleep 5
done
kill "$LAUNCH_PID" 2>/dev/null || true

grep -E 'ERROR|エラー' "$WORK/log.txt" && exit 1
grep -o '遅延 [0-9.-]* 秒' "$WORK/log.txt" | awk '{print $2}' | sort -n | awk '
  { v[NR] = $1 }
  END {
    if (NR == 0) { print "字幕が 1 行も確定しませんでした"; exit 1 }
    printf "遅延: 中央値 %.1f 秒 / 最大 %.1f 秒 / %d 行\n", v[int((NR + 1) / 2)], v[NR], NR
  }'
echo "遅延の推移: $(grep -o '遅延 [0-9.-]* 秒' "$WORK/log.txt" | awk '{print $2}' | tr '\n' ' ')"
echo "熱とメモリの推移（5 秒ごと）: $(grep -o '\[health\] .*' "$WORK/log.txt" | sed 's/\[health\] //' | uniq | tr '\n' ' ')"
echo "最後の要約:"
awk '/\[summary\]/ { buf = "" } /\[summary\]/, /^\[status\]/ { if ($0 !~ /^\[status\]/) buf = buf $0 "\n" } END { printf "%s", buf }' "$WORK/log.txt" | sed 's/^\[summary\] //'
