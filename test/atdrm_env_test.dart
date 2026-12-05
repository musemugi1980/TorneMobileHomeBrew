/// Tests for the atdrm.env parser.
///
/// All values are synthetic dummies — never real credentials.
/// The K_STORE dummy is the hex of the ASCII string
/// "0123456789abcdef" (16 printable bytes), matching the shape
/// the format expects without being a real key.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

const katKInt = '00112233445566778899aabbccddeeff';
const katKStore = '30313233343536373839616263646566';

void main() {
  group('parseAtdrmEnv format handling', () {
    test('parses the plain two-line form', () {
      final env = parseAtdrmEnv(
        'ATDRM_K_INT=$katKInt\n'
        'ATDRM_K_STORE=$katKStore\n',
      );
      expect(env.kInt, hasLength(16));
      expect(env.kInt.first, 0x00);
      expect(env.kInt.last, 0xff);
      expect(env.kStore, hasLength(16));
      expect(String.fromCharCodes(env.kStore), '0123456789abcdef');
    });

    test('tolerates comments, blank lines and CRLF', () {
      final env = parseAtdrmEnv(
        '# a comment\r\n'
        '; another comment\r\n'
        '\r\n'
        'ATDRM_K_INT=$katKInt\r\n'
        'ATDRM_K_STORE=$katKStore\r\n',
      );
      expect(env.kInt, hasLength(16));
      expect(env.kStore, hasLength(16));
    });

    test('tolerates export prefix, quotes and inline comments', () {
      final env = parseAtdrmEnv(
        'export ATDRM_K_INT="$katKInt" # core key\n'
        "ATDRM_K_STORE='$katKStore'\n",
      );
      expect(env.kInt, hasLength(16));
      expect(env.kStore, hasLength(16));
    });

    test('tolerates whitespace inside the hex value', () {
      final env = parseAtdrmEnv(
        'ATDRM_K_INT = 0011 2233 4455 6677 8899 aabb ccdd eeff\n'
        'ATDRM_K_STORE=$katKStore\n',
      );
      expect(env.kInt, hasLength(16));
      expect(env.kInt.last, 0xff);
    });

    test('ignores unrelated variables', () {
      final env = parseAtdrmEnv(
        'SOMETHING_ELSE=deadbeef\n'
        'ATDRM_K_INT=$katKInt\n'
        'ATDRM_K_STORE=$katKStore\n',
      );
      expect(env.kInt, hasLength(16));
    });

    test('accepts uppercase hex and lowercase names are not required', () {
      final env = parseAtdrmEnv(
        'ATDRM_K_INT=${katKInt.toUpperCase()}\n'
        'ATDRM_K_STORE=${katKStore.toUpperCase()}\n',
      );
      expect(env.kInt.last, 0xff);
    });
  });

  group('parseAtdrmEnv errors', () {
    test('missing variable throws a validation error naming it', () {
      expect(
        () => parseAtdrmEnv('ATDRM_K_INT=$katKInt\n'),
        throwsA(
          isA<NasneError>().having(
            (e) => e.detail,
            'detail',
            contains('ATDRM_K_STORE'),
          ),
        ),
      );
    });

    test('non-hex value throws', () {
      expect(
        () => parseAtdrmEnv(
          'ATDRM_K_INT=zzzz\n'
          'ATDRM_K_STORE=$katKStore\n',
        ),
        throwsA(isA<NasneError>()),
      );
    });

    test('odd-length hex throws', () {
      expect(
        () => parseAtdrmEnv(
          'ATDRM_K_INT=001\n'
          'ATDRM_K_STORE=$katKStore\n',
        ),
        throwsA(isA<NasneError>()),
      );
    });

    test('a line without = throws', () {
      expect(
        () => parseAtdrmEnv('not an assignment\n'),
        throwsA(isA<NasneError>()),
      );
    });

    test('error messages never echo the supplied values', () {
      try {
        parseAtdrmEnv(
          'ATDRM_K_INT=$katKInt\n'
          'ATDRM_K_STORE=not-hex-at-all\n',
        );
        fail('expected a NasneError');
      } on NasneError catch (e) {
        expect(e.detail, isNot(contains(katKInt)));
        expect(e.toString(), isNot(contains('not-hex-at-all')));
      }
    });
  });
}
