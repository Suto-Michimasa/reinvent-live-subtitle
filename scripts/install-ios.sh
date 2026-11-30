#!/bin/bash
# iPhone にアプリ、音声認識モデル、re:Invent の予定を入れる。
# iPhone を USB でつなぎ、ロックを解除してから実行する。会場の回線に頼らないよう、モデルは Mac からコピーする。
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/ios-device.sh

# 標準（軽量）と、追いつかないときの切り替え先（最軽量）。Mac に無ければ先に取得する。
MODELS=(openai_whisper-large-v3-v20240930_turbo_632MB openai_whisper-small.en_217MB)
SCHEDULE="schedule/reinvent2026.json"

DEVICE_ID=$(device_id)
echo "iPhone: $DEVICE_ID"
if [ -z "$DEVELOPMENT_TEAM" ]; then
  echo "署名に使うチームが見つかりません。Xcode の Settings > Accounts で Apple Account を追加するか、DEVELOPMENT_TEAM を指定してください" >&2
  exit 1
fi
echo "チーム: $DEVELOPMENT_TEAM / バンドル ID: $BUNDLE_ID"

for model in "${MODELS[@]}"; do
  if [ ! -f "$MODELS_DIR/$model/TextDecoder.mlmodelc/weights/weight.bin" ]; then
    echo "モデルを Mac に取得します: $model"
    say -o /tmp/live-subtitle-silence.aiff " " && \
      WHISPER_MODEL="$model" swift run -c release transcribe-file /tmp/live-subtitle-silence.aiff --no-translate > /dev/null
  fi
done

(cd iOS && xcodegen generate > /dev/null && xcodebuild -project LiveSubtitleiOS.xcodeproj -scheme LiveSubtitleiOS \
  -destination "id=$DEVICE_ID" -configuration Release -derivedDataPath build -allowProvisioningUpdates build -quiet)
xcrun devicectl device install app --device "$DEVICE_ID" iOS/build/Build/Products/Release-iphoneos/LiveSubtitleiOS.app > /dev/null
echo "アプリを入れました"

for model in "${MODELS[@]}"; do
  copy_to_app "$DEVICE_ID" "$MODELS_DIR/$model" "Documents/huggingface/models/argmaxinc/whisperkit-coreml/$model"
  echo "モデルをコピーしました: $model"
done

if [ -f "$SCHEDULE" ]; then
  copy_to_app "$DEVICE_ID" "$SCHEDULE" "Documents/LiveSubtitle/schedule.json"
  echo "予定をコピーしました: $SCHEDULE"
else
  echo "予定がないため飛ばしました（作り方は README の「予定の取り込み」）: $SCHEDULE"
fi
echo "完了。続けて scripts/bench-ios.sh で、iPhone が実時間に追いつくかを確認できます"
