/// The Niconico Jikkyo settings screen (plan 176): the
/// master switch, the overlay's look (opacity, text size,
/// flow speed, how many comments share the screen), the
/// timing corrections (live delay, manual sync offset), the
/// comment filters (NG words among them), and the manual
/// channel mappings — with a live preview at the top so a
/// change is visible before it is judged.
///
/// Adopted from nullpon19's fork's settings screen; the
/// manual sync offset lives here as a persisted setting
/// (the fork keeps it as player-session state adjusted
/// from its OSD), and the player's own 「実況調整」 dialog
/// edits the same value.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../core/core.dart';
import 'jikkyo_overlay.dart';

const List<JikkyoComment> _jikkyoPreviewComments = [
  JikkyoComment(timestampMs: 1000, text: 'きたあああああ！'),
  JikkyoComment(timestampMs: 2000, text: '映像きれいだな', colorValue: 0xFF00FFFF),
  JikkyoComment(
    timestampMs: 3000,
    text: '速報テロップすごい',
    position: JikkyoCommentPosition.ue,
    colorValue: 0xFFFFFF00,
  ),
  JikkyoComment(timestampMs: 4000, text: '8888888888'),
  JikkyoComment(
    timestampMs: 5000,
    text: 'ここで神BGM！',
    colorValue: 0xFF00FF00,
    size: JikkyoCommentSize.big,
  ),
  JikkyoComment(
    timestampMs: 6000,
    text: '下に固定コメも出せるよ',
    position: JikkyoCommentPosition.shita,
  ),
];

class JikkyoSettingsScreen extends ConsumerStatefulWidget {
  const JikkyoSettingsScreen({super.key});

  @override
  ConsumerState<JikkyoSettingsScreen> createState() =>
      _JikkyoSettingsScreenState();
}

class _JikkyoSettingsScreenState extends ConsumerState<JikkyoSettingsScreen> {
  final TextEditingController _ngWordController = TextEditingController();

  /// The not-yet-committed slider position, previewed in the
  /// overlay above and written only when the drag ends, so a
  /// drag does not rewrite the settings file per tick.
  JikkyoSettings? _draft;

  @override
  void dispose() {
    _ngWordController.dispose();
    super.dispose();
  }

  void _submitNgWord(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    ref.read(jikkyoSettingsProvider.notifier).addNgWord(trimmed);
    _ngWordController.clear();
  }

  Widget _sliderRow({
    required String label,
    required int value,
    required int min,
    required int max,
    required int step,
    required String valueLabel,
    required JikkyoSettings Function(JikkyoSettings base, int value) apply,
    required Future<void> Function(int value) commit,
    bool enabled = true,
  }) {
    final settings = ref.read(jikkyoSettingsProvider);
    return Row(
      children: [
        SizedBox(width: 132, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: (max - min) ~/ step,
            label: valueLabel,
            onChanged: enabled
                ? (v) => setState(
                    () => _draft = apply(_draft ?? settings, v.round()),
                  )
                : null,
            onChangeEnd: enabled
                ? (v) async {
                    await commit(v.round());
                    if (mounted) setState(() => _draft = null);
                  }
                : null,
          ),
        ),
        SizedBox(width: 72, child: Text(valueLabel, textAlign: TextAlign.end)),
      ],
    );
  }

  Widget _colorRow({
    required String label,
    required int value,
    required ValueChanged<int> onSelected,
  }) {
    return Row(
      children: [
        SizedBox(width: 132, child: Text(label)),
        Expanded(
          child: Wrap(
            spacing: 4,
            children: [
              for (final color in jikkyoColorPalette)
                IconButton(
                  tooltip: '$label ${color.label}',
                  onPressed: () => onSelected(color.value),
                  icon: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: Color(color.value),
                      border: Border.all(color: Colors.grey),
                      shape: BoxShape.circle,
                    ),
                    child: value == color.value
                        ? Icon(
                            Icons.check,
                            size: 16,
                            color: Color(color.value).computeLuminance() > 0.4
                                ? Colors.black
                                : Colors.white,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final storedSettings = ref.watch(jikkyoSettingsProvider);
    final settings = _draft ?? storedSettings;
    final notifier = ref.read(jikkyoSettingsProvider.notifier);
    final enabled = ref.watch(jikkyoEnabledProvider);
    final theme = Theme.of(context);
    final overrides = settings.channelOverrides.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    return Scaffold(
      appBar: AppBar(
        title: const Text('ニコニコ実況設定'),
        actions: [
          TextButton.icon(
            onPressed: notifier.resetDefaults,
            icon: const Icon(Icons.restart_alt),
            label: const Text('初期設定に戻す'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 204),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 960,
                      height: 540,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color(0xFF3E5C76),
                                  Color(0xFF2D4A3E),
                                  Color(0xFF1A202C),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            top: 16,
                            right: 20,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                '実況プレビュー (16:9)',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                          JikkyoDanmakuOverlay(
                            settings: settings,
                            isPlaying: true,
                            avoidBottomSubtitles: settings.avoidSubtitleArea,
                            previewLoopComments: _jikkyoPreviewComments,
                          ),
                          if (settings.avoidSubtitleArea)
                            Positioned(
                              left: 160,
                              right: 160,
                              bottom: 32,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  '[字] 字幕表示エリア (この領域を避けて表示します)',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('ニコニコ実況を表示'),
                  subtitle: const Text(
                    '視聴・再生中の画面にニコニコ実況のコメントを重ねて表示します。'
                    '初期状態はオフで、再生画面からも切り替えできます。',
                  ),
                  value: enabled,
                  onChanged: (value) =>
                      ref.read(jikkyoEnabledProvider.notifier).set(value),
                ),
                const Divider(height: 16),
                _SectionHeader(title: '文字の濃さ (不透明度)', theme: theme),
                _sliderRow(
                  label: '不透明度',
                  value: settings.opacityPercent,
                  min: 0,
                  max: 100,
                  step: 5,
                  valueLabel: '${settings.opacityPercent}%',
                  apply: (base, v) => base.copyWith(opacityPercent: v),
                  commit: notifier.setOpacity,
                ),
                const SizedBox(height: 20),
                _SectionHeader(title: '文字サイズ', theme: theme),
                const SizedBox(height: 8),
                SegmentedButton<JikkyoTextSizePreset>(
                  segments: [
                    for (final preset in JikkyoTextSizePreset.values)
                      ButtonSegment(value: preset, label: Text(preset.label)),
                  ],
                  selected: {settings.textSize},
                  onSelectionChanged: (sel) => notifier.setTextSize(sel.first),
                ),
                _sliderRow(
                  label: 'サイズ微調整',
                  value: settings.fontSizePercent,
                  min: jikkyoFontSizePercentMin,
                  max: jikkyoFontSizePercentMax,
                  step: 5,
                  valueLabel: '${settings.fontSizePercent}%',
                  apply: (base, v) => base.copyWith(fontSizePercent: v),
                  commit: notifier.setFontSizePercent,
                ),
                const SizedBox(height: 12),
                _SectionHeader(title: '流れる速度', theme: theme),
                const SizedBox(height: 8),
                SegmentedButton<JikkyoSpeedPreset>(
                  segments: [
                    for (final preset in JikkyoSpeedPreset.values)
                      ButtonSegment(value: preset, label: Text(preset.label)),
                  ],
                  selected: {settings.speed},
                  onSelectionChanged: (sel) => notifier.setSpeed(sel.first),
                ),
                _sliderRow(
                  label: '速度微調整',
                  value: settings.speedPercent,
                  min: jikkyoSpeedPercentMin,
                  max: jikkyoSpeedPercentMax,
                  step: 5,
                  valueLabel: '${settings.speedPercent}%',
                  apply: (base, v) => base.copyWith(speedPercent: v),
                  commit: notifier.setSpeedPercent,
                ),
                const SizedBox(height: 12),
                _SectionHeader(title: '表示数', theme: theme),
                _sliderRow(
                  label: '同時表示上限',
                  value: settings.maxConcurrentComments,
                  min: jikkyoMaxConcurrentMin,
                  max: jikkyoMaxConcurrentMax,
                  step: 10,
                  valueLabel: '${settings.maxConcurrentComments}件',
                  apply: (base, v) => base.copyWith(maxConcurrentComments: v),
                  commit: notifier.setMaxConcurrent,
                ),
                _sliderRow(
                  label: '秒間表示上限',
                  value: settings.maxPerSecond,
                  min: 0,
                  max: jikkyoMaxPerSecondMax,
                  step: 1,
                  valueLabel: settings.maxPerSecond == 0
                      ? '制限なし'
                      : '${settings.maxPerSecond}件/秒',
                  apply: (base, v) => base.copyWith(maxPerSecond: v),
                  commit: notifier.setMaxPerSecond,
                ),
                const SizedBox(height: 12),
                _SectionHeader(title: '色と縁取り', theme: theme),
                const SizedBox(height: 4),
                _colorRow(
                  label: '基本文字色',
                  value: settings.baseColorValue,
                  onSelected: notifier.setBaseColorValue,
                ),
                _colorRow(
                  label: '縁取り色',
                  value: settings.outlineColorValue,
                  onSelected: notifier.setOutlineColorValue,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('縁取りの太さを自動にする'),
                  subtitle: const Text('文字サイズに合わせて縁取りの太さを決めます'),
                  value: settings.outlineWidthTenths == jikkyoOutlineWidthAuto,
                  onChanged: (auto) => notifier.setOutlineWidthTenths(
                    auto ? jikkyoOutlineWidthAuto : 20,
                  ),
                ),
                _sliderRow(
                  label: '縁取りの太さ',
                  value: settings.outlineWidthTenths == jikkyoOutlineWidthAuto
                      ? 20
                      : settings.outlineWidthTenths,
                  min: 0,
                  max: jikkyoOutlineWidthTenthsMax,
                  step: 5,
                  valueLabel:
                      '${((settings.outlineWidthTenths == jikkyoOutlineWidthAuto ? 20 : settings.outlineWidthTenths) / 10).toStringAsFixed(1)}px',
                  apply: (base, v) => base.copyWith(outlineWidthTenths: v),
                  commit: notifier.setOutlineWidthTenths,
                  enabled:
                      settings.outlineWidthTenths != jikkyoOutlineWidthAuto,
                ),
                const SizedBox(height: 8),
                _SectionHeader(title: '投稿者の指定', theme: theme),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('投稿者指定の文字色'),
                  subtitle: const Text('オフにすると、色指定のないコメントと同じ基本文字色で表示します'),
                  value: !settings.forceWhiteText,
                  onChanged: (enabled) => notifier.setForceWhiteText(!enabled),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('投稿者指定の文字サイズ'),
                  subtitle: const Text('大きい文字・小さい文字の指定を反映します'),
                  value: settings.usePosterSize,
                  onChanged: notifier.setUsePosterSize,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('投稿者指定の表示位置'),
                  subtitle: const Text('上・下に固定する指定を反映します。オフではすべて流れます'),
                  value: settings.usePosterPosition,
                  onChanged: notifier.setUsePosterPosition,
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () async {
                      setState(() => _draft = null);
                      await notifier.resetDisplay();
                    },
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('表示設定のみ初期化'),
                  ),
                ),
                const SizedBox(height: 16),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('字幕の領域を避ける'),
                  subtitle: const Text('コメントの流れる範囲から画面下部を外し、字幕と重なりにくくします'),
                  value: settings.avoidSubtitleArea,
                  onChanged: notifier.setAvoidSubtitleArea,
                ),
                const SizedBox(height: 16),
                _SectionHeader(title: 'Live 視聴時の遅延補正', theme: theme),
                const SizedBox(height: 4),
                Text(
                  'nasne からの配信の遅れに合わせて、コメントの表示を遅らせます (初期値 +5秒)。'
                  '再生バッファの設定がある場合は、その分も自動で加算されます。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final sec in jikkyoLiveDelayOptions)
                      ChoiceChip(
                        label: Text(sec == 0 ? '0秒' : '+$sec秒'),
                        selected: settings.liveDelaySeconds == sec,
                        onSelected: (selected) {
                          if (selected) notifier.setLiveDelaySeconds(sec);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                _SectionHeader(title: '同期オフセット', theme: theme),
                const SizedBox(height: 4),
                Text(
                  'コメントと映像のタイミングが合わないときに、前後へずらして合わせます。'
                  'Live と録画の両方に効きます。再生画面の「実況調整」からも変更できます。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'オフセットを -1 秒',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => notifier.setManualOffsetSeconds(
                        settings.manualOffsetSeconds - 1,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        settings.manualOffsetSeconds == 0
                            ? '±0秒'
                            : '${settings.manualOffsetSeconds > 0 ? '+' : ''}${settings.manualOffsetSeconds}秒',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: 'オフセットを +1 秒',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () => notifier.setManualOffsetSeconds(
                        settings.manualOffsetSeconds + 1,
                      ),
                    ),
                    TextButton(
                      onPressed: settings.manualOffsetSeconds == 0
                          ? null
                          : () => notifier.setManualOffsetSeconds(0),
                      child: const Text('0 に戻す'),
                    ),
                  ],
                ),
                const Divider(height: 24),
                _SectionHeader(title: 'コメントフィルタ', theme: theme),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('上下固定コメントを非表示'),
                  subtitle: const Text('画面の上部・下部に固定表示されるコメントを除外します'),
                  value: settings.hideFixedComments,
                  onChanged: notifier.setHideFixedComments,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ngWordController,
                        decoration: const InputDecoration(
                          labelText: 'NG ワードを追加',
                          hintText: '例: 特定の単語やフレーズ',
                        ),
                        onSubmitted: _submitNgWord,
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => _submitNgWord(_ngWordController.text),
                      icon: const Icon(Icons.add),
                      label: const Text('追加'),
                    ),
                  ],
                ),
                if (settings.ngWords.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        '登録済み NG ワード (${settings.ngWords.length}件)',
                        style: theme.textTheme.bodySmall,
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: notifier.clearNgWords,
                        icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                        label: const Text('すべて削除'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final word in settings.ngWords)
                        InputChip(
                          label: Text(word),
                          deleteIcon: const Icon(Icons.close, size: 16),
                          onDeleted: () => notifier.removeNgWord(word),
                        ),
                    ],
                  ),
                ],
                const Divider(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: _SectionHeader(
                        title: '手動チャンネル紐付け (${overrides.length}件)',
                        theme: theme,
                      ),
                    ),
                    if (overrides.isNotEmpty)
                      TextButton.icon(
                        onPressed: notifier.clearChannelOverrides,
                        icon: const Icon(Icons.delete_sweep_outlined),
                        label: const Text('すべてリセット'),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                if (overrides.isEmpty)
                  Text(
                    '現在はすべて自動判定です。地方局などで実況先がずれる場合は、'
                    '再生中の「実況調整」からチャンネルごとに変更できます。',
                    style: theme.textTheme.bodySmall,
                  )
                else
                  for (final entry in overrides)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        settings.channelOverrideLabels[entry.key] ?? entry.key,
                      ),
                      subtitle: Text(
                        entry.value == kJikkyoDisabledId
                            ? 'このチャンネルは実況を表示しない'
                            : (jikkyoChannelById(entry.value)?.displayLabel ??
                                  entry.value),
                      ),
                      trailing: IconButton(
                        tooltip: '自動判定に戻す',
                        icon: const Icon(Icons.close),
                        onPressed: () =>
                            notifier.removeChannelOverride(entry.key),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.theme});

  final String title;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Text(title, style: theme.textTheme.titleSmall);
  }
}
