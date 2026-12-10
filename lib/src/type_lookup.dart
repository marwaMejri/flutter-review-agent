import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:http/http.dart' as http;

import 'packages.dart';

/// Where the agent reads the code of the types that the project uses: the
/// Flutter framework, the Dart SDK, and the packages of pub.dev. None is
/// required: a type that cannot be read is not decided.
class TypeSources {
  TypeSources({
    this.flutterRoot,
    String? dartSdk,
    List<String>? pubCaches,
    this.downloads,
    http.Client? client,
  }) : dartSdk = dartSdk ?? _dartSdkOfThisProcess(),
       pubCaches = pubCaches ?? _defaultPubCaches(),
       _client = client; // ignore: prefer_initializing_formals

  /// A Flutter SDK, or a checkout of the flutter repository: the folder that
  /// holds `packages/flutter/lib`.
  final String? flutterRoot;

  /// The Dart SDK: the folder that holds `lib/libraries.json`.
  final String? dartSdk;

  /// The `hosted/pub.dev` folders of pub caches, read first.
  final List<String> pubCaches;

  /// The folder where a package that no cache holds is downloaded from
  /// pub.dev. Null: nothing is downloaded.
  final String? downloads;

  final http.Client? _client;

  /// The sources of this machine: the Flutter SDK of `FLUTTER_ROOT` or of
  /// the `flutter` command, the Dart SDK that runs the agent, and the pub
  /// cache.
  factory TypeSources.ofThisMachine({
    String? flutterRoot,
    String? dartSdk,
    String? downloads,
  }) => TypeSources(
    flutterRoot: flutterRoot ?? _flutterOfThisMachine(),
    dartSdk: dartSdk,
    downloads: downloads,
  );

  static String? _dartSdkOfThisProcess() {
    final File dart = File(Platform.resolvedExecutable);
    final String sdk = dart.parent.parent.path;
    return File('$sdk/lib/libraries.json').existsSync() ? sdk : null;
  }

  static List<String> _defaultPubCaches() {
    final Map<String, String> env = Platform.environment;
    final String? cache =
        env['PUB_CACHE'] ??
        (Platform.isWindows
            ? (env['LOCALAPPDATA'] == null
                  ? null
                  : '${env['LOCALAPPDATA']}\\Pub\\Cache')
            : (env['HOME'] == null ? null : '${env['HOME']}/.pub-cache'));
    return <String>[if (cache != null) '$cache/hosted/pub.dev'];
  }

  static String? _flutterOfThisMachine() {
    final String? root = Platform.environment['FLUTTER_ROOT'];
    if (root != null && Directory('$root/packages/flutter/lib').existsSync()) {
      return root;
    }
    final String separator = Platform.isWindows ? ';' : ':';
    for (final String dir in (Platform.environment['PATH'] ?? '').split(
      separator,
    )) {
      for (final String name in <String>['flutter', 'flutter.bat']) {
        if (File('$dir/$name').existsSync()) {
          final String root = Directory(dir).parent.path;
          if (Directory('$root/packages/flutter/lib').existsSync()) {
            return root;
          }
        }
      }
    }
    return null;
  }
}

/// A class as the code declares it: the file that declares it, its name and
/// the names of its parents (`extends`, `with`, `implements`, `on`), and the
/// instance methods that they declare. [unknown] says why a part of the
/// chain was not read; then [methods] may miss some.
typedef ClassInfo = ({
  String? location,
  List<String> chain,
  Set<String> methods,
  String? unknown,
});

/// A declaration and the location of its file.
typedef _Declaration = (String location, CompilationUnitMember declaration);

/// The types of a project, read in their code: the file that declares a
/// class, found by following the imports, the exports and the parts, then
/// its parents. Nothing is resolved by a compiler: the code is only parsed,
/// so the lookup needs no `pub get` and no build.
///
/// A location is `project:<path>` for a file of the project, read with
/// [read], or the path of a file of an SDK or of a package.
class TypeIndex {
  TypeIndex({
    required this.read,
    required this.packages,
    required this.sources,
  });

  /// Reads a file of the project by its path, such as `lib/main.dart`.
  final String? Function(String path) read;

  /// The packages of the project by their name: the folder of each one, such
  /// as `` or `packages/core/` (see packageRoot).
  final Map<String, String> packages;

  final TypeSources sources;

  /// The packages of pub.dev that a lookup needed and that no cache holds,
  /// by `name-version`: a class that was not found may be in them.
  /// [fetchMissing] downloads them.
  final Set<String> missing = <String>{};

  /// The packages downloaded from pub.dev, with the time each one took,
  /// for the log: `listen-1.0.1 (420 ms)`.
  final List<String> downloads = <String>[];

  /// The packages of pub.dev met in a lookup that no cache holds, by name.
  /// One goes to [missing] only when a class is not found without it: a
  /// class found in another import does not need it.
  final Map<String, String> _notInCache = <String, String>{};

  final Map<String, CompilationUnit?> _units = <String, CompilationUnit?>{};

  /// The classes read, by the location of their file, then by name.
  final Map<String, Map<String, ClassInfo>> _infos =
      <String, Map<String, ClassInfo>>{};
  final Map<String, Map<String, _Locked>> _locks =
      <String, Map<String, _Locked>>{};
  Map<String, String>? _sdkLibraries;

  /// Uses [source] as the code of the file at [location], such as the
  /// version of a file before the pull request.
  void setSource(String location, String source) {
    _texts[location] = source;
    _outlines.remove(location);
    _units[location] = parseString(
      content: source,
      throwIfDiagnostics: false,
    ).unit;
    _forget(location);
  }

  /// Forgets the code of the file at [location] given to [setSource].
  void removeSource(String location) {
    _units.remove(location);
    _texts.remove(location);
    _outlines.remove(location);
    _forget(location);
  }

  /// Forgets what was read of the classes of the file at [location].
  void _forget(String location) {
    _infos.remove(location);
    _visible.remove(location);
  }

  final Map<String, String?> _texts = <String, String?>{};

  String? _text(String location) => _texts.putIfAbsent(
    location,
    () => location.startsWith('project:')
        ? read(location.substring('project:'.length))
        : (File(location).existsSync()
              ? File(location).readAsStringSync()
              : null),
  );

  final Map<String, ({Set<String> names, bool links})?> _outlines =
      <String, ({Set<String> names, bool links})?>{};

  /// What a quick read of the file at [location] shows, before any parse:
  /// the names that it may declare, and whether it exports or has parts.
  ({Set<String> names, bool links})? _outline(String location) =>
      _outlines.putIfAbsent(location, () {
        final String? text = _text(location);
        if (text == null) {
          return null;
        }
        return (
          names: <String>{
            for (final Match m in _declaration.allMatches(text)) m.group(2)!,
          },
          links: _exportOrPart.hasMatch(text),
        );
      });

  CompilationUnit? _unit(String location) => _units.putIfAbsent(location, () {
    final String? code = _text(location);
    return code == null
        ? null
        : parseString(content: code, throwIfDiagnostics: false).unit;
  });

  /// The location of the file that [uri] names, from the file at [from].
  /// Null when it cannot be read; a package of pub.dev that no cache holds
  /// is added to [missing].
  String? _resolve(String uri, String from) {
    if (uri.startsWith('dart:')) {
      final String name = uri.substring('dart:'.length);
      if (name == 'ui') {
        final String? root = sources.flutterRoot;
        if (root == null) {
          return null;
        }
        for (final String ui in <String>[
          '$root/bin/cache/pkg/sky_engine/lib/ui/ui.dart',
          '$root/engine/src/flutter/lib/ui/ui.dart',
        ]) {
          if (File(ui).existsSync()) {
            return ui;
          }
        }
        return null;
      }
      final String? library = _sdkLibrariesMap()[name];
      return library == null ? null : '${sources.dartSdk}/lib/$library';
    }
    if (uri.startsWith('package:')) {
      final int slash = uri.indexOf('/');
      if (slash < 0) {
        return null;
      }
      final String name = uri.substring('package:'.length, slash);
      final String rest = uri.substring(slash + 1);
      final String? lib = _packageLib(name, from);
      return lib == null ? null : '$lib/$rest';
    }
    if (uri.contains(':')) {
      return null;
    }
    return _join(_folder(from), uri);
  }

  /// The `lib` folder of the package [name], seen from the file at [from].
  String? _packageLib(String name, String from) {
    // A package of the project, such as a package of a monorepo.
    if (packages[name] case final String root) {
      return 'project:${root}lib';
    }
    final String? flutter = sources.flutterRoot;
    final _Locked? locked = _lockOf(from)[name];
    if (locked == null || locked.source == 'sdk') {
      if (flutter == null) {
        return null;
      }
      final String lib = name == 'sky_engine'
          ? '$flutter/bin/cache/pkg/sky_engine/lib'
          : '$flutter/packages/$name/lib';
      if (Directory(lib).existsSync()) {
        return lib;
      }
      // A package that Flutter itself depends on, missing from the lock of
      // a project made with an older Flutter: the version that the
      // pubspec of Flutter asks for.
      final String? version = locked == null ? _flutterDependency(name) : null;
      return version == null ? null : _hostedLib(name, version);
    }
    if (locked.source == 'path') {
      return locked.path == null ? null : '${locked.path}/lib';
    }
    if (locked.source != 'hosted' || !locked.fromPubDev) {
      // A git package, or a private server: not read.
      return null;
    }
    final String? version = locked.version;
    return version == null ? null : _hostedLib(name, version);
  }

  /// The `lib` folder of the package [name] of pub.dev at [version], in a
  /// cache; null and added to [missing] when no cache holds it.
  String? _hostedLib(String name, String version) {
    final String folder = '$name-$version';
    for (final String cache in <String>[
      ...sources.pubCaches,
      ?sources.downloads,
    ]) {
      if (Directory('$cache/$folder/lib').existsSync()) {
        return '$cache/$folder/lib';
      }
    }
    if (sources.downloads != null) {
      _notInCache[name] = folder;
    }
    return null;
  }

  Map<String, String>? _flutterDependencies;

  /// The version of [name] in the dependencies of the pubspec of Flutter,
  /// such as `1.0.1` for `listen: ^1.0.1`.
  String? _flutterDependency(String name) {
    _flutterDependencies ??= () {
      final Map<String, String> versions = <String, String>{};
      final File pubspec = File(
        '${sources.flutterRoot}/packages/flutter/pubspec.yaml',
      );
      if (!pubspec.existsSync()) {
        return versions;
      }
      bool inDependencies = false;
      for (final String line in pubspec.readAsLinesSync()) {
        if (!line.startsWith(' ') && line.trim().isNotEmpty) {
          inDependencies = line.startsWith('dependencies:');
          continue;
        }
        final Match? match = RegExp(
          r'^  ([\w-]+):\s*["^>=\s]*(\d+\.\d+\.\d+[\w.+-]*)',
        ).firstMatch(line);
        if (inDependencies && match != null) {
          versions[match.group(1)!] = match.group(2)!;
        }
      }
      return versions;
    }();
    return _flutterDependencies![name];
  }

  /// The packages of the `pubspec.lock` of the package of the file at
  /// [from], or of the top of the repository (a pub workspace).
  Map<String, _Locked> _lockOf(String from) {
    final String root = from.startsWith('project:')
        ? packageRoot(from.substring('project:'.length))
        : '';
    return _locks.putIfAbsent(root, () {
      final String? lock = read('${root}pubspec.lock') ?? read('pubspec.lock');
      return lock == null ? <String, _Locked>{} : _parseLock(lock, root);
    });
  }

  Map<String, String> _sdkLibrariesMap() => _sdkLibraries ??= () {
    final Map<String, String> libraries = <String, String>{};
    final File file = File('${sources.dartSdk}/lib/libraries.json');
    if (sources.dartSdk == null || !file.existsSync()) {
      return libraries;
    }
    final Object? json = jsonDecode(file.readAsStringSync());
    if (json is! Map<String, Object?>) {
      return libraries;
    }
    for (final String platform in <String>['vm_common', 'vm']) {
      final Object? entry = json[platform];
      final Object? found = entry is Map<String, Object?>
          ? entry['libraries']
          : null;
      if (found is Map<String, Object?>) {
        for (final MapEntry<String, Object?> library in found.entries) {
          final Object? value = library.value;
          if (value is Map<String, Object?> && value['uri'] is String) {
            libraries[library.key] = value['uri']! as String;
          }
        }
      }
    }
    return libraries;
  }();

  /// The declaration of [name] in the library at [location]: in its file,
  /// in its parts, and in what it exports.
  _Declaration? _inLibrary(
    String name,
    String location,
    Set<String> seen,
    Set<String> unread, {
    bool variable = false,
    bool function = false,
  }) {
    if (!seen.add(location)) {
      return null;
    }
    if (variable) {
      // A variable of the app, such as a service for the whole app: it is
      // looked for in the project only, in the files that hold its name.
      if (!location.startsWith('project:')) {
        return null;
      }
      final String? text = _text(location);
      if (text == null ||
          (!text.contains(name) && !(_outline(location)?.links ?? false))) {
        return null;
      }
    } else if (!_units.containsKey(location)) {
      // A file with no declaration of the class, that exports nothing and
      // has no part, cannot declare it: no need to parse it.
      final ({Set<String> names, bool links})? outline = _outline(location);
      if (outline != null && !outline.names.contains(name) && !outline.links) {
        return null;
      }
    }
    final CompilationUnit? unit = _unit(location);
    if (unit == null) {
      return null;
    }
    // A part is parsed only when a quick read shows a declaration of the
    // name: `dart:async` has twenty parts.
    final List<(String, CompilationUnit)> files = <(String, CompilationUnit)>[
      (location, unit),
      for (final PartDirective part
          in unit.directives.whereType<PartDirective>())
        if (_resolve(part.uri.stringValue ?? '', location)
            case final String path)
          if (variable ||
              _units.containsKey(path) ||
              (_outline(path)?.names.contains(name) ?? false))
            if (_unit(path) case final CompilationUnit partUnit)
              (path, partUnit),
    ];
    for (final (String file, CompilationUnit code) in files) {
      for (final CompilationUnitMember declaration in code.declarations) {
        if (function) {
          if (declaration is FunctionDeclaration &&
              !declaration.isSetter &&
              declaration.name.lexeme == name) {
            return (file, declaration);
          }
          continue;
        }
        if (variable) {
          if (declaration is TopLevelVariableDeclaration &&
              declaration.variables.variables.any(
                (VariableDeclaration v) => v.name.lexeme == name,
              )) {
            return (file, declaration);
          }
          continue;
        }
        final String? declared = switch (declaration) {
          ClassDeclaration() => declaration.namePart.typeName.lexeme,
          MixinDeclaration() => declaration.name.lexeme,
          GenericTypeAlias() => declaration.name.lexeme,
          EnumDeclaration() => declaration.namePart.typeName.lexeme,
          ExtensionTypeDeclaration() => declaration.namePart.typeName.lexeme,
          _ => null,
        };
        if (declared == name) {
          return (file, declaration);
        }
      }
    }
    for (final ExportDirective export
        in unit.directives.whereType<ExportDirective>()) {
      if (!_shows(export.combinators, name)) {
        continue;
      }
      final String uri = export.uri.stringValue ?? '';
      final String? target = _resolve(uri, location);
      if (target == null) {
        unread.add(uri);
        continue;
      }
      if (_inLibrary(
            name,
            target,
            seen,
            unread,
            variable: variable,
            function: function,
          )
          case final _Declaration d) {
        return d;
      }
    }
    return null;
  }

  /// The declaration of [name] as the file at [location] sees it: in its
  /// library, then in its imports, then in `dart:core`. [unread] gets the
  /// libraries that may hold it and could not be read.
  _Declaration? _visibleFrom(String name, String location, Set<String> unread) {
    final Map<String, (_Declaration?, Set<String>)> made =
        _visible[location] ??= <String, (_Declaration?, Set<String>)>{};
    if (made[name] case (final _Declaration? found, final Set<String> was)) {
      unread.addAll(was);
      return found;
    }
    final Set<String> notRead = <String>{};
    final _Declaration? found = _search(name, location, notRead);
    made[name] = (found, notRead);
    unread.addAll(notRead);
    return found;
  }

  /// The lookups already made, by the location they were made from, then
  /// by name.
  final Map<String, Map<String, (_Declaration?, Set<String>)>> _visible =
      <String, Map<String, (_Declaration?, Set<String>)>>{};

  /// [name] may carry an import prefix, as in `ui.Image`: then only the
  /// imports with that prefix are searched. Without a prefix, imports
  /// with a prefix are not searched.
  _Declaration? _search(
    String name,
    String location,
    Set<String> unread, {
    bool variable = false,
    bool function = false,
  }) {
    final CompilationUnit? unit = _unit(location);
    if (unit == null) {
      return null;
    }
    final int dot = name.indexOf('.');
    final String? prefix = dot < 0 ? null : name.substring(0, dot);
    name = name.substring(dot + 1);
    String library = location;
    final PartOfDirective? partOf = unit.directives
        .whereType<PartOfDirective>()
        .firstOrNull;
    if (partOf?.uri?.stringValue case final String uri) {
      library = _resolve(uri, location) ?? location;
    }
    final Set<String> seen = <String>{};
    if (prefix == null) {
      if (_inLibrary(
            name,
            library,
            seen,
            unread,
            variable: variable,
            function: function,
          )
          case final _Declaration d) {
        return d;
      }
    }
    for (final ImportDirective import
        in (_unit(library) ?? unit).directives.whereType<ImportDirective>()) {
      if (import.prefix?.name != prefix || !_shows(import.combinators, name)) {
        continue;
      }
      final String uri = import.uri.stringValue ?? '';
      final String? target = _resolve(uri, library);
      if (target == null) {
        unread.add(uri);
        continue;
      }
      if (_inLibrary(
            name,
            target,
            seen,
            unread,
            variable: variable,
            function: function,
          )
          case final _Declaration d) {
        return d;
      }
    }
    if (prefix == null && !variable) {
      if (_resolve('dart:core', location) case final String core) {
        return _inLibrary(name, core, seen, unread);
      }
    }
    return null;
  }

  /// The class [name] as the file at [location] sees it. [name] may carry
  /// an import prefix, as in `ui.Image`.
  ClassInfo classInfo(String name, String location, [Set<String>? seen]) {
    seen ??= <String>{};
    final String bare = name.substring(name.indexOf('.') + 1);
    final Set<String> unread = <String>{};
    final _Declaration? found = _visibleFrom(name, location, unread);
    if (found == null) {
      for (final String uri in unread) {
        if (uri.startsWith('package:') && uri.contains('/')) {
          final String package = uri.substring(
            'package:'.length,
            uri.indexOf('/'),
          );
          if (_notInCache[package] case final String folder) {
            missing.add(folder);
          }
        }
      }
      return (
        location: null,
        chain: <String>[bare],
        methods: <String>{},
        unknown: unread.isEmpty
            ? '`$name` is not found'
            : '`$name` may be in ${unread.join(', ')}, which is not read',
      );
    }
    final (String file, CompilationUnitMember declaration) = found;
    final String key = '$file#$bare';
    if (_infos[file]?[bare] case final ClassInfo info) {
      return info;
    }
    if (!seen.add(key)) {
      return (
        location: file,
        chain: <String>[bare],
        methods: <String>{},
        unknown: null,
      );
    }
    List<ClassMember> members = <ClassMember>[];
    List<String> parents = <String>[];
    switch (declaration) {
      case ClassDeclaration(:final ClassBody body):
        members = body is BlockClassBody ? body.members : <ClassMember>[];
        parents = <String>[
          if (declaration.extendsClause?.superclass case final NamedType t)
            _typeName(t),
          ...?declaration.withClause?.mixinTypes.map(_typeName),
          ...?declaration.implementsClause?.interfaces.map(_typeName),
        ];
      case MixinDeclaration():
        members = declaration.body.members;
        parents = <String>[
          ...?declaration.onClause?.superclassConstraints.map(_typeName),
          ...?declaration.implementsClause?.interfaces.map(_typeName),
        ];
      case GenericTypeAlias(:final TypeAnnotation type) when type is NamedType:
        return (_infos[file] ??= <String, ClassInfo>{})[bare] = classInfo(
          _typeName(type),
          file,
          seen,
        );
      default:
        break;
    }
    final List<String> chain = <String>[bare];
    final Set<String> methods = <String>{
      for (final ClassMember member in members)
        if (member is MethodDeclaration && !member.isStatic) member.name.lexeme,
    };
    String? unknown;
    for (final String parent in parents) {
      final ClassInfo info = classInfo(parent, file, seen);
      chain.addAll(info.chain);
      methods.addAll(info.methods);
      unknown ??= info.unknown;
    }
    return (_infos[file] ??= <String, ClassInfo>{})[bare] = (
      location: file,
      chain: chain,
      methods: methods,
      unknown: unknown,
    );
  }

  /// The declared type of the top-level variable [name] of the project, as
  /// the file at [location] sees it, such as `StreamController` for
  /// `final appMessages = StreamController<String>.broadcast();`, with the
  /// file that declares it, from which the type is read. Null when it is not
  /// found, or has no type that the code can read.
  ({String type, String location})? variableType(String name, String location) {
    final _Declaration? found = _search(
      name,
      location,
      <String>{},
      variable: true,
    );
    if (found case (
      final String file,
      final TopLevelVariableDeclaration declaration,
    )) {
      final VariableDeclarationList list = declaration.variables;
      if (list.type case final NamedType type) {
        return (type: _typeName(type), location: file);
      }
      for (final VariableDeclaration v in list.variables) {
        if (v.name.lexeme != name) {
          continue;
        }
        final String? created = switch (v.initializer) {
          InstanceCreationExpression(:final ConstructorName constructorName) =>
            _typeName(constructorName.type),
          MethodInvocation(target: null, :final SimpleIdentifier methodName)
              when RegExp(r'^[A-Z]').hasMatch(methodName.name) =>
            methodName.name,
          MethodInvocation(
            target: SimpleIdentifier(:final String name),
            :final SimpleIdentifier methodName,
          )
              when RegExp(r'^[A-Z]').hasMatch(name) &&
                  isConstructor(name, methodName.name, file) =>
            name,
          _ => null,
        };
        if (created != null) {
          return (type: created, location: file);
        }
      }
    }
    return null;
  }

  /// The declaration of the top-level variable [name] of the project, as
  /// the file at [location] sees it, with the file that declares it. Null
  /// when it is not found.
  ({VariableDeclaration declaration, String location})? variable(
    String name,
    String location,
  ) {
    if (_search(name, location, <String>{}, variable: true) case (
      final String file,
      final TopLevelVariableDeclaration declaration,
    )) {
      for (final VariableDeclaration v in declaration.variables.variables) {
        if (v.name.lexeme == name) {
          return (declaration: v, location: file);
        }
      }
    }
    return null;
  }

  /// The top-level function (or getter) [name] of the project, as the file
  /// at [location] sees it, with the file that declares it. Null when it is
  /// not found. Like a variable, it is looked for in the project only.
  ({FunctionDeclaration declaration, String location})? function(
    String name,
    String location,
  ) {
    if (_search(name, location, <String>{}, variable: true, function: true)
        case (final String file, final FunctionDeclaration declaration)) {
      return (declaration: declaration, location: file);
    }
    return null;
  }

  /// Whether [type], as the file at [location] sees it, is an enum.
  bool isEnum(String type, String location) =>
      _visibleFrom(type, location, <String>{})?.$2 is EnumDeclaration;

  /// The member [name] (a field, a getter or a method) of the class [type],
  /// as the file at [location] sees it, read in the class, then in its
  /// parents, with the file that declares it. Null when it is not found.
  ({ClassMember member, String location})? member(
    String type,
    String name,
    String location, [
    Set<String>? seen,
  ]) {
    seen ??= <String>{};
    final _Declaration? found = _visibleFrom(type, location, <String>{});
    if (found == null) {
      return null;
    }
    final (String file, CompilationUnitMember declaration) = found;
    if (!seen.add('$file#$type')) {
      return null;
    }
    List<ClassMember> members = <ClassMember>[];
    List<String> parents = <String>[];
    switch (declaration) {
      case ClassDeclaration(:final ClassBody body):
        members = body is BlockClassBody ? body.members : <ClassMember>[];
        parents = <String>[
          if (declaration.extendsClause?.superclass case final NamedType t)
            _typeName(t),
          ...?declaration.withClause?.mixinTypes.map(_typeName),
          ...?declaration.implementsClause?.interfaces.map(_typeName),
        ];
      case MixinDeclaration():
        members = declaration.body.members;
        parents = <String>[
          ...?declaration.onClause?.superclassConstraints.map(_typeName),
          ...?declaration.implementsClause?.interfaces.map(_typeName),
        ];
      case GenericTypeAlias(:final TypeAnnotation type) when type is NamedType:
        return member(_typeName(type), name, file, seen);
      case EnumDeclaration():
        members = declaration.body.members;
        parents = <String>[
          ...?declaration.withClause?.mixinTypes.map(_typeName),
          ...?declaration.implementsClause?.interfaces.map(_typeName),
        ];
      default:
        return null;
    }
    for (final ClassMember m in members) {
      final bool found = switch (m) {
        FieldDeclaration() => m.fields.variables.any(
          (VariableDeclaration v) => v.name.lexeme == name,
        ),
        MethodDeclaration() => m.name.lexeme == name && !m.isSetter,
        _ => false,
      };
      if (found) {
        return (member: m, location: file);
      }
    }
    for (final String parent in parents) {
      if (member(parent, name, file, seen) case final found?) {
        return found;
      }
    }
    return null;
  }

  /// The declared type of the field or getter [name] of the class [type],
  /// or the return type of its method [name], with the file from which the
  /// type is read: for `StreamController` and `stream`, `Stream`. Null when
  /// it is not found, or is a type parameter such as `T`.
  ({String type, String location})? memberType(
    String type,
    String name,
    String location,
  ) {
    // An enum: `Side.values` is a `List`, `Side.white` a `Side`.
    if (_visibleFrom(type, location, <String>{}) case (
      final String file,
      final EnumDeclaration e,
    )) {
      if (name == 'values') {
        return (type: 'List', location: file);
      }
      if (e.body.constants.any(
        (EnumConstantDeclaration c) => c.name.lexeme == name,
      )) {
        return (type: e.namePart.typeName.lexeme, location: file);
      }
    }
    final ({ClassMember member, String location})? found = member(
      type,
      name,
      location,
    );
    final TypeAnnotation? declared = switch (found?.member) {
      final FieldDeclaration f => f.fields.type,
      final MethodDeclaration m => m.returnType,
      _ => null,
    };
    if (declared is! NamedType || found == null) {
      return null;
    }
    final String typeName = _typeName(declared);
    // A type parameter of the class or of the method: not a class.
    if (classInfo(typeName, found.location).location == null) {
      return null;
    }
    return (type: typeName, location: found.location);
  }

  /// Whether `type.name(...)`, or `type(...)` when [name] is empty, makes a
  /// `type`: a constructor, not a static method such as `Theme.of`. A class
  /// that is not found is taken as made by `type(...)` only.
  bool isConstructor(String type, String name, String location) {
    final _Declaration? found = _visibleFrom(type, location, <String>{});
    if (found == null) {
      return name.isEmpty;
    }
    final CompilationUnitMember declaration = found.$2;
    if (declaration is GenericTypeAlias) {
      return true;
    }
    if (declaration is! ClassDeclaration) {
      return false;
    }
    if (name.isEmpty) {
      return true;
    }
    final ClassBody body = declaration.body;
    return body is BlockClassBody &&
        body.members.whereType<ConstructorDeclaration>().any(
          (ConstructorDeclaration c) => c.name?.lexeme == name,
        );
  }

  /// Downloads from pub.dev the packages of [missing] into
  /// [TypeSources.downloads]. Returns whether one was downloaded: a new
  /// lookup can then read more types. A failed download leaves its types
  /// undecided.
  Future<bool> fetchMissing() async {
    final String? downloads = sources.downloads;
    if (downloads == null || missing.isEmpty) {
      return false;
    }
    final List<String> wanted = missing.toList();
    missing.clear();
    final http.Client client = sources._client ?? http.Client();
    Future<bool> fetch(String folder) async {
      final Stopwatch watch = Stopwatch()..start();
      final bool done = await _fetch(client, folder, downloads);
      this.downloads.add(
        '$folder (${done ? '' : 'failed, '}${watch.elapsedMilliseconds} ms)',
      );
      return done;
    }

    final bool fetched;
    try {
      // All at once: the review waits for the slowest one only.
      fetched = (await Future.wait(wanted.map(fetch))).contains(true);
    } finally {
      if (sources._client == null) {
        client.close();
      }
    }
    // The files read so far do not change: only what was not found is
    // looked for again.
    _texts.removeWhere((String _, String? text) => text == null);
    _outlines.removeWhere(
      (String _, ({Set<String> names, bool links})? outline) => outline == null,
    );
    _units.removeWhere((String _, CompilationUnit? unit) => unit == null);
    _infos.clear();
    _visible.clear();
    _notInCache.clear();
    return fetched;
  }

  /// Downloads the package [folder] (`name-version`) from pub.dev into
  /// [downloads]. Returns whether it worked.
  Future<bool> _fetch(
    http.Client client,
    String folder,
    String downloads,
  ) async {
    final int dash = folder.indexOf('-');
    final String name = folder.substring(0, dash);
    final String version = folder.substring(dash + 1);
    try {
      final http.Response info = await client
          .get(Uri.https('pub.dev', '/api/packages/$name/versions/$version'))
          .timeout(const Duration(seconds: 20));
      if (info.statusCode != 200) {
        return false;
      }
      final Object? json = jsonDecode(info.body);
      final Object? url = json is Map<String, Object?>
          ? json['archive_url']
          : null;
      if (url is! String) {
        return false;
      }
      final http.Response archive = await client
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 60));
      if (archive.statusCode != 200) {
        return false;
      }
      extractDartFiles(archive.bodyBytes, '$downloads/$folder');
      return true;
    } on Exception {
      return false;
    }
  }
}

/// A package of a `pubspec.lock`.
typedef _Locked = ({
  String source,
  String? version,
  String? path,
  bool fromPubDev,
});

/// The packages of the `pubspec.lock` [text] of the package at [root].
Map<String, _Locked> _parseLock(String text, String root) {
  final Map<String, _Locked> packages = <String, _Locked>{};
  final List<String> lines = text.replaceAll('\r\n', '\n').split('\n');
  String? name;
  final Map<String, String> fields = <String, String>{};
  void flush() {
    if (name == null) {
      return;
    }
    final String source = fields['source'] ?? '';
    final String? path = fields['path'];
    packages[name] = (
      source: source,
      version: fields['version'],
      path: path == null
          ? null
          : (path.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(path))
          ? path
          : 'project:${_join(root.isEmpty ? '.' : root.substring(0, root.length - 1), path)}',
      fromPubDev: (fields['url'] ?? 'https://pub.dev').contains('pub.dev'),
    );
  }

  bool inPackages = false;
  for (final String line in lines) {
    if (line.startsWith('packages:')) {
      inPackages = true;
      continue;
    }
    if (!line.startsWith(' ') && line.trim().isNotEmpty) {
      inPackages = false;
    }
    if (!inPackages) {
      continue;
    }
    final Match? package = RegExp(r'^  ([\w-]+):\s*$').firstMatch(line);
    if (package != null) {
      flush();
      name = package.group(1);
      fields.clear();
      continue;
    }
    final Match? field = RegExp(
      r'^\s{4,}(source|version|path|url):\s*"?([^"]*)"?\s*$',
    ).firstMatch(line);
    if (field != null) {
      fields[field.group(1)!] = field.group(2)!;
    }
  }
  flush();
  return packages;
}

/// The name of [type] as written, with its import prefix if any:
/// `ui.Image`.
String _typeName(NamedType type) => switch (type.importPrefix) {
  final ImportPrefixReference prefix =>
    '${prefix.name.lexeme}.${type.name.lexeme}',
  null => type.name.lexeme,
};

final RegExp _exportOrPart = RegExp(r'^\s*(export|part)\s', multiLine: true);

final RegExp _declaration = RegExp(
  r'\b(class|mixin|typedef|enum|type)\s+(?!class\b)([A-Za-z_$][\w$]*)',
);

/// Whether `show` and `hide` let [name] through.
bool _shows(List<Combinator> combinators, String name) {
  for (final Combinator combinator in combinators) {
    if (combinator is ShowCombinator &&
        !combinator.shownNames.any((SimpleIdentifier n) => n.name == name)) {
      return false;
    }
    if (combinator is HideCombinator &&
        combinator.hiddenNames.any((SimpleIdentifier n) => n.name == name)) {
      return false;
    }
  }
  return true;
}

/// The folder of the file at [location].
String _folder(String location) {
  final String path = location.replaceAll('\\', '/');
  final int slash = path.lastIndexOf('/');
  if (slash >= 0) {
    return path.substring(0, slash);
  }
  // A file at the top of the project: `project:pubspec.yaml`.
  return path.startsWith('project:') ? 'project:.' : '.';
}

/// [relative] read from the folder [folder], with `.` and `..` resolved.
String _join(String folder, String relative) {
  final bool project = folder.startsWith('project:');
  final String base = project ? folder.substring('project:'.length) : folder;
  final List<String> parts = <String>[];
  final bool absolute = base.startsWith('/');
  for (final String part
      in '$base/$relative'.replaceAll('\\', '/').split('/')) {
    if (part.isEmpty || part == '.') {
      continue;
    }
    if (part == '..') {
      if (parts.isNotEmpty) {
        parts.removeLast();
      }
    } else {
      parts.add(part);
    }
  }
  final String joined = '${absolute ? '/' : ''}${parts.join('/')}';
  return project ? 'project:$joined' : joined;
}

/// Writes the `.dart` files and the `pubspec.yaml` of the package archive
/// [gzipped] (a `.tar.gz` of pub.dev) into [folder]. A path that would leave
/// the folder is skipped. Nothing in the archive is run: the agent only
/// parses its code.
void extractDartFiles(List<int> gzipped, String folder) {
  final List<int> tar = gzip.decode(gzipped);
  String? longName;
  int offset = 0;
  while (offset + 512 <= tar.length) {
    final List<int> header = tar.sublist(offset, offset + 512);
    if (header.every((int b) => b == 0)) {
      break;
    }
    String text(int from, int length) {
      final List<int> bytes = header.sublist(from, from + length);
      final int end = bytes.indexOf(0);
      return utf8.decode(
        end < 0 ? bytes : bytes.sublist(0, end),
        allowMalformed: true,
      );
    }

    final int size = int.tryParse(text(124, 12).trim(), radix: 8) ?? 0;
    final String type = String.fromCharCode(
      header[156] == 0 ? 48 : header[156],
    );
    final String prefix = text(345, 155);
    String name =
        longName ?? (prefix.isEmpty ? text(0, 100) : '$prefix/${text(0, 100)}');
    longName = null;
    final int start = offset + 512;
    final List<int> data = tar.sublist(start, start + size);
    offset = start + ((size + 511) ~/ 512) * 512;
    if (type == 'L') {
      // A GNU long name for the next entry.
      longName = utf8.decode(data, allowMalformed: true).split('\u0000').first;
      continue;
    }
    if (type == 'x') {
      // A pax header: its `path` is the name of the next entry.
      for (final String record
          in utf8.decode(data, allowMalformed: true).split('\n')) {
        final int equal = record.indexOf('=');
        if (equal > 0 && record.substring(0, equal).endsWith(' path')) {
          longName = record.substring(equal + 1);
        }
      }
      continue;
    }
    if (type != '0') {
      continue;
    }
    name = name.replaceAll('\\', '/');
    while (name.startsWith('./')) {
      name = name.substring(2);
    }
    if (name.startsWith('/') ||
        name.split('/').contains('..') ||
        !(name == 'pubspec.yaml' ||
            (name.startsWith('lib/') && name.endsWith('.dart')))) {
      continue;
    }
    final File file = File('$folder/$name');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(data);
  }
}
