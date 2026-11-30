---
name: reinvent-schedule
description: re:Invent の自分の予定（予約・お気に入り・招待）を awsevents MCP から取り出し、live-subtitle が読む schedule/reinvent2026.json に書き出す。「予定を取り込んで」「schedule.json を作って」「予定を更新して」などで使う。
---

# re:Invent の予定の書き出し

live-subtitle は、今の時刻のセッションを予定から自動で選ぶ。その予定を awsevents MCP から作る。

## 手順

1. awsevents MCP の `ListEvents` で re:Invent の eventId とタイムゾーンを確かめる（2026 年は `reinvent2026`、`America/Los_Angeles`）。eventId が変わっていたら、出力先のファイル名もそれに合わせる。
2. `GetSchedule` を呼ぶ。`reserved` と `favorites` のセッション ID の和集合を対象にし、`invitedSessions` は詳細を含むのでそのまま使う。`personalTime` は含めない。
3. 対象の ID ごとに `GetSession` を呼ぶ（並列でよい）。失敗したものは飛ばし、最後に報告する。
4. `schedule/reinvent2026.json` に、開始時刻の順に並べた JSON 配列を書く。各要素は次のキーだけを持つ。
   - `sessionId`: 文字列
   - `code`: 略称（例: `DEMO101-R`）
   - `title`: 文字列
   - `start`, `end`: オフセット付きの ISO 8601（例: `2026-12-01T16:30:00-08:00`）。開催地のタイムゾーンで、`end` は開始に長さ（分）を足して求める
   - `room`: 会場があれば `"<会場> | <部屋>"`、なければ部屋だけ。どちらもなければ null
   - `type`: セッションの種別（例: `Chalk talk`、`Featured experience`）
   - `reserved`: 予約済みなら true
   - `abstract`: 公式の概要
5. Python（`python3 -I`）で検証する。全要素が JSON として読めること、`start < end`、`code` が空でないこと、件数が対象の数と合うことを確かめる。
6. 件数、失敗した ID、日付ごとの一覧（時刻、略称、タイトル）を報告する。iPhone に入れるには `scripts/install-ios.sh` を実行する、と添える。

アプリは `type` が `Featured experience` と `Ancillary` のもの（ノベルティ配布、パーティーなど）を予定に出さない。ファイルには含めてよい。
