import 'package:birdhouse/pair_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a code round-trips through link build and parse', () {
    const code = 'ABCD2345';
    final link = buildPairLink(code);
    expect(link, 'birdhouse://pair/ABCD2345');
    expect(parsePairLink(link), code);
  });

  test('a bare code parses as itself', () {
    expect(parsePairLink('ABCD2345'), 'ABCD2345');
  });

  test('case and separators normalise like the server', () {
    expect(parsePairLink('birdhouse://pair/abcd-2345'), 'ABCD2345');
    expect(parsePairLink(' abcd 2345 '), 'ABCD2345');
    expect(normalisePairCode('ab-cd 23#45'), 'ABCD2345');
  });

  test('another scheme is not an invite', () {
    expect(parsePairLink('https://example.com/pair/ABCD2345'), isNull);
    expect(parsePairLink('birdhouse://widget/canvas'), isNull);
    expect(parsePairLink('birdhouse://pair'), isNull);
  });

  test('wrong lengths and garbage are refused, never joined', () {
    expect(parsePairLink(''), isNull);
    expect(parsePairLink('ABCD234'), isNull); // 7 chars
    expect(parsePairLink('ABCD23456'), isNull); // 9 chars
    expect(parsePairLink('not a qr code at all'), isNull);
    expect(parsePairLink('birdhouse://pair/!!!'), isNull);
  });
}
