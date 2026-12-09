# PIXELA チューナー対応 設計書

状態: 設計確定 (2026-12-05)。実装はまだ行っていない。
対象: PIXELA 製エリアフリーチューナー (X_AirTunerControl を持つ機種)。
実機検証の土台は SB-TV06-WRIP (POE-BR310L-SB1、ファームウェア 1.0.2 r1) で、
ペアリング・選局・配信復号まで成立確認済み。
本書の値・手順はすべて実測ベースで、未実測のものは「未確定事項」に明記する。

## 0. 前提と原則

- ライブ配信は DTCP-IP ではない。機器の res は独自形式
  (protocolInfo `http-get:*:video/X-atd1:*`) で、門番は atDRM ペアリング。
  pydtcpip / 既存 DTCP-IP 経路はライブには使えない。
- PIXELA 資格情報 (K_int / K_STORE) はアプリに同梱しない (AGENTS.md §5 と同じ原則)。
  利用者が用意した `atdrm.env` を、設定画面からインポートする。
- 実装範囲は実機で実測できたものだけ (AGENTS.md §6)。
- nasne 側の既存機能・画面構成には手を入れない。PIXELA は独立した節・
  独立したモジュールとして追加する。
- 対象は同一 LAN 内でのライブ視聴のみ。外出先視聴は対象外。
- 録画 (録画一覧・録画再生・予約) は後続フェーズで実装する。
  本書の設計対象には含めない。
- チャンネルスキャン・地域設定はアプリで扱わない
  (nasne 側にもチャンネルスキャン機能はない)。

## 1. 設定画面 (PIXELA 独立セクション)

現行の設定画面 (lib/ui/settings_screen.dart) は上から
「登録済み nasne / nasne を探す / 手動登録 / 番組表 / 再生 /
録画再生 (DTCP-IP) / デバッグ / 起動」の構成。

決定: 「録画再生 (DTCP-IP)」節と「デバッグ」節の間に、新節
**「PIXELA チューナー」** を追加する。nasne 節は無傷。
この節に将来並ぶ項目:

- PIXELA 資格情報 (Phase 1 で先行実装)
- 登録済み PIXELA チューナー / PIXELA チューナーを探す / 手動登録 (Phase 2)
- ライブ画質 (Phase 4、§5)

機器単位のペアリング状態はこの節ではなく、登録済み機器の詳細側に置く (§4)。

### 1.1 PIXELA 資格情報 (インポート画面)

名称は利用者向けに「PIXELA 資格情報」で統一する
(DTCP-IP 資格情報と並びを揃える。内部モジュール名は atDRM のまま)。

画面 `PixelaCredentialScreen` は既存 `DtcpCredentialScreen` の完全ミラー:

- 状態表示 (未インポート / インポート済み)
- ファイルを選択 (file_picker)
- Downloads から探す (`atdrm.env` を候補として自動表示。
  既存 lib/app/credential_downloads.dart の仕組みを流用)
- テキストで入力する (K_int / K_STORE、各 16 バイトを hex で)
- 保存 / 保存済みの削除 (確認ダイアログ付き)
- 「用意のしかた」文言は PIXELA 資格情報版に差し替える
  (利用者が用意したファイルを読み込む、と案内する)

ファイル形式 `atdrm.env`:

```text
ATDRM_K_INT=<32 hex chars>
ATDRM_K_STORE=<32 hex chars>
```

K_STORE は本来 printable ASCII の 16 バイトだが、env 上は hex で統一する
(抽出ツールの出力形式に合わせる。ASCII 直書きは受け付けない)。

検証の限界 (重要): DTLA ペアと違い、PIXELA 資格情報はローカルで真贋検証できない。
保存時にできるのは「各 16 バイトであること」と
「K_STORE が復号後に printable ASCII であること」まで。
本当の検証は実機ペアリングの成否が初回になる。
UI 文言も「保存できた = 正しい」ではない前提で書く。

保存: flutter_secure_storage (iOS Keychain / Android Keystore) に専用キーで格納し、
DTCP-IP 資格情報とは独立に共存させる (片方の削除が他方に影響しない)。
インポート後は元ファイルをアプリ側に保持しない。
値そのものをログ・コミット・画面表示に出さない (AGENTS.md §5)。

実装配置:

- `lib/core/atdrm/atdrm_env.dart` — parser。
  既存 `lib/core/dtcp/credentials_env.dart` と同じ寛容さ
  (コメント / 空行 / CRLF / `export ` / 引用符 / BOM 許容、
  エラー文に値を出さない)。配置は dtcp/ ではなく新設 atdrm/
  (atDRM は DTCP ではないので混ぜない)。
- `lib/core/atdrm/atdrm_key_store.dart` — store
  (CredentialStore と同型の interface + Secure 実装 + InMemory 実装)。
- `lib/ui/pixela_credential_screen.dart` — 上記ミラー画面。
- テスト: parser の単体テストを credentials_env のテストから移植する。
  テスト値はダミーのみ。

AGENTS.md §5 (資格情報の扱い) の対象に PIXELA 資格情報も含める追記を、
Phase 1 の実装コミットで行う。

## 2. 機器の発見と登録

### 2.1 発見

既存の発見は汎用に作られている: SSDP `MediaServer:1` 検索 →
description 取得 → `NasneDevice` にパース (services マップ付き) →
`modelName == 'nasne'` で濾過。PIXELA チューナーも MediaServer:1 で
description を返すため、現状は濾過で捨てられているだけである。

決定: 同じ発見・パースを流用し、識別条件を分ける。

(2026-12-10 追記: 発見経路は SSDP のみでなく、PIXELA 用の
サブネット走査も併走する構成に改めた。§18 (Phase 15) を参照。)

- PIXELA チューナーの識別は modelName 一覧ではなく、
  **サービス `urn:schemas-pixela.jp:service:X_AirTunerControl:1` の有無**。
  SB-TV06-WRIP (POE-BR310L-SB1)、POE-BR310L-SB2、PIX-BR310L、PIX-BR310W、
  PIX-BR320、PIX-BR321、POE-BR100-YB1 (BMMPX1301) の全バリアントを
  1 条件でカバーできる。
- description パーサ (`parseDeviceDescription`) は現状 serialNumber を
  読んでいないので、読み取りを追加する。

### 2.2 登録

nasne の登録は「description → MAC 取得 → PIN 導出 → PINVerify」で、
永続化は `RegisteredNasne{host, udn, friendlyName, macAddr, registeredAt}`
(PIN 自体は保存しない)。

PIXELA には MAC/PIN の概念がない。対応付け:

- 登録検証 = describe + X_AirTunerControl 確認 +
  **`X_GetStateVersatile` の読み取り疎通 1 回**
  (ペアリング不要で読めることは実測済み)。
  「登録を検証」も同 SOAP の再読で対応する。
- 永続化は新モデル `RegisteredPixela{host, udn, friendlyName, modelName,
  serialNumber, registeredAt}`。秘密情報は含まない。
- 同一 UDN の再登録は host を更新する (DHCP 変動対策、nasne と同じ考え方)。
- 手動登録: ホスト入力 → `http://<host>:49152/description.xml` を取得して
  識別する (TV06 で実測済みの経路)。nasne 式の固定 URL フォールバック
  (`NasneDevice.direct` 相当) は作らない。
- アクティブ選択: 「この PIXELA を使う」は nasne のアクティブ選択と
  **独立**に 1 台を選ぶ。
- ペアリングセッションは登録レコードに混ぜない (§3)。

実装配置の目安: `lib/core/models/device.dart` に RegisteredPixela を追加、
発見は `lib/core/services/discovery.dart` の識別分岐追加、
登録サービスは RegistrationService の対向として
`PixelaRegistrationService` を新設する。

## 3. ペアリング / セッション管理

### 3.1 実測済みフロー

1. クライアント材料を生成する: K_caller (乱数 16B)、value (乱数)、
   ClientID (= N、乱数 16B)、UID blob
   (= AES-ECB(key=MD5(N‖K_int), K_caller))。
2. `X_RegistClientID` で N を登録し、`X_VerifyClientID` で確認する
   (Res / Clnum が返る)。
3. Round 1: `X_RequestPairing` → P (16B)、token (32B)、
   device_key (16B)、B_dev (64B) を得る。
4. Round 2: `X_AuthenticatePairing` で相互認証を完了する。
   以後のセッション再開は token を使った Round 2 のみ
   (公式アプリの実セッションキャプチャでも開始はこれだった)。
5. チューナー再起動後も、ペアリング済みセッションで配信が
   成立することを実測済み (永続性あり)。

配信時の ID/UID の向きに注意: 登録時と配信 GET ヘッダでは
AT-ClientID / AT-ClientUID の中身が入れ替わる (実測済み)。

### 3.2 保存形式

決定: **identity は機器別**に持ち、ペアリングで生成・取得する材料一式
(K_caller / value / ClientID / UID / P / token / device_key / B_dev) を
1 セットとして、機器 UDN をキーに secure storage へ保存する。

- P は **K_STORE で AES-ECB 暗号化してから**保存する
  (公式アプリの保存方式の踏襲。K_STORE の実用途はこれだけであり、
  secure storage 内でも二重防御になる)。
  復号できないセッション (資格情報を差し替えた等) は破棄して
  フルペアリングからやり直す。
- セッションは資格情報と同様、値そのものをログに出さない。
  デバッグログに出してよいのは段階遷移・応答コード・バイト数まで。

### 3.3 状態表示と自動復旧

- 状態は機器詳細で `X_VerifyClientID` を読んで表示する:
  未登録 / ペアリング済み / 要再ペアリング。
- 公式アプリがペアリングすると自社のクライアント登録が消えることを
  実測している (登録直後 Res=1 / Clnum=4 → アプリ使用後 Res=0 / Clnum=0)。
  「要再ペアリング」は異常ではなく通常起こりうる状態として扱う。
- 視聴開始時の自動復旧ラダー:
  1. token で Round 2 再開
  2. ダメならフルペアリング (登録から全部)
  3. ダメなら状態を表示して停止
  通常はユーザー操作ゼロで復旧する。
- ペアリングの前提: PIXELA 資格情報がインポート済みであること
  (未インポートなら設定へ誘導)、同一 LAN 内であること
  (:49152 への到達性)。
- 解除: アプリ側はローカルセッションの削除のみ。
  機器側には `X_DeleteClientID` (引数 Clid) / `X_ResetClientID` (引数 Key)
  が SCPD に存在するが未実測なので、測るまでは使わない。

実装配置: ペアリングのクライアント実装は `lib/core/atdrm/pairing.dart` に置く。
暗号は既存依存の pointycastle (AES / MD5) で足りる。
暗号処理にはオフラインの単体テストを付ける。

## 4. 画質 (トランスコード)

実測事実:

- `X_GetTranscodeSetting` は Mode によらず機器の値を返す
  (TV06: Resolution=1280x720、VideoBitrate=6000,6000,5500,5000、
  DualMonoral=LL)。
- 画質が実際に決まるのは配信 GET のクエリ:
  `resolution=<値>&videoBitrate=<カンマ区切り全リスト>&dualMono=LL
  &deliverymode=inside`。公式アプリは Get の値をそのまま送っており、
  この形が冷えた状態 (チューナー再起動直後・初回アクセス) でも
  HTTP 200 になることを実測済み。
- `X_SetTranscodeSetting` は SCPD に存在する
  (引数 Mode / Resolution / VideoBitrate / DualMonoral / Other、
  Mode の許容値は immediately / download / waitTrigger) が未実測。
- アプリのネイティブライブラリには `videoBitrate=THRU`
  (トランスコードなしスルー) のクエリ断片があるが、未実測。

決定:

- 画質は **クライアント側のみ** で扱う。配信開始時に毎回アクティブ機器へ
  `X_GetTranscodeSetting` を読み、返ってきた値で GET クエリを組み立てる。
  1280x720 や 6000,6000,5500,5000 をハードコードしない
  (他機種では違う値の可能性がある)。
- 設定項目「ライブ画質」は PIXELA 節に置き、既定は
  「標準 (機器の設定どおり)」= 実測済みの形。dualMono は LL 固定。
- `X_SetTranscodeSetting` は機器全体に効く設定で挙動が未実測のため、
  実機で測るまで使わない。THRU も同様に、実機で 200 + 復号を確認してから
  選択肢に追加する。

## 5. ライブ視聴フロー

既存の再生アーキテクチャをそのまま型にする:

- `LiveCatalogService` (チャンネル一覧) →
  `PlaybackEngine.startLivePlayback(channel, res)` →
  復号するループバックプロキシ → プレイヤー (media_kit) が
  loopback URL を読む。チャンネル切替 = 旧セッション停止 + 新規開始
  (PlaybackSession.stop は冪等) という規約も既にある。

PIXELA 実装:

1. 一覧: `PixelaLiveCatalog implements LiveCatalogService`。
   ContentDirectory の波別コンテナ (tb=10 / bs=11 / cs=12) を Browse し、
   既存の DIDL パーサで LiveChannel 化する。各アイテムの res URL は
   `http://<host>:50125/live.TB.557.<...>.at1` 形式で、
   波と周波数 (MHz) が URL 自体に埋まっている
   (実測: 地デジ 21 件 / BS 44 件 / CS 56 件、全件に res URL あり)。
2. 開始: `PixelaPlaybackEngine implements PlaybackEngine` が
   実測済みシーケンスを実行する。
   - ペアリング確認 (未完了なら §3.3 の復旧ラダー)
   - token で Round 2 再開 (セッション開始)
   - `X_GetTranscodeSetting` を読み画質クエリを構築 (§4)
   - `X_SetTuning` (BroadcastWave + Frequency は **MHz**。地デジ ch27 = 557)
   - `X_GetOfdmTunerInfo` でロック確認
   - res URL へ AT ヘッダ付き GET
     (ヘッダ形式・ID/UID の向きは実測どおり)
3. 復号: `AtdrmProxy` (既存 DtcpProxy の対向)。
   188 バイトの atDRM ヘッダを解析し (ヘッダ鍵 Kh = MD5(request target ‖ P))、
   本文の回転キー復号で平文 TS を loopback 配信する。
   プレイヤー側は無改造。復号の正しさは TS パケット同期で検証できる
   (実測: 704/704 パケット同期)。
4. 停止: 上流の切断のみ。機器側の停止アクションは未実測で、
   実測時も切断で終了している。
5. 503 が返ったら §3.3 のラダー (再認証 → フルペアリング) を
   1 周だけ回してからエラーにする。

入口と範囲:

- 入口は登録済み PIXELA の詳細からの「ライブ視聴」。
  一覧・詳細の画面部品は既存 LiveScreen を流用し、
  カタログとエンジンだけ差し替える。
- 初版の対象波は **地デジ (tb) のみ**。BS/CS は res URL が存在し
  一覧も取得できるが、選局セマンティクス (周波数指定の意味) が
  未実測のため、測ってから有効化する。
- EPG は初版では扱わない。PIXELA 側の番組表取得
  (`X_StartEpgScan` と EPG コンテナ) は未実測であり、
  初版の一覧はチャンネル名 + 波のみ (放送中番組名は出さない)。
  番組表は別フェーズとする。

## 6. フェーズ計画

- Phase 1: PIXELA 資格情報 (§1.1)。parser / store / インポート画面 /
  parser テスト。AGENTS.md §5 への PIXELA 資格情報の追記もここで行う。
- Phase 2: 発見・登録 (§2)。識別の分岐、serialNumber 読み取り、
  RegisteredPixela、PIXELA 節への登録まわりの項目追加。
- Phase 3: ペアリング (§3)。pairing.dart 移植 + オフラインテスト移植、
  機器詳細への状態表示。
- Phase 4: ライブ視聴 (§5、画質 §4 込み)。地デジのみ。
  実機で成立確認できるまでは版数を上げない (AGENTS.md §3)。
- Phase 5: デバイス選択の統合 (§8)。設定画面で選んだ 1 台を
  全タブの対象にする。
- Phase 6: 番組表 (§9)。地デジのみ、閲覧専用。
- Phase 7: 予約 (§10)。一覧・番組表からの作成・削除。
- Phase 8 以降の候補: 録画対応 (録画一覧・録画再生。別途設計する)、
  BS/CS の選局実測と有効化、THRU の実測、
  `X_SetTranscodeSetting` の挙動実測、
  `X_DeleteClientID` による機器側解除の実測。

## 7. 未確定事項 (推測で作らないもの)

- `X_SetTranscodeSetting` の Mode (immediately / download / waitTrigger)
  の意味と、公式アプリが使っているかどうか。
- `videoBitrate=THRU` で配信が成立するか (スルー時の画質・形式含む)。
- videoBitrate 単独値 (例: 6000 のみ) が冷えた状態で通るか。
  全リストが既定という決定には影響しない。
- BS/CS の X_SetTuning の周波数セマンティクスとロック確認手段
  (X_GetOfdmTunerInfo は地デジ用)。
- `X_DeleteClientID` / `X_ResetClientID` の引数形式と効果。
- PIXELA 側 EPG データベースの詳細レコードで、タイトルと
  説明文の境界を分ける規則 (§9.2)。
- 録画中などチューナー占有時のライブ開始の可否と、機器の応答。
- 他機種 (PIX-BR320 等) の X_GetTranscodeSetting の返値と
  X_AirTunerControl の有無以外の差異。

## 8. デバイス選択の統合 (Phase 5)

### 8.1 現状と目的

現状は、設定画面に nasne と PIXELA の登録一覧が分かれており、
選択も種別ごとに独立している (nasne の選択と PIXELA の選択)。
タブは nasne の選択だけで動き、PIXELA のライブ視聴の入口は
機器詳細の中だけにある。

Phase 5 では選択を「使うデバイスは 1 台」に統合する。
設定画面で選んだ 1 台 (nasne / PIXELA を問わない) を、
全タブの対象とする。

### 8.2 選択モデル

- 選択は (種別, 種別内のホスト) の組で保持する。種別は
  永続キー `selected_device_kind` ('nasne' / 'pixela') に、
  ホストは既存の種別別キーに置く。
- 既定の種別は nasne で、従来の挙動と一致する。
- 統合選択の解決: 選択中の種別にデバイスがあればそれを対象とし、
  無ければもう一方の種別の先頭にフォールバックする。
  どちらも無ければ未選択。
- 設定画面でデバイスを選ぶ操作は、種別内ホストの選択と
  種別の切り替えを同時に行う。新規登録したデバイスは
  そのまま統合選択になる。
- 種別別のホスト選択は、種別内の機械 (ホームの状態表示等) の
  ために残す。タブは統合選択を見る。

### 8.3 設定画面

- 先頭セクションを「登録済みデバイス」とし、nasne の行に
  続けて PIXELA の行を並べる。ラジオの選択は統合選択に
  対して 1 つだけ付く。
- 行のポップアップは種別ごとの項目を維持する
  (nasne: 使う / 検証 / nasneHOME を開く / 登録を解除。
  PIXELA: 詳細 / 使う / 検証 / 登録を解除)。
- 発見と手動登録は従来どおり種別ごとのブロックに残す。
  PIXELA 資格情報のタイルは PIXELA チューナーのセクションに残す。

### 8.4 タブの挙動

- TV視聴: 統合選択が PIXELA のときは、PIXELA のチャンネル
  一覧を nasne と同じ枠組み (タイトル「TV視聴」、更新、
  バンドタブ、横幅での 2 ペイン) で出す。一覧 → チャンネル
  詳細 → 視聴の遷移と、プレイヤー内のザッピングも nasne に
  揃える。ミニガイドと実況は nasne の番組表が前提のため
  PIXELA では付けない。詳細画面の注意書きは PIXELA 資格情報
  のものにする。
- ホーム: PIXELA 選択時は PIXELA の状態 (機器情報、
  PIXELA 資格情報の状態、TV視聴と機器詳細への導線) を出す。
  ペアリングの操作は機器詳細に置く。
- 予約 / 録画済み / 番組表: PIXELA 選択時は
  「このデバイスでは利用できません」を出し、TV視聴への
  導線を置く。PIXELA の録画対応は別フェーズとする。
- 機器詳細 (ペアリング管理) と、その「ライブ視聴」からの
  単独入口は残す。

## 9. 番組表 (Phase 6)

§8.4 で「このデバイスでは利用できません」とした番組表タブを、
PIXELA 選択時は実データで置き換える。地デジのみ、閲覧専用
(予約は Phase 7 で扱う — §10)。

### 9.1 取得経路 (実測済み)

- 番組表データベースは機器が自動更新しており (公式アプリの
  説明では 1 日 2 回、4 時台と 16 時台)、
  `GET http://<host>:49152/epg/<wave>/0x<networkId>` で
  TS 単位に取得できる。ペアリングは不要で、素の GET に
  200 で返る (地デジ 0x7fe0 で 110,882 バイトを実測)。
  `X_StartEpgScan` をアプリから叩く必要はない。
- 対象 TS は、チャンネル項目 (DIDL) が持つ networkId から
  決める。各項目には同形式の EPG URL も載っている。
- 現在番組と次番組はチャンネル項目自体にも載っている
  (タイトル、開始・終了時刻、説明文、ジャンル、present /
  following のイベント ID)。これは §5 の一覧・詳細が
  既に使っている経路で、番組表はその先の全番組を扱う。

### 9.2 データ形式 (実測済み)

- 応答は暗号化でも圧縮でもなく、16 バイト前のバイトとの
  XOR チェーンで難読化されているだけ (先頭 16 バイトが
  シード)。戻すと構造化バイナリになる。
- 構成: マジック `aaaaaaaa`、TS インデックス
  (12 バイト × TS 数: サービス数、TSID、基準時刻)、
  区切り `bbbbbbbb`、サービス別インデックス表
  (12 バイトレコード)、マーカー `cccccccc` 以降に
  詳細レコード。
- 詳細レコード: 開始時刻 (u32)、長さ秒 (u32)、
  サービス ID、イベント ID、フラグ、映像コンポーネント
  種別、`jpn` タグ付き記述子ブロック、最後にテキスト部。
- 同時放送 (サブチャンネル) のイベントはテキストを
  持たない 26 バイトのスタブレコードで表される。専用の
  フラグ並びと、相手サービス・相手イベントを指す
  リンクペアを持ち、テキストは相手の完全レコードと
  共用する。レコードに長さフィールドは無く、並びは
  ヘッダ走査で復元する (実キャプチャ全 1,051 件で
  参照実装と照合済み)。
- 時刻はすべて JST の壁時計をそのまま epoch 秒にした値。
- テキスト部は最後の `jpn\0` の 9 バイト後から始まる
  (拡張ヘッダ形式 — `40 03` と 8 バイトのフィールドを
  挟む民放形式 — では 19 バイト後)。フィールドは
  レコードごとのデータで固定パターンではない
  (`01 00 ..`、全部ゼロ、途中に `01`、末尾に `jpn`、
  イベント ID らしい値など) ため、判定は `40 03`
  マーカー単独で行う。当初は日テレのフィールド
  (`01 00 00 00 00 00 00 00`) との完全一致で判定して
  いたため、TBS とフジテレビのレコードを通常形と
  誤読していた (2026-12-06 の追加キャプチャで実測し
  修正)。テキスト直前の 2 バイトがタイトル長と
  説明文長 (バイト数) で、合計はテキスト長に一致する
  (全 6 局キャプチャの全完全レコードで検証)。
  タイトルと説明文はこの長さで分ける。説明文内部の
  `ESC $ ;` (1b 24 3b) は項目の区切りで、境界には
  SI と (0x7a, xx) / (0x7d, xx) の属性ペアが付く場合が
  ある (属性ペアはテキストではない)。当初は最初の
  `ESC $ ;` で分ける規則だったが、民放レコードでは
  説明文の第 1 項目がタイトルに混ざるため、長さ方式に
  改めた (公式アプリの表示で照合済み)。
- テキスト中の `ESC $ 9` は JIS X 0213 第1面の指定で、
  第 1 面のペアは X 0208 の基本表に X 0213 の差分表を
  重ねて引く (本体の B24 デコーダと同じ)。当初 EPG 用
  デコーダは第 1 面の通常行を引けず、指定以降の漢字が
  すべて「?」になっていた (TBS・フジのタイトルで
  実測し修正)。第 2 面 (`ESC $ :`) も同様に引く。
  ただし 6 セル (1-33 ～ / 1-34 ∥ / 1-61 － / 1-81 ￠ /
  1-82 ￡ / 2-44 ￢) は X 0213 のリマップでなく WHATWG
  euc-jp 索引の値 (U+FF5E / U+2225 / U+FF0D / U+FFE0 /
  U+FFE1 / U+FFE2) を採る — 共有表の基本表がその値を
  持つため漢字経路と本体の B24 デコーダ (nasne 側) は
  元々この値で、第 1 面経路だけがずれていた。参照
  デコーダの 2026-12-10 修正に合わせて EPG 用デコーダ
  の第 1 面経路にも同じ上書きを入れた。
- テキスト末尾のトレーラ除去 (非テキストバイトの
  切り落とし) は、フォールバック抽出 (長さが合わず
  0xff までを読む経路) のテキストにだけ掛ける。
  長さで確定したテキストに掛けると、本物の末尾文字
  (二重の ！？ や ！？ 終わり) まで消える — 参照
  デコーダの 2026-12-10 修正で判明し、アプリ側も
  同じ規則に合わせた。ゴールデン再生成時の差分実測:
  7 キャプチャ全 5,819 件の差分は、末尾の復元を含む
  もの 225 件・WHATWG セルのみのもの 429 件に分類
  でき、説明できない差分は 0 件だった。
- ジャンルはレコード末尾のトレーラから取れる:
  テキストの 0xff パディングの後に続く 7 バイトの
  フィールド (後に `01 02 01 00`) に ARIB ジャンルの
  スロット (g1, g2, g3) がリトルエンディアンの u24
  (並びは g3, g2, g1) で入り、0xff が空スロット。
  主ジャンルは g3 で、DIDL の at:genreCode の末尾
  スロットと一致する (イベント 0x6721 で照合)。
  自レコード内に 3 バイト以上の FF ランが無い
  レコード (トレーラのパディングに非 FF バイトが
  混ざる少数例) はジャンルなしとする — 次のレコードの
  トレーラを拾って誤帰属させないため。
- テキストは ARIB STD-B24 だが、書き手がシフト
  バイトの一部を省略するため、既存の `decodeAribB24`
  の規則では復号できない。デコーダは B24 の状態機械
  (4 つの図形集合、ロック / シングルシフト、集合の
  指定) に、省略への補償を加えたもの: SO / SI は
  GL 側のシフトで GR の呼び出しは持続する
  (ニュース７の ス、囲み文字の後の ラーメン — 公式
  アプリで照合)。`ESC $ ) ;` は G1 への漢字集合の
  指定で、その行 85 以降が ARIB 追加文字になる
  (指定下の SO ランは全角英数字ではなく追加文字の
  ペア — [字] 囲み文字、‼ など — を運ぶ)。LS0 が
  省略された英数字ランは、漢字ペアの再開位置で
  終わる。行 3 (全角英数字) の GR 呼び出しは、
  カタカナ行ペア (第 1 バイト 0x25) の出現で終わる。
  ペア直後の単独 0xAD は い、単独 0xA1 は ！ と
  読む (書き手は集合を切り替えずに ！ を出す)。
  MSZ / NSZ はサイズ制御のみで、GR の呼び出しは
  NSZ を越えて持続する (「２６年目」の年号で実証 —
  NSZ で閉じると読む旧モデルは誤り)。かな集合の
  末尾の句読点シングルは FA=。、FB=「、FC=」、
  FD=、、FE=・ (共有テーブルの配置どおり)。
  説明文は `ESC $ ;` で項目に分かれ、各項目の頭の
  属性ペア等はパーサ層で落としてから連結する。
  パーサ層にこのデコーダを置き、実キャプチャと
  参照実装の出力との全件照合で等価を担保する
  (民放キャプチャもフィクスチャに追加し、公式
  アプリの表示と一致したイベントを固定した)。
- 照合済み: DIDL の現在番組 (イベント ID) が詳細レコードに
  同じ開始時刻・長さ・タイトルで存在し、タイトルと
  説明文が DIDL とバイト単位で一致する。

### 9.3 実装の形

- パーサは `lib/core/atdrm/` に置く (EPG データベースの
  復号とレコード解析)。取得は既存の HTTP 経路で TS ごとに
  行い、結果を既存の `EpgGuide` モデル (地デジ) に変換する。
  チャンネルの同定は (networkId, transportStreamId,
  serviceId) で、ライブ一覧の LiveChannel が同じ三つ組みを
  持っている。
- プロバイダは PIXELA 用の番組表プロバイダを新設し、
  番組表タブは統合選択が PIXELA のときそちらを表示する。
  画面構成は nasne の番組表に合わせる (日付選択とグリッド、
  番組詳細)。グリッド部品は nasne 側が非公開のため共有せず、
  見た目と操作を揃えた PIXELA 専用画面とする。
- 番組タップ → 詳細 → 放送中なら「視聴」で PIXELA の
  ライブ視聴 (チャンネル詳細を経由) に進む。予約アクション
  は Phase 7 (§10) で番組詳細に追加した。
- キャッシュは初版ではメモリ内のみ (タブを開いたときに
  取得、更新ボタンで再取得)。機器側が 1 日 2 回しか
  更新しないため、永続キャッシュは後続で判断する。

### 9.4 実装前に実測で確定する事項

- 詳細レコードのテキスト部で、タイトルと説明文を分ける
  規則。→ 確定済み (§9.2)。DIDL との照合でバイト単位の
  一致を確認した。
- ジャンルが詳細レコードから取れるか。→ 確定済み
  (§9.2 のトレーラ)。グリッドのタイル色と番組詳細の
  ジャンル名に反映した。
- 収録範囲 (何日分を持つか)。→ 実測済み: 地デジ
  NHK 総合の TS で 8 日分 (詳細レコード 994 件)。
- BS/CS の EPG URL の形式・分量。BS/CS の有効化と
  合わせて後続で実測する。

## 10. 予約 (Phase 7)

§8.4 / §9 で「このデバイスでは利用できません」としてきた
予約タブを、PIXELA 選択時は実データで置き換え、番組表の
番組詳細から予約を作成できるようにする。対象は地デジの
イベント指定予約の一覧・作成・削除のみ。

### 10.1 実測 (2026-12-06、実機 SB-TV06-WRIP)

- サービスは `urn:schemas-pixela.jp:service:X_ScheduledRecording:1`、
  コントロール URL は `/upnp/control/X_ScheduledRecording`、
  SCPD は `/X_ScheduledRecording.xml`。SCPD には 8 つの
  アクションがある。
- **ペアリングは不要**。読み取り・作成・削除のすべてが
  素の SOAP で通る (ライブ視聴の atDRM セッションとは
  無関係)。
- 動作するアクション:
  - `X_BrowseRecordSchedules` (Filter / StartingIndex /
    RequestedCount / SortCriteria → Result /
    NumberReturned / TotalMatches / UpdateID)
  - `X_CreateRecordSchedule` (Elements →
    RecordScheduleID / Result / UpdateID)
  - `X_DeleteRecordSchedule` (RecordScheduleID)
  - `X_GetRecordState` (→ RecordState。待機中は
    `READY` のみが返り、BroadcastWave / ServiceId は
    返らない)
- SCPD にあるがファームが実装していないアクション
  (HTTP 500 `Invalid Action`):
  `X_EnableRecordSchedule`、`X_DisableRecordSchedule`、
  `X_GetRecordScheduleConflicts`。有効 / 無効の切り替えと
  競合チェックは使わない。
- 一覧の Result は `<scheduleList>` をルートに `<item>`
  が並ぶ。作成の Result はルートが `<srs>` で、`<item>`
  の形は同じ。item の項目:
  - `id` 属性 (`0x00000001` 形式。作成時に機器が採番)
  - title / label / class (`epg` = イベント指定)
  - desiredPriority (`default`) / desiredRecordQuality
    (`AVC-HI-RES`)
  - scheduledEventID / scheduledNetworkID /
    scheduledTransportStreamID / scheduledServiceID
    (いずれも `0x....` 形式)
  - `arib:objectType` (`tb`)
  - scheduledStartDateTime (時刻帯なしの ISO 形式 =
    JST の壁時計)、scheduledDuration (秒。EPG の
    durationSec と同じ値が往復する)
  - totalDesiredRecordCount / timeMigration (1 =
    番組の時刻変更に追随)
  - scheduleState (`idle` 等) / currentRecordCount /
    failRecordCount / failRecordState
  - repeatDayOfTheWeek (単発の実測値は `0x00000001`。
    ビットの意味は未実測)
- 作成の Elements はルート `<recordScheduleParts>` に
  上記の書き込み可能項目 (id と状態系を除く) を置く形で、
  実在イベント (日テレ ev 0x2d7e) に対してそのまま
  受け付けられた。作成 → 一覧 → 削除の往復を実測済み。

### 10.2 設計

- モデルは `PixelaRecordSchedule`
  (`lib/core/models/pixela_schedule.dart`)。開始時刻は
  JST 壁時計のテキストから真の時刻に変換して持つ。
  XML の解析と Elements の生成は
  `lib/core/atdrm/record_schedule.dart` に置く
  (EPG データベースと同じく機器方言の層)。
- サービスは `PixelaScheduleService`
  (`lib/core/services/pixela_schedules.dart`)。
  SoapTransport で素の SOAP を送る (ペアリングなし)。
  一覧は TotalMatches までページングする。
- 作成は番組表のイベントから行う。Elements の項目は
  実測した形に固定する: class は `epg`、画質は
  `AVC-HI-RES`、desiredPriority は `default`、
  totalDesiredRecordCount は 1、timeMigration は 1、
  repeatDayOfTheWeek は単発の実測値 `0x00000001`。
  タイトルは番組表の表示タイトルを使う (公式アプリの
  実測 item も番組名そのものだった)。
- 予約タブ: PIXELA 選択時は `PixelaSchedulesScreen`
  (開始順の一覧、更新ボタン、タップで詳細、詳細から
  削除を確認ダイアログ付きで行う)。チャンネル名は
  ライブカタログの (networkId, transportStreamId,
  serviceId) で引く。
- 番組詳細: 終了していない番組に「予約する」を出す。
  (networkId, transportStreamId, serviceId, eventId,
  開始時刻) が一致する予約があれば「予約済み」と
  「予約を取り消す」を出す。作成・取り消しの後は
  予約一覧プロバイダを無効化する。
- 繰り返し予約と手動 (時刻指定) 予約は、一覧では
  そのまま表示するが、作成と編集はしない (繰り返し
  ビットの意味と manual クラスの形が未実測のため)。
  既存予約の編集もしない (削除 + 再作成で代替)。
- 対象外: 有効 / 無効、競合チェック、録画一覧・
  録画再生 (後続フェーズ)、BS/CS (EPG と同じく
  地デジのみ)。

## 11. 番組表の予約済み表示と録画済み (Phase 8)

### 11.1 実測の前提

- 録画一覧は ContentDirectory の Browse で得られる
  (ペアリングなし、2026-12-06 に tunerctl で実測)。
  ルート (ObjectID `0`) の子コンテナのうち、タイトルに
  「録画」を含むものが録画コンテナ (実測の ID は `20`、
  タイトル「録画番組」)。見つからなければ `20` を使う。
- 録画アイテムが持つのは DIDL の範囲: dc:title、
  dc:date、upnp:genre、チャンネル名の要素、
  dc:description、res (duration / size 属性つき)。
  tunerctl の recordings 表示で確認したのはこの範囲
  まで。
- 録画の再生と削除は未実測 (再生はペアリングと
  AT ヘッダつき GET が要るはずだが録画向けの形は
  未確認、削除の手段も未確認)。このフェーズは
  一覧と詳細の表示のみで、再生・削除の操作は
  置かない。

### 11.2 設計

- 番組表グリッドの予約済み表示: グリッドも
  `pixelaSchedulesProvider` を購読し、予約済みの
  番組タイルに nasne 番組表と同じ印を重ねる
  (lib/ui/epg_reserved.dart の装飾と、視聴者の
  スタイル設定 `epgReservedStyleProvider` を共用)。
  照合は `PixelaRecordSchedule.matchesEvent`
  (networkId / transportStreamId / serviceId /
  eventId / 開始時刻) を基本とし、イベント ID を
  持たない予約は (service、開始時刻) で照合する。
  予約一覧の取得に失敗しても番組表は表示する
  (印が付かないだけ)。
- モデルは `PixelaRecording`
  (lib/core/models/pixela_recording.dart)。
  DIDL アイテムからの変換は `parseDidl` の
  `DidlItem` を使う。res の `size` 属性は
  `TitleRes.size` を追加して読む (nasne 側の
  DIDL でも同じ属性がある)。
- サービスは `PixelaRecordingService`
  (lib/core/services/pixela_recordings.dart)。
  ライブカタログと同じくディスカバリで
  ContentDirectory の control URL を引き、録画
  コンテナを特定して TotalMatches までページング
  する。並びは録画日時 (dc:date) の新しい順。
- 録画済みタブ: PIXELA 選択時は
  `PixelaTitlesScreen` (一覧、更新ボタン、タップで
  詳細)。詳細はタイトル、チャンネル、録画日時、
  長さ、サイズ、ジャンル、説明の表示のみ。
- 対象外: 録画再生、録画の削除、BS/CS の録画
  (コンテナが地デジと同じ場所にあるか未確認の
  ため、録画コンテナの子はそのまま全部出す)。

## 12. PIX-BR310W 対応 (Phase 9)

### 12.1 実測 (2026-12-06、実機 PIX-BR310W)

- PIX-BR310W (ファームウェア 1.0.1 r2) は
  SB-TV06-WRIP と同じ 4 サービスを持ち、ステータス
  取得と Browse がペアリングなしで通る (tunerctl で
  実測)。発見・登録・ペアリングの経路は §2〜§3 の
  まま使える見込み。
- ただし ContentDirectory の DIDL が整形式 XML で
  ない: res の protocolInfo 属性値の中に生の二重
  引用符が入る (`CONTENTFORMAT="video/..."`) ため、
  厳密な XML パーサは文書全体を弾く。tunerctl は
  正規表現フォールバックで対応した (23a52e1)。
- チャンネルアイテムは res を複数持ち、DTCP 用と
  atDRM 用 (protocolInfo に `video/X-atd1`) が並ぶ。
  再生に使うのは atDRM 用であり、先頭の res を
  無条件に採ると DTCP 用を掴む (tunerctl の実測で
  X-atd1 優先に変更済み)。

### 12.2 設計

- `parseDidl` にフォールバックを追加する: 厳密な
  パースが失敗したら、正規表現で container / item を
  拾う予備パーサに切り替える (tunerctl と同じ方針)。
  予備パーサも同じ DidlDocument を返すので、利用側
  (ライブカタログ、録画一覧) は無変更。属性値の
  切り出しは素朴な正規表現のため、壊れた属性
  (protocolInfo) は途中で切れることがあるが、
  `X-atd1` の判定と URL・duration・size の読みには
  足りる (実機 DIDL で確認した範囲)。
- res の優先: `TitleRes` のリストに atDRM 用 res
  (protocolInfo に `X-atd1` を含むもの) を引く
  ゲッタを追加し、PIXELA のライブカタログは
  atDRM 用を先頭に並べ替えてから LiveChannel に
  変換する (既存の originalRes 選択がそのまま
  atDRM 用に当たる)。録画の変換でも長さ・サイズは
  atDRM 用 (無ければ先頭) から採る。
- 対象外: なし。310W 実機でのペアリングと再生は
  §12.3 で確認済み。予約・番組表は SB-TV06 と同じ
  経路で、DIDL を使わないため変更なし。

### 12.3 再生の実測 (2026-12-06、実機 310W)

310W の再生は実機で確認できた。診断ログでは、
ペアリング成立、トランスコード読み
(1280x720 / 6000,6000,5500,5000)、チューニング
(tb 557 MHz)、ロック (C/N 21.0)、ストリーム GET の
ステータス 200、AT ヘッダ検証 OK (ローテーション
周期 0)、復号した TS の同期が全パケット一致、
PMT パッチ適用、音声 (AAC) と字幕 (ARIB) の
トラック出現まで進んだ。リクエストは X-atd1 の
res (.at1) に対して行われた。

同日の初回は、ステータス 200 のあと AT ヘッダの
検証で「先頭が TS 同期バイト 0x47 でない」ため
失敗した。ヘッダの先頭 12 バイトは暗号化されない
設計で、鍵は 13 バイト目以降にしか効かないため、
当時はボディの形の違いを疑ったが、同じパーサの
まま再試行して成功したので、310W のボディの形は
SB-TV06 と同じで、初回の失敗は一時的なもの
だった (チューニング直後でストリームが安定して
いなかった等、原因は特定していない)。切り分けの
ため入れた、ヘッダ検証失敗時に未暗号化の先頭
12 バイトを診断ログに残す記録はそのまま残す
(段階・コード・バイト数の範囲内の情報)。

## 13. 録画再生

### 13.1 実測 (2026-12-06、実機 310W)

- 310W にストレージを接続すると録画が現れる
  (録画1件、
  id 200000000001)。res は
  http://192.0.2.62:50125/rec.0001.at1 で、
  ライブと同じ :50125 の .at1 形式。
- 未ペアリングの GET は 405 Method Not Allowed。
  ライブと同じセッションの門番で、録画固有の
  機器側の壁は確認できなかった。
- ライブ再生は両機種で確認済み (§5、§12.3)。
  録画の AT ストリームそのものは、ペアリング済み
  GET で初めて取得できるため未取得。

### 13.2 設計

- エンジン: `PixelaPlaybackEngine` に
  `startRecordingPlayback(PixelaRecording)` を
  追加する。資格情報の確認、機器の発見、
  ペアリング、503 のときの再ペアリングと
  1 回だけの再試行は、ライブと共通の開始手順を
  使う。チューニングとロック確認は無い。
- ターゲット: res のパスに、ライブと同じ
  接尾辞 (&resolution=…&videoBitrate=…&
  dualMono=LL&deliverymode=inside) を付ける。
  トランスコード設定の読みもライブと同じ。
  公式クライアントの AT 層はストリーム開始時に
  この形で URL を組み立てる (ライブで実証済み)。
- res の選択: atDRM 用 res (protocolInfo に
  `X-atd1` を含むもの、§12)。無い録画は再生
  できず、詳細画面に再生ボタンを出さない。
- プレイヤー: ライブではない (live: false)。
  プロキシは前方専用のため、シークは v1 では
  未対応とし、先頭からの再生のみとする。
- 詳細画面: 登録済みデバイスの登録情報を
  受け取り、再生ボタンからプレイヤーを開く
  (ライブ詳細と同じ開始手順)。
- 対象外: 録画の削除 (引き続き未実装)。

### 13.3 実測確認 (2026-12-06、実機 310W)

§13.2 の設計のまま、310W の録画 (
§13.1 の id 200000000001) を詳細画面の再生
ボタンから再生できた。ターゲット構成 (rec パス
＋ライブと同じ接尾辞) とペアリング済みセッション
で、機器は AT ストリームを返した。シーク未対応
(v1) は設計どおり。

## 14. 録画削除

### 14.1 実測 (2026-12-06、実機 310W)

- ContentDirectory の DestroyObject はペアリング
  なしで効く。存在しない ID への呼び出しは
  UPnPError「No such object」を返し、未実装の
  アクション (Invalid Action) とは区別できた。
- 実在の録画 (id 200000000001) を
  DestroyObject で削除でき、録画一覧は 0 件に
  戻った (tunerctl で確認)。

### 14.2 設計

- サービス: `PixelaRecordingService` に
  `deleteRecording(id)` を追加する。
  ContentDirectory の control URL 解決は一覧と
  共通化し、DestroyObject に ObjectID を渡す。
- 画面: 録画の詳細に削除ボタンを置く。確認
  ダイアログ (予約削除と同じ作法) を出し、
  成功したら一覧を再取得して詳細を閉じる。
  失敗したらエラーメッセージを表示して
  詳細に留まる。

## 15. 登録なし機種 (FMV-NTV1)

### 15.1 実測 (2026-12-08、実機 FMV-NTV1 / PIX-DT274-FW0)

- SCPD (42 アクション) に X_RegistClientID /
  X_VerifyClientID / X_DeleteClientID が無い。
  X_RegistClientID を送ると UPnPError 401
  (Invalid Action) で fault する。
- 公式クライアント (StationTV for
  ネットワークテレビチューナー) は登録系の
  呼び出しを持たず、ペアリングラウンド
  (X_RequestPairing → X_AuthenticatePairing)
  だけで視聴する。実機はラウンド単独を受け付ける。
- ControlInfo 系アクション (X_SetControlInfo 等)
  はペアリングと無関係で、本対応では使わない。

### 15.2 設計

- fullPairing: X_RegistClientID が UPnP 401
  (Invalid Action) で fault したら登録なし機種と
  みなし、X_VerifyClientID を飛ばしてラウンドへ
  進む。登録していないので、失敗時の
  X_DeleteClientID 後始末もしない。その他の
  fault は従来どおりエラーにする。
- state: X_VerifyClientID が 401 で fault したら、
  セッションがあればペアリング済みとみなす。
  この機種では登録の確認手段がなく、成否は
  視聴時の回復ラダーが決める。

### 15.3 実機検証 (2026-12-08)

main (d2b16b4) の Windows ビルドで、FMV-NTV1 の
地デジライブ視聴ができた。登録なしのラウンド
直行で進み、AT ストリームが返った。

## 16. ライブ一覧の空状態に再読み込み (Phase 13)

### 16.1 実測 (2026-12-08、POE-BR100-YB1)

POE-BR100-YB1 (Chidezi Tuner) を手動登録した直後、
チャンネルスキャン前 (および実行中) にライブ視聴を
開くと 0 件が返り、その結果が provider に保持されて、
スキャン完了後も「視聴可能なチャンネルがありません」
のままになった。アプリの再起動で 11 件表示された。
デバイス側の DIDL をアプリのパーサーで読むと 11 件
すべて取り出せることをテストで確認済みで、原因は
パーサーではなく、成功した 0 件結果の保持だった。
AppBar の更新ボタンは従来からあるが、空状態そのもの
には再取得の手段がなかった。

### 16.2 設計

- 共通部品 EmptyView を lib/ui/widgets.dart に追加
  (ErrorView と同じ体裁、メッセージ + 任意の
  再読み込みボタン)。
- PIXELA ライブ一覧 (PixelaLiveBody) と nasne
  ライブ一覧 (_LiveList) の空状態を EmptyView にし、
  再読み込みで各 provider を invalidate する。
- 画面入場時の自動再取得は採らない。provider は
  詳細画面とザッピングも読んでおり、入場ごとの
  再取得は無駄な Browse を増やす。再取得は利用者の
  明示操作に限る。
- 他の一覧 (録画・予約・番組表) の空状態は今回
  対象外。AppBar の更新は従来どおり使える。

## 17. ストリームのキープアライブ (Phase 14)

### 17.1 実測 (2026-12-08、POE-BR100-YB1)

HomeBrew のライブ再生が約 1 分で止まる問題を切り分けた。
X_ExchangeInfo を送らないストリームは、開始から
60.6 秒で機器側から TCP を切断された (受信 56 MB、
C/N 27.0 でロック安定)。20 秒間隔で X_ExchangeInfo を
送ると 180 秒 (計測上限) まで生き残り、交換は 8 回
すべて成功した。機器は相互認証のないセッションを
約 60 秒で破棄する。

相互認証 (X_ExchangeInfo) の形式は、公式クライアントの
実装と実機応答で確認した:

- カウンタはストリームヘッダー [40:44] の BE32 を種に、
  交換ごとに +1 する。
- D = MD5(BE32(ctr) ‖ X ‖ P)。X は初回がヘッダーの
  ベース鍵 [24:40]、以降は前回応答の Rdev。
- ClientInformation は小文字 hex(D ‖ Rm) (ダイジェストが
  先、Rm は毎回新しい 16 バイト乱数)。
- ServerInformation は hex(Ddev ‖ Rdev) で、
  Ddev = MD5(BE32(ctr) ‖ Rm ‖ P) を検証する。
- 公式クライアントの送信間隔は 20 秒 (初回は開始から
  約 20 秒)。失敗時は同じ ClientInformation を次の
  周期に再送し、成功した時点で破棄する。

### 17.2 設計

- lib/core/atdrm/mutual_auth.dart に相互認証の状態機械
  AtdrmMutualAuth を置く。P・ベース鍵・カウンタ種から
  ClientInformation を組み立て、ServerInformation を
  検証して次の X へ引き継ぐ。乱数は既存の
  secureRandomBytes を使う。
- AtdrmKeepalive が 20 秒周期で交換を駆動する。交換の
  実体は関数として注入し、エンジン側で
  PixelaTunerControl.exchangeInfo (X_ExchangeInfo) に
  結線する。失敗 (SOAP エラー、応答欠落、ダイジェスト
  不一致) は同じ ClientInformation を次周期に再送し、
  再生側へ例外は出さない。診断ログには段階と結果だけを
  残す (値は出さない)。
- AtdrmProxy は解析したヘッダー情報 (AtdrmHeaderInfo)
  を公開する。PixelaStreamConnector は再生セッションと
  ヘッダー情報を併せて返し、エンジンはストリーム開始
  後にキープアライブを開始して、PlaybackSession の
  stop() で一緒に止める。ライブ・録画の両経路
  (§5 / §13、_start 配下) に適用する。
- 間隔は 20 秒固定 (実測どおり)。切断後の再接続は
  既存の 503 リカバリーラダーのままで、キープアライブ
  側では扱わない。

## 18. PIXELA のサブネット走査 (Phase 15)

### 18.1 問題

PIXELA 検索は SSDP 一本だった (§2.1)。`SsdpTransport` は
any-address に bind した単一ソケットから M-SEARCH を送る
実装で、送出 NIC は OS のルーティング (メトリクス) 任せに
なる。複数 NIC 環境では仮想 NIC (Hyper-V / VMware / WSL 等)
や VPN 側が優先されると M-SEARCH が実 LAN に届かず、検索が
空振りする。dart:io の RawDatagramSocket には送出
インターフェースの指定口がないため、SSDP 側では直せない。

nasne 側は同じ弱さへの保険としてサブネット走査
(SubnetScanDiscoveryService、計画 16.3) が併走しているが、
探針が nasne WebAPI のため PIXELA には使えなかった。
POE-BR100-YB1 がアプリの SSDP 検索で見つからず手動登録で
見えた件 (2026-12-08) は、この形と一致する (当時は複数 NIC
起因かどうかの切り分けはしていない)。

### 18.2 設計

nasne 側の形にそのまま合わせる。

- `PixelaDiscoveryService` インターフェース
  (discoverPixela + describe) を新設し、SSDP 実装
  (SsdpDiscoveryService) と走査実装を同じ境界の後ろに置く。
- `PixelaSubnetScanDiscoveryService`: 自機の全インターフェース
  のプライベート IPv4 から /24 を導出 (localSubnetBases を
  流用) し、各ホストの `http://<host>:49152/description.xml`
  (手動登録で実測済みの経路) を取得、パースした description
  の X_AirTunerControl 有無で識別する。安い事前探針は置か
  ない (description 取得が探針と識別を兼ねる。49152 は家庭
  LAN では静かなポートで、実害はない)。
- 走査の打ち切り・並列度・タイムアウトは nasne 側と同一
  (最初に機器が見つかったサブネットで止まる、64 並列、
  probe 800 ms、/24 1 面あたり最大約 3.2 秒)。
- `CompositePixelaDiscoveryService` が SSDP と走査の両方を
  常時走らせ、host で重複を除いてマージする (nasne 側の
  CompositeDiscoveryService と同じ判断: フォールバック式に
  すると SSDP 無応答の機器を構造的に取りこぼす)。
  providers.dart の pixelaDiscoveryServiceProvider が
  組み立て箇所。設定画面の呼び出し (discoverPixela /
  describe) は不変。

### 18.3 検証状態

- 単体テスト (test/pixela_discovery_scan_test.dart):
  走査の識別 (PIXELA fixture のみ採用、nasne description と
  非 description 応答を除外)、サブネット打ち切り、空振り、
  describe の委譲、Composite のマージと重複除去。
- 全スイート: 追加分 7 件を含む 1119 件が通過。ただし
  pixela_live_test のキープアライブ実時間テスト (25 ms 間隔
  の交換回数を数える) が全スイート実行時に 1 件落ちる。
  未変更の main (89f0d6a) でも同一条件で同じテストが落ち、
  単体実行では通過するため、本変更とは無関係の環境負荷に
  よるタイミングフレークと判断した (2026-12-10)。
- 実機検証は未実施。複数 NIC の Windows 機で、SSDP で
  見つからなかったチューナーが検索で見つかることを確認
  するのが残作業。
