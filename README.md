# live-subtitle

英語の音声を端末の中だけで文字起こしし、日本語の字幕と直近の要約を出す試作アプリです。Mac 版と iPhone 版があり、ネットワークがなくても動きます。

- 文字起こし: [WhisperKit](https://github.com/argmaxinc/WhisperKit)（Whisper large-v3 turbo）
  - Mac は `openai_whisper-large-v3-v20240930`、iPhone は圧縮版の `openai_whisper-large-v3-v20240930_turbo_632MB` を使います。元のモデルは iPhone 17 で実時間に追いつかず、字幕の遅延が 20 秒を超えました
  - iPhone の設定画面で、さらに軽い `openai_whisper-small.en_217MB` に切り替えられます
  - Apple `SpeechAnalyzer` は会場音声での精度が足りなかったため置き換えました
- 翻訳: Apple Translation framework（英語 → 日本語）
- 要約: Apple Intelligence（`FoundationModels`）で、直近 5 分の要点を 60 秒ごとに更新します。Apple Intelligence が使えない端末では出ません
- 記録: 開始ごとに `Documents/LiveSubtitle/<開始日時>_<セッション ID>/` を作り、次のファイルを保存します。フォルダごと Claude に渡すと、セッションの振り返りに使えます
  - `transcript.md`: 録音開始からの時刻付きの原文と訳文、5 分ごとと停止時の要約、ブックマーク、スライドへのリンク
  - `audio.m4a`: マイクの録音（16kHz モノラル、1 時間でおよそ 18MB）。ファイル入力のときは作りません
  - `slides/*.jpg`: iPhone 版で撮ったスライド
- 予定: `schedule/reinvent2026.json` に自分の re:Invent の予約とお気に入りを書き出しておくと、今の時刻のセッションを自動で選びます（作り方は「予定の取り込み」）

## 出発前の準備（ネットにつながる場所で 1 回）

1. `./scripts/bundle.sh` を実行して `build/LiveSubtitle.app` を作ります
2. アプリを起動し、翻訳モデルのダウンロード確認が出たら許可します（英語と日本語）
3. 「ファイル…」で英語の動画か音声を選び、字幕が出ることを確認します。初回は Whisper のモデル（約 1.6GB）が `~/Documents/huggingface` にダウンロードされ、最適化に 1 分ほどかかります
4. 「マイク開始」を押し、マイクの許可ダイアログで許可します

## iPhone 版の準備

`brew install xcodegen` を済ませ、Xcode の Settings > Accounts に Apple Account を追加しておきます。iPhone を USB でつなぎ、ロックを解除してから実行します。

署名のチームは Xcode に登録したものから自動で選びます（有料のチームを優先）。指定したいときやバンドル ID を変えたいときは、環境変数 `DEVELOPMENT_TEAM` と `LIVE_SUBTITLE_BUNDLE_ID` で渡します。バンドル ID は Apple 全体で 1 つのチームしか使えないため、既定の `local.live-subtitle.ios` が使えないときは自分のものに変えてください。

```sh
scripts/install-ios.sh   # アプリ、モデル 2 種類、予定を iPhone に入れる（モデルは Mac からコピーする）
scripts/bench-ios.sh     # テスト用の講演音声を iPhone で実時間で流し、遅延と要約を表示する
scripts/bench-ios.sh openai_whisper-small.en_217MB   # 最軽量のモデルで測る
```

`bench-ios.sh` の遅延が増え続けるときは、そのモデルでは追いつきません。アプリの設定で軽いモデルに切り替えます。

そのあと、Wi-Fi につながる場所でアプリを一度起動し、翻訳モデルのダウンロード確認を済ませます。

## 予定の取り込み

Claude Code に awsevents MCP（re:Invent などの AWS イベントの予定を扱う MCP）を設定し、re:Invent のアカウントでサインインしておきます。このリポジトリで Claude Code を開き、「予定を取り込んで」と頼むと、`reinvent-schedule` スキルが自分の予約、お気に入り、招待を `schedule/reinvent2026.json` に書き出します。そのあと `scripts/install-ios.sh` を実行すると iPhone に入ります。アプリの設定画面からファイルを選んで読み込むこともできます。

予定は個人の行動が分かる情報なので、git では管理しません（`.gitignore` 済み）。

## 使い方

- **セッション ID**: 今の時刻の予定から自動で入ります（予約済み、時間の短いものの順に優先）。iPhone 版は「今日の予定」から選ぶか、手で入力します
- **聞き取りを開始 / マイク開始**: 会場の音声をマイクで拾い、字幕を出します。iPhone 版では、文字起こし中は画面を消しません
- **ブックマーク**: 字幕の行をタップすると印が付き、もう一度タップすると外れます。iPhone 版の「直前に印」は、最新の行に印を付けます
- **スライド**（iPhone）: カメラでスライドを撮り、記録に時刻付きで残します。シャッター音は鳴りません
- **要約**: 字幕の上の要約をタップすると全文が開きます
- **ファイル…**（Mac）: 音声ファイルや動画ファイルからまとめて字幕を出します
- **リハーサル**（iPhone の設定画面）: 音声ファイルをマイク入力と同じ処理で実時間のペースで流し、端末が追いつくかを確認します
- **最前面**（Mac）: 字幕ウィンドウをほかのアプリより手前に固定します

字幕の遅延が 3 行続けて 8 秒を超えると、iPhone 版は軽いモデルへの切り替えを促す表示を出します。

## 振り返り

```sh
scripts/pull-ios.sh      # iPhone の記録を ~/Documents/LiveSubtitle/iPhone に取り込む
```

このリポジトリで Claude Code を開き、「振り返りを作って」と頼みます。先に `.claude/skills/reinvent-review/profile.example.md` を `profile.md` にコピーして自分の関心を書いておくと、「自分の仕事に持ち帰れること」が的確になります。`reinvent-review` スキルが、セッションごとの `review.md`（3 行まとめ、話の流れ、ブックマーク、スライド、発表された新機能）と、全体の一覧 `~/Documents/LiveSubtitle/README.md` を作ります。

CLI でも確認できます。

```sh
swift run transcribe-file <音声ファイル>               # まとめて文字起こしと翻訳
swift run transcribe-file <音声ファイル> --no-translate
# マイク入力と同じ処理で、実時間のペースで流し込む。遅延とメモリを表示する
swift run transcribe-file <音声ファイル> --stream
# 8 倍速で 55 回繰り返す（約 1 時間分の長時間検証）
swift run transcribe-file <音声ファイル> --stream --speed 8 --repeat 55 --no-translate
```

## ストリーミングの仕組み

1. 未確定の音声（最大 25 秒）を約 1 秒ごとに Whisper で文字起こしし直す
2. 単語ごとのタイムスタンプを見て、区間の末尾から 0.8 秒以上前に終わった文末（`.` `?` `!`）までを確定する。文末がないまま 10 秒を超えたら読点でも確定する
3. 確定した音声はメモリから捨てる。長時間使ってもメモリは増え続けない
4. 無音の区間は Whisper に渡さない（無音で架空の文が出るのを防ぐ）

文字起こし中は Mac がスリープしないようにしています。

## 用語の登録

`Sources/LiveSubtitleCore/Vocabulary.swift` に AWS の用語を登録しています。Whisper のプロンプトとして渡し、表記を寄せます。認識させたい固有名詞はここに追加してください。

ただし、プロンプトを渡すと WhisperKit の単語タイムスタンプが崩れるため、効くのはファイルをまとめて処理するときだけです。ストリーミングでは使っていません。

## 既知の制約

- 字幕はセグメントが確定してから翻訳するので、話してから訳文が出るまで数秒遅れます。確定前の英語は斜体で表示されます
- システム音声（配信動画の音）は、まだ直接は取り込めません。今はマイク入力とファイル入力だけです
- iPhone で画面をロックしたときに文字起こしが続くかは確かめていません。会場では画面を点けたままにしてください

## ライセンス

[MIT](LICENSE)
