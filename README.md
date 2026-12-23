# VolumeHUD

音量キーを押したときの表示を、**決めた画面**に出す macOS のメニューバー常駐アプリです。画面を何枚もつないでいても、音量の表示が迷子になりません。

- 製品ページ: https://volumehud.gigowat.com/
- ダウンロード: [最新版](https://github.com/jprabadi-ship-it/VolumeHUD/releases/latest)（公証済みの dmg）

## できること

- 音量キーを macOS より先に受け取り、自分の表示を決めた画面に出す（メインディスプレイ／マウスのある画面／画面を名指し）
- 表示する位置を選べる
- デザインは4種類：スピードメーター・デジタルメーター・シンプル・警告パネル
- 音量の刻みを選べる：1%（既定）・2%・5%・約6%（純正と同じ）。⌥⇧＋音量キーはいつも1%
- 明るさキーも置き換えられる（BetterDisplay が動いているとき。対象はマウスのある画面）
- キー以外で音量が変わったときも表示できる（オプション）
- メニューバーのアイコンは、音量に合わせて光る棒の数が変わる

## 動作環境

- macOS 14 以降（Apple Silicon / Intel）、macOS 27.2 で動作確認
- 「プライバシーとセキュリティ」→「アクセシビリティ」の許可が必要です（音量キーを受け取って、macOS の表示を出さないようにするため）
- 音量のダイヤル・つまみを使う場合は、「入力監視」の許可もあると、1目盛りずつ1%で正しい向きに動きます（なくても使えます）

## ご注意

- 音量キーを受け取っている間は、macOS やほかのアプリ（BetterDisplay など）の音量の表示は出なくなります。
- キーを通らない音量の変更（Bluetooth イヤホンのボタンなど）では、macOS の表示が出ることがあります。
- 明るさの変更は BetterDisplay に頼んでいます（自分では画面の明るさを操作しません）。BetterDisplay が動いていないときは、明るさキーには触りません。
- 通信するのは、起動時の新しい版の確認（https://gigowat.com/updates/volumehud.json）だけです。メニューでオフにできます。
- 記録: `~/Library/Logs/VolumeHUD.log`

## ビルド

```sh
scripts/build-app.sh            # /tmp/volumehud-stage/VolumeHUD.app
scripts/build-app.sh install    # /Applications に入れて起動
scripts/release.sh              # 署名・公証済みの dmg（build/）
```

## ライセンス

MIT
