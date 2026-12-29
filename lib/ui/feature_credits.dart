/// Feature credits (plan 166): features adopted from outside
/// implementations, listed in the settings screen next to the
/// version label. Each entry names the feature, where it came
/// from, and what was changed on the way in. New adoptions are
/// appended to [featureCredits]; the settings tile and this
/// screen render whatever the list holds.
library;

import 'package:material_ui/material_ui.dart';

/// One adopted feature and its provenance.
class FeatureCredit {
  const FeatureCredit({
    required this.name,
    required this.source,
    required this.note,
  });

  /// The feature's name as shown to the viewer.
  final String name;

  /// Where the implementation came from.
  final String source;

  /// What the feature is and what changed during adoption.
  final String note;
}

/// All features adopted from outside implementations, in
/// adoption order.
const List<FeatureCredit> featureCredits = [
  FeatureCredit(
    name: 'ナスカ (ホーム画面のアシスタント)',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        'ホーム画面の隅に現れるアシスタント。状態に合わせたセリフを話します。'
        '取り込みにあたり、セリフの語尾を設定で自由に変更できるようにしました'
        '(語尾の設定は、ナスカを出現させると設定画面に現れます)。',
  ),
  FeatureCredit(
    name: 'アプリアイコン (ナスカ)',
    source: 'nullpon19 の作画',
    note:
        'ホーム画面に表示されるアプリアイコンです。'
        '既定の 3D レンダリング版のほか、イラスト版と、'
        'それ以前のアイコンを設定画面から選べます。',
  ),
  FeatureCredit(
    name: '予約済み番組の表示スタイル選択',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '番組表で予約済みの番組につける印を、赤塗り / 赤枠 / 赤枠 + ドットから'
        '選べるようにしました。設定 → 番組表の「予約済み番組の表示」から変更できます。'
        '既定は従来どおりの赤枠です。',
  ),
  FeatureCredit(
    name: '放送マークのミニバッジ',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '番組タイトルに含まれる放送マーク ([字] [二] [再] など) を小さなバッジに'
        '分離して表示し、[新] [終] [初] はタイトル先頭の色付きチップにしました。'
        '番組表・番組検索・録画済み一覧と詳細・TV 視聴の詳細で表示します。',
  ),
  FeatureCredit(
    name: '録画済みクイックメニューと一括削除',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '録画済み一覧の長押し (右クリック) でクイックメニューを開き、'
        '削除・保護の切り替えに加えて、複数のタイトルを選んで'
        'まとめて削除できます。保護中・録画中のタイトルは'
        '一括削除の対象外で、確認ダイアログは対象のタイトルを'
        '名前で明示します。',
  ),
  FeatureCredit(
    name: 'アンテナ受信レベル確認と視聴開始失敗時の自動診断',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '設定の「アンテナ受信レベル」で物理チャンネルごとの受信レベルと '
        'BER を測定できます。また TV 視聴の開始に失敗したときは、'
        '到達性・B-CAS・チューナーの競合を確認し、必要に応じて'
        'そのチャンネルの受信レベルを測って原因の見当を表示します。',
  ),
  FeatureCredit(
    name: '全チャンネルミニ番組表',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        'TV 視聴中にツールバーのボタン (または G キー) で、全チャンネルの'
        '「今」と「次」の番組を一覧表示します。番組を選ぶと番組表と'
        '同じ詳細カードが開き、予約や、そのチャンネルへの切り替えが'
        'できます。',
  ),
  FeatureCredit(
    name: '番組表のピンチ拡縮',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '番組表をピンチ (トラックパッドのピンチ含む) で拡縮できます。'
        '拡縮は指の下の番組がその場に留まるようにスクロール位置を'
        '合わせ直します。ドラッグでの移動は従来どおり両方向に'
        '自由に動きます。',
  ),
  FeatureCredit(
    name: '起動高速化と開始画面設定',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        'タブの画面を初めて開いたときにだけ作るようにして、起動時に'
        '全画面を組み立てるコストをなくしました。設定の「起動時に'
        '開く画面」で、次回起動に最初に開くタブを選べます。',
  ),
  FeatureCredit(
    name: '再生イベントログ (常時記録のリングログ)',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '再生の開始・完了・中断・再接続などの節目を、直近400件・64KB の'
        'リング形式で常時記録します。デバッグモードがオフでも残るため、'
        '不具合の報告時に再生の経緯を一緒に送れます。保存先は診断ログと'
        '同じフォルダで、共有や書き出しの経路も診断ログと共通です。',
  ),
  FeatureCredit(
    name: '録画失敗の確認済み (非表示) 管理',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        'ホーム画面の録画失敗の一覧で、確認済みの失敗を1件ずつ、または'
        'まとめて非表示にできます。nasne 本体の失敗履歴は読み取り専用で'
        '消去できないため、非表示はこのアプリ内の表示だけの扱いです'
        '(失敗の記録そのものはどこにも消えません)。',
  ),
  FeatureCredit(
    name: 'シリーズのフォルダ表示と次の話の自動再生',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '録画一覧で、同じシリーズの録画を1つのフォルダにまとめて表示します'
        '(一覧の「シリーズでまとめる」で切り替え)。再生が終わると、'
        '同じシリーズの次の話を続けて再生します (設定の「次の話を自動再生」)。'
        '再放送は再放送同士で数え、本放送の続きには数えません。',
  ),
  FeatureCredit(
    name: '追っかけ再生 (録画タイムシフト)',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '録画中の番組を、録画の先頭から再生できます。書き込みに追いつくと'
        '少し待って続きから再開し、録画が終わるとそのまま最後まで再生します。'
        '続く時間帯の番組が同じチャンネルで録画中なら、そちらへ続けて移ります。'
        '追っかけ中は速度変更とシークはできず、視聴位置の記録も行いません。',
  ),
  FeatureCredit(
    name: 'Live タイムシフトと追いつき再生',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        'TV 視聴中に一時停止しても、その間も裏で受信をため続け、'
        '再開すると遅れ分を少し速い速度で再生して生放送に追いつきます。'
        'ためられる長さは設定の「再生バッファ」と連動します。'
        'フォークの実装はプレイヤーのキャッシュを使う方式でしたが、'
        '本家ではプロキシ側にためる方式に合わせて作り直しました。',
  ),
  FeatureCredit(
    name: 'Live フリーズ時の自動再同期',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) mod.12 の知見を取り込み',
    note:
        'TV 視聴中に映像が止まったまま再生位置が12秒間進まないと、'
        'セッションを作り直して生放送の先端から自動で再開します。'
        '繰り返し失敗する場合は自動再開を止め、中断の案内を表示します。',
  ),
  FeatureCredit(
    name: 'Tailscale 連携',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        'Tailscale 経由で nasne につなぐ環境向けの起動時ガードです。'
        'VPN が上がる前に通信を始めると発見や接続が長く固まるため、'
        'nasne の応答が確認できるまで画面を待たせ、必要なら Tailscale の'
        '自動接続や起動を案内します。接続が回復したら、古い接続を捨てて'
        '情報を取り直します。設定画面から Tailscale アプリを開くこともできます。',
  ),
  FeatureCredit(
    name: 'ニコニコ実況オーバーレイ',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) から取り込み',
    note:
        '視聴・再生中の映像にニコニコ実況のコメントを重ねて表示します。'
        'コメントは NX-Jikkyo (ニコニコ実況の互換ミラー) から取得し、'
        '録画再生では過去ログを再生位置に同期させます。'
        '初期状態はオフで、設定または再生画面から有効にできます。'
        '取り込みにあたり、同期オフセットを設定として永続化する形に変え、'
        'Live の遅延補正には本家の再生バッファ設定を加算するようにしました。',
  ),
  FeatureCredit(
    name: '再生まわりの改善 (高速チャプター・画質選択・音声開始回復)',
    source: 'tak の torne mobile HB KAI から取り込み',
    note:
        'チャプター移動の連打をまとめて不要な再接続を減らし、次のチャプターを'
        '先読み範囲に収める高速化、DR / 3倍 / モバイルを明示して選べる再生画質'
        '(取得できる画質だけを表示します)、ライブ開始直後の一時的な AAC '
        'デコードエラーで開始を失敗させない回復判定、Android 9 のライブ音声'
        'バッファ調整を取り込みました。本家ではプロキシ方式に合わせて作り直し、'
        'ディスクキャッシュ前提の方式は使っていません。',
  ),
  FeatureCredit(
    name: 'ニコニコ実況の詳細表示設定',
    source: 'tak の torne mobile HB KAI から取り込み',
    note:
        '文字サイズとスクロール速度の微調整、基本文字色と縁取りの色・太さ、'
        '不透明度、同時表示数と秒間表示数、投稿者指定の色・サイズ・位置の'
        '反映有無を設定できるようにしました。表示設定だけを初期化することも'
        'できます。既定値は従来の表示そのままです。',
  ),
  FeatureCredit(
    name: 'nasne の表示名と登録機器フィルター',
    source: 'tak の torne mobile HB KAI から取り込み',
    note:
        '登録した nasne にアプリ内だけの表示名を付けられ、設定の登録一覧と'
        'ホームの本体情報に反映します。表示名・機器名・アドレスで登録一覧を'
        '絞り込むこともできます。表示名は登録情報とは別に保存します。',
  ),
  FeatureCredit(
    name: 'アンテナ Pro モード・ビープ音・通信速度テスト・定期ヘルス監視',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) mod.16 から取り込み',
    note:
        'アンテナ受信レベルに Pro モード (統計・ピーク保持・レベル/BER の二軸診断・'
        '横長画面向け配置) と、レベルで音程が変わる連続ビープ音 (既定オフ) を'
        '加えました。nasne 通信速度テストは手動実行のみで、録画・視聴中は'
        '実行せず、中止もできます。定期ヘルス監視は既定オフで、異常と復旧の'
        'ときだけ通知します。取り込みにあたり、速度テストは再生ストリームでは'
        'なく番組表データの転送で測る形にし、Pro 表示は推定の電波単位を出さず'
        'nasne の報告値とその統計だけを表示します。',
  ),
  FeatureCredit(
    name: '一覧・番組表・Fire TV 操作の改善',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) mod.16 から取り込み',
    note:
        '録画済み・予約一覧に局ロゴと3桁チャンネル番号を表示し、'
        'サムネイルのアナモルフィック補正、BS/CS 番組表の表示範囲だけを'
        '組み立てる軽量化、Fire TV リモコンの決定長押し・メニューキーでの'
        '操作メニュー表示を取り込みました。チャンネル切替表示のロゴの'
        '余白除去は mod.15 の知見です。',
  ),
  FeatureCredit(
    name: 'バックグラウンド一時停止の自動解放とカウントダウン通知',
    source: 'nullpon19 のフォーク (TorneMobileHomeBrew フォーク) mod.15 から取り込み',
    note:
        '再生中にアプリをバックグラウンドへ移すと一時停止し、'
        '設定した時間が過ぎると nasne との接続 (チューナー/ストリームと '
        'AKE セッション) を自動で解放します。録画再生でも解放でき、'
        '残り時間は通知で1分ごとに案内します。'
        'PiP 本体は取り込まず、汎用のセッション解放と通知として'
        '本家のプロキシ/再生セッションに合わせて作り直しました。',
  ),
  FeatureCredit(
    name: 'プレイヤー操作性の改善',
    source: 'tak の torne mobile HB KAI から取り込み',
    note:
        'Windows のミニプレイヤー (最前面固定・自由リサイズ・実況文字の自動縮小)、'
        'クリック式の操作表示、Android の音量ジェスチャーを取り込みました。',
  ),
  FeatureCredit(
    name: '繰り返し録画予約 (本体の繰り返し処理)',
    source: 'tak (torne mobile HB KAI 作者) からの情報提供',
    note:
        '番組表から作る予約に「毎日」「月〜金」「月〜土」「毎週」の繰り返しを'
        '指定できます。繰り返しの管理は nasne 本体が行い、放送が終わると'
        '次の回へ自動で繰り越されます。繰り返しを指定する値 '
        '(scheduledConditionID) の対応表は、KAI 作者の tak が独自実装の際に'
        '調べたものを提供してもらいました。',
  ),
];

/// The full list of adopted features, opened from the
/// settings screen.
class FeatureCreditsScreen extends StatelessWidget {
  const FeatureCreditsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('取り込み元の機能')),
      body: ListView(
        children: [
          for (final credit in featureCredits)
            ListTile(
              title: Text(credit.name),
              subtitle: Text('${credit.source}\n${credit.note}'),
              isThreeLine: true,
            ),
        ],
      ),
    );
  }
}
