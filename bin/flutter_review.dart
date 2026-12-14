import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:flutter_review/flutter_review.dart';

Future<void> main(List<String> arguments) async {
  final ArgParser parser = ArgParser()
    ..addOption('diff', help: 'Path of the diff to review, or - for stdin.')
    ..addOption(
      'rules',
      defaultsTo: 'rules',
      help: 'Folder of the rules that are always on.',
    )
    ..addOption('packs', defaultsTo: 'packs', help: 'Folder of the packs.')
    ..addMultiOption('pack', help: 'Optional pack to turn on, by file name.')
    ..addOption('conventions', help: 'Path of the project CONVENTIONS.md.')
    ..addOption(
      'project',
      help:
          'Folder of the reviewed project. The full changed files are read '
          'from it and sent with the diff.',
    )
    ..addOption(
      'flutter',
      help:
          'A Flutter SDK, or a checkout of the flutter repository, where the '
          'code of the Flutter types is read (MEM1, B2, MEM3, P1). Default: '
          'FLUTTER_ROOT, or the flutter command.',
    )
    ..addOption(
      'dart-sdk',
      help:
          'A Dart SDK, or a folder that holds its lib/libraries.json, where '
          'the types of dart:core and dart:async are read (MEM1, B2, MEM3, P1). '
          'Default: the SDK that runs the agent.',
    )
    ..addOption(
      'packages-cache',
      help:
          'Folder where the packages of pub.dev that the pub cache does not '
          'hold are downloaded, to read their types (MEM1, B2, MEM3, P1). '
          'Without it, nothing is downloaded.',
    )
    ..addMultiOption(
      'coverage',
      help:
          'Coverage report of the tests of the project (lcov), as '
          '`flutter test --coverage` writes it: coverage/lcov.info. T3 reads '
          'in it which added lines ran in the tests. A path in the --project '
          'folder; in a monorepo, one report for each package, such as '
          'packages/app/coverage/lcov.info. Without it, T3 is not measured.',
    )
    ..addMultiOption(
      'test-results',
      help:
          'Results of the same run of the tests, as `flutter test '
          '--file-reporter json:test-results.json` writes them: T3 checks in '
          'them that every test file loaded and ran. A path in the --project '
          'folder; in a monorepo, one for each package. Without them, T3 is '
          'not measured.',
    )
    ..addOption(
      'provider',
      help:
          'Provider with a preset (${providerPresets.keys.join(', ')}). '
          'Overrides $providerVariable.',
    )
    ..addOption(
      'base-url',
      help: 'Address of an OpenAI-compatible API. Overrides $baseUrlVariable.',
    )
    ..addOption(
      'model',
      help:
          'Model name, or several separated by commas, in order of '
          'preference. Overrides $modelVariable.',
    )
    ..addOption('json', help: 'Also write the result as JSON to this path.')
    ..addFlag(
      'changes-only',
      negatable: false,
      help:
          'Print the changes of the pull request, as the Dart analyzer reads '
          'them, then stop: no model is called and no key is needed.',
    )
    ..addFlag(
      'list-models',
      negatable: false,
      help: 'Print the models of the provider, then stop.',
    )
    ..addFlag('help', abbr: 'h', negatable: false);

  final ArgResults options;
  try {
    options = parser.parse(arguments);
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
    return;
  }
  if (options.flag('help') ||
      (options.option('diff') == null && !options.flag('list-models'))) {
    stdout
      ..writeln('Usage: dart run flutter_review --diff <file>')
      ..writeln()
      ..writeln('Settings are read from environment variables:')
      ..writeln('  $apiKeyVariable   the API key (required)')
      ..writeln('  $providerVariable  ${providerPresets.keys.join(', ')}')
      ..writeln('  $baseUrlVariable and $modelVariable  for another provider')
      ..writeln(
        '  $timeoutVariable  longest time for one review, in seconds '
        '(default ${defaultReviewTimeout.inSeconds})',
      )
      ..writeln(parser.usage);
    return;
  }

  if (options.flag('changes-only')) {
    try {
      _printChanges(await _readDiff(options.option('diff')!), options);
    } on FormatException catch (error) {
      stderr.writeln(error.message);
      exitCode = 65;
    }
    return;
  }

  // With --json, a review that cannot run still writes why, so the GitHub
  // Action can say it on the pull request.
  final String? jsonPath = options.option('json');

  final ReviewConfig config;
  try {
    config = resolveConfig(<String, String>{
      ...Platform.environment,
      if (options.option('provider') case final String value)
        providerVariable: value,
      if (options.option('base-url') case final String value)
        baseUrlVariable: value,
      if (options.option('model') case final String value) modelVariable: value,
    });
  } on ConfigException catch (error) {
    stderr.writeln(error);
    await _writeError(jsonPath, error.message);
    exitCode = 78;
    return;
  }

  if (options.flag('list-models')) {
    final ModelClient lister = ModelClient(
      provider: config.provider,
      baseUrl: config.baseUrl,
      models: config.models,
      apiKey: config.apiKey,
    );
    final List<String> available;
    try {
      available = await lister.fetchModels();
    } on ModelException catch (error) {
      stderr.writeln(error);
      exitCode = 1;
      return;
    } finally {
      lister.close();
    }
    if (available.isEmpty) {
      stderr.writeln('The list of models of ${config.provider} is empty.');
      exitCode = 1;
      return;
    }
    (available..sort()).forEach(stdout.writeln);
    return;
  }

  final String diff;
  try {
    diff = await _readDiff(options.option('diff')!);
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    await _writeError(jsonPath, error.message);
    exitCode = 65;
    return;
  }

  final List<Rule> rules = readRules(
    rulesFolder: options.option('rules')!,
    packsFolder: options.option('packs')!,
    packs: options.multiOption('pack'),
  );

  final String? conventionsPath = options.option('conventions');
  final String? conventions =
      conventionsPath != null && File(conventionsPath).existsSync()
      ? await File(conventionsPath).readAsString()
      : null;

  final ModelClient client = ModelClient(
    provider: config.provider,
    baseUrl: config.baseUrl,
    models: config.models,
    apiKey: config.apiKey,
    modelPattern: config.modelPattern,
    totalTimeout: config.timeout,
  );
  final Stopwatch watch = Stopwatch()..start();
  final ReviewResult result;
  try {
    result = await review(
      diff: diff,
      rules: rules,
      client: client,
      conventions: conventions,
      readSource: switch (options.option('project')) {
        final String project => (String path) {
          final File file = File('$project/$path');
          return file.existsSync() ? file.readAsStringSync() : null;
        },
        null => null,
      },
      projectFiles: switch (options.option('project')) {
        final String project => () => _dartFiles(project),
        null => null,
      },
      coverageReports: _projectFiles(
        options.multiOption('coverage'),
        options.option('project'),
      ),
      testResults: _projectFiles(
        options.multiOption('test-results'),
        options.option('project'),
      ),
      projectTestFiles: switch (options.option('project')) {
        final String project => () => _dartFiles(project, tests: true),
        null => null,
      },
      typeSources: TypeSources.ofThisMachine(
        flutterRoot: options.option('flutter'),
        dartSdk: options.option('dart-sdk'),
        downloads: options.option('packages-cache'),
      ),
    );
  } on ModelException catch (error) {
    stderr.writeln(error);
    await _writeError(jsonPath, error.message);
    exitCode = 1;
    return;
  } on InvalidAnswerException catch (error) {
    stderr.writeln(error);
    await _writeError(jsonPath, error.message);
    exitCode = 1;
    return;
  } finally {
    client.close();
  }
  watch.stop();

  if (result.sentRules.isEmpty) {
    stdout.writeln(
      result.codeRules.isEmpty
          ? 'No rule applies to this change: the model was not called.'
          : 'Only rules checked by the code of the agent apply: the model was '
                'not called.',
    );
  } else {
    stdout
      ..writeln('Model: ${client.answeredBy} (${config.provider})')
      ..writeln('Rules applied: ${result.sentRules.join(', ')}');
  }
  if (result.codeRules.isNotEmpty) {
    stdout.writeln(
      'Rules checked by the code of the agent: ${result.codeRules.join(', ')}',
    );
  }
  if (result.note case final String note) {
    stdout.writeln('Note: $note');
  }
  final bool measured = config.isMeasured(client.answeredBy);
  if (client.answeredByDiscoveredModel) {
    stdout.writeln(
      'Note: this model was found in the list of ${config.provider}. '
      'It was not measured by the evaluation of the agent.',
    );
  } else if (!measured && result.sentRules.isNotEmpty) {
    stdout.writeln(
      'Note: this model was not measured by the evaluation of the agent yet.',
    );
  }
  _printReport(result, rules);
  if (result.timing case final String timing) {
    stdout
      ..writeln()
      ..writeln('Time: $timing');
  }
  _printChanges(diff, options);

  if (jsonPath != null) {
    final Map<String, Rule> rulesById = <String, Rule>{
      for (final Rule rule in rules) rule.id: rule,
    };
    await File(jsonPath).writeAsString(
      const JsonEncoder.withIndent('  ').convert(<String, Object>{
        'provider': config.provider,
        'model': client.answeredBy ?? '',
        'measured': measured,
        'seconds': watch.elapsedMilliseconds / 1000,
        'files': result.reviewedFiles,
        'rules': result.sentRules,
        'codeRules': result.codeRules,
        if (result.note case final String note) 'note': note,
        if (result.timing case final String timing) 'timing': timing,
        'findings': <Map<String, Object>>[
          for (final Finding finding in result.accepted)
            <String, Object>{
              ...finding.toJson(),
              'title': rulesById[finding.rule]?.title ?? 'Project convention',
              if ((finding.level ?? rulesById[finding.rule]?.level)
                  case final String level)
                'level': level,
              if (rulesById[finding.rule]?.source case final String source)
                'source': source,
            },
        ],
        'checks': <Map<String, Object>>[
          for (final RuleCheck check in result.checks) check.toJson(),
        ],
        'rejected': <Map<String, Object>>[
          for (final RejectedFinding item in result.rejected)
            <String, Object>{...item.finding.toJson(), 'reason': item.reason},
        ],
      }),
    );
  }
}

Future<String> _readDiff(String path) async => decodeDiff(
  path == '-'
      ? <int>[await for (final List<int> chunk in stdin) ...chunk]
      : await File(path).readAsBytes(),
);

/// Prints the changes of the pull request, as the Dart analyzer reads them,
/// with the time it took. They do not change the review yet: they are shown
/// to be checked against the diff.
void _printChanges(String diff, ArgResults options) {
  final String? project = options.option('project');
  stdout
    ..writeln()
    ..write('Changes');
  if (project == null) {
    stdout.writeln(
      ': not computed, they need the files after the pull request '
      '(--project).',
    );
    return;
  }
  final Stopwatch watch = Stopwatch()..start();
  final List<DiffFile> files = parseDiff(diff)
      .where((DiffFile file) => isReviewed(file.path))
      .toList();
  final Map<String, String> sources = <String, String>{};
  for (final DiffFile file in files) {
    final File source = File('$project/${file.path}');
    if (source.existsSync()) {
      sources[file.path] = source.readAsStringSync();
    }
  }
  final ChangeReport report = codeChanges(
    files: files,
    sources: sources,
    deletedFiles: parseDeletedFiles(diff)
        .where((DiffFile file) => isReviewed(file.path))
        .toList(),
  );
  watch.stop();
  stdout.writeln(' (${watch.elapsedMilliseconds} ms):');
  final List<String> lines = describeChanges(report);
  if (lines.isEmpty) {
    stdout.writeln('  none in the Dart files');
  }
  for (final String line in lines) {
    stdout.writeln('  $line');
  }
}

Future<void> _writeError(String? jsonPath, String message) async {
  if (jsonPath != null) {
    await File(jsonPath)
        .writeAsString(jsonEncode(<String, String>{'error': message}));
  }
}

void _printReport(ReviewResult result, List<Rule> rules) {
  final Map<String, Rule> rulesById = <String, Rule>{
    for (final Rule rule in rules) rule.id: rule,
  };
  stdout.writeln('Reviewed: ${result.reviewedFiles.join(', ')}');
  if (result.accepted.isEmpty) {
    stdout.writeln('No remarks.');
  }
  for (final Finding finding in result.accepted) {
    final String title = rulesById[finding.rule]?.title ?? 'Project convention';
    stdout
      ..writeln()
      ..writeln('${finding.file}:${finding.line}  [${finding.rule}] $title')
      ..writeln('  ${finding.message}');
    if (finding.convention.isNotEmpty) {
      stdout.writeln('  Convention: ${finding.convention}');
    }
  }
  if (result.rejected.isNotEmpty) {
    stdout
      ..writeln()
      ..writeln('Refused by the agent (${result.rejected.length}):');
    for (final RejectedFinding item in result.rejected) {
      stdout.writeln(
        '  ${item.finding.file}:${item.finding.line} '
        '[${item.finding.rule}] ${item.reason}\n'
        '    evidence: ${item.finding.evidence.trim()}',
      );
    }
  }
  // The answer for each rule, of the model or of the code of the agent: why
  // a rule applies or not.
  if (result.checks.isNotEmpty) {
    stdout
      ..writeln()
      ..writeln('Checks:');
    for (final RuleCheck check in result.checks) {
      stdout.writeln(
        '  ${check.rule.padRight(10)} ${check.applies ? 'yes' : 'no '}  '
        '${check.reason}',
      );
    }
  }
}

/// The Dart files under the `lib/` of each package of [project], by their
/// path in the project: `lib/main.dart`, and `packages/core/lib/a.dart` in a
/// monorepo (see [inPackage]). With [tests], the test files instead: the
/// `*_test.dart` files under `test/` and `integration_test/`. Hidden
/// folders, `build/`, and the folders of the tools (`.dart_tool/`,
/// `node_modules/`) are skipped.
List<String> _dartFiles(String project, {bool tests = false}) {
  final Directory top = Directory(project.replaceAll(RegExp(r'[/\\]+$'), ''));
  if (!top.existsSync()) {
    return const <String>[];
  }
  final List<String> found = <String>[];
  void visit(Directory folder) {
    for (final FileSystemEntity entity in folder.listSync(followLinks: false)) {
      final String path = entity.path
          .substring(top.path.length + 1)
          .replaceAll('\\', '/');
      final String name = path.split('/').last;
      if (entity is Directory &&
          !name.startsWith('.') &&
          name != 'build' &&
          name != 'node_modules') {
        visit(entity);
      } else if (entity is File &&
          (tests
              ? name.endsWith('_test.dart') &&
                    (inPackage(path).startsWith('test/') ||
                        inPackage(path).startsWith('integration_test/'))
              : name.endsWith('.dart') && inPackage(path).startsWith('lib/'))) {
        found.add(path);
      }
    }
  }

  visit(top);
  return found;
}

/// The files written by the tests at [paths] (coverage reports, test
/// results), each with its path in the [project] folder. A file that cannot
/// be read is empty: T3 then says why it is not measured.
List<CoverageReport> _projectFiles(List<String> paths, String? project) {
  final String? root = project == null
      ? null
      : Directory(project).absolute.path.replaceAll(RegExp(r'/+$'), '');
  return <CoverageReport>[
    for (final String path in paths)
      if (path.trim().isNotEmpty)
        () {
          final bool absolute = path.startsWith('/');
          final File file = File(
            absolute || project == null ? path : '$project/$path',
          );
          final String inProject =
              absolute && root != null && path.startsWith('$root/')
              ? path.substring(root.length + 1)
              : path.replaceFirst(RegExp(r'^\./'), '');
          String content = '';
          try {
            content = file.readAsStringSync();
          } on FileSystemException {
            content = '';
          }
          return (path: inProject, content: content);
        }(),
  ];
}
