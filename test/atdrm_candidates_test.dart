/// Tests for selecting importable atdrm.env files among scanned
/// Downloads files. All values are synthetic dummies.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

Uint8List _file(String kInt, String kStore) => Uint8List.fromList(
  utf8.encode('ATDRM_K_INT=$kInt\nATDRM_K_STORE=$kStore\n'),
);

const katKInt = '00112233445566778899aabbccddeeff';
const katKStore = '30313233343536373839616263646566';

bool _validate(AtdrmEnv env) =>
    InMemoryAtdrmKeyStore().validates(kInt: env.kInt, kStore: env.kStore);

void main() {
  group('isAtdrmEnvFileName', () {
    test('matches the atdrm*.env shape, case-insensitively', () {
      expect(isAtdrmEnvFileName('atdrm.env'), isTrue);
      expect(isAtdrmEnvFileName('ATDRM.ENV'), isTrue);
      expect(isAtdrmEnvFileName('atdrm-backup.env'), isTrue);
    });

    test('rejects other shapes', () {
      expect(isAtdrmEnvFileName('myatdrm.env'), isFalse);
      expect(isAtdrmEnvFileName('atdrm.txt'), isFalse);
      expect(isAtdrmEnvFileName('atdrm.env.bak'), isFalse);
      expect(isAtdrmEnvFileName('credentials.env'), isFalse);
    });
  });

  group('selectAtdrmCandidates', () {
    test('offers only files that parse and validate, in name order', () {
      final candidates = selectAtdrmCandidates(
        [
          (name: 'atdrm2.env', bytes: _file(katKInt, katKStore)),
          (name: 'atdrm.env', bytes: _file(katKInt, katKStore)),
          // Parses but fails validation (K_STORE not printable).
          (
            name: 'atdrm-bad.env',
            bytes: _file(katKInt, '000102030405060708090a0b0c0d0e0f'),
          ),
          // Does not parse.
          (name: 'atdrm-junk.env', bytes: Uint8List.fromList([1, 2, 3])),
          // Wrong name shape.
          (name: 'other.env', bytes: _file(katKInt, katKStore)),
        ],
        validate: _validate,
      );
      expect(candidates.map((c) => c.name), ['atdrm.env', 'atdrm2.env']);
      expect(candidates.first.env.kInt, hasLength(16));
    });
  });
}
