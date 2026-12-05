/// Parser for `atdrm.env` files.
///
/// The user's PIXELA credentials (the atDRM key pair K_int / K_STORE)
/// are supplied as a dotenv-shaped file:
///
/// ```text
/// ATDRM_K_INT=<hex>
/// ATDRM_K_STORE=<hex>
/// ```
///
/// Both values are 16 bytes written as hex (K_STORE's bytes are
/// printable ASCII in origin, but the file format is hex-only —
/// raw ASCII values are not accepted). This parser only understands
/// that *format*: it extracts the two hex values and decodes them
/// to bytes. Length and content validation happens later, in the
/// key store, on the exact same path as the paste-in import.
/// Error messages name variables and format problems only — they
/// never echo the values themselves.
library;

import 'dart:typed_data';

import '../errors.dart';

/// A PIXELA credential pair decoded from an atdrm.env file. The
/// bytes are unvalidated at this point; validation happens in the
/// key store when the pair is saved.
class AtdrmEnv {
  const AtdrmEnv({required this.kInt, required this.kStore});

  /// K_int: the atDRM core key (16 bytes once validated).
  final Uint8List kInt;

  /// K_STORE: the atDRM storage key (16 bytes once validated).
  final Uint8List kStore;
}

/// Parses [text] (the whole file contents) as an atdrm.env file.
///
/// Tolerated, matching how such files are written in practice (and
/// matching the credentials.env parser): comment lines (`#` / `;`),
/// blank lines, CRLF line endings, whitespace around `=` and inside
/// the hex value, single- or double-quoted values, an optional
/// `export ` prefix, trailing inline comments on unquoted values,
/// and unrelated variables (ignored). Both variables are required.
AtdrmEnv parseAtdrmEnv(String text) {
  // A UTF-8 BOM (some Windows editors add one) must not hide the
  // first variable name.
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  String? kIntHex;
  String? kStoreHex;
  for (final rawLine in text.split('\n')) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
      continue;
    }
    if (line.startsWith('export ')) {
      line = line.substring('export '.length).trimLeft();
    }
    final eq = line.indexOf('=');
    if (eq < 0) {
      throw NasneError.validation(
        'atdrm:import',
        'atdrm.env has a line that is not a KEY=value assignment',
      );
    }
    final name = line.substring(0, eq).trim().toUpperCase();
    final value = _cleanValue(line.substring(eq + 1));
    switch (name) {
      case 'ATDRM_K_INT':
        kIntHex = value;
      case 'ATDRM_K_STORE':
        kStoreHex = value;
      default:
        break; // Unrelated variables are ignored.
    }
  }
  return AtdrmEnv(
    kInt: _decodeHex(kIntHex, 'ATDRM_K_INT'),
    kStore: _decodeHex(kStoreHex, 'ATDRM_K_STORE'),
  );
}

/// Strips quoting and trailing comments from a raw value and removes
/// all whitespace (hex values may be pasted with spaces or wrapped).
String _cleanValue(String raw) {
  var value = raw.trim();
  if (value.startsWith('"') || value.startsWith("'")) {
    // Quoted value: take everything up to the matching closing
    // quote; anything after it (e.g. an inline comment) is ignored.
    final end = value.indexOf(value[0], 1);
    if (end > 0) {
      return value
          .substring(1, end)
          .trim()
          .replaceAll(RegExp(r'\s+'), '');
    }
  }
  final hash = value.indexOf('#');
  if (hash >= 0) value = value.substring(0, hash).trim();
  return value.replaceAll(RegExp(r'\s+'), '');
}

Uint8List _decodeHex(String? value, String variable) {
  if (value == null ||
      value.isEmpty ||
      value.length.isOdd ||
      !RegExp(r'^[0-9a-fA-F]+$').hasMatch(value)) {
    throw NasneError.validation(
      'atdrm:import',
      '$variable is missing or is not an even-length hex string',
    );
  }
  final bytes = Uint8List(value.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = int.parse(value.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return bytes;
}
