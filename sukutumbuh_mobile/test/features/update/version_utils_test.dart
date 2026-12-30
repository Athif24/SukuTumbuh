import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/update/utils/version_utils.dart';

void main() {
  group('ParsedVersion.parse', () {
    test('parse versi plain dan awalan v/V', () {
      expect(ParsedVersion.parse('1.2.3'), const ParsedVersion(1, 2, 3));
      expect(ParsedVersion.parse('v1.2.3'), const ParsedVersion(1, 2, 3));
      expect(ParsedVersion.parse('V2.0.1'), const ParsedVersion(2, 0, 1));
    });

    test('mengabaikan build number', () {
      expect(ParsedVersion.parse('1.2.3+45'), const ParsedVersion(1, 2, 3));
      expect(ParsedVersion.parse('v1.2.3+45'), const ParsedVersion(1, 2, 3));
    });

    test('mengembalikan null untuk tag tidak valid', () {
      expect(ParsedVersion.parse(null), isNull);
      expect(ParsedVersion.parse(''), isNull);
      expect(ParsedVersion.parse('v1.2'), isNull);
      expect(ParsedVersion.parse('1.2.3.4'), isNull);
      expect(ParsedVersion.parse('v1.2.beta'), isNull);
      expect(ParsedVersion.parse('release-1.2.3'), isNull);
    });
  });

  group('perbandingan versi numerik', () {
    test('membandingkan major/minor/patch secara numerik', () {
      expect(
        ParsedVersion.parse(
          '1.0.1',
        )!.isNewerThan(ParsedVersion.parse('1.0.0')!),
        isTrue,
      );
      expect(
        ParsedVersion.parse(
          '1.1.0',
        )!.isNewerThan(ParsedVersion.parse('1.0.9')!),
        isTrue,
      );
      expect(
        ParsedVersion.parse(
          '2.0.0',
        )!.isNewerThan(ParsedVersion.parse('1.9.9')!),
        isTrue,
      );
      expect(
        ParsedVersion.parse(
          '1.0.0',
        )!.isNewerThan(ParsedVersion.parse('1.0.0')!),
        isFalse,
      );
      expect(
        ParsedVersion.parse(
          '1.0.0',
        )!.isNewerThan(ParsedVersion.parse('1.0.1')!),
        isFalse,
      );
      expect(
        ParsedVersion.parse(
          '0.10.0',
        )!.isNewerThan(ParsedVersion.parse('0.2.0')!),
        isTrue,
      );
    });
  });

  group('isForceReleaseBody', () {
    test('mendeteksi [FORCE] case-insensitive', () {
      expect(isForceReleaseBody('[FORCE] wajib update'), isTrue);
      expect(isForceReleaseBody('tolong [force] sekarang'), isTrue);
      expect(isForceReleaseBody('ada [FoRcE] di tengah'), isTrue);
      expect(isForceReleaseBody('tanpa tanda'), isFalse);
      expect(isForceReleaseBody(null), isFalse);
    });
  });
}
