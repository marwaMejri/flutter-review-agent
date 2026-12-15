import 'package:flutter_review/src/syntax.dart';
import 'package:test/test.dart';

void main() {
  test('reads code of an older Dart that the latest version refuses', () {
    // Since Dart 3.13, a parameter that declares no field cannot be `final`.
    const String code = 'void f(final int x) {}\n';

    expect(parseDart(code).errors, isEmpty);
    expect(parseDart(code).unit.declarations, hasLength(1));
    expect(dartSyntaxError(code), isNull);
  });

  test('reads code of the latest Dart in the latest version', () {
    const String code = 'class Point(final int x, final int y);\n';

    expect(parseDart(code).errors, isEmpty);
    expect(dartSyntaxError(code), isNull);
  });

  test('gives the first error of code that no version reads', () {
    const String code = 'int f() {\n  return 1\n}\n';

    expect(dartSyntaxError(code), startsWith('line 2: '));
  });

  test('knows the latest version of its analyzer', () {
    expect(latestDartLanguage.major, greaterThanOrEqualTo(3));
  });
}
