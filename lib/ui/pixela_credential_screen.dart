/// PIXELA credential import screen.
///
/// The user imports their own PIXELA credential pair (the atDRM
/// keys K_int / K_STORE, 16 bytes each) that they have prepared
/// themselves as an `atdrm.env` file. The pair is stored only in
/// the OS vault, independently of the DTCP-IP credential pair.
/// The bytes are never shown after entry, never logged, and the
/// text fields are cleared as soon as the import completes.
///
/// The layout mirrors the DTCP-IP credential screen: status,
/// import from a file, find in Downloads (Android, for TVs and
/// other environments without a usable file picker), paste-in
/// fields, save, delete.
///
/// One difference from the DTCP-IP pair matters and the text says
/// so plainly: an atDRM pair cannot be verified locally. Saving
/// checks only the shape (16 bytes each, K_STORE printable
/// ASCII); whether the pair actually works is decided by the
/// first pairing against a real tuner. The paste-in fields are
/// hex-only — the env file format is hex-only too, so the two
/// paths accept exactly the same values.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../core/core.dart';
import 'format.dart';
import 'tv_focus.dart';

class PixelaCredentialScreen extends ConsumerStatefulWidget {
  const PixelaCredentialScreen({super.key});

  @override
  ConsumerState<PixelaCredentialScreen> createState() =>
      _PixelaCredentialScreenState();
}

class _PixelaCredentialScreenState
    extends ConsumerState<PixelaCredentialScreen> {
  final _kIntText = TextEditingController();
  final _kStoreText = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _kIntText.dispose();
    _kStoreText.dispose();
    super.dispose();
  }

  /// Decodes pasted input: hex only (whitespace tolerant).
  static Uint8List _decodePasted(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), '');
    if (compact.isEmpty) {
      throw NasneError.validation('atdrm:import', '入力が空です');
    }
    if (RegExp(r'^[0-9a-fA-F]+$').hasMatch(compact) && compact.length.isEven) {
      final bytes = Uint8List(compact.length ~/ 2);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = int.parse(compact.substring(i * 2, i * 2 + 2), radix: 16);
      }
      return bytes;
    }
    throw NasneError.validation(
      'atdrm:import',
      'hex として解釈できませんでした',
    );
  }

  /// Picks a file through [FileBytesPicker]. A cancelled pick
  /// returns null and stays silent; a failed pick also returns
  /// null, but first leaves a diagnostics record and a visible
  /// error (same policy as the DTCP-IP credential screen).
  Future<Uint8List?> _pickFile() async {
    try {
      return await ref.read(fileBytesPickerProvider).pick();
    } catch (e) {
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'pixela credential file pick failed: $e',
      );
      if (mounted) {
        setState(() => _error = 'ファイル選択に失敗しました。もう一度お試しください。');
      }
      return null;
    }
  }

  /// Imports from an atdrm.env file: picking the file is all the
  /// user does — the parsed pair goes through the exact same
  /// validation + vault save as the manual entry below.
  Future<void> _importFromEnvFile() async {
    final bytes = await _pickFile();
    if (bytes == null) return;
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      setState(
        () => _error =
            'ファイルを読み取れませんでした。'
            'PIXELA 資格情報ファイル (atdrm.env) かどうか確認してください。',
      );
      return;
    }
    final AtdrmEnv env;
    try {
      env = parseAtdrmEnv(text);
    } catch (e) {
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'atdrm.env parse failed: $e',
      );
      if (mounted) {
        setState(
          () => _error =
              'ファイルから資格情報を取り出せませんでした。'
              'PIXELA 資格情報ファイル (atdrm.env) かどうか確認してください。',
        );
      }
      return;
    }
    await _import(kInt: env.kInt, kStore: env.kStore);
  }

  /// Finds importable atdrm.env files in the Downloads folder
  /// (the button is shown only where the scanner provider is
  /// non-null, i.e. Android). Only files whose parsed pair passes
  /// the key store's own validation are listed, by name only;
  /// importing one takes the per-file confirmation and then the
  /// exact same validation + vault save as the picked-file
  /// import above.
  Future<void> _scanDownloads() async {
    final scanner = ref.read(credentialDownloadsScannerProvider);
    if (scanner == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final files = await scanner.scan();
      if (!mounted) return;
      final store = ref.read(atdrmKeyStoreProvider);
      final candidates = selectAtdrmCandidates(
        files.map((f) => (name: f.name, bytes: f.bytes)),
        validate: (env) => store.validates(kInt: env.kInt, kStore: env.kStore),
      );
      // Metadata only (names and sizes, never contents).
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'pixela credential downloads scan: read '
        '[${files.map((f) => '${f.name} (${f.bytes.length} bytes)').join(', ')}], '
        'candidates [${candidates.map((c) => c.name).join(', ')}]',
      );
      if (candidates.isEmpty) {
        setState(
          () => _error =
              'ダウンロードフォルダに、取り込める資格情報ファイルが'
              '見つかりませんでした。ファイル名が atdrm で始まる'
              ' .env ファイルになっているか確認してください。',
        );
        return;
      }
      final chosen = await _chooseCandidate(candidates);
      if (chosen == null || !mounted) return;
      final confirmed = await _confirmCandidate(chosen);
      if (confirmed != true || !mounted) return;
      await _import(kInt: chosen.env.kInt, kStore: chosen.env.kStore);
    } on PlatformException catch (e) {
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'pixela credential downloads scan failed: $e',
      );
      if (mounted) {
        setState(
          () => _error = e.code == 'permission_denied'
              ? 'ダウンロードフォルダを読み取る許可がないため、探せませんでした。'
                    '端末の設定でこのアプリにストレージの許可を与えてから、'
                    'もう一度お試しください。'
              : 'ダウンロードフォルダを探せませんでした。もう一度お試しください。',
        );
      }
    } catch (e) {
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'pixela credential downloads scan failed: $e',
      );
      if (mounted) {
        setState(() => _error = 'ダウンロードフォルダを探せませんでした。もう一度お試しください。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Lists the importable files found in Downloads, by name and
  /// size only — never their contents — and returns the one the
  /// user picked, or null when the list was dismissed.
  Future<AtdrmFileCandidate?> _chooseCandidate(
    List<AtdrmFileCandidate> candidates,
  ) {
    return showDialog<AtdrmFileCandidate>(
      context: context,
      builder: (context) {
        // TV: the first candidate takes focus as the dialog
        // opens (same reason as the DTCP-IP screen's dialog).
        final tv = isTvVariant(context);
        return AlertDialog(
          title: const Text('資格情報ファイルが見つかりました'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: candidates.length,
              itemBuilder: (context, index) {
                final candidate = candidates[index];
                return ListTile(
                  autofocus: tv && index == 0,
                  leading: const Icon(Icons.insert_drive_file),
                  title: Text(candidate.name),
                  subtitle: Text(formatBytes(candidate.sizeBytes)),
                  onTap: () => Navigator.pop(context, candidate),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('キャンセル'),
            ),
          ],
        );
      },
    );
  }

  /// The per-file confirmation before a found file is imported:
  /// nothing from Downloads reaches the vault without it.
  Future<bool?> _confirmCandidate(AtdrmFileCandidate candidate) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('資格情報を取り込む'),
        content: Text('「${candidate.name}」から PIXELA 資格情報を取り込みます。よろしいですか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('キャンセル'),
          ),
          TextButton(
            autofocus: isTvVariant(context),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('取り込む'),
          ),
        ],
      ),
    );
  }

  Future<void> _import({Uint8List? kInt, Uint8List? kStore}) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final Uint8List kIntBytes;
      final Uint8List kStoreBytes;
      try {
        kIntBytes = kInt ?? _decodePasted(_kIntText.text);
        kStoreBytes = kStore ?? _decodePasted(_kStoreText.text);
      } on NasneError catch (e) {
        ref.read(diagLogProvider)(
          DiagCategory.ui,
          'pixela credential entry decode failed: $e',
        );
        setState(
          () => _error =
              '貼り付けた内容を読み取れませんでした。'
              'K_int / K_STORE の内容がそのまま hex で入っているか確認してください。',
        );
        return;
      }
      try {
        await ref
            .read(atdrmKeyStoreProvider)
            .save(kInt: kIntBytes, kStore: kStoreBytes);
      } catch (e) {
        ref.read(diagLogProvider)(
          DiagCategory.ui,
          'pixela credential validation failed: $e',
        );
        setState(
          () => _error =
              '資格情報の形が正しくありません。'
              'K_int / K_STORE がどちらも 16 バイト (hex 32 文字) に'
              'なっているか確認してください。',
        );
        return;
      }
      // Clear the entry surfaces immediately; the pair now lives
      // only in the vault.
      _kIntText.clear();
      _kStoreText.clear();
      ref.invalidate(atdrmKeysPresentProvider);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('資格情報を保存しました')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('資格情報を削除'),
        content: const Text(
          '保存済みの PIXELA 資格情報を端末の金庫から削除します。'
          '削除すると PIXELA チューナーのライブ視聴はできなくなります。',
        ),
        actions: [
          // TV: deletion is destructive, so focus starts on
          // cancel, not on the delete action.
          TextButton(
            autofocus: isTvVariant(context),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('キャンセル'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('削除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(atdrmKeyStoreProvider).delete();
    ref.invalidate(atdrmKeysPresentProvider);
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('資格情報を削除しました')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final present = ref.watch(atdrmKeysPresentProvider);
    final downloadsScanner = ref.watch(credentialDownloadsScannerProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('PIXELA 資格情報')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(16),
        children: [
          const TvFocusAnchor(
            child: Text(
              'PIXELA チューナーでライブ視聴するには、'
              'ご自身で用意した PIXELA 資格情報 (K_int / K_STORE) が必要です。',
            ),
          ),
          const SizedBox(height: 16),
          Text('用意のしかた', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          const Text(
            '1. PIXELA 資格情報ファイル (atdrm.env) を用意します'
            ' (このアプリ自体に用意する機能はありません)。\n'
            '2. ファイルで用意できた場合は、下の「ファイルから読み込む」'
            'から選ぶだけで完了します。\n'
            '3. テキストで用意した場合は、その下の欄に hex で貼り付けます。\n\n'
            '取り込んだ内容はこの端末の中にだけ保存され、'
            '外部に送られることはありません。\n'
            '保存時に確認できるのは形 (長さなど) だけです。'
            '実際に使えるかどうかは、チューナーとのペアリングで分かります。',
          ),
          const SizedBox(height: 16),
          present.when(
            data: (value) => value
                ? const ListTile(
                    leading: Icon(Icons.verified_user),
                    title: Text('インポート済み'),
                  )
                : const ListTile(
                    leading: Icon(Icons.info_outline),
                    title: Text('未インポート'),
                  ),
            loading: () => const ListTile(title: Text('確認中…')),
            error: (e, _) => const ListTile(title: Text('状態を確認できませんでした')),
          ),
          const Divider(),
          Text('ファイルから読み込む', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          const Text(
            'PIXELA 資格情報ファイル (atdrm.env) を選ぶと、'
            'そのまま確認して保存します。',
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: _busy ? null : _importFromEnvFile,
            icon: const Icon(Icons.folder_open),
            label: const Text('ファイルを選択'),
          ),
          if (downloadsScanner != null) ...[
            const SizedBox(height: 6),
            const Text(
              'テレビなどファイルを選ぶ画面が使えない環境では、'
              'ダウンロードフォルダに資格情報ファイルを置いておくと、'
              'そこから探して取り込むこともできます。',
            ),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: _busy ? null : _scanDownloads,
              icon: const Icon(Icons.search),
              label: const Text('Downloads から探す'),
            ),
          ],
          const SizedBox(height: 16),
          Text('テキストで入力する', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          _hexField(label: 'K_int', controller: _kIntText),
          const SizedBox(height: 16),
          _hexField(label: 'K_STORE', controller: _kStoreText),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _busy ? null : () => _import(),
            icon: const Icon(Icons.download_done),
            label: const Text('保存'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _delete,
            icon: const Icon(Icons.delete_outline),
            label: const Text('保存済みの資格情報を削除'),
          ),
        ],
      ),
    );
  }

  Widget _hexField({
    required String label,
    required TextEditingController controller,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        AppTextField(
          controller: controller,
          tvEditTitle: label,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'hex 32 文字を貼り付け',
          ),
          minLines: 2,
          maxLines: 4,
          autocorrect: false,
          enableSuggestions: false,
        ),
      ],
    );
  }
}
