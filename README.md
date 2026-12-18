# OTP Generator

macOS 用の TOTP（SHA1/SHA256/SHA512、6〜8 桁、30 秒など）生成アプリ。Swift / SwiftUI 製、外部依存なし。

## 使い方

メニューバー常駐アプリ（Dock には表示されない）。右上の鍵アイコンをクリックするとパネルが開く。

- 行をクリック（またはコピーボタン）でコードをコピー。コピーした行には一時的に緑のチェックが出る
- 行を右クリック →「削除…」で削除（パネル内で確認）
- 下部の「＋」で追加、ロックボタンで即ロック、歯車で設定、電源ボタンで終了。「…」メニューから旧設定ファイルを取り込める
- スリープ・画面ロック・ディスプレイ スリープ時に自動でロックする
- 設定の「ログイン時に起動」は、`/Applications` に置いてから有効にすることを推奨

## ビルド

```
swift build        # ビルド
swift test         # テスト
scripts/build-app.sh   # build/OTP Generator.app を生成（ad-hoc 署名）
```

アイコンは `scripts/make-icon.swift` で描画している（`swift scripts/make-icon.swift icns midnight Resources/AppIcon.icns` で再生成、`sheet <out.png>` で全案のプレビュー）。

## データ保存場所

暗号化した vault ファイルに保存する。既定は
`~/Library/Mobile Documents/com~apple~CloudDocs/OTPGenerator/vault.otpvault`（iCloud Drive）。
設定（パネル下部の歯車）から場所を変更できる（Tailscale 越しの共有フォルダ等でも可）。
ファイルの変更は `NSFileCoordinator` / `NSFilePresenter` 経由で検知し、他の Mac での更新も反映する。

### 複数 Mac での同期

複数の Mac がほぼ同時またはオフラインで変更して競合した場合（iCloud の競合バージョン、または `vault 2.otpvault` のような別名ファイル）は、自動でマージする。
追加は両方の変更が残り、削除は vault 内の削除記録（deletedIDs）で他方にも反映される。
別のパスフレーズなどで開けない競合ファイルはそのまま残し、アプリで通知する。
競合の確認はパネルを開いたときと vault 本体が更新されたときに行う。
削除記録を正しく引き継ぐため、vault を共有する全ての Mac を同じバージョンのアプリに更新しておくこと。

## 暗号化方式

- 鍵導出: PBKDF2-HMAC-SHA256（600,000 回、salt 16 バイト）で 32 バイト鍵
- 暗号: AES-256-GCM（AAD は `otpvault-v1`）、保存ごとに nonce を再生成
- 形式: JSON envelope（version / kdf / cipher / data）。パスフレーズは Keychain（この Mac のみ、iCloud 同期なし）に記憶できる。Touch ID を要求する設定が既定
- Touch ID の限界: Touch ID はアプリ内の関門であり、Keychain 項目自体はログインキーチェーンのアクセス制御（アプリ署名）で守られている。ad-hoc 署名のため、Keychain 項目への `.userPresence` アクセス制御は付けていない

## 旧 yml からの移行

初回セットアップ時に `~/.otp_generator.yml`（`OTP_GENERATOR_SETTING_PATH` で変更可）が見つかれば取り込みを選べる。後からは、パネル下部「…」メニューの「旧設定ファイルから取り込む…」で任意の yml を取り込める（重複はスキップ）。移行後は平文の旧ファイルを各自削除すること。

## 注意

ad-hoc 署名のため、再ビルドするとアプリの署名が変わり、Keychain へのアクセス許可を再度求められることがある。
