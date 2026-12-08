import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import 'changes.dart';
import 'diff.dart';
import 'disposal.dart';
import 'findings.dart';
import 'packages.dart';
import 'type_lookup.dart';

/// A resource that a `build()` creates (B2), or that the code cannot
/// decide. [method] is `build` or a method that `build()` calls, [type] the
/// constructor, such as `TextEditingController` or `Stream.listen`.
typedef _Made = ({
  String file,
  String cls,
  String method,
  String type,
  int line,
  bool decided,
  String message,
});

/// B2 decided by the code: a `build(BuildContext ...)`, or a method of the
/// same class that it calls, that creates an object to release, each time
/// it runs. An object to release: its type has a `dispose()` (read in the
/// code of the type, see [TypeIndex]), or it is a `Sink` with `close()`, or
/// a `Timer` of `dart:async`; or a subscription made by `listen(...)` on a
/// `Stream`. Only what the pull request makes: the same object in the same
/// method before it, in any file of the pull request, is left alone. What
/// the code cannot decide goes to the model, and only it.
({
  bool applies,
  List<Finding> findings,
  String reason,
  Map<String, Set<int>> undecided,
})
resourcesInBuild({
  required List<DiffFile> files,
  required List<DiffFile> deleted,
  required Map<String, String> sources,
  required TypeIndex types,
}) {
  final List<_Made> before = <_Made>[];
  final List<_Made> now = <_Made>[];
  for (final DiffFile file in <DiffFile>[...files, ...deleted]) {
    if (!file.path.endsWith('.dart') ||
        !inPackage(file.path).startsWith('lib/')) {
      continue;
    }
    final String location = 'project:${file.path}';
    final String? source = sources[file.path];
    final String old = file.deleted
        ? deletedSource(file)
        : source == null
        ? ''
        : oldSource(source, file);
    // A method that the pull request does not change makes the same
    // objects before and after it: no need to read their types.
    final Map<String, String> oldCode = _buildCode(_parse(old));
    final Map<String, String> newCode = source == null || file.deleted
        ? const <String, String>{}
        : _buildCode(_parse(source));
    final Set<String> same = oldCode['#imports'] != newCode['#imports']
        ? const <String>{}
        : <String>{
            for (final MapEntry<String, String> e in oldCode.entries)
              if (newCode[e.key] == e.value) e.key,
          };
    final String oldLocation = '$location#before';
    types.setSource(oldLocation, old);
    before.addAll(_made(file, oldLocation, old, types, same: same));
    types.removeSource(oldLocation);
    if (file.deleted || source == null) {
      continue;
    }
    types.setSource(location, source);
    now.addAll(_made(file, location, source, types, same: same));
    types.removeSource(location);
  }

  final List<Finding> findings = <Finding>[];
  final Map<String, Set<int>> undecided = <String, Set<int>>{};
  final List<String> notes = <String>[];
  for (final _Made made in now) {
    // The same object before, in the same file first, then in another one
    // (code moved).
    bool same(_Made b) =>
        b.decided == made.decided &&
        b.cls == made.cls &&
        b.method == made.method &&
        b.type == made.type;
    int i = before.indexWhere((_Made b) => b.file == made.file && same(b));
    if (i < 0) {
      i = before.indexWhere(same);
    }
    if (i >= 0) {
      before.removeAt(i);
      continue;
    }
    if (!made.decided) {
      (undecided[made.file] ??= <int>{}).add(made.line);
      notes.add(
        '${made.file}, line ${made.line}: ${made.type} not decided '
        '(${made.message})',
      );
      continue;
    }
    final DiffFile file = files.firstWhere((DiffFile f) => f.path == made.file);
    findings.add(
      Finding(
        rule: 'B2',
        file: made.file,
        line: made.line,
        message: made.message,
        evidence: file.newLineText[made.line]?.trim() ?? '',
      ),
    );
  }
  final String found = findings.isEmpty
      ? 'no resource made by the pull request is created in a build()'
      : <String>[for (final Finding f in findings) '${f.file}, line ${f.line}']
            .join('; ');
  return (
    applies: now.isNotEmpty,
    findings: findings,
    reason:
        'Checked by the code of the agent: $found.'
        '${notes.isEmpty ? '' : ' ${notes.join('; ')}.'}',
    undecided: undecided,
  );
}

/// The methods that iterate a collection and run their function at once:
/// `items.map((i) => ...)` in a `build()` runs during the build.
const Set<String> _iterating = <String>{
  'map',
  'expand',
  'where',
  'forEach',
  'fold',
  'reduce',
  'any',
  'every',
  'firstWhere',
  'lastWhere',
  'singleWhere',
  'generate',
  'sort',
  'mapIndexed',
  'forEachIndexed',
};

/// Where a function written inside a `build()` runs.
enum _Runs { duringBuild, later, unknown }

/// When the function [f], written inside a `build()`, runs: during the
/// build (a `builder`, or `items.map(...)`), later (an `on...` callback such
/// as `onPressed`), or the code cannot tell.
_Runs _runs(FunctionExpression f) {
  final AstNode? parent = f.parent;
  if (parent is NamedArgument) {
    final String name = parent.name.lexeme;
    if (RegExp(r'^on[A-Z]').hasMatch(name)) {
      return _Runs.later;
    }
    if (name.endsWith('builder') || name.endsWith('Builder')) {
      return _Runs.duringBuild;
    }
    return _Runs.unknown;
  }
  if (parent is ArgumentList) {
    final AstNode? call = parent.parent;
    if (call is MethodInvocation && _iterating.contains(call.methodName.name)) {
      return _Runs.duringBuild;
    }
  }
  return _Runs.unknown;
}

/// Whether [m] is the `build(BuildContext ...)` of a widget or a `State`:
/// its first parameter is a `BuildContext`. The `build()` of a Riverpod
/// `Notifier` has none.
bool _isWidgetBuild(MethodDeclaration m) {
  if (m.name.lexeme != 'build' || m.isStatic) {
    return false;
  }
  final FormalParameter? first = m.parameters?.parameters.firstOrNull;
  return switch (first?.type) {
    final NamedType t => t.name.lexeme == 'BuildContext',
    _ => false,
  };
}

/// The `build(BuildContext ...)` of each class of [unit], then the methods
/// of the class that it calls while it builds: [on] gets each method with
/// what runs in it, and the calls that lead to it from `build()`, the last
/// one first.
void _walk(
  CompilationUnit unit,
  void Function(
    ClassDeclaration c,
    MethodDeclaration method,
    _BuildVisitor visitor,
    List<AstNode> via,
  )
  on,
) {
  for (final ClassDeclaration c
      in unit.declarations.whereType<ClassDeclaration>()) {
    final ClassBody body = c.body;
    if (body is! BlockClassBody) {
      continue;
    }
    final Map<String, MethodDeclaration> methods = <String, MethodDeclaration>{
      for (final ClassMember m in body.members)
        if (m is MethodDeclaration && !m.isStatic && !m.isGetter && !m.isSetter)
          m.name.lexeme: m,
    };
    final MethodDeclaration? build = methods.values
        .where(_isWidgetBuild)
        .firstOrNull;
    if (build == null) {
      continue;
    }
    final List<(MethodDeclaration, List<AstNode>)> todo =
        <(MethodDeclaration, List<AstNode>)>[(build, const <AstNode>[])];
    final Set<String> done = <String>{'build'};
    while (todo.isNotEmpty) {
      final (MethodDeclaration method, List<AstNode> via) = todo.removeLast();
      final _BuildVisitor visitor = _BuildVisitor(
        calls: (String name, AstNode at) {
          if (methods[name] case final MethodDeclaration m
              when done.add(name)) {
            todo.add((m, <AstNode>[at, ...via]));
          }
        },
      );
      method.body.accept(visitor);
      on(c, method, visitor, via);
    }
  }
}

CompilationUnit _parse(String source) =>
    parseString(content: source, throwIfDiagnostics: false).unit;

/// The methods that [unit] runs while it builds, by `class#method`, with
/// their code, and its imports under the key `#imports`.
Map<String, String> _buildCode(CompilationUnit unit) {
  final Map<String, String> code = <String, String>{
    '#imports': unit.directives.map((Directive d) => d.toSource()).join('\n'),
  };
  _walk(unit, (
    ClassDeclaration c,
    MethodDeclaration m,
    _BuildVisitor v,
    List<AstNode> via,
  ) {
    code['${c.namePart.typeName.lexeme}#${m.name.lexeme}'] = m.toSource();
  });
  return code;
}

/// What the methods of [source] that run while it builds create, except
/// the methods of [same]: the same code before and after the pull request,
/// whose objects would be the same, and need no lookup of their types.
List<_Made> _made(
  DiffFile file,
  String location,
  String source,
  TypeIndex types, {
  Set<String> same = const <String>{},
}) {
  final result = parseString(content: source, throwIfDiagnostics: false);
  final LineInfo lineInfo = result.lineInfo;
  int lineOf(int offset) => lineInfo.getLocation(offset).lineNumber;
  final Set<String> prefixes = importPrefixes(result.unit);
  final List<_Made> list = <_Made>[];
  _walk(result.unit, (
    ClassDeclaration c,
    MethodDeclaration method,
    _BuildVisitor visitor,
    List<AstNode> via,
  ) {
    final String cls = c.namePart.typeName.lexeme;
    if (same.contains('$cls#${method.name.lexeme}')) {
      return;
    }
    // The remark goes on the line that creates the object or, when the diff
    // does not show it (a method that the pull request now calls from
    // build()), on the call that leads to it.
    int place(AstNode node) {
      for (final AstNode at in <AstNode>[node, ...via]) {
        final int line = lineOf(at.offset);
        if (file.commentableLines.contains(line)) {
          return line;
        }
      }
      return lineOf(node.offset);
    }

    final ClassBody body = c.body;
    // The fields of the class, with their declared type when they have
    // one.
    final Map<String, String?> fields = <String, String?>{
      if (body is BlockClassBody)
        for (final ClassMember m in body.members)
          if (m is FieldDeclaration)
            for (final VariableDeclaration v in m.fields.variables)
              v.name.lexeme: switch (m.fields.type) {
                final NamedType t => t.name.lexeme,
                _ => null,
              },
    };
    void add(AstNode node, String type, bool decided, String message) {
      list.add((
        file: file.path,
        cls: cls,
        method: method.name.lexeme,
        type: type,
        line: place(node),
        decided: decided,
        message: message,
      ));
    }

    for (final (Expression e, _Runs runs) in visitor.expressions) {
      if (e is MethodInvocation && e.methodName.name == 'listen') {
        _listen(e, runs, method, fields, prefixes, types, location, add);
        continue;
      }
      // A `const` object is created once, when the program compiles.
      if (_isConst(e)) {
        continue;
      }
      final (String, String)? made = createdType(
        e,
        prefixes: prefixes,
        types: types,
        location: location,
      );
      if (made == null) {
        continue;
      }
      final (String type, String constructor) = made;
      final ClassInfo info = types.classInfo(type, location);
      final String? verb = info.methods.contains('dispose')
          ? 'dispose'
          : info.chain.contains('Sink') && info.methods.contains('close')
          ? 'close'
          : type == 'Timer' && (info.location ?? '').contains('/async/')
          ? 'cancel'
          : null;
      final String shown = constructor.isEmpty ? type : '$type.$constructor';
      if (verb == null) {
        // A type that cannot be read goes to the model, unless where it
        // goes shows that it is not a resource: a widget, or an object that
        // the method returns, sets with `??=` or releases.
        if (info.unknown != null &&
            !info.chain.contains('Widget') &&
            !_givenAsWidget(e) &&
            _owner(e, method, fields.keys.toSet(), prefixes, types, location) !=
                '') {
          add(e, shown, false, info.unknown!);
        }
        continue;
      }
      final String? owner = _owner(
        e,
        method,
        fields.keys.toSet(),
        prefixes,
        types,
        location,
      );
      if (owner == '') {
        continue;
      }
      if (owner != null) {
        add(e, shown, false, owner);
        continue;
      }
      if (runs == _Runs.unknown) {
        add(
          e,
          shown,
          false,
          'created in a function that the code cannot tell runs during '
          'the build',
        );
        continue;
      }
      add(
        e,
        shown,
        true,
        'This `$shown` is created in `${method.name.lexeme}()`'
        '${_isWidgetBuild(method) ? '' : ', which `build()` calls'}: '
        '`build()` can run many times, and each time makes a new one that '
        'is never released with `$verb()`. Create it once, in `initState()` '
        'or a field of the `State`, and call `$verb()` in `dispose()`.',
      );
    }
  });
  return list;
}

/// Whether [e] is given where Flutter takes a widget, even inside a `for`
/// or an `if` of a list: the `child` of a widget, an element of its
/// `children`, or of a `<Widget>[...]`. A widget has no `dispose()`.
bool _givenAsWidget(Expression e) {
  AstNode? parent = e.parent;
  while (parent is ForElement || parent is IfElement) {
    parent = parent!.parent;
  }
  if (parent is ListLiteral) {
    if (parent.typeArguments?.arguments case [
      NamedType(name: Token(lexeme: 'Widget')),
    ]) {
      return true;
    }
    final AstNode? list = parent.parent;
    return list is NamedArgument && list.name.lexeme == 'children';
  }
  return parent is NamedArgument && parent.name.lexeme == 'child';
}

/// Whether [e] is `const`: written so, or inside a `const` list, set, map
/// or object.
bool _isConst(Expression e) {
  for (AstNode? node = e; node != null; node = node.parent) {
    if (node is InstanceCreationExpression &&
        node.keyword?.keyword == Keyword.CONST) {
      return true;
    }
    if (node is TypedLiteral && node.constKeyword != null) {
      return true;
    }
    if (node is FunctionBody || node is ClassMember) {
      return false;
    }
  }
  return false;
}

/// A subscription made by `stream.listen(...)` in a `build()`: a new one
/// each time it runs. The type of the stream is read when it is a field, a
/// variable or a parameter with a declared type, or an object created
/// there; otherwise the model decides.
void _listen(
  MethodInvocation e,
  _Runs runs,
  MethodDeclaration method,
  Map<String, String?> fields,
  Set<String> prefixes,
  TypeIndex types,
  String location,
  void Function(AstNode, String, bool, String) add,
) {
  final Expression? target = e.realTarget;
  // Stream.listen takes one function, and named arguments; a `listen` with
  // another shape, such as Riverpod's `ref.listen(provider, (a, b) {})`, is
  // not one.
  final List<Argument> positional = <Argument>[
    for (final Argument a in e.argumentList.arguments)
      if (a is! NamedArgument) a,
  ];
  if (target == null || positional.length != 1) {
    return;
  }
  String? type;
  if (target is SimpleIdentifier) {
    type = _declaredType(target.name, method) ?? fields[target.name];
  } else if (target is InstanceCreationExpression) {
    type = target.constructorName.type.name.lexeme;
  } else if (target is MethodInvocation &&
      target.target is SimpleIdentifier &&
      RegExp(r'^[A-Z]').hasMatch((target.target! as SimpleIdentifier).name)) {
    // Stream.periodic(...).
    type = (target.target! as SimpleIdentifier).name;
  }
  final ClassInfo? info = type == null ? null : types.classInfo(type, location);
  if (info != null && !info.chain.contains('Stream')) {
    if (info.unknown == null) {
      return;
    }
  }
  if (_owner(e, method, fields.keys.toSet(), prefixes, types, location)
      case final String owner) {
    if (owner.isNotEmpty) {
      add(e, 'Stream.listen', false, owner);
    }
    return;
  }
  if (info == null || info.unknown != null || runs == _Runs.unknown) {
    add(
      e,
      'Stream.listen',
      false,
      info == null
          ? 'the type of `${target.toSource()}` is not read'
          : info.unknown ?? 'in a function that may not run during the build',
    );
    return;
  }
  add(
    e,
    'Stream.listen',
    true,
    'This `listen()` is called in `${method.name.lexeme}()`: `build()` can '
        'run many times, and each time starts a new subscription that is never '
        'cancelled. Listen once, in `initState()`, keep the subscription in a '
        'field, and call `cancel()` in `dispose()`.',
  );
}

/// The declared type of [name] as [method] sees it: a parameter or a
/// variable of the method with a type, or a variable created with a
/// constructor. A field is not read here.
String? _declaredType(String name, MethodDeclaration method) {
  for (final FormalParameter p
      in method.parameters?.parameters ?? <FormalParameter>[]) {
    if (p.name?.lexeme == name) {
      if (p.type case final NamedType t) {
        return t.name.lexeme;
      }
    }
  }
  String? found;
  method.body.accept(
    _Declarations((VariableDeclaration v) {
      if (v.name.lexeme != name) {
        return;
      }
      final AstNode? list = v.parent;
      if (list is VariableDeclarationList && list.type is NamedType) {
        found ??= (list.type! as NamedType).name.lexeme;
      } else if (v.initializer case final InstanceCreationExpression i) {
        found ??= i.constructorName.type.name.lexeme;
      } else if (v.initializer case final MethodInvocation m
          when m.target == null &&
              RegExp(r'^[A-Z][a-z]').hasMatch(m.methodName.name)) {
        found ??= m.methodName.name;
      }
    }),
  );
  return found;
}

/// Who may own the object that [e] creates, read from where it goes:
/// - `''`: someone else owns it, no remark. The function that holds it
///   returns it (a factory such as `create: (_) => Model()`); a field set
///   with `??=` (created once: MEM1 checks it); a variable of the method
///   that the method releases.
/// - a reason: the code cannot decide. It is given to a method that may
///   keep it, such as `Navigator.push(context, route)`, or set in a field.
/// - null: nobody owns it.
String? _owner(
  Expression e,
  MethodDeclaration method,
  Set<String> fields,
  Set<String> prefixes,
  TypeIndex types,
  String location,
) {
  AstNode node = e;
  AstNode? parent = node.parent;
  while (parent is ParenthesizedExpression ||
      (parent is CascadeExpression && parent.target == node) ||
      parent is ConditionalExpression ||
      (parent is BinaryExpression &&
          parent.operator.type == TokenType.QUESTION_QUESTION)) {
    node = parent!;
    parent = node.parent;
  }
  if (parent is ExpressionFunctionBody || parent is ReturnStatement) {
    return '';
  }
  if (parent is AssignmentExpression && parent.rightHandSide == node) {
    if (parent.operator.type == TokenType.QUESTION_QUESTION_EQ) {
      return '';
    }
    final Expression left = parent.leftHandSide;
    final String? name = switch (left) {
      SimpleIdentifier() => left.name,
      PropertyAccess(target: ThisExpression()) => left.propertyName.name,
      _ => null,
    };
    if (name != null && fields.contains(name)) {
      return 'set in the field `$name`, which may be created once';
    }
    return 'set in `${left.toSource()}`';
  }
  if (parent is VariableDeclaration && parent.initializer == node) {
    return _variableOwner(
      parent.name.lexeme,
      method,
      prefixes,
      types,
      location,
    );
  }
  if (parent is NamedArgument) {
    node = parent;
    parent = node.parent;
  }
  if (parent is ArgumentList) {
    final AstNode? call = parent.parent;
    if (call is InstanceCreationExpression) {
      return null;
    }
    if (call is MethodInvocation &&
        createdType(
              call,
              prefixes: prefixes,
              types: types,
              location: location,
            ) !=
            null) {
      return null;
    }
    if (call is MethodInvocation) {
      return 'given to `${call.methodName.name}()`, which may keep it';
    }
    return 'given to a function that may keep it';
  }
  return null;
}

/// [_owner] for a variable [name] of [method]: released by the method
/// (`''`), given to a method that may keep it (a reason), or not owned.
String? _variableOwner(
  String name,
  MethodDeclaration method,
  Set<String> prefixes,
  TypeIndex types,
  String location,
) {
  String? owner;
  method.body.accept(
    _Uses(name, (SimpleIdentifier use) {
      final AstNode? parent = use.parent;
      if (parent is MethodInvocation &&
          parent.target == use &&
          const <String>{
            'dispose',
            'close',
            'cancel',
          }.contains(parent.methodName.name)) {
        owner = '';
        return;
      }
      if (owner == '') {
        return;
      }
      AstNode node = use;
      if (node.parent is NamedArgument) {
        node = node.parent!;
      }
      if (node.parent case final ArgumentList arguments) {
        final AstNode? call = arguments.parent;
        if (call is MethodInvocation &&
            createdType(
                  call,
                  prefixes: prefixes,
                  types: types,
                  location: location,
                ) ==
                null) {
          owner ??= 'given to `${call.methodName.name}()`, which may keep it';
        }
      } else if (node.parent is ReturnStatement ||
          node.parent is ExpressionFunctionBody) {
        owner ??= 'returned';
      }
    }),
  );
  return owner;
}

/// The expressions of a `build()` that run while it builds, with where
/// they run, skipping the functions that run later, such as `onPressed`.
/// [calls] gets the methods of the class called during the build, and
/// where.
class _BuildVisitor extends RecursiveAstVisitor<void> {
  _BuildVisitor({required this.calls});

  final void Function(String name, AstNode at) calls;
  final List<(Expression, _Runs)> expressions = <(Expression, _Runs)>[];
  _Runs _now = _Runs.duringBuild;

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A function given to a function, such as a builder: a function that is
    // called at once, `(() => x)()`, runs now.
    final _Runs runs = node.parent is FunctionExpressionInvocation
        ? _Runs.duringBuild
        : _runs(node);
    if (runs == _Runs.later) {
      return;
    }
    final _Runs was = _now;
    if (runs == _Runs.unknown) {
      _now = _Runs.unknown;
    }
    super.visitFunctionExpression(node);
    _now = was;
  }

  @override
  void visitFunctionDeclarationStatement(FunctionDeclarationStatement node) {
    // A local function: it runs when it is called, which the code does not
    // follow.
    final _Runs was = _now;
    _now = _Runs.unknown;
    super.visitFunctionDeclarationStatement(node);
    _now = was;
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    expressions.add((node, _now));
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    expressions.add((node, _now));
    if (_now == _Runs.duringBuild &&
        (node.target == null || node.target is ThisExpression)) {
      calls(node.methodName.name, node);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // A method given as a builder: `itemBuilder: _item`.
    final AstNode? parent = node.parent;
    if (_now == _Runs.duringBuild &&
        parent is NamedArgument &&
        (parent.name.lexeme.endsWith('builder') ||
            parent.name.lexeme.endsWith('Builder'))) {
      calls(node.name, node);
    }
    super.visitSimpleIdentifier(node);
  }
}

class _Declarations extends RecursiveAstVisitor<void> {
  _Declarations(this.on);

  final void Function(VariableDeclaration) on;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    on(node);
    super.visitVariableDeclaration(node);
  }
}

class _Uses extends RecursiveAstVisitor<void> {
  _Uses(this.name, this.on);

  final String name;
  final void Function(SimpleIdentifier) on;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == name) {
      on(node);
    }
    super.visitSimpleIdentifier(node);
  }
}
