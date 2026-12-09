import 'dart:convert';
import 'dart:io';

import 'package:flutter_review/flutter_review.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'type_fixtures.dart';

/// A `.tar.gz` that holds [files], as pub.dev serves a package.
List<int> _archive(Map<String, String> files) {
  final List<int> tar = <int>[];
  for (final MapEntry<String, String> file in files.entries) {
    final List<int> data = utf8.encode(file.value);
    final List<int> header = List<int>.filled(512, 0);
    header.setAll(0, utf8.encode(file.key));
    header.setAll(
      124,
      utf8.encode(data.length.toRadixString(8).padLeft(11, '0')),
    );
    header[156] = 48; // '0': a file
    tar
      ..addAll(header)
      ..addAll(data)
      ..addAll(List<int>.filled((512 - data.length % 512) % 512, 0));
  }
  tar.addAll(List<int>.filled(1024, 0));
  return gzip.encode(tar);
}

void main() {
  late TypeFixtures fixtures;
  setUpAll(() => fixtures = TypeFixtures.create());
  tearDownAll(() => fixtures.delete());

  test('follows the exports of Flutter to a package of pub.dev', () {
    final TypeIndex types = fixtures.index(<String, String>{
      'lib/a.dart': "import 'package:flutter/material.dart';",
    });
    final ClassInfo info = types.classInfo(
      'TextEditingController',
      'project:lib/a.dart',
    );
    expect(info.chain, <String>[
      'TextEditingController',
      'ValueNotifier',
      'ChangeNotifier',
      'Listenable',
    ]);
    expect(info.methods, contains('dispose'));
    expect(info.unknown, isNull);
    expect(
      types.classInfo('MenuController', 'project:lib/a.dart').methods,
      isNot(contains('dispose')),
    );
  });

  test('reads a package of Flutter that the lock of an older Flutter does '
      'not have', () {
    final TypeIndex types = TypeIndex(
      read: (String path) => switch (path) {
        'lib/a.dart' => "import 'package:flutter/material.dart';",
        'pubspec.lock' =>
          'packages:\n  flutter:\n    description: flutter\n'
              '    source: sdk\n    version: "0.0.0"\n',
        _ => null,
      },
      packages: const <String, String>{},
      sources: fixtures.sources(),
    );
    expect(
      types.classInfo('TextEditingController', 'project:lib/a.dart').methods,
      contains('dispose'),
    );
  });

  test('reads the version of a package in the pubspec.lock', () {
    // The lock asks for listen 2.0.0, which no cache holds.
    final TypeIndex types = TypeIndex(
      read: (String path) => switch (path) {
        'lib/a.dart' => "import 'package:flutter/material.dart';",
        'pubspec.lock' => TypeFixtures.lock.replaceAll('1.0.1', '2.0.0'),
        _ => null,
      },
      packages: const <String, String>{},
      sources: fixtures.sources(downloads: '${fixtures.root.path}/dl'),
    );
    final ClassInfo info = types.classInfo(
      'TextEditingController',
      'project:lib/a.dart',
    );
    expect(info.methods, isNot(contains('dispose')));
    expect(info.unknown, contains('package:listen/listen.dart'));
    expect(types.missing, <String>{'listen-2.0.0'});
  });

  test('downloads nothing for a class found in another import', () {
    final TypeIndex types = TypeIndex(
      read: (String path) => switch (path) {
        'lib/a.dart' =>
          "import 'package:router/router.dart';\n"
              "import 'package:flutter/material.dart';",
        'pubspec.lock' =>
          '${TypeFixtures.lock}  router:\n    description:\n'
              '      url: "https://pub.dev"\n    source: hosted\n'
              '    version: "1.0.0"\n',
        _ => null,
      },
      packages: const <String, String>{},
      sources: fixtures.sources(downloads: '${fixtures.root.path}/dl2'),
    );
    expect(
      types.classInfo('ScrollController', 'project:lib/a.dart').methods,
      contains('dispose'),
    );
    expect(types.missing, isEmpty);
    expect(
      types.classInfo('RouterController', 'project:lib/a.dart').unknown,
      isNotNull,
    );
    expect(types.missing, <String>{'router-1.0.0'});
  });

  test('downloads a missing package from pub.dev, then reads it', () async {
    final String downloads = '${fixtures.root.path}/downloads';
    final List<Uri> asked = <Uri>[];
    final http.Client client = MockClient((http.Request request) async {
      asked.add(request.url);
      if (request.url.path == '/api/packages/listen/versions/2.0.0') {
        return http.Response(
          jsonEncode(<String, String>{
            'archive_url': 'https://pub.dev/archives/listen-2.0.0.tar.gz',
          }),
          200,
        );
      }
      return http.Response.bytes(
        _archive(<String, String>{
          'pubspec.yaml': 'name: listen',
          'lib/listen.dart':
              'class ChangeNotifier { void dispose() {} }\n'
              'class ValueNotifier<T> extends ChangeNotifier {}',
          '../outside.dart': 'class Outside {}',
          'bin/tool.dart': 'void main() {}',
        }),
        200,
      );
    });
    final TypeIndex types = TypeIndex(
      read: (String path) => switch (path) {
        'lib/a.dart' => "import 'package:flutter/material.dart';",
        'pubspec.lock' => TypeFixtures.lock.replaceAll('1.0.1', '2.0.0'),
        _ => null,
      },
      packages: const <String, String>{},
      sources: TypeSources(
        flutterRoot: fixtures.flutter,
        dartSdk: fixtures.dart,
        pubCaches: const <String>[],
        downloads: downloads,
        client: client,
      ),
    );
    types.classInfo('TextEditingController', 'project:lib/a.dart');
    expect(await types.fetchMissing(), isTrue);
    expect(types.downloads.single, startsWith('listen-2.0.0 ('));
    expect(asked.first.host, 'pub.dev');
    expect(
      types.classInfo('TextEditingController', 'project:lib/a.dart').methods,
      contains('dispose'),
    );
    // Only the code of the package, inside its folder.
    expect(
      File('$downloads/listen-2.0.0/lib/listen.dart').existsSync(),
      isTrue,
    );
    expect(File('$downloads/listen-2.0.0/bin/tool.dart').existsSync(), isFalse);
    expect(File('$downloads/outside.dart').existsSync(), isFalse);
  });

  test('reads parts, show and hide, a typedef, and a package of the '
      'repository', () {
    final TypeIndex types = TypeIndex(
      read: (String path) => switch (path) {
        'app/lib/a.dart' =>
          "import 'package:core/core.dart' show Store;\n"
              "import 'package:core/other.dart' hide Store;",
        'packages/core/lib/core.dart' => "part 'src/store.dart';",
        'packages/core/lib/src/store.dart' =>
          "part of '../core.dart';\ntypedef Store = BaseStore;\n"
              'class BaseStore { void dispose() {} }',
        'packages/core/lib/other.dart' => 'class Store {}',
        'packages/core/lib/mixins.dart' =>
          'mixin class Notifier { void dispose() {} }\n'
              'base class Box extends Object with Notifier {}',
        _ => null,
      },
      packages: const <String, String>{'app': 'app/', 'core': 'packages/core/'},
      sources: fixtures.sources(),
    );
    expect(
      types.classInfo('Store', 'project:app/lib/a.dart').methods,
      contains('dispose'),
    );
    // A `mixin class` and a `base class`, read without a parse first.
    expect(
      types.classInfo('Box', 'project:packages/core/lib/mixins.dart').methods,
      contains('dispose'),
    );
  });

  test('does not read a git package or a private server', () {
    const String lock = '''
packages:
  remote:
    dependency: "direct main"
    description:
      path: "."
      ref: main
      url: "https://github.com/a/remote.git"
    source: git
    version: "1.0.0"
  private:
    dependency: "direct main"
    description:
      name: private
      url: "https://pub.example.com"
    source: hosted
    version: "1.0.0"
  local:
    dependency: "direct main"
    description:
      path: "../local"
      relative: true
    source: path
    version: "1.0.0"
''';
    final TypeIndex types = TypeIndex(
      read: (String path) => switch (path) {
        'app/pubspec.lock' => lock,
        'app/lib/a.dart' =>
          "import 'package:remote/remote.dart';\n"
              "import 'package:private/private.dart';\n"
              "import 'package:local/local.dart';",
        'local/lib/local.dart' => 'class Local { void dispose() {} }',
        _ => null,
      },
      packages: const <String, String>{'app': 'app/'},
      sources: fixtures.sources(downloads: '${fixtures.root.path}/none'),
    );
    expect(
      types.classInfo('Local', 'project:app/lib/a.dart').methods,
      contains('dispose'),
    );
    final ClassInfo remote = types.classInfo(
      'Remote',
      'project:app/lib/a.dart',
    );
    expect(remote.unknown, contains('package:remote/remote.dart'));
    expect(remote.unknown, contains('package:private/private.dart'));
    expect(types.missing, isEmpty);
  });

  test('reads a type with an import prefix only through that prefix', () {
    final TypeIndex types = fixtures.index(<String, String>{
      'lib/raw.dart': 'class Image { Image(); void dispose() {} }',
      'lib/a.dart':
          "import 'package:flutter/widgets.dart';\n"
          "import 'raw.dart' as raw;\n"
          'class Frame extends raw.Image {}',
    });
    const String a = 'project:lib/a.dart';
    expect(types.classInfo('raw.Image', a).methods, contains('dispose'));
    expect(types.classInfo('raw.Image', a).chain, <String>['Image']);
    expect(types.classInfo('Image', a).methods, isNot(contains('dispose')));
    expect(types.classInfo('Image', a).chain, <String>[
      'Image',
      'StatefulWidget',
      'Widget',
    ]);
    expect(types.classInfo('Frame', a).methods, contains('dispose'));
    expect(types.classInfo('other.Image', a).unknown, isNotNull);
    expect(types.isConstructor('raw.Image', '', a), isTrue);
  });

  test('tells a constructor from a static method', () {
    final TypeIndex types = fixtures.index(<String, String>{
      'lib/a.dart':
          "import 'dart:async';\n"
          'class Theme { static Theme of(Object c) => Theme(); Theme(); }',
    });
    expect(types.isConstructor('Theme', '', 'project:lib/a.dart'), isTrue);
    expect(types.isConstructor('Theme', 'of', 'project:lib/a.dart'), isFalse);
    expect(
      types.isConstructor('Timer', 'periodic', 'project:lib/a.dart'),
      isTrue,
    );
  });
}
