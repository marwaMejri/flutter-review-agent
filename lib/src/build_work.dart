import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import 'build_time.dart';
import 'changes.dart';
import 'collection_origin.dart';
import 'diff.dart';
import 'disposal.dart';
import 'expression_types.dart';
import 'findings.dart';
import 'packages.dart';
import 'type_lookup.dart';

/// Work that a `build()` does each time it runs (P1), or that the code
/// cannot decide. [unit] is `build`, or a method or a function of the file
/// that `build()` calls; [key] says what the work is, such as `test:where`.
typedef _Work = ({
  String file,
  String cls,
  String unit,
  String key,
  String subject,
  int line,
  List<int> lines,
  bool decided,
  bool silent,
  String message,
  String? level,
});

/// P1 decided by the code: the work that a `build(BuildContext ...)` does
/// each time it runs, in its code, in its builders and in the methods of
/// its class and the functions of its file that it calls while it builds:
///
/// - A. it calls a method or a function that returns a `Future` (its
///   declared return type), or gives a call to an argument of a widget
///   whose field of that name is a `Future`, such as `future:` of
///   `FutureBuilder`: the asynchronous work starts again on each build.
///   `_future ??= load()` starts it once.
/// - B. it sorts, filters, searches or accumulates an `Iterable` or a `Map`:
///   a method of the collection that takes a function that tests an element
///   (`where`, `any`, `firstWhere`, `removeWhere`...), compares two
///   elements (`sort`) or combines them (`fold`, `reduce`), read in the
///   code of the SDK. A `map` or a `forEach` that only goes through the
///   elements is not P1: it creates the widgets of a list.
/// - C. it reads the `length` of an `Iterable` that has no efficient
///   length (not a `List`, a `Set` or the `keys` of a `Map`): `length` goes
///   through all the elements, and runs the work of a lazy `where` or
///   `allMatches`.
///
/// The level: an issue for A, and for B and C for each element of a
/// collection of data; a suggestion for B and C once per build. No remark
/// for a collection written in the code (see [CollectionOrigins]).
///
/// What the code cannot read gets no remark: a collection whose type it
/// cannot read, an extension (`sortedBy`), work in a function that may not
/// run during the build. The model was measured on these lines, and was
/// wrong more often than right. The model gets one case only: a `Future`
/// set in a field with `=`, which may be set only when what it needs
/// changes. Only what the pull request adds: the same work in the same
/// method before it, in any file of the pull request, is left alone.
({
  bool applies,
  List<Finding> findings,
  String reason,
  Map<String, Set<int>> undecided,
})
workInBuild({
  required List<DiffFile> files,
  required List<DiffFile> deleted,
  required Map<String, String> sources,
  required TypeIndex types,
}) {
  final List<_Work> before = <_Work>[];
  final List<_Work> now = <_Work>[];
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
    // Code that the pull request does not change does the same work before
    // and after it: no need to read its types.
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
    before.addAll(_works(file, oldLocation, old, types, same: same));
    types.removeSource(oldLocation);
    if (file.deleted || source == null) {
      continue;
    }
    types.setSource(location, source);
    now.addAll(_works(file, location, source, types, same: same));
    types.removeSource(location);
  }

  final List<Finding> findings = <Finding>[];
  final Map<String, Set<int>> undecided = <String, Set<int>>{};
  final List<String> notes = <String>[];
  // The same work before, in the same method, in the same file first, then
  // in another one (code moved); decided the same way first, then decided
  // or not: a pull request that only makes a type readable, such as
  // `final x = a ?? []` moved to a field `List<X> x`, adds no work. Last,
  // the same work on the same collection in another class: code moved to a
  // new widget.
  final List<_Work> added = <_Work>[...now];
  for (final (bool sameDecision, bool sameFile, bool sameUnit)
      in const <(bool, bool, bool)>[
        (true, true, true),
        (true, false, true),
        (false, true, true),
        (false, false, true),
        (false, false, false),
      ]) {
    added.removeWhere((_Work work) {
      final int i = before.indexWhere(
        (_Work b) =>
            (!sameFile || b.file == work.file) &&
            (!sameDecision || b.decided == work.decided) &&
            (sameUnit
                ? b.cls == work.cls && b.unit == work.unit
                : b.subject == work.subject) &&
            b.key == work.key,
      );
      if (i < 0) {
        return false;
      }
      before.removeAt(i);
      return true;
    });
  }
  for (final _Work work in added) {
    if (work.silent) {
      continue;
    }
    if (!work.decided) {
      (undecided[work.file] ??= <int>{}).addAll(work.lines);
      notes.add(
        '${work.file}, line ${work.line}: ${work.key} not decided '
        '(${work.message})',
      );
      continue;
    }
    // One remark for a line: a function called from two `build()`, or
    // once per build and for each element. The issue wins.
    final DiffFile file = files.firstWhere((DiffFile f) => f.path == work.file);
    final Finding finding = Finding(
      rule: 'P1',
      file: work.file,
      line: work.line,
      message: work.message,
      evidence: file.newLineText[work.line]?.trim() ?? '',
      level: work.level,
    );
    final int at = findings.indexWhere(
      (Finding f) => f.file == work.file && f.line == work.line,
    );
    if (at < 0) {
      findings.add(finding);
    } else if (findings[at].level != null && work.level == null) {
      findings[at] = finding;
    }
  }
  // A line with a remark needs no model.
  for (final Finding f in findings) {
    undecided[f.file]?.remove(f.line);
  }
  undecided.removeWhere((String _, Set<int> lines) => lines.isEmpty);
  final String found = findings.isEmpty
      ? 'no work added by the pull request runs in a build()'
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

CompilationUnit _parse(String source) =>
    parseString(content: source, throwIfDiagnostics: false).unit;

/// The code that [unit] runs while it builds, by `class#name`, and its
/// imports under the key `#imports`.
Map<String, String> _buildCode(CompilationUnit unit) {
  final Map<String, String> code = <String, String>{
    '#imports': unit.directives.map((Directive d) => d.toSource()).join('\n'),
  };
  _walk(unit, (
    ClassDeclaration c,
    Declaration declaration,
    _Visitor v,
    List<AstNode> via,
  ) {
    code['${c.namePart.typeName.lexeme}#${_name(declaration)}'] = declaration
        .toSource();
  });
  return code;
}

String _name(Declaration d) => switch (d) {
  MethodDeclaration() => d.name.lexeme,
  FunctionDeclaration() => d.name.lexeme,
  _ => '',
};

/// The `build(BuildContext ...)` of each class of [unit], then the methods
/// and getters of the class, and the functions and getters of the file,
/// that it calls while it builds: [on] gets each one with what runs in it,
/// and the calls that lead to it from `build()`, the last one first.
void _walk(
  CompilationUnit unit,
  void Function(
    ClassDeclaration c,
    Declaration declaration,
    _Visitor visitor,
    List<AstNode> via,
  )
  on, {
  bool Function(Expression collection)? writtenInCode,
}) {
  final Map<String, FunctionDeclaration> functions =
      <String, FunctionDeclaration>{
        for (final FunctionDeclaration f
            in unit.declarations.whereType<FunctionDeclaration>())
          if (!f.isSetter) f.name.lexeme: f,
      };
  for (final ClassDeclaration c
      in unit.declarations.whereType<ClassDeclaration>()) {
    final ClassBody body = c.body;
    if (body is! BlockClassBody) {
      continue;
    }
    final Map<String, MethodDeclaration> methods = <String, MethodDeclaration>{
      for (final ClassMember m in body.members)
        if (m is MethodDeclaration && !m.isSetter) m.name.lexeme: m,
    };
    final MethodDeclaration? build = methods.values
        .where(isWidgetBuild)
        .firstOrNull;
    if (build == null) {
      continue;
    }
    // A method is walked once as called once per build, and once as called
    // for each element of a collection.
    final List<(Declaration, List<AstNode>, String?)> todo =
        <(Declaration, List<AstNode>, String?)>[
          (build, const <AstNode>[], null),
        ];
    final Set<(Declaration, bool)> done = <(Declaration, bool)>{(build, false)};
    while (todo.isNotEmpty) {
      final (Declaration declaration, List<AstNode> via, String? each) = todo
          .removeLast();
      final bool inClass = declaration is MethodDeclaration;
      final _Visitor visitor = _Visitor(
        perElement: each,
        writtenInCode: writtenInCode ?? (Expression _) => true,
        calls: (String name, AstNode at, String? each, {required bool getter}) {
          // In a function of the file, a name is not a member of the class.
          final Declaration? callee =
              (inClass ? methods[name] : null) ?? functions[name];
          final bool isGetter = switch (callee) {
            MethodDeclaration() => callee.isGetter,
            FunctionDeclaration() => callee.isGetter,
            _ => false,
          };
          // The body of an `async` function, or of a generator, is the
          // work of the `Future` or of the `Iterable` that it returns, not
          // work of the build: A flags the call of an `async` function.
          final FunctionBody? calleeBody = switch (callee) {
            MethodDeclaration() => callee.body,
            FunctionDeclaration() => callee.functionExpression.body,
            _ => null,
          };
          if (calleeBody != null &&
              (calleeBody.isAsynchronous || calleeBody.isGenerator)) {
            return;
          }
          if (callee != null &&
              isGetter == getter &&
              done.add((callee, each != null))) {
            todo.add((callee, <AstNode>[at, ...via], each));
          }
        },
      );
      switch (declaration) {
        case MethodDeclaration(:final FunctionBody body):
          body.accept(visitor);
        case FunctionDeclaration(:final FunctionExpression functionExpression):
          functionExpression.body.accept(visitor);
        default:
          break;
      }
      on(c, declaration, visitor, via);
    }
  }
}

/// What the code of [source] that runs while it builds does each time,
/// except the code of [same]: the same before and after the pull request.
List<_Work> _works(
  DiffFile file,
  String location,
  String source,
  TypeIndex types, {
  Set<String> same = const <String>{},
}) {
  final result = parseString(content: source, throwIfDiagnostics: false);
  final LineInfo lineInfo = result.lineInfo;
  int lineOf(int offset) => lineInfo.getLocation(offset).lineNumber;
  final ExpressionTypes expressions = ExpressionTypes(
    types: types,
    location: location,
    unit: result.unit,
  );
  final CollectionOrigins origins = CollectionOrigins(types);
  bool writtenInCode(Expression e) => origins.writtenInCode(e, location);
  final List<_Work> list = <_Work>[];
  _walk(writtenInCode: writtenInCode, result.unit, (
    ClassDeclaration c,
    Declaration declaration,
    _Visitor visitor,
    List<AstNode> via,
  ) {
    final String cls = c.namePart.typeName.lexeme;
    final String unit = _name(declaration);
    if (same.contains('$cls#$unit')) {
      return;
    }
    // The remark goes on the line of the work or, when the diff does not
    // show it (code that the pull request now calls from build()), on the
    // call that leads to it.
    int place(AstNode node) {
      for (final AstNode at in <AstNode>[node, ...via]) {
        final int line = lineOf(at.offset);
        if (file.commentableLines.contains(line)) {
          return line;
        }
      }
      return lineOf(node.offset);
    }

    final bool getter = switch (declaration) {
      MethodDeclaration() => declaration.isGetter,
      FunctionDeclaration() => declaration.isGetter,
      _ => false,
    };
    final String where =
        declaration is MethodDeclaration && isWidgetBuild(declaration)
        ? '`build()`'
        : '`$unit${getter ? '' : '()'}`, which `build()` '
              '${getter ? 'reads' : 'calls'},';

    void add(
      AstNode node,
      String key,
      Runs runs,
      String message, {
      bool decided = true,
      bool silent = false,
      String? level,
      String? each,
    }) {
      // Work in a function that the code cannot tell runs during the build
      // (`addPostFrameCallback(...)`, a local function): no remark, kept
      // silent like the work that the code cannot read.
      if (runs != Runs.duringBuild) {
        silent = true;
      }
      // The model gets the lines of the whole statement: its remark may be
      // on the first one, `final x = a` of `final x = a\n.where(...)`.
      final int line = place(node);
      final AstNode statement = node.thisOrAncestorOfType<Statement>() ?? node;
      final int first = decided ? line : lineOf(statement.offset);
      list.add((
        file: file.path,
        cls: cls,
        unit: unit,
        key: each == null ? key : 'each:$key',
        subject: _subject(node),
        line: line,
        lines: <int>[
          for (int l = first < line ? first : line; l <= line; l++) l,
        ],
        decided: decided && !silent,
        silent: silent,
        message: message,
        level: level,
      ));
    }

    for (final (AstNode node, Runs runs, String? each) in visitor.nodes) {
      final _Place at = (
        runs: runs,
        each: each,
        where: where,
        expressions: expressions,
        types: types,
        writtenInCode: writtenInCode,
        add: add,
      );
      switch (node) {
        case MethodInvocation():
          _future(node, node.methodName, at);
          _iterate(node, at);
        case InstanceCreationExpression():
          _future(node, node.constructorName, at);
        case PropertyAccess(:final Expression realTarget):
          _length(node, realTarget, at);
        case PrefixedIdentifier(:final SimpleIdentifier prefix):
          _length(node, prefix, at);
        default:
          break;
      }
    }
  });
  return list;
}

/// What a piece of work is done on, to know the work that a pull request
/// moves: the collection, or the object whose method is called.
String _subject(AstNode node) => switch ((node, node.parent)) {
  (_, MethodInvocation(:final SimpleIdentifier methodName, :final realTarget))
      when methodName == node =>
    realTarget?.toSource() ?? '',
  (_, PropertyAccess(:final SimpleIdentifier propertyName, :final realTarget))
      when propertyName == node =>
    realTarget.toSource(),
  (_, PrefixedIdentifier(:final SimpleIdentifier identifier, :final prefix))
      when identifier == node =>
    prefix.toSource(),
  (ForStatement(forLoopParts: ForEachParts(:final Expression iterable)), _) =>
    iterable.toSource(),
  _ => node.toSource(),
};

typedef _Add = void Function(
  AstNode node,
  String key,
  Runs runs,
  String message, {
  bool decided,
  bool silent,
  String? level,
  String? each,
});

/// Where a piece of work runs: [runs], [each] (null once per build, or the
/// collection for each element of which it runs, such as "each element of
/// `releases`"), and [where] (`build()`, or the method that `build()`
/// calls), with what the checks read.
typedef _Place = ({
  Runs runs,
  String? each,
  String where,
  ExpressionTypes expressions,
  TypeIndex types,
  bool Function(Expression) writtenInCode,
  _Add add,
});

/// [e] in a message: cut when it is long.
String _short(Expression e) {
  final String text = e.toSource().replaceAll(RegExp(r'\s+'), ' ');
  return text.length <= 60 ? text : '${text.substring(0, 57)}...';
}

/// A. [call] returns a `Future`: the work starts on each build.
void _future(Expression call, AstNode name, _Place at) {
  final (
    :Runs runs,
    :String where,
    :ExpressionTypes expressions,
    :TypeIndex types,
    :_Add add,
    each: _,
    writtenInCode: _,
  ) = at;
  // A function given to a function that the code cannot tell runs during
  // the build, such as `addPostFrameCallback`, often starts asynchronous
  // work: navigation, a dialog. Not P1.
  if (runs != Runs.duringBuild) {
    return;
  }
  // `_future ??= load()` starts the work once.
  AstNode node = call;
  while (node.parent is ParenthesizedExpression) {
    node = node.parent!;
  }
  // A `Future` kept in a field may be started only when what it needs
  // changes, as in `if (_url == url) return; _f = load(url);`: the model
  // decides.
  bool kept = false;
  if (node.parent
      case AssignmentExpression(
        :final Token operator,
        :final Expression leftHandSide,
        :final Expression rightHandSide,
      )
      when rightHandSide == node) {
    if (operator.lexeme == '??=') {
      return;
    }
    kept = switch (leftHandSide) {
      PropertyAccess(target: ThisExpression()) => true,
      SimpleIdentifier() => expressions.isMember(leftHandSide),
      _ => false,
    };
  }
  // `api.fetch().then(...)`: the remark is on `fetch()`.
  final Expression? target = switch (call) {
    MethodInvocation(:final Expression? realTarget) => realTarget,
    _ => null,
  };
  if (target != null && _isFuture(expressions.typeOf(target), types)) {
    return;
  }
  final String shown = switch (call) {
    MethodInvocation(:final SimpleIdentifier methodName) =>
      '${methodName.name}()',
    InstanceCreationExpression(:final ConstructorName constructorName) =>
      '${constructorName.toSource()}()',
    _ => call.toSource(),
  };
  // Where the call is given, through `a ? b : c`, `a ?? b` and
  // parentheses: an argument of a widget whose field of that name is a
  // `Future`, such as `future:` of `FutureBuilder`, declared
  // `final Future<T>? future;` in the code of Flutter. What is given there
  // is a `Future`, even when the code cannot read the return type of the
  // call.
  AstNode given = node;
  while (true) {
    final AstNode? parent = given.parent;
    if (parent is ParenthesizedExpression ||
        (parent is ConditionalExpression && parent.condition != given) ||
        (parent is BinaryExpression &&
            parent.operator.lexeme == '??' &&
            parent.rightOperand == given)) {
      given = parent!;
      continue;
    }
    break;
  }
  final String? widget = given.parent is NamedArgument
      ? _futureParameterOf(given.parent! as NamedArgument, expressions, types)
      : null;
  final ReadType? type = expressions.typeOf(call);
  if (type == null ? widget == null : !_isFuture(type, types)) {
    return;
  }
  if (kept) {
    add(
      name,
      'future:$shown',
      runs,
      'the `Future` of `$shown` is kept in a field',
      decided: false,
    );
    return;
  }
  add(
    name,
    'future:$shown',
    runs,
    '$where starts `$shown`, which returns a `Future`, each time it runs'
        '${widget == null ? '' : ': the `$widget` gets a new `Future` and starts again'}. '
        '`build()` can run many times, for example on each frame of an '
        'animation or when a parent rebuilds. Start the work once, in '
        '`initState()` (and in `didUpdateWidget()` when what it needs changes), '
        'keep the `Future` in a field of the `State`, and give the field to '
        '`future:`.',
  );
}

/// The widget, such as `FutureBuilder`, whose argument [argument] is a
/// `Future`: the field of the same name of its class is declared as one.
/// Null when it is not, or when the code cannot read it.
String? _futureParameterOf(
  NamedArgument argument,
  ExpressionTypes expressions,
  TypeIndex types,
) {
  final AstNode? call = argument.parent?.parent;
  if (call is! Expression) {
    return null;
  }
  final String? widget = switch (createdType(
    call,
    prefixes: expressions.prefixes,
    types: types,
    location: expressions.location,
  )) {
    (final String type, _) => type,
    null => null,
  };
  if (widget == null) {
    return null;
  }
  final ReadType? field = types.memberType(
    widget,
    argument.name.lexeme,
    expressions.location,
  );
  return _isFuture(field, types) ? widget : null;
}

bool _isFuture(ReadType? type, TypeIndex types) =>
    type != null &&
    types.classInfo(type.type, type.location).chain.contains('Future');

/// How the function that a method of a collection takes is used, read in
/// its declaration: it tests an element (`bool`), compares two elements
/// (`int` from two elements of the same type), or combines a value with an
/// element (it returns the type of its first parameter). Null for any other
/// function: `map`, `forEach`, `expand` go through the elements.
///
/// With [call], a named function parameter counts only when the call gives
/// it: `toSet(compare: ...)` sorts, `toSet()` does not. A positional one
/// counts always: `sort()` sorts in the natural order, as `List.sort`
/// documents.
String? _workOf(MethodDeclaration method, [MethodInvocation? call]) {
  for (final FormalParameter p
      in method.parameters?.parameters ?? <FormalParameter>[]) {
    if (call != null &&
        p.isNamed &&
        !call.argumentList.arguments.any(
          (Argument a) => a is NamedArgument && a.name.lexeme == p.name?.lexeme,
        )) {
      continue;
    }
    final (
      TypeAnnotation? result,
      FormalParameterList? parameters,
    ) = switch (p) {
      FormalParameter(
        :final FunctionTypedFormalParameterSuffix functionTypedSuffix,
      ) =>
        (p.type, functionTypedSuffix.formalParameters),
      FormalParameter(type: final GenericFunctionType f) => (
        f.returnType,
        f.parameters,
      ),
      _ => (null, null),
    };
    if (parameters == null) {
      continue;
    }
    final String returns = result?.toSource() ?? '';
    final List<String> types = <String>[
      for (final FormalParameter q in parameters.parameters)
        q.type?.toSource() ?? '',
    ];
    if (returns == 'bool') {
      return 'test';
    }
    if (types.length == 2 && returns == 'int' && types[0] == types[1]) {
      return 'compare';
    }
    if (types.length == 2 && returns.isNotEmpty && returns == types[0]) {
      return 'combine';
    }
  }
  return null;
}

/// The methods of B of `Iterable`, `List`, `Set` and `Map`, read in the
/// SDK: a method with that name, on an object whose type the code cannot
/// read, is work that the code cannot decide.
Set<String> _sdkWork(TypeIndex types, String location) {
  final Set<String> names = <String>{};
  for (final String type in const <String>['Iterable', 'List', 'Set', 'Map']) {
    for (final String name in types.classInfo(type, location).methods) {
      if (types.member(type, name, location)?.member
          case final MethodDeclaration m when _workOf(m) != null) {
        names.add(name);
      }
    }
  }
  return names;
}

final Expando<Set<String>> _sdkWorkOf = Expando<Set<String>>();

/// B. [call] sorts, filters, searches or accumulates a collection.
void _iterate(MethodInvocation call, _Place at) {
  final (
    :Runs runs,
    :String? each,
    :String where,
    :ExpressionTypes expressions,
    :TypeIndex types,
    :bool Function(Expression) writtenInCode,
    :_Add add,
  ) = at;
  final Expression? receiver = call.realTarget;
  if (receiver == null) {
    return;
  }
  final String name = call.methodName.name;
  final ReadType? type = expressions.typeOf(receiver);
  // A collection whose type the code cannot read: no remark. The model
  // was measured on these lines, and was wrong more often than right. The
  // work is kept, silent, to know the same work after the pull request.
  if (type == null) {
    final Set<String> sdk = _sdkWorkOf[types] ??= _sdkWork(
      types,
      expressions.location,
    );
    if (sdk.contains(name) && !writtenInCode(receiver)) {
      add(call.methodName, 'iterate:$name', runs, '', silent: true, each: each);
    }
    return;
  }
  final List<String> chain = types.classInfo(type.type, type.location).chain;
  if (!chain.contains('Iterable') && !chain.contains('Map')) {
    return;
  }
  final ClassMember? member = types
      .member(type.type, name, type.location)
      ?.member;
  // An extension, such as `sortedBy` of package:collection, is not read.
  if (member is! MethodDeclaration) {
    if (member == null && !writtenInCode(receiver)) {
      add(call.methodName, 'iterate:$name', runs, '', silent: true, each: each);
    }
    return;
  }
  final String? work = _workOf(member, call);
  // A collection written in the code has the size that the code gives it.
  if (work == null || writtenInCode(receiver)) {
    return;
  }
  final String shown = _short(receiver);
  final String does = switch (work) {
    'test' => 'goes through `$shown` to filter or search it',
    'compare' => 'sorts `$shown`',
    _ => 'goes through `$shown` to compute a value',
  };
  add(
    call.methodName,
    'iterate:$name',
    runs,
    each == null
        ? '$where $does with `$name`, each time it runs. `$shown` comes from '
              'the data of the app: if it can be long, compute the result '
              'once, when the data changes (in `initState()` and '
              '`didUpdateWidget()`, or where the data is loaded), keep it in '
              'a field, and read the field in `build()`.'
        : '$where $does with `$name` for $each: the work grows with the '
              'size of both, and runs again each time `build()` runs. Compute '
              'it once, when the data changes, for example a `Map` or a `Set` '
              'by id made in `initState()` and `didUpdateWidget()`, and read '
              'it in `build()`.',
    level: each == null ? 'suggestion' : null,
    each: each,
  );
}

/// C. `length` of an `Iterable` with no efficient length.
void _length(Expression node, Expression receiver, _Place at) {
  final (
    :Runs runs,
    :String? each,
    :String where,
    :ExpressionTypes expressions,
    :TypeIndex types,
    :bool Function(Expression) writtenInCode,
    :_Add add,
  ) = at;
  final SimpleIdentifier property = switch (node) {
    PropertyAccess(:final SimpleIdentifier propertyName) => propertyName,
    PrefixedIdentifier(:final SimpleIdentifier identifier) => identifier,
    _ => throw ArgumentError(node),
  };
  if (property.name != 'length' || runs == Runs.later) {
    return;
  }
  if (!_slowLength(receiver, expressions, types) || writtenInCode(receiver)) {
    return;
  }
  add(
    property,
    'length',
    runs,
    '$where reads the `length` of `${_short(receiver)}`'
        '${each == null ? '' : ' for $each'}, an `Iterable` that is not a '
        '`List` or a `Set`: `length` goes through all its elements, and runs '
        'again the work of a lazy `where`, `map` or `allMatches`, each time '
        '`build()` runs. Compute the value once, or keep a `List` '
        '(`toList()`) when the elements are used more than once.',
    level: each == null ? 'suggestion' : null,
    each: each,
  );
}

/// Whether the `length` of [e] goes through its elements: an `Iterable`
/// that is not an `EfficientLengthIterable` of the SDK (a `List`, a `Set`,
/// a `Queue`), whose `length` is the one of `Iterable`, not the `keys`, `values` or `entries` of a `Map` (their
/// `length` is the length of the map, as `Map` documents), and not a `map`
/// of one of them (a `map` keeps the length of what it maps).
bool _slowLength(Expression e, ExpressionTypes expressions, TypeIndex types) {
  // `tiles = tiles.toList();`: the declared type is not the type of the
  // value.
  if (e is SimpleIdentifier && _assigned(e)) {
    return false;
  }
  final ReadType? type = expressions.typeOf(e);
  if (type == null) {
    return false;
  }
  final List<String> chain = types.classInfo(type.type, type.location).chain;
  if (!chain.contains('Iterable') ||
      chain.contains('EfficientLengthIterable')) {
    return false;
  }
  // A class that declares its own `length`, such as the `IList` of
  // fast_immutable_collections: not the `length` of `Iterable`.
  final ClassMember? length = types
      .member(type.type, 'length', type.location)
      ?.member;
  if (length?.parent?.parent case final ClassDeclaration c
      when c.namePart.typeName.lexeme != 'Iterable') {
    return false;
  }
  final Expression? owner = switch (e) {
    PropertyAccess(:final Expression realTarget) => realTarget,
    PrefixedIdentifier(:final SimpleIdentifier prefix) => prefix,
    _ => null,
  };
  if (owner != null) {
    final ReadType? ownerType = expressions.typeOf(owner);
    if (ownerType != null &&
        types
            .classInfo(ownerType.type, ownerType.location)
            .chain
            .contains('Map')) {
      return false;
    }
  }
  if (e
      case MethodInvocation(
        methodName: SimpleIdentifier(name: 'map'),
        :final Expression? realTarget,
      )
      when realTarget != null) {
    final ReadType? mapped = expressions.typeOf(realTarget);
    if (mapped == null ||
        types
            .classInfo(mapped.type, mapped.location)
            .chain
            .contains('EfficientLengthIterable')) {
      return false;
    }
  }
  return true;
}

/// Whether the variable [variable] is set again in the function where it
/// is used.
bool _assigned(SimpleIdentifier variable) {
  final FunctionBody? body = variable.thisOrAncestorOfType<FunctionBody>();
  bool assigned = false;
  body?.accept(
    _Assignments((AssignmentExpression a) {
      if (a.leftHandSide case SimpleIdentifier(:final String name)
          when name == variable.name) {
        assigned = true;
      }
    }),
  );
  return assigned;
}

class _Assignments extends RecursiveAstVisitor<void> {
  _Assignments(this.on);

  final void Function(AssignmentExpression) on;

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    on(node);
    super.visitAssignmentExpression(node);
  }
}

/// What runs in a function written inside a `build()`, and the code of the
/// class and of the file that it calls while it builds: each piece of work
/// with when it runs, and the collection of data for each element of which
/// it runs, if any.
class _Visitor extends RecursiveAstVisitor<void> {
  _Visitor({required this.calls, required this.writtenInCode, this.perElement});

  final void Function(
    String name,
    AstNode at,
    String? each, {
    required bool getter,
  })
  calls;
  final bool Function(Expression collection) writtenInCode;
  final List<(AstNode, Runs, String?)> nodes = <(AstNode, Runs, String?)>[];
  Runs _now = Runs.duringBuild;
  String? perElement;

  /// "each element of `x`" for a collection of data, null for a collection
  /// written in the code.
  String? _elementsOf(Expression collection) => writtenInCode(collection)
      ? null
      : 'each element of `${_short(collection)}`';

  /// Visits [node] with [each] as the collection of its elements, when
  /// there is none around it yet.
  void _inEach(String? each, void Function() visit) {
    final String? was = perElement;
    perElement ??= each;
    visit();
    perElement = was;
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A function that is called at once, `(() => x)()`, runs now. The body
    // of an `async` function or of a generator runs as the work of what it
    // returns.
    final Runs runs = node.body.isAsynchronous || node.body.isGenerator
        ? Runs.later
        : node.parent is FunctionExpressionInvocation
        ? Runs.duringBuild
        : runsOf(node);
    if (runs == Runs.later) {
      return;
    }
    // A function that runs for each element: given to `map` or `where` of
    // a collection of data, or the `itemBuilder` of a list.
    String? each;
    final AstNode? parent = node.parent;
    if (runs == Runs.duringBuild) {
      if (parent is NamedArgument &&
          (parent.name.lexeme == 'itemBuilder' ||
              parent.name.lexeme == 'separatorBuilder')) {
        each = 'each item that `${parent.name.lexeme}` builds';
      } else if (parent?.parent
          case MethodInvocation(:final Expression? realTarget)
          when parent is ArgumentList && realTarget != null) {
        // `List.generate(n, ...)` makes its elements: not a collection.
        if (!(realTarget is SimpleIdentifier &&
            RegExp(r'^[A-Z]').hasMatch(realTarget.name))) {
          each = _elementsOf(realTarget);
        }
      }
    }
    final Runs was = _now;
    if (runs == Runs.unknown) {
      _now = Runs.unknown;
    }
    _inEach(each, () => super.visitFunctionExpression(node));
    _now = was;
  }

  @override
  void visitFunctionDeclarationStatement(FunctionDeclarationStatement node) {
    // A local function: it runs when it is called, which the code does not
    // follow.
    final Runs was = _now;
    _now = Runs.unknown;
    super.visitFunctionDeclarationStatement(node);
    _now = was;
  }

  @override
  void visitForElement(ForElement node) {
    if (node.forLoopParts case ForEachParts(:final Expression iterable)) {
      iterable.accept(this);
      _inEach(_elementsOf(iterable), () => node.body.accept(this));
      return;
    }
    super.visitForElement(node);
  }

  @override
  void visitForStatement(ForStatement node) {
    nodes.add((node, _now, perElement));
    if (node.forLoopParts case ForEachParts(:final Expression iterable)) {
      iterable.accept(this);
      _inEach(_elementsOf(iterable), () => node.body.accept(this));
      return;
    }
    super.visitForStatement(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    nodes.add((node, _now, perElement));
    if (_now == Runs.duringBuild &&
        (node.target == null || node.target is ThisExpression)) {
      calls(node.methodName.name, node, perElement, getter: false);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    nodes.add((node, _now, perElement));
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    nodes.add((node, _now, perElement));
    if (_now == Runs.duringBuild && node.target is ThisExpression) {
      calls(node.propertyName.name, node, perElement, getter: true);
    }
    super.visitPropertyAccess(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    nodes.add((node, _now, perElement));
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final AstNode? parent = node.parent;
    if (_now == Runs.duringBuild) {
      // A method given as a builder: `itemBuilder: _item`.
      if (parent is NamedArgument &&
          (parent.name.lexeme.endsWith('builder') ||
              parent.name.lexeme.endsWith('Builder'))) {
        calls(
          node.name,
          node,
          perElement ??
              (parent.name.lexeme == 'itemBuilder' ||
                      parent.name.lexeme == 'separatorBuilder'
                  ? 'each item that `${parent.name.lexeme}` builds'
                  : null),
          getter: false,
        );
      }
      // A getter read by its name: `_visible`.
      final bool named = switch (parent) {
        MethodInvocation(:final SimpleIdentifier methodName) =>
          methodName == node,
        PrefixedIdentifier(:final SimpleIdentifier identifier) =>
          identifier == node,
        PropertyAccess(:final SimpleIdentifier propertyName) =>
          propertyName == node,
        _ => false,
      };
      if (!named) {
        calls(node.name, node, perElement, getter: true);
      }
    }
    super.visitSimpleIdentifier(node);
  }
}
