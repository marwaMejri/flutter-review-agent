import 'dart:convert';

import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

/// A diff of [path] where the lines of [source] at [added] are added and the
/// others were already there. With no [added], the file is new.
String diffOf(String path, String source, [Set<int>? added]) {
  final List<String> lines = source.split('\n');
  if (lines.last.isEmpty) {
    lines.removeLast();
  }
  final Set<int> plus =
      added ?? <int>{for (int i = 1; i <= lines.length; i++) i};
  final int before = lines.length - plus.length;
  return <String>[
    'diff --git a/$path b/$path',
    if (added == null) '--- /dev/null' else '--- a/$path',
    '+++ b/$path',
    '@@ -${before == 0 ? 0 : 1},$before +1,${lines.length} @@',
    for (int i = 0; i < lines.length; i++)
      '${plus.contains(i + 1) ? '+' : ' '}${lines[i]}',
  ].join('\n');
}

/// An lcov report of [path] where the lines of [hits] can run, each run the
/// given number of times.
String lcovOf(
  String path,
  Map<int, int> hits, [
  Map<int, int> blocks = const <int, int>{},
]) => <String>[
  'SF:$path',
  for (final MapEntry<int, int> e in blocks.entries)
    'BRDA:${e.key},0,0,${e.value}',
  for (final MapEntry<int, int> e in hits.entries) 'DA:${e.key},${e.value}',
  'LF:${hits.length}',
  'LH:${hits.values.where((int h) => h > 0).length}',
  'end_of_record',
].join('\n');

/// The results of `flutter test --file-reporter json:` for the test files
/// [ran]; those of [notLoaded] fail to load. With [finished] false, the run
/// was stopped before its end.
String resultsOf(
  List<String> ran, {
  Set<String> notLoaded = const <String>{},
  bool finished = true,
}) {
  final List<Map<String, Object?>> events = <Map<String, Object?>>[
    <String, Object?>{'type': 'start', 'protocolVersion': '0.1.1'},
  ];
  int id = 1;
  for (int i = 0; i < ran.length; i++) {
    final String path = '/home/runner/work/app/app/${ran[i]}';
    events
      ..add(<String, Object?>{
        'type': 'suite',
        'suite': <String, Object?>{'id': i, 'platform': 'vm', 'path': path},
      })
      ..add(<String, Object?>{
        'type': 'testStart',
        'test': <String, Object?>{
          'id': id,
          'name': 'loading $path',
          'suiteID': i,
        },
      })
      ..add(<String, Object?>{
        'type': 'testDone',
        'testID': id,
        'result': notLoaded.contains(ran[i]) ? 'error' : 'success',
        'hidden': true,
      });
    id++;
  }
  if (finished) {
    events.add(<String, Object?>{'type': 'done', 'success': true});
  }
  return events.map(jsonEncode).join('\n');
}

typedef Decision = ({bool applies, List<Finding> findings, String reason});

/// T3 on [diff], with the coverage report [hits] of `lib/` files, and the
/// results of a run of [ran] (all of [testFiles] by default).
Decision t3(
  Map<String, String> sources,
  String diff,
  Map<String, Map<int, int>>? hits, {
  List<String> testFiles = const <String>['test/a_test.dart'],
  List<String>? ran,
  Set<String> notLoaded = const <String>{},
  bool finished = true,
  bool withResults = true,
}) => untestedCode(
  files: parseDiff(diff),
  sources: sources,
  coverage: hits == null
      ? null
      : readCoverage(
          <CoverageReport>[
            (
              path: 'coverage/lcov.info',
              content: hits.entries
                  .map(
                    (MapEntry<String, Map<int, int>> e) =>
                        lcovOf(e.key, e.value),
                  )
                  .join('\n'),
            ),
          ],
          (String path) => sources[path],
          results: withResults
              ? <TestResults>[
                  (
                    path: 'test-results.json',
                    content: resultsOf(
                      ran ?? testFiles,
                      notLoaded: notLoaded,
                      finished: finished,
                    ),
                  ),
                ]
              : const <TestResults>[],
          testFiles: testFiles,
        ),
);

const String service = '''
class Prices {
  int total(List<int> items) {
    var sum = 0;
    for (final int i in items) {
      sum += i;
    }
    return sum;
  }

  int discount(int total) {
    if (total > 100) {
      return total ~/ 10;
    }
    return 0;
  }
}
''';

const Map<int, int> totalRan = <int, int>{3: 4, 4: 4, 5: 8, 7: 4};

void main() {
  group('readCoverage', () {
    test('gives the lines of each file by its path in the project', () {
      final Map<String, String> files = <String, String>{
        'lib/prices.dart': service,
        'packages/core/pubspec.yaml': 'name: core',
        'packages/core/lib/a.dart': 'int a() {\n  return 1;\n}\n',
      };
      final Coverage c = readCoverage(
        <CoverageReport>[
          (
            path: 'coverage/lcov.info',
            content: lcovOf('lib/prices.dart', <int, int>{3: 2, 4: 0}),
          ),
          (
            path: 'packages/core/coverage/lcov.info',
            content: lcovOf(
              '/home/runner/work/app/packages/core/lib/a.dart',
              <int, int>{2: 1},
            ),
          ),
        ],
        (String path) => files[path],
        results: <TestResults>[
          (path: 'test-results.json', content: resultsOf(<String>[])),
          (
            path: 'packages/core/test-results.json',
            content: resultsOf(<String>[]),
          ),
        ],
      );
      expect(c.problem, isNull);
      expect(c.measured, <String>{'', 'packages/core/'});
      expect(c.lines['lib/prices.dart'], <int, int>{3: 2, 4: 0});
      expect(c.lines['packages/core/lib/a.dart'], <int, int>{2: 1});
    });

    test('is not used when it is not about this code', () {
      String? problem(String lcov) => readCoverage(<CoverageReport>[
        (path: 'coverage/lcov.info', content: lcov),
      ], (String path) => path == 'lib/prices.dart' ? service : null).problem;
      expect(
        problem(lcovOf('lib/old.dart', <int, int>{1: 1})),
        contains('is not in the project'),
      );
      expect(
        problem(lcovOf('lib/prices.dart', <int, int>{99: 1})),
        contains('past the end of the file'),
      );
      // Line 9 is empty: the report was written for another version.
      expect(
        problem(lcovOf('lib/prices.dart', <int, int>{9: 1})),
        contains('empty'),
      );
      expect(problem(''), contains('missing, or holds no file'));
      expect(
        readCoverage(const <CoverageReport>[], (String path) => null).problem,
        'no coverage report was given',
      );
    });

    test('does not look at the generated files of a report', () {
      // OneXray, memex: `flutter test` writes the localizations again, and
      // the checkout does not hold them, or holds another version.
      final Coverage c = readCoverage(<CoverageReport>[
        (
          path: 'coverage/lcov.info',
          content:
              '${lcovOf('lib/l10n/app_localizations.dart', <int, int>{6060: 1})}\n'
              '${lcovOf('lib/prices.dart', <int, int>{3: 1})}',
        ),
      ], (String path) => path == 'lib/prices.dart' ? service : null);
      expect(c.problem, isNull);
    });
  });

  group('T3 is not measured', () {
    final Map<String, String> sources = <String, String>{
      'lib/prices.dart': service,
    };
    final String diff = diffOf('lib/prices.dart', service, <int>{11, 12});
    final Map<String, Map<int, int>> hits = <String, Map<int, int>>{
      'lib/prices.dart': <int, int>{...totalRan, 11: 0, 12: 0, 14: 0},
    };

    test('with no report', () {
      final Decision d = t3(sources, diff, null);
      expect(d.applies, isTrue);
      expect(d.findings, isEmpty);
      expect(d.reason, startsWith('Not measured: no coverage report'));
    });

    test('with a report of another version of the code', () {
      final Decision d = t3(sources, diff, <String, Map<int, int>>{
        'lib/prices.dart': <int, int>{1: 1, 9: 0},
      });
      expect(d.findings, isEmpty);
      expect(d.reason, contains('another version of the code'));
    });

    test('with no test results', () {
      final Decision d = t3(sources, diff, hits, withResults: false);
      expect(d.findings, isEmpty);
      expect(d.reason, contains('no test results were given'));
    });

    test('when a test file did not load', () {
      // OneXray #294: the test that checks `catalogIsEmpty` did not compile,
      // and the report showed its code as code that no test runs.
      final Decision d = t3(
        sources,
        diff,
        hits,
        testFiles: <String>['test/a_test.dart', 'test/b_test.dart'],
        notLoaded: <String>{'test/b_test.dart'},
      );
      expect(d.findings, isEmpty);
      expect(d.reason, contains('1 test file(s) did not load'));
      expect(d.reason, contains('`test/b_test.dart`'));
    });

    test('when a test file of the project did not run', () {
      final Decision d = t3(
        sources,
        diff,
        hits,
        testFiles: <String>['test/a_test.dart', 'test/b_test.dart'],
        ran: <String>['test/a_test.dart'],
      );
      expect(d.findings, isEmpty);
      expect(d.reason, contains('did not run (`test/b_test.dart`)'));
    });

    test('but not when the missing test file runs on one platform only', () {
      // novel-sound: `@TestOn('windows')` does not run on macOS or Linux.
      final Map<String, String> withTests = <String, String>{
        ...sources,
        'test/a_test.dart': 'void main() {}',
        'test/windows_test.dart':
            "@TestOn('windows')\nlibrary;\n\n"
            "import 'package:test/test.dart';\nvoid main() {}",
      };
      final Decision d = t3(
        withTests,
        diff,
        hits,
        testFiles: <String>['test/a_test.dart', 'test/windows_test.dart'],
        ran: <String>['test/a_test.dart'],
      );
      expect(d.reason, startsWith('Checked by the code of the agent'));
      expect(d.findings, hasLength(1));
    });

    test('when the run did not finish', () {
      final Decision d = t3(sources, diff, hits, finished: false);
      expect(d.findings, isEmpty);
      expect(d.reason, contains('did not finish'));
    });

    test('in a package with no report, the others are measured', () {
      final Map<String, String> two = <String, String>{
        'packages/core/pubspec.yaml': 'name: core',
        'packages/core/lib/prices.dart': service,
        'lib/a.dart': 'int a() {\n  return 1;\n}\n',
      };
      final Decision d = t3(
        two,
        diffOf('packages/core/lib/prices.dart', service),
        <String, Map<int, int>>{
          'lib/a.dart': <int, int>{2: 1},
        },
      );
      expect(d.findings, isEmpty);
      expect(d.reason, contains('no coverage report for the package'));
    });
  });

  group('T3 decided by the coverage of the tests', () {
    test('flags a new method that never ran', () {
      final Decision d = t3(
        <String, String>{'lib/prices.dart': service},
        diffOf('lib/prices.dart', service, <int>{9, 10, 11, 12, 13, 14, 15}),
        <String, Map<int, int>>{
          'lib/prices.dart': <int, int>{...totalRan, 11: 0, 12: 0, 14: 0},
        },
      );
      expect(d.applies, isTrue);
      expect(d.findings, hasLength(1));
      expect(d.findings.single.line, 11);
      expect(
        d.findings.single.message,
        startsWith(
          '`Prices.discount`, added by this pull request, never ran in the '
          'tests (coverage report `coverage/lcov.info`: 0 of its 3 lines that '
          'can run).',
        ),
      );
      expect(d.reason, contains('0 of the 3 added lines'));
    });

    test('does not flag a function where one added line ran, and flags the '
        'added branch that never ran', () {
      final Decision d = t3(
        <String, String>{'lib/prices.dart': service},
        diffOf('lib/prices.dart', service, <int>{11, 12, 13, 14}),
        <String, Map<int, int>>{
          'lib/prices.dart': <int, int>{11: 2, 12: 0, 14: 2},
        },
      );
      expect(d.reason, contains('2 of the 3 added lines'));
      expect(d.findings, hasLength(1));
      expect(d.findings.single.line, 12);
      expect(
        d.findings.single.message,
        startsWith(
          'The branch of `if (total > 100)`, in `Prices.discount`, never ran '
          'in the tests, while the rest of the function did',
        ),
      );
    });

    test('does not flag a branch that ran, or that shares its line', () {
      const String code = '''
class Cart {
  int count(List<int> items) {
    if (items.isEmpty) return 0;
    final int n = items.length;
    return n > 9 ? 9 : n;
  }
}
''';
      final Decision d = t3(
        <String, String>{'lib/cart.dart': code},
        diffOf('lib/cart.dart', code, <int>{3, 4, 5}),
        <String, Map<int, int>>{
          'lib/cart.dart': <int, int>{3: 2, 4: 2, 5: 2},
        },
      );
      expect(d.findings, isEmpty);
    });

    test('reads the blocks of --branch-coverage for a branch on the line of '
        'its condition, and leaves out a branch that only returns', () {
      const String code = '''
class Cache {
  int? value;
  bool busy = false;

  int read() {
    if (value != null) return value!;
    return load();
  }

  void save() {
    if (busy) return;
    write(value);
  }
}
''';
      Decision decide(Map<int, int> blocks) => untestedCode(
        files: parseDiff(diffOf('lib/cache.dart', code, <int>{6, 11})),
        sources: <String, String>{'lib/cache.dart': code},
        coverage: readCoverage(
          <CoverageReport>[
            (
              path: 'coverage/lcov.info',
              content: lcovOf(
                'lib/cache.dart',
                <int, int>{6: 3, 7: 3, 11: 2, 12: 2},
                <int, int>{5: 3, 10: 2, 11: 0, ...blocks},
              ),
            ),
          ],
          (String path) => path == 'lib/cache.dart' ? code : null,
          results: <TestResults>[
            (path: 'test-results.json', content: resultsOf(<String>[])),
          ],
        ),
      );
      // Line 6 ran, and its branch `return value!` never did. The branch of
      // line 11 only returns: it has no result to check.
      final Decision never = decide(<int, int>{6: 0});
      expect(never.findings, hasLength(1));
      expect(never.findings.single.line, 6);
      expect(
        never.findings.single.message,
        startsWith('The branch of `if (value != null)`, in `Cache.read`'),
      );
      expect(decide(<int, int>{6: 1}).findings, isEmpty);
    });

    test('flags a branch of `? :` on its own line, and a branch in a '
        'function written inside only when that function ran', () {
      const String code = '''
class Label {
  String of(int n) {
    final String name = n > 0
        ? 'some'
        : 'none';
    return build((int x) {
      if (x > 9) {
        log(x);
      }
      return name;
    });
  }
}
''';
      Decision decide(Map<int, int> hits) => t3(
        <String, String>{'lib/label.dart': code},
        diffOf('lib/label.dart', code, <int>{3, 4, 5, 7, 8, 9}),
        <String, Map<int, int>>{'lib/label.dart': hits},
      );
      // The closure never ran: only the `:` branch is flagged.
      final Decision closureNever = decide(<int, int>{
        3: 2,
        4: 2,
        5: 0,
        6: 2,
        7: 0,
        8: 0,
        10: 0,
      });
      expect(
        <int>[for (final Finding f in closureNever.findings) f.line],
        <int>[5],
      );
      expect(
        closureNever.findings.single.message,
        startsWith('The `:` branch of `n > 0 ? ... : ...`, in `Label.of`'),
      );
      // The closure ran, and not its branch.
      final Decision closureRan = decide(<int, int>{
        3: 2,
        4: 2,
        5: 0,
        6: 2,
        7: 1,
        8: 0,
        10: 1,
      });
      expect(
        <int>{for (final Finding f in closureRan.findings) f.line},
        <int>{5, 8},
      );
    });

    test('flags the lines added to a method when none of them ran', () {
      const String code = '''
class Cart {
  int count(List<int> items) {
    if (items.isEmpty) {
      log('empty');
      return 0;
    }
    return items.length;
  }
}
''';
      final Decision d = t3(
        <String, String>{'lib/cart.dart': code},
        diffOf('lib/cart.dart', code, <int>{3, 4, 5, 6}),
        <String, Map<int, int>>{
          'lib/cart.dart': <int, int>{3: 0, 4: 0, 5: 0, 7: 0},
        },
      );
      expect(d.findings, hasLength(1));
      expect(
        d.findings.single.message,
        startsWith(
          'The 3 lines that this pull request adds to `Cart.count` never ran',
        ),
      );
    });

    test('flags the code of a file that no test loads, not its data', () {
      const String code = '''
class Sync {
  const Sync({required this.url});

  final String url;

  Future<void> upload() async {
    await send(url);
  }
}
''';
      // A file of the same package is in the report: the tests ran.
      final Decision d = t3(
        <String, String>{'lib/sync.dart': code, 'lib/prices.dart': service},
        diffOf('lib/sync.dart', code),
        <String, Map<int, int>>{
          'lib/prices.dart': <int, int>{3: 1},
        },
      );
      expect(d.findings, hasLength(1));
      expect(d.findings.single.line, 7);
      expect(d.findings.single.message, contains('`Sync.upload`, added'));
      expect(d.findings.single.message, contains('No test loads'));
    });

    test('leaves out the code that the pull request moves', () {
      // `total` moves from lib/old.dart to lib/prices.dart, with no test.
      const String moved = '''
class Prices {
  int total(List<int> items) {
    var sum = 0;
    for (final int i in items) {
      sum += i;
    }
    return sum;
  }
}
''';
      String diff(String changedLine) => <String>[
        'diff --git a/lib/old.dart b/lib/old.dart',
        'deleted file mode 100644',
        '--- a/lib/old.dart',
        '+++ /dev/null',
        '@@ -1,4 +0,0 @@',
        '-int total(List<int> items) {',
        '-  var sum = 0;',
        '-  for (final int i in items) {',
        '-    sum += i;',
        diffOf('lib/prices.dart', moved.replaceFirst('sum += i;', changedLine)),
      ].join('\n');
      Decision decide(String changedLine) => untestedCode(
        files: parseDiff(diff(changedLine)),
        deleted: parseDeletedFiles(diff(changedLine)),
        sources: <String, String>{
          'lib/prices.dart': moved.replaceFirst('sum += i;', changedLine),
        },
        coverage: readCoverage(
          <CoverageReport>[
            (
              path: 'coverage/lcov.info',
              content: lcovOf('lib/prices.dart', <int, int>{
                3: 0,
                4: 0,
                5: 0,
                7: 0,
              }),
            ),
          ],
          (String path) => path == 'lib/prices.dart'
              ? moved.replaceFirst('sum += i;', changedLine)
              : null,
          results: <TestResults>[
            (path: 'test-results.json', content: resultsOf(<String>[])),
          ],
        ),
      );
      // Moved as it was: only `return sum;` is new, and it never ran.
      final Decision same = decide('sum += i;');
      expect(same.findings, hasLength(1));
      expect(
        same.findings.single.message,
        startsWith('The line that this pull request adds to `Prices.total`'),
      );
      // Moved with a changed line: the changed line and `return sum;`.
      final Decision changed = decide('sum += i * 2;');
      expect(
        changed.findings.single.message,
        startsWith('The 2 lines that this pull request adds to `Prices.total`'),
      );
    });

    test('leaves out a function that `dart format` only wraps again', () {
      const String after = '''
class Release {
  String label(String version, String date) {
    return format(
      version,
      date,
    );
  }
}
''';
      String diff(String newCall) => <String>[
        'diff --git a/lib/release.dart b/lib/release.dart',
        '--- a/lib/release.dart',
        '+++ b/lib/release.dart',
        '@@ -1,6 +1,9 @@',
        ' class Release {',
        '   String label(String version, String date) {',
        '-    return format(version, date);',
        '+    return $newCall(',
        '+      version,',
        '+      date,',
        '+    );',
        '   }',
        ' }',
      ].join('\n');
      Decision decide(String newCall) => t3(
        <String, String>{
          'lib/release.dart': after.replaceFirst('format(', '$newCall('),
        },
        diff(newCall),
        <String, Map<int, int>>{
          'lib/release.dart': <int, int>{3: 0},
        },
      );
      expect(decide('format').findings, isEmpty);
      // The same wrap, and another function called: new code.
      expect(decide('formatShort').findings, hasLength(1));
    });

    test('names a setter and an operator as Dart does', () {
      const String code = '''
class Money {
  int cents = 0;
  set euros(int v) => cents = v * 100;
  Money operator +(Money o) => Money();
}
''';
      final Decision d = t3(
        <String, String>{'lib/money.dart': code},
        diffOf('lib/money.dart', code),
        <String, Map<int, int>>{
          'lib/money.dart': <int, int>{3: 0, 4: 0},
        },
      );
      expect(<String>[
        for (final Finding f in d.findings)
          RegExp('`([^`]+)`').firstMatch(f.message)!.group(1)!,
      ], unorderedEquals(<String>['Money.euros=', 'Money.operator +']));
    });

    test('says when the integration tests did not run', () {
      final Decision d = t3(
        <String, String>{'lib/prices.dart': service},
        diffOf('lib/prices.dart', service, <int>{11, 12, 13, 14}),
        <String, Map<int, int>>{
          'lib/prices.dart': <int, int>{11: 0, 12: 0, 14: 0},
        },
        testFiles: <String>[
          'test/a_test.dart',
          'integration_test/app_test.dart',
        ],
        ran: <String>['test/a_test.dart'],
      );
      expect(
        d.findings.single.message,
        contains(
          'The tests of `integration_test/` did not run and are not in the '
          'report.',
        ),
      );
    });

    test('does not apply to generated files, tests, or ignored lines', () {
      const String generated =
          '// GENERATED CODE - DO NOT MODIFY BY HAND\n'
          'int a() {\n  return 1;\n}\n';
      expect(
        t3(
          <String, String>{'lib/a.g.dart': generated},
          diffOf('lib/a.g.dart', generated),
          <String, Map<int, int>>{},
        ).applies,
        isFalse,
      );
      const String ignored = '''
class Log {
  void write(String s) {
    print(s); // coverage:ignore-line
  }
}
''';
      final Decision d = t3(
        <String, String>{'lib/log.dart': ignored},
        diffOf('lib/log.dart', ignored, <int>{3}),
        <String, Map<int, int>>{
          'lib/log.dart': <int, int>{3: 0},
        },
      );
      expect(d.findings, isEmpty);
    });

    test('gives at most 3 remarks: functions, then build methods, then '
        'branches, then catch blocks; the largest first', () {
      const String code = '''
class Repo {
  void small() {
    log(1);
  }

  void large() {
    log(1);
    log(2);
  }

  Future<void> save() async {
    try {
      await send();
    } catch (e) {
      log(e);
    }
  }
}

class View {
  Widget build(BuildContext context) {
    log(1);
    log(2);
    log(3);
    return const Text('a');
  }
}
''';
      final Decision d = t3(
        <String, String>{'lib/repo.dart': code},
        diffOf('lib/repo.dart', code),
        <String, Map<int, int>>{
          'lib/repo.dart': <int, int>{
            3: 0,
            7: 0,
            8: 0,
            13: 1,
            15: 0,
            22: 0,
            23: 0,
            24: 0,
            25: 0,
          },
        },
      );
      expect(
        <String>[
          for (final Finding f in d.findings)
            RegExp('`([^`]+)`').firstMatch(f.message)!.group(1)!,
        ],
        <String>['Repo.large', 'Repo.small', 'View.build'],
      );
      expect(
        d.findings.last.message,
        endsWith(
          'The same holds for: the `catch` block in `Repo.save` (line 15).',
        ),
      );
    });
  });
}
