import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import 'changes.dart';
import 'diff.dart';
import 'findings.dart';
import 'packages.dart';
import 'type_lookup.dart';

/// An object that a class creates and never releases (MEM1), or that the
/// code cannot decide.
///
/// [cls] is the class, [name] the field that holds the object (empty for a
/// `Timer.periodic` that is not kept), [type] the constructor, such as
/// `TextEditingController` or `Timer.periodic`, [lines] the line of the field
/// and the line that creates the object, [line] the line of the remark.
typedef Undisposed = ({
  String file,
  String cls,
  String name,
  String type,
  Set<int> lines,
  int line,
  bool decided,
  String message,
});

/// MEM1 decided by the code: an object that a class creates, whose type
/// has a `dispose()` method (read in the code of the type, see [TypeIndex]),
/// and that the class never disposes. A `Timer.periodic` that is never
/// cancelled too. Only what the pull request makes: an object that was not
/// released before it either, in any file of the pull request, is left
/// alone. An object whose type cannot be read is not decided: the model
/// gets it, and only it.
({
  bool applies,
  List<Finding> findings,
  String reason,
  Map<String, Set<int>> undecided,
})
undisposedObjects({
  required List<DiffFile> files,
  required List<DiffFile> deleted,
  required Map<String, String> sources,
  required TypeIndex types,
}) {
  final List<Undisposed> before = <Undisposed>[];
  final List<Undisposed> now = <Undisposed>[];
  bool applies = false;
  for (final DiffFile file in <DiffFile>[...files, ...deleted]) {
    if (!file.path.endsWith('.dart') ||
        !inPackage(file.path).startsWith('lib/')) {
      continue;
    }
    final String location = 'project:${file.path}';
    // The code before the pull request, read with the imports of its file.
    final String? source = sources[file.path];
    final String old = file.deleted
        ? deletedSource(file)
        : source == null
        ? ''
        : oldSource(source, file);
    final String oldLocation = '$location#before';
    types.setSource(oldLocation, old);
    before.addAll(_objects(file, oldLocation, old, types).list);
    types.removeSource(oldLocation);
    if (file.deleted || source == null) {
      continue;
    }
    types.setSource(location, source);
    final ({List<Undisposed> list, bool owns}) found = _objects(
      file,
      location,
      source,
      types,
    );
    types.removeSource(location);
    applies = applies || found.owns;
    now.addAll(found.list);
  }

  // The same object before the pull request, in any file: code moved to
  // another file is not made by the pull request. A field of the same type
  // in the same class is the same object, renamed.
  bool same(Undisposed a, Undisposed b) =>
      a.decided == b.decided &&
      a.cls == b.cls &&
      a.type == b.type &&
      a.name == b.name;
  final List<Finding> findings = <Finding>[];
  final Map<String, Set<int>> undecided = <String, Set<int>>{};
  final List<String> notes = <String>[];
  for (final Undisposed object in now) {
    int i = before.indexWhere((Undisposed b) => same(b, object));
    if (i < 0) {
      i = before.indexWhere(
        (Undisposed b) =>
            b.decided == object.decided &&
            b.cls == object.cls &&
            b.type == object.type,
      );
    }
    if (i >= 0) {
      before.removeAt(i);
      continue;
    }
    if (!object.decided) {
      (undecided[object.file] ??= <int>{}).addAll(object.lines);
      notes.add(
        '${object.file}, line ${object.line}: '
        '${object.name.isEmpty ? object.type : object.name} not decided '
        '(${object.message})',
      );
      continue;
    }
    final DiffFile file = files.firstWhere(
      (DiffFile f) => f.path == object.file,
    );
    findings.add(
      Finding(
        rule: 'MEM1',
        file: object.file,
        line: object.line,
        message: object.message,
        evidence: file.newLineText[object.line]?.trim() ?? '',
      ),
    );
  }
  final String found = findings.isEmpty
      ? 'no object made by the pull request is left undisposed'
      : <String>[for (final Finding f in findings) '${f.file}, line ${f.line}']
            .join('; ');
  return (
    applies: applies,
    findings: findings,
    reason:
        'Checked by the code of the agent: $found.'
        '${notes.isEmpty ? '' : ' ${notes.join('; ')}.'}',
    undecided: undecided,
  );
}

/// An object that a class creates: in a field, assigned to a field in a
/// method other than `build()`, or a `Timer.periodic` that is not kept.
typedef _Owned = ({
  String name,
  String type,
  String constructor,
  int line,
  int fieldLine,
  Expression creation,
});

/// The objects with a `dispose()` (or a `Timer.periodic`) that the classes
/// of [source] create and never release, and whether a class of the file
/// creates one at all ([owns]).
({List<Undisposed> list, bool owns}) _objects(
  DiffFile file,
  String location,
  String source,
  TypeIndex types,
) {
  final result = parseString(content: source, throwIfDiagnostics: false);
  final LineInfo lineInfo = result.lineInfo;
  int lineOf(int offset) => lineInfo.getLocation(offset).lineNumber;
  final List<Undisposed> list = <Undisposed>[];
  bool owns = false;
  final Set<String> prefixes = importPrefixes(result.unit);
  for (final ClassDeclaration c
      in result.unit.declarations.whereType<ClassDeclaration>()) {
    final ClassBody body = c.body;
    if (body is! BlockClassBody) {
      continue;
    }
    final String cls = c.namePart.typeName.lexeme;
    final Map<String, int> fields = <String, int>{
      for (final ClassMember m in body.members)
        if (m is FieldDeclaration && !m.isStatic)
          for (final VariableDeclaration v in m.fields.variables)
            v.name.lexeme: lineOf(v.offset),
    };

    (String, String)? created(Expression? e) =>
        createdType(e, prefixes: prefixes, types: types, location: location);

    final List<_Owned> owned = <_Owned>[];
    for (final ClassMember m in body.members) {
      if (m is FieldDeclaration && !m.isStatic) {
        for (final VariableDeclaration v in m.fields.variables) {
          if (created(v.initializer) case (final String type, final String k)) {
            owned.add((
              name: v.name.lexeme,
              type: type,
              constructor: k,
              line: lineOf(v.offset),
              fieldLine: lineOf(v.offset),
              creation: v.initializer!,
            ));
          }
        }
      }
      // An object created in build() is B2.
      if (m is MethodDeclaration && m.name.lexeme != 'build') {
        m.body.accept(
          _Visit(
            onAssign: (AssignmentExpression a) {
              final String? name = _field(a.leftHandSide);
              if (name == null || !fields.containsKey(name)) {
                return;
              }
              if (created(a.rightHandSide) case (
                final String type,
                final String k,
              )) {
                owned.add((
                  name: name,
                  type: type,
                  constructor: k,
                  line: lineOf(a.offset),
                  fieldLine: fields[name]!,
                  creation: a.rightHandSide,
                ));
              }
            },
            onStatement: (ExpressionStatement s) {
              // A Timer.periodic that is not kept: nothing can cancel it.
              final Expression e = s.expression;
              final bool timer =
                  e is MethodInvocation &&
                  e.methodName.name == 'periodic' &&
                  e.target is SimpleIdentifier &&
                  (e.target! as SimpleIdentifier).name == 'Timer';
              if (timer && created(e) == ('Timer', 'periodic')) {
                owned.add((
                  name: '',
                  type: 'Timer',
                  constructor: 'periodic',
                  line: lineOf(s.offset),
                  fieldLine: lineOf(s.offset),
                  creation: s.expression,
                ));
              }
            },
          ),
        );
      }
    }
    if (owned.isEmpty) {
      continue;
    }
    final ClassInfo info = types.classInfo(cls, location);
    final bool stateless = info.chain.contains('StatelessWidget');
    final bool hasDispose = info.methods.contains('dispose');
    final MethodDeclaration? disposeMethod = body.members
        .whereType<MethodDeclaration>()
        .where((MethodDeclaration m) => m.name.lexeme == 'dispose')
        .firstOrNull;
    final Map<String, String> released = <String, String>{};
    final Set<String> passed = <String>{};
    for (final ClassMember m in body.members) {
      m.accept(_Released(released, passed, inDispose: m == disposeMethod));
    }
    // What releases an object: `cancel()` for a `Timer.periodic`,
    // `dispose()` for a type that has one, nothing for the others.
    String? verbOf(_Owned o, ClassInfo type) =>
        o.type == 'Timer' &&
            o.constructor == 'periodic' &&
            (type.location ?? '').contains('/async/')
        ? 'cancel'
        : type.methods.contains('dispose')
        ? 'dispose'
        : null;
    // A class that releases one of the objects it creates, in any method,
    // has a time when its objects end: one that it forgets is a leak. The
    // call must be the one that releases that object: `cancel()` of a
    // controller that has a `dispose()` cancels a task, it does not release
    // the controller.
    final bool releasesOne = owned.any(
      (_Owned o) =>
          o.name.isNotEmpty &&
          released.containsKey(o.name) &&
          released[o.name] == verbOf(o, types.classInfo(o.type, location)),
    );
    // The remark goes on the line that creates the object, or else, when
    // the diff does not show that line (a dispose() removed by the pull
    // request), on a line of dispose() or of the class that it shows.
    int place(int line) {
      if (file.commentableLines.contains(line)) {
        return line;
      }
      for (final AstNode node in <AstNode>[?disposeMethod, c]) {
        final int first = lineOf(node.offset);
        final int last = lineOf(node.end);
        for (int l = first; l <= last; l++) {
          if (file.commentableLines.contains(l)) {
            return l;
          }
        }
      }
      return line;
    }

    final Set<String> seen = <String>{};
    for (final _Owned o in owned) {
      if (!seen.add('${o.name}@${o.line}')) {
        continue;
      }
      final ClassInfo type = types.classInfo(o.type, location);
      final bool timer =
          o.type == 'Timer' &&
          o.constructor == 'periodic' &&
          (type.location ?? '').contains('/async/');
      final String? verb = verbOf(o, type);
      Undisposed object({required bool decided, required String message}) => (
        file: file.path,
        cls: cls,
        name: o.name,
        type: o.constructor.isEmpty ? o.type : '${o.type}.${o.constructor}',
        lines: <int>{o.line, o.fieldLine},
        line: place(o.line),
        decided: decided,
        message: message,
      );
      if (verb == null) {
        if (type.unknown != null) {
          owns = true;
          list.add(object(decided: false, message: type.unknown!));
        }
        continue;
      }
      owns = true;
      if (o.name.isNotEmpty && released[o.name] == verb) {
        continue;
      }
      if (o.name.isNotEmpty && passed.contains(o.name)) {
        list.add(
          object(
            decided: false,
            message: '`${o.name}` is given to a function in `dispose()`',
          ),
        );
        continue;
      }
      // Built on an object that the class releases, such as a
      // CurvedAnimation on its AnimationController: "Disposing the parent
      // animation ... will also clean up this object".
      final Set<String> names = <String>{};
      o.creation.accept(_Names(names));
      if (names.any((String n) => n != o.name && released.containsKey(n))) {
        continue;
      }
      final String shown = o.name.isEmpty
          ? 'This `Timer.periodic`'
          : '`${o.name}`';
      if (stateless) {
        list.add(
          object(
            decided: true,
            message:
                '$shown is a `${o.type}`, which has a `$verb()`, but a '
                '`StatelessWidget` has no `dispose()` to call it, and the '
                'object is created again each time the widget is. Create it '
                'in the `State` of a `StatefulWidget`, and call `$verb()` in '
                '`dispose()`.',
          ),
        );
      } else if (hasDispose || releasesOne) {
        list.add(
          object(
            decided: true,
            message: o.name.isEmpty
                ? 'This `Timer.periodic` is not kept, so nothing can cancel '
                      'it: it keeps running after the class is disposed. Keep '
                      'it in a field, and call `cancel()` in `dispose()`.'
                : timer
                ? '$shown is a `Timer.periodic` that this class never '
                      'cancels: it keeps running after the class is disposed. '
                      'Call `${o.name}.cancel()` in `dispose()`.'
                : hasDispose
                ? '$shown is a `${o.type}`, which has a `dispose()`, and this '
                      'class never calls `${o.name}.dispose()`. Call it in '
                      '`dispose()`, before `super.dispose()`.'
                : '$shown is a `${o.type}`, which has a `dispose()`, and this '
                      'class never calls `${o.name}.dispose()`, while it '
                      'disposes its other objects. Call it where they are '
                      'disposed.',
          ),
        );
      } else if (info.unknown != null) {
        list.add(object(decided: false, message: info.unknown!));
      }
    }
  }
  return (list: list, owns: owns);
}

/// The import prefixes of [unit]: `raw` in `import 'raw.dart' as raw;`.
Set<String> importPrefixes(CompilationUnit unit) => <String>{
  for (final ImportDirective i in unit.directives.whereType<ImportDirective>())
    ?i.prefix?.name,
};

/// The type and the constructor that [e] calls when it creates an object:
/// `('TextEditingController', '')`, `('Timer', 'periodic')`, or
/// `('raw.Image', '')` through the import prefix `raw`. Null when [e] does
/// not create an object, such as `Theme.of(context)`. [location] is the
/// file of [e], which [types] reads.
(String, String)? createdType(
  Expression? e, {
  required Set<String> prefixes,
  required TypeIndex types,
  required String location,
}) {
  String? type;
  String constructor = '';
  if (e is InstanceCreationExpression) {
    final NamedType named = e.constructorName.type;
    final String? prefix = named.importPrefix?.name.lexeme;
    // With no types, `const AsyncSnapshot.nothing()` reads as a type
    // `nothing` with a prefix `AsyncSnapshot`.
    if (prefix != null &&
        _isTypeName(prefix) &&
        e.constructorName.name == null) {
      type = prefix;
      constructor = named.name.lexeme;
    } else if (prefix != null && prefixes.contains(prefix)) {
      type = '$prefix.${named.name.lexeme}';
      constructor = e.constructorName.name?.name ?? '';
    } else {
      type = named.name.lexeme;
      constructor = e.constructorName.name?.name ?? '';
    }
  } else if (e is MethodInvocation) {
    final Expression? target = e.target;
    if (target == null && _isTypeName(e.methodName.name)) {
      type = e.methodName.name;
    } else if (target is SimpleIdentifier && _isTypeName(target.name)) {
      type = target.name;
      constructor = e.methodName.name;
    } else if (target is SimpleIdentifier &&
        prefixes.contains(target.name) &&
        _isTypeName(e.methodName.name)) {
      // `raw.Image()`.
      type = '${target.name}.${e.methodName.name}';
    } else if (target is PrefixedIdentifier &&
        prefixes.contains(target.prefix.name) &&
        _isTypeName(target.identifier.name)) {
      // `raw.Image.named()`.
      type = '${target.prefix.name}.${target.identifier.name}';
      constructor = e.methodName.name;
    }
  }
  if (type == null || !types.isConstructor(type, constructor, location)) {
    return null;
  }
  return (type, constructor);
}

bool _isTypeName(String name) => RegExp(r'^[A-Z][a-z]').hasMatch(name);

/// The name of a field in [e]: `_c`, `this._c`, `_c!`.
String? _field(Expression? e) => switch (e) {
  SimpleIdentifier() => e.name,
  PropertyAccess(target: ThisExpression()) => e.propertyName.name,
  PostfixExpression() => _field(e.operand),
  ParenthesizedExpression() => _field(e.expression),
  _ => null,
};

class _Visit extends RecursiveAstVisitor<void> {
  _Visit({required this.onAssign, required this.onStatement});

  final void Function(AssignmentExpression) onAssign;
  final void Function(ExpressionStatement) onStatement;

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    onAssign(node);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitExpressionStatement(ExpressionStatement node) {
    onStatement(node);
    super.visitExpressionStatement(node);
  }
}

/// The fields that the class releases, and how: `x.dispose()`,
/// `x?.dispose()`, `x..dispose()`, `x.dispose` given as a function, a loop or
/// a `forEach` over a list that holds `x`; the same with `cancel()`.
/// [passed] gets the names given to a function in `dispose()`, such as
/// `disposeAll([x])`.
class _Released extends RecursiveAstVisitor<void> {
  _Released(this.released, this.passed, {required this.inDispose});

  final Map<String, String> released;
  final Set<String> passed;
  final bool inDispose;
  static const Set<String> verbs = <String>{'dispose', 'cancel'};

  void _releaseAll(ListLiteral list, String verb) {
    for (final CollectionElement e in list.elements) {
      if (e is Expression) {
        if (_field(e) case final String name) {
          released.putIfAbsent(name, () => verb);
        }
      }
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final String verb = node.methodName.name;
    if (verbs.contains(verb)) {
      if (_field(node.realTarget) case final String name) {
        released.putIfAbsent(name, () => verb);
      }
    } else if (inDispose) {
      for (final AstNode argument in node.argumentList.arguments) {
        argument.accept(_Names(passed));
      }
    }
    // [_a, _b].forEach((c) => c.dispose()).
    final Object? first = node.argumentList.arguments.firstOrNull;
    final Expression? target = node.target;
    if (verb == 'forEach' &&
        target is ListLiteral &&
        first is FunctionExpression) {
      final String? parameter =
          first.parameters?.parameters.firstOrNull?.name?.lexeme;
      if (_verbOn(parameter, first.body) case final String v) {
        _releaseAll(target, v);
      }
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    // `_a.dispose` given as a function.
    if (verbs.contains(node.identifier.name) &&
        node.parent is! MethodInvocation) {
      released.putIfAbsent(node.prefix.name, () => node.identifier.name);
    }
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitForStatement(ForStatement node) {
    final ForLoopParts parts = node.forLoopParts;
    if (parts is ForEachPartsWithDeclaration && parts.iterable is ListLiteral) {
      if (_verbOn(parts.loopVariable.name.lexeme, node.body)
          case final String v) {
        _releaseAll(parts.iterable as ListLiteral, v);
      }
    }
    super.visitForStatement(node);
  }
}

/// The verb called on the variable [name] in [body]: `c.dispose()`.
String? _verbOn(String? name, AstNode body) {
  if (name == null) {
    return null;
  }
  String? found;
  body.accept(
    _Calls((MethodInvocation m) {
      if (_Released.verbs.contains(m.methodName.name) &&
          _field(m.realTarget) == name) {
        found ??= m.methodName.name;
      }
    }),
  );
  return found;
}

class _Calls extends RecursiveAstVisitor<void> {
  _Calls(this.on);

  final void Function(MethodInvocation) on;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    on(node);
    super.visitMethodInvocation(node);
  }
}

class _Names extends RecursiveAstVisitor<void> {
  _Names(this.names);

  final Set<String> names;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    names.add(node.name);
    super.visitSimpleIdentifier(node);
  }
}
