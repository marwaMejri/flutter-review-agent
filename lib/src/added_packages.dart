import 'code_rules.dart';
import 'diff.dart';

/// M3, the part that is a fact: the packages that the pull request adds
/// under `dependencies:` of a `pubspec.yaml` (a name that the file did not
/// have). A new version of a package that is already there is not an added
/// package.
///
/// The code does not decide whether a package has UI: the model gets M3 on
/// the lines of the added packages only. With no added package, M3 does not
/// apply, and the model does not get it.
CodeAnswer addedPackages({
  required List<DiffFile> files,
  required Map<String, String> sources,
}) {
  final Map<String, Set<int>> undecided = <String, Set<int>>{};
  final List<String> added = <String>[];
  for (final DiffFile file in files) {
    final String? source = sources[file.path];
    if (source == null ||
        (file.path != 'pubspec.yaml' && !file.path.endsWith('/pubspec.yaml'))) {
      continue;
    }
    final List<String> lines = source.split('\n');
    final Set<String> before = <String>{
      for (final List<String> removed in file.removedBefore.values)
        for (final String line in removed)
          if (_package(line) case final String name) name,
    };
    String section = '';
    for (int i = 0; i < lines.length; i++) {
      final String line = lines[i];
      if (RegExp(r'^[A-Za-z_]').hasMatch(line)) {
        section = line.split(':').first.trim();
        continue;
      }
      if (section != 'dependencies' || !file.addedLines.contains(i + 1)) {
        continue;
      }
      if (_package(line) case final String name when !before.contains(name)) {
        (undecided[file.path] ??= <int>{}).add(i + 1);
        added.add('`$name` (${file.path}, line ${i + 1})');
      }
    }
  }
  return (
    applies: added.isNotEmpty,
    findings: const [],
    reason: added.isEmpty
        ? 'Checked by the code of the agent: the pull request adds no package '
              'under `dependencies:` (a new version of a package is not a new '
              'package).'
        : 'Checked by the code of the agent: the pull request adds '
              '${added.join(', ')}; whether it has UI is left to the model.',
    undecided: undecided,
  );
}

/// The name of the package that a line of `dependencies:` declares, with
/// two spaces before it: `  go_router: 18.2.0`, `  intl:`.
String? _package(String line) =>
    RegExp(r'^  ([a-z_][a-z0-9_]*):').firstMatch(line)?.group(1);
