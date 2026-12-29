/// The ネットdeナビ credential entry for one REGZA device
/// (docs/regza-reservation-design.md section 3-7).
///
/// The pair is the username/password the user set on the unit
/// for ネットdeナビ. It is stored only in the OS vault, keyed
/// by the device UDN (see RegzaNaviCredentialStore); nothing
/// is logged and the stored password is never shown back —
/// the field starts empty and an empty field on save keeps
/// the stored password.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'widgets.dart';

class RegzaNaviCredentialScreen extends ConsumerStatefulWidget {
  const RegzaNaviCredentialScreen({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  ConsumerState<RegzaNaviCredentialScreen> createState() =>
      _RegzaNaviCredentialScreenState();
}

class _RegzaNaviCredentialScreenState
    extends ConsumerState<RegzaNaviCredentialScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _loaded = false;
  bool _hasStored = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stored = await ref
        .read(regzaNaviCredentialStoreProvider)
        .load(widget.registration.udn);
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _hasStored = stored != null;
      if (stored != null) _username.text = stored.username;
    });
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ネットdeナビ資格情報')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  '${widget.registration.friendlyName} のネットdeナビに'
                  'ログインするためのユーザー名とパスワードです。'
                  '本体で設定したものを入力してください。'
                  '保存先はこの端末の保管庫のみです。',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _username,
                  decoration: const InputDecoration(
                    labelText: 'ユーザー名',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'パスワード',
                    hintText: _hasStored ? '変更する場合のみ入力' : null,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? '保存中…' : '保存'),
                ),
                if (_hasStored) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('保存済みの資格情報を削除'),
                  ),
                ],
              ],
            ),
    );
  }

  Future<void> _save() async {
    final username = _username.text.trim();
    if (username.isEmpty) {
      showSnack(context, 'ユーザー名を入力してください');
      return;
    }
    final store = ref.read(regzaNaviCredentialStoreProvider);
    var password = _password.text;
    if (password.isEmpty) {
      // Keep the stored password when the field is left empty.
      final stored = await store.load(widget.registration.udn);
      if (stored == null) {
        if (mounted) showSnack(context, 'パスワードを入力してください');
        return;
      }
      password = stored.password;
    }
    setState(() => _saving = true);
    await store.save(
      widget.registration.udn,
      RegzaNaviCredentials(username: username, password: password),
    );
    ref.invalidate(regzaNaviHasCredentialsProvider(widget.registration));
    if (mounted) {
      showSnack(context, '資格情報を保存しました');
      Navigator.of(context).pop();
    }
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(
      context,
      title: '資格情報を削除',
      message: '保存済みのネットdeナビ資格情報を削除しますか？',
    );
    if (!ok) return;
    await ref
        .read(regzaNaviCredentialStoreProvider)
        .delete(widget.registration.udn);
    ref.invalidate(regzaNaviHasCredentialsProvider(widget.registration));
    if (mounted) {
      showSnack(context, '資格情報を削除しました');
      Navigator.of(context).pop();
    }
  }
}
