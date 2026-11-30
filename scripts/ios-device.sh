#!/bin/bash
# install-ios.sh と bench-ios.sh から読み込む。USB でつないだ iPhone の識別子を返す。
# 複数つないでいるときは環境変数 DEVICE で指定する。
set -euo pipefail

# バンドル ID は Apple 全体で 1 チームしか使えないため、自分のものに変えられるようにする。
export LIVE_SUBTITLE_BUNDLE_ID="${LIVE_SUBTITLE_BUNDLE_ID:-local.live-subtitle.ios}"
BUNDLE_ID="$LIVE_SUBTITLE_BUNDLE_ID"

# 未指定なら、Xcode にサインインしたアカウントの有料チームを優先して使う。
if [ -z "${DEVELOPMENT_TEAM:-}" ]; then
  DEVELOPMENT_TEAM=$(defaults export com.apple.dt.Xcode - 2>/dev/null | python3 -I -c '
import plistlib, sys
teams = [t for ts in plistlib.loads(sys.stdin.buffer.read()).get("IDEProvisioningTeamByIdentifier", {}).values() for t in ts]
teams.sort(key=lambda t: t.get("isFreeProvisioningTeam", True))
print(teams[0]["teamID"] if teams else "")' || true)
fi
export DEVELOPMENT_TEAM
MODELS_DIR="$HOME/Documents/huggingface/models/argmaxinc/whisperkit-coreml"

device_id() {
  if [ -n "${DEVICE:-}" ]; then echo "$DEVICE"; return; fi
  xcrun devicectl list devices --json-output - 2>/dev/null | python3 -I -c '
import json, sys
devices = json.load(sys.stdin)["result"]["devices"]
ids = [d["hardwareProperties"]["udid"] for d in devices
       # 接続（トンネル）は devicectl が使うときに張るので、USB かネットワークで見えていれば対象にする。
       if d["hardwareProperties"].get("reality") == "physical" and d["connectionProperties"].get("transportType")]
if not ids:
    sys.exit("iPhone が見つかりません。USB でつなぎ、ロックを解除してください")
print(ids[0])'
}

copy_to_app() {
  xcrun devicectl device copy to --device "$1" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
    --source "$2" --destination "$3" > /dev/null
}
