#!/bin/bash
# iPhone の記録（Documents/LiveSubtitle）を Mac の ~/Documents/LiveSubtitle/iPhone に取り込む。
# 取り込み済みのファイルは飛ばすので、何度実行してもよい。
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/ios-device.sh

DEST="${1:-$HOME/Documents/LiveSubtitle/iPhone}"
DEVICE_ID=$(device_id)
mkdir -p "$DEST"
xcrun devicectl device copy from --device "$DEVICE_ID" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
  --source Documents/LiveSubtitle --destination "$DEST" > /dev/null
echo "取り込みました: $DEST"
ls -1 "$DEST" | grep -v schedule.json || true
