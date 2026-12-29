# REGZA 予約対応 設計書

状態: 設計確定 (2026-12-24、オーナー決定 §3)。
Phase 1・2 を同日実装した (ブランチ feature/regza-reservation、
ビルド 56。55 は main 側の PIXELA EPG 修正が使ったため
繰り上げた)。実機検証は未実施 (§6 の手順でこれから)。
実装は PIXELA の前例 (専用サービス + 専用画面) に倣った:
サービスは lib/core/services/regza_navi_schedules.dart、
画面は lib/ui/regza_schedules_screen.dart で、予約タブの
出し分けは manufacturer ゲート (§3-4) で行う。書き込みは
サービス内部で必ず初期化 (編集通知) を直前に踏む
(検証済みスクリプトと同じ順序)。
対象: 汎用 DTCP-IP 機器として登録済みの機器のうち、
description の manufacturer が TOSHIBA のもの (REGZA 系)。
その公式 Web UI「ネットdeナビ」の HTTP API を使い、
録画予約の一覧・作成・削除を torne mobile HB から行う。
実機検証の土台は REGZA DBR-T1007 (自宅 LAN 内、DHCP) で、
通信仕様は 2026-12-23 に同機で実測した ( §1)。
本書の値・手順はすべて実測ベースで、未実測のものは
「未確定事項」 (§5) に明記する。

## 0. 前提と原則

- REGZA は汎用 DTCP-IP 機器として登録・ライブ視聴まで
  実装済み (docs/generic-dtcp-live-design.md、main にマージ済み)。
  本対応はその登録レコード (manufacturer / modelName / host /
  descriptionUrl を保持) に予約機能を足すもので、
  ライブ側の実装・画面には手を入れない。
- 予約の実体は UPnP ではない。DBR-T1007 の UPnP
  X_ScheduledRecordingExt は JLabs SPEC-020 の LAN 録画
  (外部 STB 連携) 専用で、本体内蔵チューナーの予約は
  一覧に出ず作成もできない (2026-12-23 実測で確定。
  Sony BDZ/nasne の XSRS とは別実装で、一般化しない)。
  内蔵チューナー予約に届くのは公式 Web UI
  「ネットdeナビ」の PHP API のみ。
- 資格情報は機器ごとのネットdeナビ ユーザー名/パスワードを
  設定画面から利用者が入力し、OS の保管庫
  (iOS Keychain / Android Keystore) のみに保存する
  (AGENTS.md §5、PIXELA 資格情報と同じ作法)。
  アプリに資格情報を同梱しない。
- 実装範囲は実機で実測できたものだけ (AGENTS.md §6)。
  ただし対象機種の判定は manufacturer のみで行い (§3-1)、
  未実測の TOSHIBA 機では通信が成立しない場合に
  穏当に失敗を伝える作りにする。

## 1. 実測 (DBR-T1007、2026-12-23)

機器: REGZA DBR-T1007 (自宅 LAN 内、IP は DHCP で変動しうる)。
Web UI は lighttpd、認証は HTTP Digest (realm "DBR-T1007")。
Ajax 呼び出しは `X-Requested-With: XMLHttpRequest` と
Referer を伴う。PHPSESSID は当方クライアントには発行されず、
Digest 認証のみで全呼び出しが成立した (実測)。

### 1.1 エンドポイント (いずれも /torunavi/ 配下)

- `LoadReserveList.php` (GET): 予約一覧 JSON。
  `NETdeNAVI.torunaviInfo[]` の各要素は id / exec / option /
  eventname / network (0=地上、1=BS、2=CS) / ch
  (チャンネル番号文字列) / repeat (曜日ビットマスク:
  日1 月2 火4 水8 木16 金32 土64) / datetime (Unix 秒) /
  duration (秒) / conflictstart / conflictend / recording。
- `LoadChannelList.php` (GET): チャンネル一覧 JSON。
  ネットワーク別の配列で、各局は channelNr / channelName /
  networkId / serviceId を持つ。地上は局名あり
  (051=テレビ朝日、041=日テレ１ 等)。**BS/CS は
  channelName が空** (実測)。
- `LoadDialogInitializationData.php` (GET、`schId` パラメータ。
  新規は 0、既存はその id): ダイアログ初期化。
  応答は selectionInfo のみ: day_select (繰り返しプリセット。
  62=月～金、126=月～土、124=火～土、127=毎日 を含む) と
  disc_select (ドライブ一覧と folder_id / フォルダ名)。
  予約データや開始時刻の下書きは含まれない (実ファイルで確認)。
- `DoReserve.php` (POST、フォーム `reserveInfo[...]`)。
  作成は id 空。応答 JSON は result / reason / schid。
- `DeleteReserve.php` (POST、同形式で id 入り)。
  応答 JSON は result / reason。

reserveInfo のフィールドは UI の実通信から確定:
id / exec / option / eventname / network / chnum / branchnum /
branchexists / ch / repeat / datetime / duration /
conflictstart / conflictend / drive_id / folder_id / recmode /
mochidashi / video_es / audio_es / data_es / recording。
option のビットは torunavi.js の読みから 0x01=日時指定、
0x10=おまかせ自動録画。実測した既存予約はすべて option=2。

### 1.2 編集通知 (必須の前手順)

DoReserve / DeleteReserve は、先に同一セッションで
LoadDialogInitializationData を呼んでおかないと
`result 24 / reason "ERR_EXCLUSIVE"` で拒否される (実測:
初期化なしで 3 回失敗、追加後に成功)。
torunavi.js のコメントによれば、この PHP がレコーダへ
「録画予約編集通知」を送る。公式 UI は予約ダイアログを
開くたびにこれを呼ぶ (新規は schId=0、編集・削除は対象 id)。
解放の明示呼び出しは JS 内に無い (タイムアウトは未測定、§5)。

### 1.3 往復の実走 (2026-12-23)

参照実装 (Python の検証用スクリプト regza_navi_list.py /
regza_navi_reserve.py / regza_navi_delete.py) を実機と
同一 LAN 上の PC から実行し、次をすべて確認した:

- 一覧取得: 本体予約 2 件 (毎週水 21:00 テレビ朝日、
  毎週土 18:00 日テレ１) が公式 UI の表示と一致。
  局名は LoadChannelList との突き合わせで解決。
- 作成: 捨て予約 2 件 (schid 53020 / 53021) が result 0 で成立。
- 削除: 上記 2 件とも result 0 で削除でき、機器は元の
  2 件に戻った。

### 1.4 時刻のスナップ (実測、原因は未確定)

手動 (日時指定) 作成は、送った datetime / duration の
通りに保存されなかった:

- 指定 2026-12-24 04:00 / 300 秒 → 保存 05:00 / 1800 秒
- 指定 2026-12-24 06:15 / 900 秒 → 保存 06:00 / 1800 秒

いずれも :00–:30 の 30 分枠に寄った。一方、既存予約
(公式 UI や本体で作られたもの) は値が正確に保持されている。
有力な推測 (未確定): レコーダが EPG の番組枠に寄せており、
指定時刻に番組が無い (放送休止等) 場合は次の番組に寄せる。
確定には /epg/ の番組データとの突き合わせが要る (§5)。
なお DoReserve の result 3–9 は「警告つき成功」
(番組が見つからず日時指定として登録、重複、持ち出し上限等。
torunavi.js のコメントから)。

## 2. 既存実装との関係

- 予約の抽象は既存の予約インターフェース
  (lib/core/services/interfaces.dart) があり、PIXELA は
  pixela_schedules.dart が X_ScheduledRecording (SOAP) で
  実装している。REGZA は同じ差し込み口にネットdeナビ版を
  足し、画面は既存の予約一覧をそのまま使う。
- 機器の出し分けは登録レコードの manufacturer で行う。
  汎用 DTCP-IP 機器の設定タイルに、TOSHIBA のときだけ
  ネットdeナビ資格情報の入力欄を出す。

## 3. 決定事項 (2026-12-24、オーナー)

1. 対象機種: manufacturer が TOSHIBA であれば対象とする
   (実測済みの DBR-T1007 に限定しない)。
2. v1 の機能: 予約の一覧・作成・削除。編集と exec 切替
   (実行/スキップ) は v2 送り (形式が未確認のため)。
3. 対象は地上のみ。BS/CS は番組表 (§4 Phase 3) と一緒に。
4. ゲート条件: 登録レコードの manufacturer が TOSHIBA の
   ときだけ予約機能 (タブ・導線) を出す。
5. 編集セッション: 公式 UI と同じく、予約ダイアログを
   開いたら LoadDialogInitializationData を叩く。
   ERR_EXCLUSIVE が返ったら「他の機器で編集中です」と
   表示して終了する。
6. スナップの見せ方: 作成後に一覧を読み直し、実際に
   保存された時刻を表示する。指定と異なる場合はその旨を
   一行出す (原因が確定するまでは「機器側で調整されました」
   以上の表現はしない)。
7. 資格情報: 機器ごとに設定画面から入力し、
   Keychain / Keystore に保存する (§0)。
8. コードの置き場: `lib/core/services/regza_navi_schedules.dart`
   を新設し、既存の予約インターフェース越しに組み立てる。

## 4. 実装計画

- Phase 1: 資格情報の保存 (設定タイル + 保管庫) と
  ネットdeナビ クライアント (Digest 認証、一覧・チャンネル
  取得)。予約一覧を既存画面で表示する。
- Phase 2: 作成・削除。初期化 (編集通知) → 送信 →
  一覧読み直しの順序を守る。作成フォームは日時指定のみで、
  フォルダ (folder_id) と繰り返し (day_select のプリセット)
  を初期化応答から出す。
- Phase 3 (後段): 番組表。/epg/ の API を実測してから
  設計を足す。番組からの予約 (torunavi.js に id="EPG" の
  分岐あり) と BS/CS の局名解決はここで扱う。
  → 2026-12-29 実測・v1 実装済み (§7)。v1 は閲覧のみ
  (一覧 + 番組詳細)、地上のみ、番組からの予約は含まない。
- v2 候補: 予約の編集と exec 切替
  (LoadReserveDetailData.php の形式を実測してから)。

## 5. 未確定事項

- 時刻スナップ (§1.4) の原因。/epg/ の番組データとの
  突き合わせで確定させる。
- 編集セッションのタイムアウト長。アプリや UI が掴んだ後、
  他のクライアントがどれだけ締め出されるか未測定。
- LoadReserveDetailData.php のリクエスト/応答形式
  (編集・exec 切替に必要)。
- /epg/ 側のエンドポイントと番組データ形式
  (2026-12-29 capture 済み、§7)。
- BS/CS の局名の出所 (番組表側にある見込み)。
- DBR-T1007 以外の TOSHIBA 機 (TV の REGZA 等) が同じ
  ネットdeナビ API を持つか。判定は manufacturer のみで
  行うため、非互換機では一覧取得の失敗として現れる想定。
- manufacturer 文字列の実物。登録レコードに保存された値を
  実機で確認する (想定は "TOSHIBA")。

## 6. 検証計画

- Windows ビルド (build-tmhb.bat) で実機確認する。
- 一覧: アプリ表示が公式 UI (ネットdeナビ) と一致すること。
- 作成・削除: 捨て予約の往復 (作成 → 一覧に実時刻で出現 →
  削除 → 元に戻る)。スナップが起きた場合は表示が
  保存値と一致すること。
- ERR_EXCLUSIVE: 公式 UI で予約ダイアログを開いた状態で
  アプリから作成し、締め出し表示になること。
- バージョンは実機で成立確認できるまで上げない
  (AGENTS.md §3)。

## 7. 番組表 (/epg/) の実測と v1 実装 (2026-12-29)

DBR-T1007 実機で公式 UI の /epg/ を capture して実測した
(参照スクリプト regza_epg_probe.py / regza_epg_fetch*.py、
ローカル保管)。いずれも Digest 認証つき POST、応答は
/torunavi/ と同じ {"NETdeNAVI": ...} ラッパ。result は
/torunavi/ の数値コードと違い真偽値で、false のとき
reason 文字列が付く。

取得手順 (公式ページの初回表示と同一):

0. **PHP セッションが前提** (2026-12-29 実測で確定)。
   GetDeviceSettingInfo.php の応答に
   `Set-Cookie: PHPSESSID=...; path=/` があり、その
   Cookie を返さない GetEpgSetting は
   {"result":false,"reason":"error-localparam"} を返す。
   CookieJar 無しのクライアントで再現し、Cookie を
   保持すれば通ることを確認した。アプリ側は DigestHttp
   がインスタンス単位で Cookie を保持・再送する
   (1 インスタンス = 1 セッションとして多段呼び出しで
   共有する)。/torunavi/ 側は Cookie 無しでも動くことが
   2026-12-23 に確認できているが、同じ仕組みで損は
   しない。
1. `POST /epg/GetDeviceSettingInfo.php` (パラメータ無し)
   → {"result":true}。これを踏まないと次の
   GetEpgSetting が channel を含まない応答を返す
   (実測で確認した前提条件)。
2. `POST /epg/GetEpgSetting.php` — form は
   i_network / i_area_code / i_ch_select / i_date。
   初回は全部空で、機器の既定に解決される。応答
   (param_in) は network ("地上")、area_code
   ("Y100000018" 形式)、area_receive、start_time、
   duration (分、実測 240)、date_num、channel_num、
   channel[] (channel_id "G7FE00400" 形式 / channel_no
   "011" / channel_name 全角表記)、reserve[] (窓内の
   予約番組: id / channel_no / title / start_time
   (Unix 秒) / duration (秒) / rsv_flag)。
3. `POST /epg/GetEpgOutput.php` — form は i_param に
   param_in 全体を角括弧形式 (jQuery.param 形式) で
   入れる。公式 JS の RunEpg は channel_origin (元の
   channel_id 配列) を追加してから送る。応答は
   top_network / top_start_time (UTC ISO) / top_duration /
   top_channel_num / epg[]。epg[] の要素は channelCode /
   sourceId / letter (局名) / programs[]。番組は
   title / sTitle / eTitle / genre (文字列) / genreId /
   from・to (UTC ISO) / duration (分) / programId /
   rsv_flag / rsv_id。
4. 番組詳細は `POST /epg/GetEpgDetail.php` — i_param に
   {program_id, area_code, channel_code}。応答に
   description (説明文全文)、category、genre、
   channelName、displayNumber 等。呼び出しの前にも
   GetDeviceSettingInfo を踏む (公式 UI の手順どおり)。

窓と日付:

- 窓は duration 分 (実測 240 分 = 4 時間)。
  i_date に ISO (UTC) を渡すと、その時刻を開始とする
  窓に移る (実測: 翌日 00:00 JST 相当を渡して
  start_time が一致)。
- チャンネルは setting 側に全 12 局あるが、output が
  返すのは先頭 8 局のみ (実測)。i_ch_select の指定、
  i_network の明示、param_in の channel 配列の絞り込み
  (→ 空応答)、並べ替え、channel_origin の有無、の
  いずれでも残り 4 局 (TOKYO MX / J:COM 2局 / 放送大学)
  は返らなかった。公式 UI もチャンネル指定は
  「全表示固定 (未サポート)」と JS に明記されており、
  同じ 8 局しか表示しない。機器側の固定動作として
  受け入れ、v1 は返ってきた局だけを表示する。

v1 実装:

- `lib/core/models/regza_epg.dart`: RegzaEpgChannel /
  RegzaEpgProgram / RegzaEpgChannelGuide / RegzaEpgGuide /
  RegzaEpgDetail とパーサ。
- `lib/core/services/regza_navi_epg.dart`:
  RegzaNaviEpgService (fetchGuide / fetchDetail)。
  診断ログは DiagCategory.regzaEpg (設定で個別
  オン・オフ可、デフォルトオン)。
- `lib/ui/regza_epg_screen.dart`: 番組表タブの REGZA
  分岐。4 時間窓の前後移動と「現在」ボタン、番組
  タップで詳細ダイアログ (説明文)。当初は局ごとの
  リスト表示だったが、オーナーの指示で nasne の番組表
  と同じグリッドデザインに作り替えた (2026-12-29、
  ビルド 86): 局カラム + 時刻ルーラー + ジャンル色の
  タイル (基準寸法は epg_zoom.dart と同じ 2.4 px/分・
  172 px 列、予約済みは赤枠、現在時刻ライン)。nasne
  側のグリッド widget は 8 日分ガイド + ロゴ + nasne
  予約前提のため再利用せず、同じデザインの別実装。
  ピンチズームと日タブは持ち込んでいない。
- 実測の型の注意: output の top_duration は文字列
  ("240") で来る。他の数値 (番組 duration 等) は
  JSON 数値。パーサは両方を受ける。
- genreId の先頭桁は ARIB ジャンル level-1 と一致する
  (実測ペア: 8020000 = 自然・動物・環境 → 8、
  4000000 = 国内ロック・ポップス → 4)。タイル色は
  この読みで付けている。桁の残りの符号化は未確認
  (推定と明記)。
- 対象は地上のみ (i_network は空 = 機器既定)。
  BS/CS は setting の i_network に "BS"/"CS" を渡す形が
  JS から読めるが未実測なので含まない。番組からの
  予約作成も v1 に含まない (詳細ダイアログは閲覧のみ)。
- 実機検証は未実施 (Windows ビルドで確認する)。
  確認項目: 資格情報ありで番組表が公式 UI と同じ
  8 局・同じ番組で出ること、窓移動、詳細の説明文。
