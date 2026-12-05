/// Selecting importable atdrm.env files among scanned Downloads
/// files.
///
/// The Downloads scan hands over every file it found; this is the
/// pure half that decides which of them the PIXELA credential
/// import screen may offer: the name must follow the `atdrm*.env`
/// shape, the contents must parse as an atdrm.env file, and the
/// parsed pair must pass the key store's validation — the caller
/// passes the store's own check in, so the listing and the save
/// can never disagree. A file that fails any step is simply not
/// offered; its contents are never shown, and the failure reasons
/// stay out of the UI.
///
/// The name rule is case-insensitive: the folder is written by
/// other tools on other systems, and a file the user means as
/// their credentials file should not be missed over casing.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'atdrm_env.dart';

/// A scanned file: its base name and its whole contents.
typedef ScannedAtdrmFile = ({String name, Uint8List bytes});

/// A Downloads file that can be imported: it matched the name
/// rule, parsed, and passed validation. [env] holds the parsed
/// pair in memory only, for the import the user goes on to
/// confirm; nothing here is ever displayed beyond [name] and
/// [sizeBytes].
class AtdrmFileCandidate {
  const AtdrmFileCandidate({
    required this.name,
    required this.sizeBytes,
    required this.env,
  });

  /// The file's base name (metadata only).
  final String name;

  /// The file's size in bytes (metadata only).
  final int sizeBytes;

  /// The parsed, validated pair. Never shown.
  final AtdrmEnv env;
}

/// Whether [name] follows the `atdrm*.env` shape
/// (case-insensitive): `atdrm.env` and `atdrm-backup.env` match;
/// `myatdrm.env`, `atdrm.txt` and `atdrm.env.bak` do not.
bool isAtdrmEnvFileName(String name) {
  final lower = name.toLowerCase();
  return lower.startsWith('atdrm') && lower.endsWith('.env');
}

/// The importable candidates among [files], in name order.
/// [validate] is the key store's pair check. Files that fail to
/// decode, parse or validate are skipped silently.
List<AtdrmFileCandidate> selectAtdrmCandidates(
  Iterable<ScannedAtdrmFile> files, {
  required bool Function(AtdrmEnv env) validate,
}) {
  final candidates = <AtdrmFileCandidate>[];
  for (final file in files) {
    if (!isAtdrmEnvFileName(file.name)) continue;
    final AtdrmEnv env;
    try {
      env = parseAtdrmEnv(utf8.decode(file.bytes));
    } catch (_) {
      continue; // Not a readable atdrm.env: not a candidate.
    }
    if (!validate(env)) continue;
    candidates.add(
      AtdrmFileCandidate(
        name: file.name,
        sizeBytes: file.bytes.length,
        env: env,
      ),
    );
  }
  candidates.sort((a, b) => a.name.compareTo(b.name));
  return candidates;
}
