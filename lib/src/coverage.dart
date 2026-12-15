import 'dart:convert';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import 'changes.dart';
import 'diff.dart';
import 'findings.dart';
import 'packages.dart';

/// A file written by the tests of the project, with [path], its path in the
/// project: a coverage report in the lcov format that
/// `flutter test --coverage` writes (`coverage/lcov.info`), or the results
/// of the tests that `flutter test --file-reporter json:test-results.json`
/// writes.
typedef CoverageReport = ({String path, String content});

/// The results of the tests, in the JSON format of `--file-reporter json:`.
typedef TestResults = CoverageReport;

/// The lines that the tests ran, read in the coverage reports of the
/// project, and the packages where they can be trusted.
class Coverage {
  Coverage._({
    required this.lines,
    required this.blocks,
    required this.measured,
    required this.notMeasured,
    required this.integrationNotRun,
    required this.reports,
    this.problem,
  });

  /// For each file of a report, by its path in the project: the lines that
  /// can run, and how many times the tests ran each one.
  final Map<String, Map<int, int>> lines;

  /// For each file of a report, the blocks of code that start on each line
  /// (`BRDA` of `--branch-coverage`), and how many times each one ran: the
  /// branch of `if (busy) return;` is a block that starts on the line of
  /// its condition, and that can run 0 times while the line runs.
  final Map<String, Map<int, List<int>>> blocks;

  /// The packages whose report can be trusted: every test file of the
  /// package ran, and loaded. `''` is the package at the top of the project.
  final Set<String> measured;

  /// The packages whose report cannot be trusted, with why.
  final Map<String, String> notMeasured;

  /// The packages that have tests under `integration_test/` that did not
  /// run.
  final Set<String> integrationNotRun;

  /// The paths of the reports.
  final List<String> reports;

  /// Why nothing can be measured, or null.
  final String? problem;
}

/// The package of the file at [path]: the nearest folder above it that holds
/// a `pubspec.yaml`, such as `packages/app/` for
/// `packages/app/coverage/lcov.info`; `''` for the top of the project.
String _packageOf(String path, String? Function(String path) read) {
  final List<String> parts = path.split('/')..removeLast();
  while (parts.isNotEmpty) {
    final String folder = parts.map((String p) => '$p/').join();
    if (read('${folder}pubspec.yaml') != null) {
      return folder;
    }
    parts.removeLast();
  }
  return '';
}

/// The path in the project of a file named by a report or by the results of
/// [package]: given from the folder of the package (`lib/a.dart`), or as a
/// full path of the machine where the tests ran, cut at its last [folder]
/// (`lib`, `test` or `integration_test`).
String _projectPath(String package, String file, List<String> folders) {
  String path = file.replaceAll(r'\', '/');
  if (path.startsWith('file://')) {
    path = Uri.parse(path).toFilePath();
  }
  if (path.startsWith('./')) {
    path = path.substring(2);
  }
  if (path.startsWith('/') || RegExp('^[A-Za-z]:/').hasMatch(path)) {
    int cut = -1;
    for (final String folder in folders) {
      final int at = path.lastIndexOf('/$folder/');
      if (at > cut) {
        cut = at;
      }
    }
    if (cut < 0) {
      return path;
    }
    path = path.substring(cut + 1);
  }
  return '$package$path';
}

/// What the results of the tests of one package say: the test files that
/// ran, those that did not load, and whether the run finished.
typedef _Run = ({Set<String> ran, Set<String> notLoaded, bool finished});

/// Reads the results of `flutter test --file-reporter json:...`: one JSON
/// event a line. A test file that does not load is a hidden test named
/// `loading <path>` that ends with an error. The run finished when the last
/// event, `done`, is there.
_Run? _readResults(String package, String content) {
  final Set<String> ran = <String>{};
  final Set<String> notLoaded = <String>{};
  final Map<int, String> suites = <int, String>{};
  final Map<int, ({String name, int suite})> tests =
      <int, ({String name, int suite})>{};
  bool finished = false;
  bool events = false;
  for (final String line in const LineSplitter().convert(content)) {
    if (!line.trimLeft().startsWith('{')) {
      continue;
    }
    final Object? event;
    try {
      event = jsonDecode(line);
    } on FormatException {
      return null;
    }
    if (event is! Map<String, Object?>) {
      continue;
    }
    events = true;
    switch (event['type']) {
      case 'suite':
        final Object? suite = event['suite'];
        if (suite is Map<String, Object?> &&
            suite['id'] is int &&
            suite['path'] is String) {
          final String path = _projectPath(
            package,
            suite['path']! as String,
            const <String>['test', 'integration_test'],
          );
          suites[suite['id']! as int] = path;
          ran.add(path);
        }
      case 'testStart':
        final Object? test = event['test'];
        if (test is Map<String, Object?> &&
            test['id'] is int &&
            test['name'] is String &&
            test['suiteID'] is int) {
          tests[test['id']! as int] = (
            name: test['name']! as String,
            suite: test['suiteID']! as int,
          );
        }
      case 'testDone':
        final ({String name, int suite})? test = tests[event['testID']];
        if (test != null &&
            test.name.startsWith('loading ') &&
            event['result'] == 'error') {
          final String? path = suites[test.suite];
          if (path != null) {
            notLoaded.add(path);
          }
        }
      case 'done':
        finished = true;
    }
  }
  return events ? (ran: ran, notLoaded: notLoaded, finished: finished) : null;
}

String _list(Iterable<String> paths) {
  final List<String> all = paths.toList()..sort();
  final String shown = all.take(3).map((String p) => '`$p`').join(', ');
  return all.length > 3 ? '$shown and ${all.length - 3} more' : shown;
}

/// Whether the test file [source] declares, before its code, the platforms
/// it runs on (`@TestOn('windows')`) or that it is skipped (`@Skip()`).
bool _runsOnlySomewhere(String? source) {
  if (source == null) {
    return false;
  }
  final int code =
      RegExp(
        r'^\s*(import|export|part|void|Future)\b',
        multiLine: true,
      ).firstMatch(source)?.start ??
      source.length;
  return RegExp(
    r'^\s*@(TestOn|Skip)\(',
    multiLine: true,
  ).hasMatch(source.substring(0, code));
}

/// Reads the coverage [reports] and the test [results] of the project.
/// [read] gives the code of a file of the project, as the pull request
/// leaves it; [testFiles] are the test files of the project
/// (`*_test.dart` under `test/` and `integration_test/` of each package).
///
/// Nothing is measured with no report, or when a report is not about this
/// code: a file that the project does not have, or a line that cannot run
/// (past the end of its file, empty, or a comment), as in a report written
/// before the last commit. Generated files are not looked at for this: the
/// tests can write them again.
///
/// A package is measured only when its results say that every test file
/// under its `test/` ran and loaded, and that the run finished: a test that
/// does not load, or does not run, would make the code that it runs look
/// like code that no test runs. A test file marked `@TestOn(...)` or
/// `@Skip(...)` can be absent: it does not run on every machine.
Coverage readCoverage(
  List<CoverageReport> reports,
  String? Function(String path) read, {
  List<TestResults> results = const <TestResults>[],
  List<String> testFiles = const <String>[],
}) {
  final List<String> paths = <String>[
    for (final CoverageReport r in reports) r.path,
  ];
  Coverage unusable(String why) => Coverage._(
    lines: const <String, Map<int, int>>{},
    blocks: const <String, Map<int, List<int>>>{},
    measured: const <String>{},
    notMeasured: const <String, String>{},
    integrationNotRun: const <String>{},
    reports: paths,
    problem: why,
  );
  if (reports.isEmpty) {
    return unusable('no coverage report was given');
  }
  final Map<String, Map<int, int>> lines = <String, Map<int, int>>{};
  final Map<String, Map<int, List<int>>> blocks =
      <String, Map<int, List<int>>>{};
  final Set<String> covered = <String>{};
  for (final CoverageReport report in reports) {
    final String package = _packageOf(report.path, read);
    covered.add(package);
    Map<int, int>? current;
    Map<int, List<int>>? currentBlocks;
    int files = 0;
    for (final String raw in report.content.split('\n')) {
      final String line = raw.trim();
      if (line.startsWith('SF:')) {
        final String path = _projectPath(
          package,
          line.substring(3).trim(),
          const <String>['lib'],
        );
        current = lines.putIfAbsent(path, () => <int, int>{});
        currentBlocks = blocks.putIfAbsent(path, () => <int, List<int>>{});
        files++;
      } else if (line.startsWith('DA:') && current != null) {
        final List<String> parts = line.substring(3).split(',');
        final int? number = int.tryParse(parts.first);
        final int? hits = parts.length > 1 ? int.tryParse(parts[1]) : null;
        if (number == null || hits == null) {
          return unusable(
            'the report `${report.path}` has a line that is not lcov: '
            '`$line`',
          );
        }
        current[number] = (current[number] ?? 0) + hits;
      } else if (line.startsWith('BRDA:') && currentBlocks != null) {
        // BRDA:<line>,<block>,<branch>,<times or ->
        final List<String> parts = line.substring(5).split(',');
        final int? number = int.tryParse(parts.first);
        if (number != null && parts.length == 4) {
          currentBlocks
              .putIfAbsent(number, () => <int>[])
              .add(int.tryParse(parts[3]) ?? 0);
        }
      } else if (line == 'end_of_record') {
        current = null;
        currentBlocks = null;
      }
    }
    if (files == 0) {
      return unusable(
        'the report `${report.path}` is missing, or holds no file',
      );
    }
  }
  for (final MapEntry<String, Map<int, int>> file in lines.entries) {
    final String? code = read(file.key);
    // A generated file can be written again when the tests run (the
    // localizations of `flutter gen-l10n`): T3 does not read it, and its
    // lines do not say whether the report is about this code.
    if (isGeneratedFile(file.key, code ?? '')) {
      continue;
    }
    if (code == null) {
      return unusable(
        '`${file.key}`, in the report, is not in the project: the report is '
        'not about this code',
      );
    }
    final List<String> text = code.split('\n');
    for (final int number in file.value.keys) {
      final String? at = number <= text.length ? text[number - 1].trim() : null;
      if (at == null || at.isEmpty || at.startsWith('//')) {
        return unusable(
          'the report gives line $number of `${file.key}` as a line that '
          'runs, and this line is '
          '${at == null
              ? 'past the end of the file'
              : at.isEmpty
              ? 'empty'
              : 'a comment'}: '
          'the report was written for another version of the code',
        );
      }
    }
  }

  // The results of the tests, by package.
  final Map<String, _Run> runs = <String, _Run>{};
  final Map<String, String> notMeasured = <String, String>{};
  for (final TestResults r in results) {
    final String package = _packageOf(r.path, read);
    final _Run? run = _readResults(package, r.content);
    if (run == null) {
      notMeasured[package] =
          'the test results `${r.path}` are missing, or are not the JSON of '
          '`--file-reporter json:`';
      continue;
    }
    final _Run? before = runs[package];
    runs[package] = before == null
        ? run
        : (
            ran: <String>{...before.ran, ...run.ran},
            notLoaded: <String>{...before.notLoaded, ...run.notLoaded},
            finished: before.finished && run.finished,
          );
  }
  final Set<String> measured = <String>{};
  final Set<String> integrationNotRun = <String>{};
  for (final String package in covered) {
    if (notMeasured.containsKey(package)) {
      continue;
    }
    final _Run? run = runs[package];
    if (run == null) {
      notMeasured[package] =
          'no test results were given for this package '
          '(`flutter test --file-reporter json:test-results.json`): the agent '
          'cannot check that every test loaded and ran';
      continue;
    }
    if (!run.finished) {
      notMeasured[package] =
          'the test run did not finish (no `done` event in the results)';
      continue;
    }
    if (run.notLoaded.isNotEmpty) {
      notMeasured[package] =
          '${run.notLoaded.length} test file(s) did not load '
          '(${_list(run.notLoaded)}): the code that they test would look like '
          'code that no test runs';
      continue;
    }
    final List<String> unit = <String>[
      for (final String f in testFiles)
        if (packageRoot(f) == package && inPackage(f).startsWith('test/')) f,
    ];
    // A test file that says which platforms it runs on (`@TestOn('windows')`)
    // or that it is skipped (`@Skip(...)`) does not run everywhere: its
    // absence does not cut the report.
    final List<String> missing = <String>[
      for (final String f in unit)
        if (!run.ran.contains(f) && !_runsOnlySomewhere(read(f))) f,
    ];
    if (missing.isNotEmpty) {
      notMeasured[package] =
          '${missing.length} test file(s) of the package did not run '
          '(${_list(missing)}): the report holds a part of the tests only';
      continue;
    }
    final List<String> integration = <String>[
      for (final String f in testFiles)
        if (packageRoot(f) == package &&
            inPackage(f).startsWith('integration_test/'))
          f,
    ];
    if (integration.isNotEmpty && !integration.any(run.ran.contains)) {
      integrationNotRun.add(package);
    }
    measured.add(package);
  }
  return Coverage._(
    lines: lines,
    blocks: blocks,
    measured: measured,
    notMeasured: notMeasured,
    integrationNotRun: integrationNotRun,
    reports: paths,
  );
}

/// Whether [path], with its code [source], is made by a tool: Dart code
/// generated from another file (see [generatedSuffixes]), the
/// localizations, or a file that says it is generated.
bool isGeneratedFile(String path, String source) =>
    generatedSuffixes.any(path.endsWith) ||
    path.contains('/l10n/') ||
    path.contains('/generated/') ||
    source.trimLeft().startsWith('// GENERATED') ||
    source.contains('// GENERATED CODE - DO NOT MODIFY') ||
    _generatedHeader(source);

/// Whether the comment at the top of [source] says that a tool wrote the
/// file and that it is not edited by hand: `// AUTO GENERATED FILE, DO NOT
/// EDIT.` (ffigen), `// Autogenerated by jnigen. DO NOT EDIT!`,
/// `// GENERATED BY drift_dev, DO NOT MODIFY.`
bool _generatedHeader(String source) {
  final String header = source
      .split('\n')
      .take(10)
      .takeWhile(
        (String l) => l.trim().isEmpty || l.trimLeft().startsWith('//'),
      )
      .join('\n')
      .toLowerCase();
  return RegExp(r'auto-?\s?generated|generated (by|from|file|code)')
          .hasMatch(header) &&
      RegExp(r'do not (edit|modify)').hasMatch(header);
}

/// A function of a file: a top-level function, or a method, a getter, a
/// setter or a constructor of a class, a mixin, an enum or an extension.
/// [bodyFirst] and [bodyLast] are the lines of the code of its body: its
/// statements, or its expression after `=>`; null when it has none
/// (abstract, or a constructor with no body).
typedef _Function = ({
  String name,
  int nameLine,
  int first,
  int last,
  int? bodyFirst,
  int? bodyLast,
  FunctionBody body,
});

List<_Function> _functions(CompilationUnit unit, LineInfo info) {
  int line(int offset) => info.getLocation(offset).lineNumber;
  final List<_Function> result = <_Function>[];
  void add(String name, AstNode node, int nameOffset, FunctionBody body) {
    // The code of the body: its statements, or the expression after `=>`.
    final AstNode? first = switch (body) {
      BlockFunctionBody(:final Block block) => block.statements.firstOrNull,
      ExpressionFunctionBody(:final Expression expression) => expression,
      _ => null,
    };
    final AstNode? last = switch (body) {
      BlockFunctionBody(:final Block block) => block.statements.lastOrNull,
      ExpressionFunctionBody(:final Expression expression) => expression,
      _ => null,
    };
    result.add((
      name: name,
      nameLine: line(nameOffset),
      first: line(node.offset),
      last: line(node.end - 1),
      bodyFirst: first == null ? null : line(first.offset),
      bodyLast: last == null ? null : line(last.end - 1),
      body: body,
    ));
  }

  void members(String owner, Iterable<ClassMember> list) {
    for (final ClassMember m in list) {
      switch (m) {
        case MethodDeclaration():
          // A setter has the name of its getter: `euros=`, as Dart names it.
          final String name = m.isOperator
              ? 'operator ${m.name.lexeme}'
              : m.isSetter
              ? '${m.name.lexeme}='
              : m.name.lexeme;
          add('$owner.$name', m, m.name.offset, m.body);
        case ConstructorDeclaration():
          final String? named = m.name?.lexeme;
          add(
            named == null ? owner : '$owner.$named',
            m,
            m.name?.offset ?? m.offset,
            m.body,
          );
        default:
      }
    }
  }

  Iterable<ClassMember> bodyOf(ClassBody body) =>
      body is BlockClassBody ? body.members : const <ClassMember>[];
  for (final CompilationUnitMember d in unit.declarations) {
    switch (d) {
      case FunctionDeclaration():
        add(d.name.lexeme, d, d.name.offset, d.functionExpression.body);
      case ClassDeclaration():
        members(d.namePart.typeName.lexeme, bodyOf(d.body));
      case MixinDeclaration():
        members(d.name.lexeme, bodyOf(d.body));
      case EnumDeclaration():
        members(d.namePart.typeName.lexeme, d.body.members);
      case ExtensionDeclaration():
        members(d.name?.lexeme ?? 'extension', bodyOf(d.body));
      case ExtensionTypeDeclaration():
        members(d.namePart.typeName.lexeme, bodyOf(d.body));
      default:
    }
  }
  return result;
}

/// A branch of a function: the code that runs for one answer of a
/// condition, from the offset [start] to [end]. [what] says which branch it
/// is, as `the branch of if (user == null)`, and [error] is true for a
/// `catch`. [guard] is true for a branch that only leaves (`return;`,
/// `break;`, `continue;`): it has no result for a test to check. [scope] is
/// the function written inside the function, such as a
/// `builder: (context) { ... }`, that holds the branch: the branch counts
/// only when that function ran. Null for the body of the function itself.
typedef _Branch = ({
  int start,
  int end,
  String what,
  bool error,
  bool guard,
  ({int start, int end})? scope,
});

/// Whether [s] only leaves: `return;`, `break;`, `continue;`, alone or in a
/// block.
bool _onlyLeaves(Statement s) => switch (s) {
  ReturnStatement(expression: null) ||
  BreakStatement() ||
  ContinueStatement() => true,
  Block(:final NodeList<Statement> statements) =>
    statements.length == 1 && _onlyLeaves(statements.single),
  _ => false,
};

String _short(AstNode node) {
  final String code = node.toSource().replaceAll(RegExp(r'\s+'), ' ');
  return code.length > 50 ? '${code.substring(0, 47)}...' : code;
}

class _Branches extends RecursiveAstVisitor<void> {
  final List<_Branch> found = <_Branch>[];

  @override
  void visitIfStatement(IfStatement node) {
    final String head = 'if (${_short(node.expression)})';
    found.add((
      start: node.thenStatement.offset,
      end: node.thenStatement.end,
      what: 'the branch of `$head`',
      error: false,
      guard: _onlyLeaves(node.thenStatement),
      scope: scope,
    ));
    final Statement? other = node.elseStatement;
    // `else if` is a branch of its own `if`.
    if (other != null && other is! IfStatement) {
      found.add((
        start: other.offset,
        end: other.end,
        what: 'the `else` of `$head`',
        error: false,
        guard: _onlyLeaves(other),
        scope: scope,
      ));
    }
    super.visitIfStatement(node);
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    for (final SwitchMember member in node.members) {
      if (member.statements.isEmpty) {
        continue;
      }
      final String label = switch (member) {
        SwitchDefault() => 'default:',
        SwitchPatternCase(:final GuardedPattern guardedPattern) =>
          'case ${_short(guardedPattern)}:',
        SwitchCase(:final Expression expression) =>
          'case ${_short(expression)}:',
      };
      found.add((
        start: member.statements.first.offset,
        end: member.statements.last.end,
        what: 'the `$label` of `switch (${_short(node.expression)})`',
        error: false,
        guard:
            member.statements.length == 1 &&
            _onlyLeaves(member.statements.single),
        scope: scope,
      ));
    }
    super.visitSwitchStatement(node);
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    final String head = '${_short(node.condition)} ? ... : ...';
    found
      ..add((
        start: node.thenExpression.offset,
        end: node.thenExpression.end,
        what: 'the `?` branch of `$head`',
        error: false,
        guard: false,
        scope: scope,
      ))
      ..add((
        start: node.elseExpression.offset,
        end: node.elseExpression.end,
        what: 'the `:` branch of `$head`',
        error: false,
        guard: false,
        scope: scope,
      ));
    super.visitConditionalExpression(node);
  }

  @override
  void visitCatchClause(CatchClause node) {
    found.add((
      start: node.body.offset,
      end: node.body.end,
      what: 'the `catch` block',
      error: true,
      guard: false,
      scope: scope,
    ));
    super.visitCatchClause(node);
  }

  /// The function written inside the function that is visited now, if any.
  ({int start, int end})? scope;

  // A function written inside runs when it is called: its branches count
  // when it ran (see [_Branch.scope]).
  @override
  void visitFunctionExpression(FunctionExpression node) {
    final ({int start, int end})? outer = scope;
    scope = (start: node.body.offset, end: node.body.end);
    super.visitFunctionExpression(node);
    scope = outer;
  }
}

/// Whether [line] holds code: not empty, not a comment, not only brackets.
bool _hasCode(String line) {
  final String t = line.trim();
  return t.isNotEmpty &&
      !t.startsWith('//') &&
      !t.startsWith('/*') &&
      !t.startsWith('*') &&
      !RegExp(r'^[\]\)\}]+[,;]?$').hasMatch(t);
}

/// The lines that the developer keeps out of the coverage, as
/// `package:coverage` reads them: `// coverage:ignore-line`, and the lines
/// from `// coverage:ignore-start` to `// coverage:ignore-end`.
Set<int> _ignoredLines(List<String> text) {
  final Set<int> ignored = <int>{};
  bool inBlock = false;
  for (int i = 0; i < text.length; i++) {
    final String t = text[i];
    if (t.contains('// coverage:ignore-start')) {
      inBlock = true;
    }
    if (inBlock || t.contains('// coverage:ignore-line')) {
      ignored.add(i + 1);
    }
    if (t.contains('// coverage:ignore-end')) {
      inBlock = false;
    }
  }
  return ignored;
}

/// The most remarks of T3 on one pull request.
const int maxUntestedRemarks = 3;

/// One piece of added code that never ran in the tests. [kind] orders the
/// remarks: 0 a function that never ran, 1 a `build` method that never ran,
/// 2 a branch that never ran in a function that ran, 3 a `catch` block.
typedef _Untested = ({
  int kind,
  String file,
  String name,
  String? branch,
  bool added,
  bool loaded,
  int line,
  int lastLine,
  int count,
});

/// T3 decided by the code, from the coverage report and the results of the
/// tests. Code that the pull request moves (see [deleted]) is not new code.
/// A remark on each function of `lib/` where the pull request adds
/// lines that can run, and none of them ran in the tests; and in a function
/// that ran, on each branch (`if`, `else`, a `case`, a branch of `? :`, a
/// `catch`) that holds an added line, where no line ran. Generated files and
/// the lines kept out with `// coverage:ignore-...` are not checked. In a
/// package whose report cannot be trusted (see [readCoverage]), T3 is not
/// measured: no remark.
({bool applies, List<Finding> findings, String reason}) untestedCode({
  required List<DiffFile> files,
  required Map<String, String> sources,
  required Coverage? coverage,
  List<DiffFile> deleted = const <DiffFile>[],
}) {
  // Code that the pull request moves is not new: an added line that it also
  // removes, in the same file or in another one, spaces aside.
  // Spaces and the commas that `dart format` adds before a closing bracket
  // or at the end of a line are not code.
  String bare(String line) => line
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll(RegExp(r',(?=[)\]}])'), '')
      .replaceAll(RegExp(r',$'), '');
  final Set<String> removed = <String>{
    for (final DiffFile file in <DiffFile>[...files, ...deleted])
      for (final List<String> lines in file.removedBefore.values)
        for (final String line in lines)
          if (bare(line).isNotEmpty) bare(line),
  };
  final List<DiffFile> changed = <DiffFile>[
    for (final DiffFile file in files)
      if (inPackage(file.path).startsWith('lib/') &&
          file.path.endsWith('.dart') &&
          file.addedLines.isNotEmpty &&
          sources[file.path] != null &&
          !isGeneratedFile(file.path, sources[file.path]!))
        file,
  ];
  if (changed.isEmpty) {
    return (
      applies: false,
      findings: const <Finding>[],
      reason:
          'Checked by the code of the agent: the pull request adds no code '
          'under lib/ (generated files aside).',
    );
  }
  const String how =
      'T3 reads the coverage report and the results of the tests, run on the '
      'code of the pull request before the review: `flutter test --coverage '
      '--branch-coverage --file-reporter json:test-results.json`.';
  if (coverage == null || coverage.problem != null) {
    return (
      applies: true,
      findings: const <Finding>[],
      reason:
          'Not measured: ${coverage?.problem ?? 'no coverage report was given'}. '
          '$how',
    );
  }
  final List<_Untested> untested = <_Untested>[];
  final Map<String, List<String>> notMeasured = <String, List<String>>{};
  int run = 0;
  int runnable = 0;
  for (final DiffFile file in changed) {
    final String package = packageRoot(file.path);
    if (!coverage.measured.contains(package)) {
      notMeasured
          .putIfAbsent(
            coverage.notMeasured[package] ??
                'no coverage report for the package',
            () => <String>[],
          )
          .add(file.path);
      continue;
    }
    final String source = sources[file.path]!;
    if (source.contains('// coverage:ignore-file')) {
      continue;
    }
    final List<String> text = source.split('\n');
    final Set<int> ignored = _ignoredLines(text);
    final Map<int, int>? hits = coverage.lines[file.path];
    final Set<int> added = <int>{
      for (final int l in file.addedLines)
        if (!ignored.contains(l) &&
            !removed.contains(bare(file.newLineText[l] ?? '')))
          l,
    };
    final parsed = parseString(content: source, throwIfDiagnostics: false);
    final LineInfo info = parsed.lineInfo;
    int lineOf(int offset) => info.getLocation(offset).lineNumber;
    // Whether all the code of [l] is inside [start, end): a line that holds
    // the condition of an `if` and its branch does not say which one ran.
    bool inside(int l, int start, int end) {
      final int from = info.getOffsetOfLine(l - 1);
      final String t = text[l - 1];
      // A branch of `? :` on its own line starts after its `?` or `:`.
      final String code = t.trimLeft();
      final int mark = RegExp(r'^[?:]\s*').firstMatch(code)?.end ?? 0;
      final int first = from + t.length - code.length + mark;
      final int last = from + t.trimRight().length;
      return first >= start && last <= end + 1;
    }

    // A function whose code is the same before the pull request, spaces and
    // line breaks aside, is not new code: `dart format` that wraps its
    // lines in another way changes the lines, not the code.
    final String before = file.deleted ? '' : oldSource(source, file);
    final beforeParsed = parseString(
      content: before,
      throwIfDiagnostics: false,
    );
    final List<String> beforeText = before.split('\n');
    String codeOf(_Function f, List<String> lines) =>
        bare(lines.sublist(f.first - 1, f.last).join());
    final Map<String, String> unchanged = <String, String>{
      for (final _Function f in _functions(
        beforeParsed.unit,
        beforeParsed.lineInfo,
      ))
        f.name: codeOf(f, beforeText),
    };
    for (final _Function f in _functions(parsed.unit, info)) {
      if (unchanged[f.name] == codeOf(f, text)) {
        continue;
      }
      // The added lines of the function that can run: as the report gives
      // them; in a file that no test loads, the lines of its body with code.
      final List<int> mine = hits != null
          ? <int>[
              for (final int l in added.toList()..sort())
                if (l >= f.first && l <= f.last && hits.containsKey(l)) l,
            ]
          : <int>[
              if (f.bodyFirst != null)
                for (final int l in added.toList()..sort())
                  if (l >= f.bodyFirst! &&
                      l <= f.bodyLast! &&
                      _hasCode(text[l - 1]))
                    l,
            ];
      if (mine.isEmpty) {
        continue;
      }
      final int ran = hits == null
          ? 0
          : mine.where((int l) => hits[l]! > 0).length;
      runnable += mine.length;
      run += ran;
      if (ran == 0) {
        untested.add((
          kind: f.name == 'build' || f.name.endsWith('.build') ? 1 : 0,
          file: file.path,
          name: f.name,
          branch: null,
          added: added.contains(f.nameLine),
          loaded: hits != null,
          line: mine.first,
          lastLine: mine.last,
          count: mine.length,
        ));
        continue;
      }
      // The function ran: its added branches where no line ran.
      final _Branches visitor = _Branches();
      f.body.accept(visitor);
      final List<({int start, int end})> flagged = <({int start, int end})>[];
      final Map<int, List<int>> lineBlocks =
          coverage.blocks[file.path] ?? const <int, List<int>>{};
      // The lines where one branch only starts, and no function: there, the
      // block of the report that starts on the line is the branch (the
      // block of a function starts on the line of its name).
      final Map<int, int> starts = <int, int>{f.nameLine: 1};
      for (final _Branch b in visitor.found) {
        starts[lineOf(b.start)] = (starts[lineOf(b.start)] ?? 0) + 1;
      }
      for (final _Branch b in visitor.found) {
        final int start = b.start;
        final int end = b.end;
        if (b.guard ||
            flagged.any(
              (({int start, int end}) o) => o.start <= start && end <= o.end,
            )) {
          continue;
        }
        final int first = lineOf(start);
        final int last = lineOf(end - 1);
        // The lines of the branch alone, that can run.
        final List<int> own = <int>[
          for (int l = first; l <= last; l++)
            if (hits!.containsKey(l) &&
                !ignored.contains(l) &&
                inside(l, start, end))
              l,
        ];
        final List<int>? block = lineBlocks[first];
        final bool byBlock =
            block != null && block.length == 1 && starts[first] == 1;
        final List<int> addedHere = <int>[
          for (int l = first; l <= last; l++)
            if (added.contains(l) &&
                (own.contains(l) || (byBlock && l == first)))
              l,
        ];
        final bool ranBranch = byBlock
            ? block.single > 0
            : own.isEmpty || own.any((int l) => hits![l]! > 0);
        // A branch in a function written inside counts when that function
        // ran: a line of it, out of the branch, ran.
        final ({int start, int end})? scope = b.scope;
        final bool scopeRan =
            scope == null ||
            <int>[
              for (int l = lineOf(scope.start); l <= lineOf(scope.end - 1); l++)
                if ((l < first || l > last) &&
                    (hits![l] ?? 0) > 0 &&
                    inside(l, scope.start, scope.end))
                  l,
            ].isNotEmpty;
        if (addedHere.isEmpty || ranBranch || !scopeRan) {
          continue;
        }
        flagged.add((start: start, end: end));
        untested.add((
          kind: b.error ? 3 : 2,
          file: file.path,
          name: f.name,
          branch: b.what,
          added: false,
          loaded: true,
          line: addedHere.first,
          lastLine: last,
          count: own.isEmpty ? 1 : own.length,
        ));
      }
    }
  }
  untested.sort(
    (_Untested a, _Untested b) => a.kind != b.kind
        ? a.kind.compareTo(b.kind)
        : a.count != b.count
        ? b.count.compareTo(a.count)
        : a.file != b.file
        ? a.file.compareTo(b.file)
        : a.line.compareTo(b.line),
  );
  String lines(int n) => n == 1 ? '1 line' : '$n lines';
  final String report = coverage.reports.map((String r) => '`$r`').join(', ');
  String what(_Untested u) => u.branch == null
      ? '`${u.name}`'
      : '${u.branch} in `${u.name}` (line ${u.line})';
  final List<Finding> findings = <Finding>[];
  for (int i = 0; i < untested.length && i < maxUntestedRemarks; i++) {
    final _Untested u = untested[i];
    final DiffFile file = changed.firstWhere((DiffFile f) => f.path == u.file);
    final String others =
        i == maxUntestedRemarks - 1 && untested.length > maxUntestedRemarks
        ? ' The same holds for: '
              '${untested.skip(maxUntestedRemarks).map(what).join('; ')}.'
        : '';
    final String loads = u.loaded ? '' : ' No test loads `${u.file}`.';
    final String integration =
        coverage.integrationNotRun.contains(packageRoot(u.file))
        ? ' The tests of `${packageRoot(u.file)}integration_test/` did not run '
              'and are not in the report.'
        : '';
    final String span = u.line == u.lastLine
        ? 'line ${u.line}'
        : 'lines ${u.line} to ${u.lastLine}';
    final String message = u.branch != null
        ? '${u.branch![0].toUpperCase()}${u.branch!.substring(1)}, in '
              '`${u.name}`, never ran in the tests, while the rest of the '
              'function did (coverage report $report: $span).$integration '
              'Add a test that goes through this branch and checks the result.'
        : u.added
        ? '`${u.name}`, added by this pull request, never ran in the tests '
              '(coverage report $report: 0 of its ${lines(u.count)} that can '
              'run).$loads$integration Add a test that calls it and checks its '
              'result.'
        : '${u.count == 1 ? 'The line' : 'The ${u.count} lines'} that this '
              'pull request adds to `${u.name}` never ran in the tests '
              '(coverage report $report).$loads$integration Add a test that '
              'goes through ${u.count == 1 ? 'it' : 'them'} and checks the '
              'result.';
    findings.add(
      Finding(
        rule: 'T3',
        file: u.file,
        line: u.line,
        message: '$message$others',
        evidence: file.newLineText[u.line]?.trim() ?? '',
      ),
    );
  }
  final String measured = runnable == 0
      ? 'no added line of a function can run'
      : '$run of the $runnable added lines of functions that can run ran in '
            'the tests';
  final String found = untested.isEmpty
      ? 'no added function or branch is left with no line that ran'
      : '${untested.length} never ran: ${untested.map(what).join('; ')}';
  String skippedFor(MapEntry<String, List<String>> e) =>
      '${e.key}: ${_list(e.value)}';
  final String skipped = notMeasured.isEmpty
      ? ''
      : ' Not measured, ${notMeasured.entries.map(skippedFor).join('; ')}.';
  if (runnable == 0 && untested.isEmpty && notMeasured.isNotEmpty) {
    return (
      applies: true,
      findings: const <Finding>[],
      reason:
          'Not measured: ${notMeasured.entries.map(skippedFor).join('; ')}. '
          '$how',
    );
  }
  return (
    applies: true,
    findings: findings,
    reason:
        'Checked by the code of the agent, with the coverage report '
        '$report: $measured; $found.$skipped',
  );
}
