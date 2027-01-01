# 汎用 DTCP-IP 機器ライブ対応 設計書

状態: 設計確定 (2026-12-10)。Phase 1 (識別・発見・登録)、
Phase 2 (ライブカタログ)、Phase 3 (再生接続・ライブ画面)
は同日実装済み (§7)。Phase 4 の実機検証も 2026-12-10 に
完了: ユーザーが Windows ビルドで XA401 を登録し、
ライブ視聴が成立したことを確認した。
対象: DTCP-IP のライブ配信を持つ汎用 DLNA メディアサーバー
(nasne でも PIXELA でもない機器)。
実機検証の土台は J:COM LINK XA401 (KDDI、192.168.0.16) で、
発見・チャンネル一覧・AKE・ライブ受信まで pydtcpip で
成立確認済み (2026-12-10)。
本書の値・手順はすべて実測ベースで、未実測のものは
「未確定事項」に明記する。

## 0. 前提と原則

- ライブは標準 DTCP-IP。res は `application/x-dtcp1` で、
  AKE の宛先は protocolInfo の DTCP1HOST / DTCP1PORT。
  既存の DTCP-IP 経路 (Dart 移植済みの AKE と
  DtcpPlaybackEngine) がそのまま使える見込みで、
  独自形式だった PIXELA (atDRM) とは対照的。
- 資格情報は既存の DTCP 資格情報 (credentials.env の
  インポート) を共用する。新しい資格情報の種別は作らない。
- 実装範囲は実機で実測できたものだけ (AGENTS.md §6)。
  確定対象は当面 XA401 のみ。
- nasne / PIXELA の既存機能・画面構成には手を入れない。
  独立した機器種別として追加する。
- 対象は同一 LAN 内でのライブ視聴のみ。外出先視聴は対象外。
- **録画一覧・録画再生・予約・番組表は対象外**
  (ライブ再生のみ、オーナー決定 2026-12-10)。
  番組情報は DIDL が持つ現在番組まで。
- 2026-12-29 追記: **録画一覧の閲覧のみ対象に加えた**
  (オーナー要望)。録画再生・予約・番組表は引き続き
  対象外 (REGZA の予約はネットdeナビ経路が別にある)。
  一覧は ContentDirectory のツリーをライブ帯域と同じ
  要領で辿り、「すべて」の録画コンテナを読む
  (`generic_recordings_catalog.dart`): XA401 は
  `0/rec` (録画一覧) が直接アイテムを持ち、DBR-T1007 は
  root/video/ → HDD → 録画番組 → すべて の4階層。
  候補の決定はタイトル (すべて → 録画一覧) 優先、次に
  先頭ページのアイテム数。ライブ帯域の探索と違い、
  深さの上限は4。実機のツリー形は両機種とも
  フィクスチャで裏取り済みだが、アプリからの実機表示は
  未検証。
- 2027-01-01 追記: **録画再生を対象に加えた**
  (オーナー承認)。詳細は §9。予約・番組表の扱いは
  従来どおり。

## 1. 実測 (XA401、2026-12-10)

pydtcpip の dump (description.xml / SCPD / Browse 全応答) と
stream 実測による。

- description: manufacturer=KDDI / modelName=XA401 /
  friendlyName=`J:COM LINK XA401_A4:DE:26:29:2E:54` /
  UDN `uuid:7e0ee826-1cb4-11e2-8dfc-A4DE26292E54`。
  DMS-1.50、`dlna:X_DLNACAP=dtcp-move`、
  `dlpa:CAP=dtcp-plus:1.0,has-tuner:1.0`。
  サービスは ContentDirectory:1 / ConnectionManager:1 /
  X_DtcpPlus:1。
- DMS の実装は DiXiM (デジオン) 系スタック
  (URL が /UE/ /XD/ /UD/、dixim 名前空間)。
- コンテナ木: ルート `0` の直下に `0/rec` (録画一覧) /
  `0/tb` (地上デジタル) / `0/bs` (ＢＳデジタル) /
  `0/remux` (ＣＡＴＶ)。チャンネル item の parentID が
  band コンテナになる。nasne の `0/video/LiveTuner`
  配下の木とは形が違う。件数は tb 29 / bs 25 / remux 25。
- チャンネル item: id の例
  `0/tb/ch?nid=7fe0_tsid=7fe0_svid=400` — パラメータの
  区切りが `_` (nasne は `&`)。dc:title は現在番組名、
  upnp:channelName / channelNr / genre を持つ。
- res は 1 チャンネルに 3 種: 原画
  (DLNA.ORG_PN=DTCP_MPEG_TS_JP_T、ARIB.OR.JP_PN=
  MPEG_TTS_CP、コンテンツポート 57777) と変換 AVC
  2 種 (DLNA.ORG_CI=1、1280x720 / 720x480、
  URL の quality=mobile1 / mobile2)。AKE ポートは
  protocolInfo の DTCP1PORT (実測 56484、動的)。
- pydtcpip stream (NHK総合の原画 URL) で相互認証が
  完走し (E-EMI 0x4)、復号済み M2TS を 54,918,310
  バイト受信した。SRM は標準フローで通過した。
- 録画コンテナ (`0/rec/all` / `0/rec/genre`) は実測時
  0 件で、空の DIDL が返った。

## 2. 機器の識別と発見

- `NasneDevice` に第 3 の識別を追加する: nasne でも
  PIXELA でもなく、ContentDirectory サービスを持つもの。
  ただし無関係な DMS (PC のメディアサーバー等) まで
  拾わないよう、登録時の検証で「ライブ band の実在」
  (§4 の走査でチャンネルが 1 つ以上取れること) を
  確認する。
- 発見は既存 SSDP (MediaServer:1 の検索は既にある) を
  流用し、設定画面に第 3 の発見導線を追加する。
  サブネット走査は nasne / PIXELA 固有の probe を使う
  ため汎用機器には使わない (XA401 は SSDP で発見できた
  実績がある — pydtcpip discover で取得済み)。
- 手動登録は description URL を入力する形にする
  (Phase 1 で決定)。汎用スタックには固定の description
  パスが無いため、IP だけでは辿れない (PIXELA の
  `:49152/description.xml` のような実測済みパスが無い)。
  スキームが省略された場合は http:// を補う。
- 2026-12-29 追記: IP アドレスだけの入力でも登録できる
  ようにした (オーナー要望)。パスを持たない入力は
  ホストとして扱い、実測済みの description 候補を順に
  試す (`describeHost` / `genericDescriptionCandidates`):
  DiXiM DMS の `:55247/dms/` (REGZA DBR-T1007 の SSDP
  LOCATION、2026-12-23 実測) と、フォームの例示として
  従来から使っていた `:55200/description.xml`。パスを
  含む入力は従来どおり description URL としてそのまま
  取得する。候補は実測済みの形だけに限る。

## 3. 登録モデル

- `RegisteredPixela` と同形の登録モデル
  `RegisteredGenericDtcp` を追加する:
  UDN / ホスト / friendlyName / modelName / manufacturer を
  秘密なしで永続化する。統合デバイス選択に第 3 の種別
  (`SelectedDeviceKind.genericDtcp`) として載せる。
- PIXELA の登録レコードとの差: **descriptionUrl も保存
  する** (Phase 1 で決定)。汎用スタックには固定の
  description パスが無く、XA401 の description は URLBase
  を持たず control URL が相対パス (/UD/<uuid>?N) なので、
  発見時に SSDP LOCATION で得た URL が再検証・後続の
  Browse の唯一の戻り道になる。
- 追加の差 (2026-12-10): **band の位置 (containerId +
  title) を `liveBands` としてレコードに覚える**。
  カタログの高速化のため (§4)。旧レコード (フィールド
  無し) は空として読まれ、初回の walk で埋まる。
- 画面表示名は機器の friendlyName をそのまま使う
  (AGENTS.md §4: 公式に無い表記を勝手に作らない)。

## 4. ライブカタログ

- 新サービス `GenericLiveCatalogService`
  (LiveCatalogService の実装) を追加する: ルート `0` を
  Browse し、子コンテナのうちチャンネル item
  (upnp:class が videoBroadcast) を直接持つものを
  band として列挙する。固定パス (nasne の
  `0/video/LiveTuner`、XA401 の `0/tb` 等) には
  依存しない。
  - 録画コンテナを band と誤認しないこと。録画 item は
    videoItem であって videoBroadcast ではない
    (前提の確認は未確定事項)。
  - walk の深さ (2026-12-10 の REGZA 対応で改訂):
    コンテナツリーを幅優先に最大 3 階層 (ルート直下が
    1 階層目) まで降りる。XA401 の band は 1 階層目、
    REGZA DBR-T1007 の band は 3 階層目
    (root/video/ → LIVE_TUNER/ → TB/)。チャンネルを
    持つコンテナは band として確定し、それより下には
    降りない。Browse 回数には上限 (64) を置く (録画
    ライブラリとツリーを共有する機種での暴走防止。
    実測 2 機種とも 20 回未満)。チャンネル item が
    ルート直下に並ぶ形状は未実測のため対象外に統一
    した (当初案の登録証明はルート直下も見ていたが、
    walk の一本化に合わせて削除)。
  - 走査は各コンテナの先頭ページだけで判定する —
    チャンネル item があれば band (そのコンテナだけ
    全ページ読んでチャンネル一覧を完成させる)、
    チャンネル以外の item があればライブラリの葉として
    降りない、コンテナだけなら分岐として降りる。
    全ページ読みの walk は REGZA 実機で登録ボタンが
    長時間無効のままになり、一覧表示も終わらなかった
    (2026-12-10 実機報告 2 件: 3 階層目に録画ライブラリ
    と「ざんまい」の生成フォルダが同居し、全ページ読み
    が重い)。
  - **band の位置は登録時に覚える** (2026-12-10 改訂
    第 3 弾): 先頭ページ走査でも REGZA 実機の一覧表示は
    遅かった (Browse の往復回数そのものが効く)。登録の
    証明は walk そのものに戻し (band が 1 つ以上見つかる
    こと)、見つけた band の位置をレコードに保存する。
    カタログは通常、覚えた band を直接読むだけで済む。
    覚えた band がチャンネルを返さなくなったら walk に
    フォールバックし、結果でレコードの位置情報を更新
    する (アプリ層が onWalked で書き戻す)。
- `liveChannelFromDidl` の id パースに `_` 区切りの
  対応を追加する (nid / tsid / svid)。既存の `&`
  形式と at: 形式には手を入れない。
- res の原画 / 変換の振り分け (Phase 2 で確定):
  TitleRes.quality は res URL の quality パラメータ由来で、
  XA401 の変換は `mobile1` / `mobile2` (nasne は
  `mobile`)。選択規則 (originalRes / mobileRes) の
  モバイル判定を前方一致に変え、mobile1 / mobile2 も
  モバイルとして扱う。quality の値そのものは書き換え
  ない (表示ラベルは実値フォールバック)。モバイルは
  リスト順で最初にマッチしたもの = XA401 では高ビット
  レート側 (mobile1、1280x720)。mobile2 (720x480) は
  二値の画質選択には出さない。
- REGZA DBR-T1007 のチャンネル形状 (2026-12-10 実測):
  item id は不透明 (`RD_0401...`) で nid / tsid / svid
  を持たないため、識別子フィールドは null になる。
  dc:title は番組名ではなくチャンネル名
  (ＮＨＫ総合１・東京(011)) で、programTitle には
  それが入る。res は先頭が原画 (DLNA.ORG_CI=0、
  quality パラメータなし)、モバイル系パラメータは
  無いので画質選択は出ない。

## 5. 再生

- `DtcpPlaybackEngine.startLivePlayback` をそのまま
  使う。TitleRes は DIDL 由来で汎用の形をしており、
  AKE 宛先は protocolInfo の DTCP1HOST / DTCP1PORT
  から取る既存実装。
- 資格情報は既存の DTCP 資格情報ストアを共用する。
  SRM は既存 SRM ストアで扱う (pydtcpip では標準
  フローで通過。アプリ側の機器別キーの扱いは
  未確定事項)。
- 画質は既存ライブ画面の原画 / モバイルの切替に倣う。

## 6. 画面

- PIXELA の前例に倣い、登録モデルをキーにした
  provider family と専用のライブ画面を用意し、
  チャンネル一覧の共通部品 (live_channel_common) を
  共用する。nasne の live_screen / DeviceServices には
  手を入れない。
- 設定画面に新しい節を追加する: 登録済み機器 /
  機器を探す / 手動登録。節の名称は **「DTCP-IP 機器」**
  とした (Phase 1 で決定。公式の製品呼称ではなく、
  機器種別を表す最小限の記述的な呼称)。登録済み一覧は
  既存の統合一覧 (登録済みデバイス) に行を続ける。
  DTCP 資格情報は既存の節を共用する旨を節内に明記する。
- ライブ以外のタブ (番組表 / 録画済み / 予約) は、
  この種別では利用できない旨の表示に分岐する
  (ライブのみの設計なので恒常的な仕様)。TV視聴タブは
  Phase 3 でライブ画面に差し替わる。

- ホームの構成は §10 (ビルド 89) で改訂した。

## 7. フェーズ計画

- Phase 1: 識別・発見・登録 (モデル、永続化、
  設定画面、provider) + テスト。**実装済み (2026-12-10)**:
  `NasneDevice.isGenericDtcp`、`RegisteredGenericDtcp`
  (descriptionUrl を含む)、SSDP 発見 `discoverGeneric`
  (発見ループは 3 種別で共通化)、登録サービス
  `BrowseGenericDtcpRegistrationService` (登録条件は
  ルート Browse 走査での videoBroadcast item の実在)、
  UDN キーの登録ストア (generic_dtcp_registrations.json)、
  統合デバイス選択への第 3 種別の追加、設定画面の
  「DTCP-IP 機器」節と統合一覧の行、ホーム画面の分岐。
  XA401 の実 description / DIDL をフィクスチャにした
  テストで識別・登録・選択を検証。
- Phase 2: ライブカタログ (ルート走査、id パース
  拡張) + XA401 実 dump のフィクスチャテスト。
  **実装済み (2026-12-10)**: `GenericLiveCatalogService`
  (保存済み descriptionUrl から describe し直し、ルート
  走査で videoBroadcast item を直接持つコンテナだけを
  band 化。録画コンテナ配下には降りない)、id パースの
  `_` 区切り対応、res 選択のモバイル前方一致。
  フィクスチャ検証: 地上 band の 5 チャンネルについて
  チャンネル名・現在番組・nid/tsid/svid・res 3 種の
  振り分けまで確認。XA401 の item は
  scheduledStartTime / EndTime を持たない (programStart /
  programEnd は null になる) ことも実測で確定。
- Phase 3: 再生接続とライブ画面 + テスト。
  **実装済み (2026-12-10)**: 再生エンジンは機器非依存の
  既存 `playbackEngineProvider` (DtcpPlaybackEngine) を
  そのまま使う — 資格情報ストアと SRM ストアは全機器種で
  共有であり、機器別の組み立ては不要だった (§8 の SRM
  項目はこれで解消)。ライブ画面は `GenericLiveBody` +
  チャンネル詳細 (画質選択つき、nasne 詳細と同枠) を
  TV視聴タブに接続 (機器ホームの TV視聴導線もここに
  着地する)。ザッピング / ミニ番組表 / 実況連携は nasne
  番組表に乗る付加機能のため汎用種別では出さない。
- Phase 4: 実機検証 (XA401 を Windows ビルドから
  ライブ再生する)。**検証完了 (2026-12-10)**: ユーザーが
  Windows ビルド (build-tmhb.bat) で XA401 の登録から
  ライブ視聴まで成立を確認した。
- 追加対応 (2026-12-10): REGZA DBR-T1007 の dump を
  受けて、band walk を深さ 3 階層までの幅優先に拡張
  (§4)。登録・カタログのフィクスチャ検証済み。
  **アプリ実機検証も同日完了**: 登録 (証明の高速化後) →
  チャンネル一覧 (地上 / BS / 110 度 CS の 3 band、
  チバテレビ等) → ライブ再生まで成立。ただし一覧表示
  までが非常に遅かったため、カタログは先頭ページ走査を
  経て、band の位置を登録時に覚える方式に改訂 (§4)。
  **改訂版の表示速度も同日に実機確認済み** (速くなった、
  問題なし)。

## 8. 未確定事項

- 録画が 1 件以上入った XA401 で、`0/rec` 配下の
  item の class が videoItem であること (§4 の band
  誤認防止の前提)。録画後の再 dump で確認する。
- チャンネル item がルート直下に並ぶ形状・band が
  4 階層以上深い形状の汎用機 (未実測。§4)。
- (解消) REGZA の一覧表示速度: band 位置の記憶方式で
  実機確認済み (2026-12-10)。
- (解消) SRM の機器別キー衝突: SRM ストアは単一キー
  (`dtcp_srm`) の全体共有であり、SRM 自体が DTCP-IP の
  システム全体の失効リスト (最新が勝つ) なので、機器種を
  またいで共有するのが正しいモデルだった。Phase 3 で
  コード確認済み。
- XA401 と DBR-T1007 以外の汎用機 (DIGA 等の DMS) の
  band 構造。実測できた機器から対象にする。
- X_DtcpPlus (dtcp-plus) はローカル視聴では未使用で
  通った (pydtcpip 実測)。扱わない。

## 9. 録画再生 (2027-01-01、ビルド 87)

状態: 実装済み、**実機未検証**。確認できているのは
ローカルの擬似サーバーに対するプロキシのテストと、
一覧のタップ・リソース選択のテストまで。

### 出典と取り込み範囲

- 本家 v1.6.1 を基準にした第三者の REGZA 対応パッチ
  (`TorneMobileHomeBrew-windows_regza-source.diff`、
  sha256 `75af07d6…08a927`) から、再生と時刻シークの
  考え方を移植した。作者が試した機種はパッチからは不明。
- 取り込まなかったもの: 同梱 Python による一覧取得
  (UDP 57000 固定の SSDP 検索を含む)、REGZA 専用画面、
  IP アドレスの平文保存、Windows の CMake 変更。一覧と
  機器登録は本リポジトリの汎用 DTCP-IP 対応が担う。

### 再生

- 一覧のタップで `DtcpPlaybackEngine.startPlayback` を
  呼ぶ。対象は `application/x-dtcp1` の res のうち
  元画質 (`genericRecordingRes`)。画質選択・レジューム・
  チャプターは付けていない。

### フォルダ表示 (ビルド 88)

- 「録画済み」の上部で「すべて」と「フォルダ」を切り替える。
  既定は「すべて」(従来の一覧)。選択は保存しない。
- 「フォルダ」は ContentDirectory のルート `0` から、機器の
  階層と順序のまま表示する (`browseFolder`)。フォルダを
  開くたびに取得し直し、録画はどの階層からも再生できる。
- ライブのチャンネル item と、登録情報が覚えているライブ
  band は出さない。band の親 (DBR-T1007 の「ライブ
  チューナー」) は一般的な判別方法が無いため残り、開くと
  空になる。
- 階層の取得はフィクスチャで検証済み、実機未検証。

### シークの 3 通り

1. cleartextSize と duration がある: nasne と同じ
   バイト位置ベースのシーク。機器が時刻とバイト位置の
   対応を返すことが前提で、汎用機器では未実測。
2. cleartextSize が無く、`DLNA.ORG_OP=10` / `11` と
   duration がある (`genericTimeSeekDuration`): 時刻だけの
   シーク (`DtcpProxy.seekRecording`)。上流を切り、
   プレイヤーを止め、`TimeSeekRange.dlna.org` で開き直す。
   画面の位置は、機器が答えた開始時刻を足して表示する。
   機器が時刻を返さなければ先頭からとみなす。
3. どちらでもない: シーク不可の通し再生。

- 標準の操作 UI はプレイヤーを直接シークするため、2 では
  全プラットフォームでアプリ側の操作 UI
  (`PlayerClickOsd`、TV は `TvVideoControls`) を使う。
- パッチは、バイト位置の無い応答の時刻を「0 バイト目の
  時刻」としてシーク地図に学習させうる形だった。移植では
  `TimeSeekResponse.reportedSeconds` に分け、地図の学習
  には使わない。
- シーク失敗時は上流を止めたまま中断表示を出し、「再開」
  で同じ位置を再要求する。
- 診断ログは `DiagCategory.genericRecording` (既定オン、
  表示名「汎用 DTCP-IP 録画」)。
  res の数、duration、cleartextSize、ORG_OP、シークの
  要求時刻と着地時刻、失敗の分類を残す。

### 未確定事項

- DBR-T1007 / XA401 の録画 item の res 属性
  (cleartextSize と ORG_OP の有無)。フィクスチャに録画
  item が無いため、どのシーク方式になるか未確認。
- 実機での AKE・再生の成立、時刻シークの応答形式、
  シーク後の字幕の復帰。

## 10. ホームのカード表示 (2027-01-01、ビルド 89)

状態: 実装済み、**実機未検証**。ウィジェットテストのみ。

nasne のホームと同じカード形式 (`SectionCard`) にし、
汎用機器から取得できる項目だけを並べる。

| カード | 内容 | 取得元 |
|---|---|---|
| 本体情報 | 機器名 / モデル / メーカー / アドレス | 登録情報 |
| TV視聴 | 放送波ごとのチャンネル数、TV視聴タブへのボタン | `genericLiveChannelsProvider` |
| 録画済み | 件数、最新の録画 (dc:date が最も新しい item)、録画済みタブへのボタン | `genericRecordingsProvider` |
| 予約 (REGZA のみ) | 件数、録画中、次の予約、予約タブへのボタン | `regzaSchedulesProvider` |
| 資格情報 | DTCP-IP、ネットdeナビ (REGZA のみ) | 各保管庫 |

- nasne のホームにある HDD / 録画失敗 / ネットワーク /
  B-CAS は、汎用機器での取得方法を実測していないため
  出さない。「ライブ状態」(現在・次の番組) も、機器が
  答えるのはチャンネルごとの現在番組なので、チャンネル数に
  置き換えた。
- 取得はカードごとに独立し、失敗時はそのカードだけが
  再試行を出す。タブへのボタンは取得の成否によらず使える。
- 予約は、ネットdeナビ資格情報が無い間は取得しない。
- 上部の更新ボタンと引っ張って更新で、全カードを取り直す。
- チャンネル一覧と録画一覧は各タブと同じ provider なので、
  タブを開いても取得は重複しない。一方、ホームは起動時に
  作られるため、両方の一覧取得が起動直後に走るようになった。
- 診断ログは `DiagCategory.genericHome` (既定オン、表示名
  「汎用 DTCP-IP ホーム」)。開始・終了、カードごとの取得
  開始・件数・失敗の分類を残す。

### 未確定事項

- 録画件数が多い機器で、起動直後の一覧取得にかかる時間と
  機器への負荷。
- 録画 item の dc:date の有無 (無い item は「最新の録画」の
  対象外。1 件も無ければ行を出さない)。
