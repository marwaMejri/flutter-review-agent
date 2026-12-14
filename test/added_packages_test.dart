import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

const String _pubspec = '''
name: app
dependencies:
  flutter:
    sdk: flutter
  go_router: 18.2.0
  flutter_slidable: ^4.0.0
dev_dependencies:
  mocktail: ^1.0.0
''';

CodeAnswer _check(String diff) => addedPackages(
  files: parseDiff(diff),
  sources: <String, String>{'pubspec.yaml': _pubspec},
);

void main() {
  test('a new version of a package is not an added package', () {
    // As in M2-ok-minor: go_router 18.1.0 to 18.2.0.
    final CodeAnswer a = _check('''
diff --git a/pubspec.yaml b/pubspec.yaml
--- a/pubspec.yaml
+++ b/pubspec.yaml
@@ -4,4 +4,4 @@ dependencies:
     sdk: flutter
-  go_router: 18.1.0
+  go_router: 18.2.0
   flutter_slidable: ^4.0.0
 dev_dependencies:
''');
    expect(a.applies, isFalse);
    expect(a.undecided, isEmpty);
  });

  test('a new package is left to the model, on its line only', () {
    final CodeAnswer a = _check('''
diff --git a/pubspec.yaml b/pubspec.yaml
--- a/pubspec.yaml
+++ b/pubspec.yaml
@@ -4,4 +4,5 @@ dependencies:
     sdk: flutter
   go_router: 18.2.0
+  flutter_slidable: ^4.0.0
 dev_dependencies:
+  mocktail: ^1.0.0
''');
    expect(a.applies, isTrue);
    expect(a.findings, isEmpty);
    expect(a.undecided, <String, Set<int>>{
      'pubspec.yaml': <int>{6},
    });
  });
}
