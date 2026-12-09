import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import 'changes.dart';
import 'diff.dart';
import 'disposal.dart';
import 'findings.dart';
import 'packages.dart';
import 'type_lookup.dart';

/// A closure that reads `context`, kept by an object that can outlive the
/// widget (MEM3), or that the code cannot decide. [key] names where it is
/// kept, such as `appMessages.stream.listen`.
typedef _Kept = ({
  String file,
  String cls,
  String method,
  String key,
  int line,
  bool decided,
  String message,
});

/// A type as the code reads it, with the file from which it is read.
typedef _Type = ({String type, String location});

/// MEM3 decided by the code: a function that reads `context` (a closure, or
/// a method of the class given as a function) is given to an object that
/// keeps it, and that can outlive the widget:
/// - `stream.listen(f)` on a `Stream`, `Timer.periodic(d, f)` of
///   `dart:async`, `x.addListener(f)` on a `Listenable`: they keep the
///   function until it is cancelled or removed;
/// - `x.m(f)` where the code of `m` keeps its parameter in a field of `x`,
///   such as `_listeners.add(listener)`.
///
/// No remark when the object belongs to the class (created by it, such as
/// its own `ScrollController`), or when the class releases the function:
/// `_sub.cancel()`, `timer.cancel()`, `x.removeListener(f)`, or any call on
/// `x` that gives it `f` again. What the code cannot decide goes to the
/// model: a type it cannot read, a method whose code it cannot follow.
({
  bool applies,
  List<Finding> findings,
  String reason,
  Map<String, Set<int>> undecided,
})
longLivedClosures({
  required List<DiffFile> files,
  required List<DiffFile> deleted,
  required Map<String, String> sources,
  required TypeIndex types,
}) {
  final List<_Kept> before = <_Kept>[];
  final List<_Kept> now = <_Kept>[];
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
    final String oldLocation = '$location#before';
    types.setSource(oldLocation, old);
    before.addAll(_kept(file, oldLocation, old, types));
    types.removeSource(oldLocation);
    if (file.deleted || source == null) {
      continue;
    }
    types.setSource(location, source);
    now.addAll(_kept(file, location, source, types));
    types.removeSource(location);
  }

  final List<Finding> findings = <Finding>[];
  final Map<String, Set<int>> undecided = <String, Set<int>>{};
  final List<String> notes = <String>[];
  for (final _Kept kept in now) {
    bool same(_Kept b) =>
        b.decided == kept.decided &&
        b.cls == kept.cls &&
        b.method == kept.method &&
        b.key == kept.key;
    int i = before.indexWhere((_Kept b) => b.file == kept.file && same(b));
    if (i < 0) {
      i = before.indexWhere(same);
    }
    if (i >= 0) {
      before.removeAt(i);
      continue;
    }
    if (!kept.decided) {
      (undecided[kept.file] ??= <int>{}).add(kept.line);
      notes.add(
        '${kept.file}, line ${kept.line}: ${kept.key} not decided '
        '(${kept.message})',
      );
      continue;
    }
    final DiffFile file = files.firstWhere((DiffFile f) => f.path == kept.file);
    findings.add(
      Finding(
        rule: 'MEM3',
        file: kept.file,
        line: kept.line,
        message: kept.message,
        evidence: file.newLineText[kept.line]?.trim() ?? '',
      ),
    );
  }
  final String found = findings.isEmpty
      ? 'no closure that reads context is kept by an object that can '
            'outlive the widget'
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

List<_Kept> _kept(
  DiffFile file,
  String location,
  String source,
  TypeIndex types,
) {
  final result = parseString(content: source, throwIfDiagnostics: false);
  final LineInfo lineInfo = result.lineInfo;
  int lineOf(int offset) => lineInfo.getLocation(offset).lineNumber;
  final Set<String> prefixes = importPrefixes(result.unit);
  final List<_Kept> list = <_Kept>[];
  for (final ClassDeclaration c
      in result.unit.declarations.whereType<ClassDeclaration>()) {
    final ClassBody body = c.body;
    if (body is! BlockClassBody) {
      continue;
    }
    final _Class cls = _Class(c, body, location, types, prefixes);
    for (final MethodDeclaration method
        in body.members.whereType<MethodDeclaration>()) {
      if (method.isStatic) {
        continue;
      }
      final List<AstNode> calls = <AstNode>[];
      method.body.accept(_Calls(calls));
      for (final AstNode call in calls) {
        final _Registration? r = cls.registration(call, method);
        if (r == null) {
          continue;
        }
        void add({required bool decided, required String message}) {
          list.add((
            file: file.path,
            cls: cls.name,
            method: method.name.lexeme,
            key: r.key,
            line: lineOf(call.offset),
            decided: decided,
            message: message,
          ));
        }

        switch (r.keeps) {
          case _Keeps.no:
            break;
          case _Keeps.unknown:
            add(decided: false, message: r.why);
          case _Keeps.yes:
            add(
              decided: true,
              message:
                  'This function reads `context`, and ${r.why}, which can '
                  'outlive the widget: it keeps `context`, and the widget '
                  'tree behind it, in memory. Read what the function needs '
                  'from `context` before, or ${r.fix}.',
            );
        }
      }
    }
  }
  return list;
}

enum _Keeps { yes, no, unknown }

typedef _Registration = ({String key, _Keeps keeps, String why, String fix});

/// What the code knows of a class: its fields, the objects it creates, and
/// what it releases.
class _Class {
  _Class(
    ClassDeclaration declaration,
    BlockClassBody body,
    this.location,
    this.types,
    this.prefixes,
  ) : name = declaration.namePart.typeName.lexeme {
    for (final ClassMember m in body.members) {
      if (m is FieldDeclaration && !m.isStatic) {
        for (final VariableDeclaration v in m.fields.variables) {
          _fields.add(v);
          fieldTypes[v.name.lexeme] = switch (m.fields.type) {
            final NamedType t => t.name.lexeme,
            _ => null,
          };
        }
      } else if (m is MethodDeclaration && !m.isStatic) {
        methods[m.name.lexeme] = m;
      }
    }
    // The widget of a `State<W>`.
    if (declaration.extendsClause?.superclass
        case NamedType(
          name: final nameToken,
          :final TypeArgumentList? typeArguments,
        )
        when nameToken.lexeme == 'State') {
      if (typeArguments?.arguments case [final NamedType w]) {
        widget = w.name.lexeme;
      }
    }
    body.accept(_Calls(_allCalls));
  }

  final String name;
  final String location;
  final TypeIndex types;
  final Set<String> prefixes;
  final Map<String, String?> fieldTypes = <String, String?>{};
  final List<VariableDeclaration> _fields = <VariableDeclaration>[];

  /// The fields that the class creates: in their initializer, or in a
  /// method that sets them to an object it creates. Read only for a class
  /// that gives a function that reads `context`: it reads types.
  late final Set<String> owned = () {
    final Set<String> owned = <String>{};
    for (final VariableDeclaration v in _fields) {
      if (_created(v.initializer) case final String type) {
        owned.add(v.name.lexeme);
        fieldTypes[v.name.lexeme] ??= type;
      }
    }
    for (final MethodDeclaration m in methods.values) {
      m.body.accept(
        _Assignments((AssignmentExpression a) {
          final String? field = _name(a.leftHandSide);
          if (field != null &&
              fieldTypes.containsKey(field) &&
              _created(a.rightHandSide) != null) {
            owned.add(field);
          }
        }),
      );
    }
    return owned;
  }();
  final Map<String, MethodDeclaration> methods = <String, MethodDeclaration>{};
  final List<AstNode> _allCalls = <AstNode>[];
  String? widget;

  String? _created(Expression? e) => switch (createdType(
    e is CascadeExpression ? e.target : e,
    prefixes: prefixes,
    types: types,
    location: location,
  )) {
    (final String type, _) => type,
    null => null,
  };

  /// What [call] registers, when it gives a function that reads `context`
  /// to an object that may keep it. Null when it does not.
  _Registration? registration(AstNode call, MethodDeclaration method) {
    // Timer.periodic(d, f) of dart:async. The name only picks the calls to
    // read: the type is then read in its code.
    final bool timerName = switch (call) {
      InstanceCreationExpression(:final ConstructorName constructorName) =>
        constructorName.type.name.lexeme == 'Timer',
      MethodInvocation(target: null, :final SimpleIdentifier methodName) =>
        methodName.name == 'Timer',
      MethodInvocation(target: SimpleIdentifier(name: 'Timer')) => true,
      _ => false,
    };
    if (timerName) {
      final Expression e = call as Expression;
      if (createdType(e, prefixes: prefixes, types: types, location: location)
          case (final String type, final String constructor)) {
        // A one-shot Timer keeps the function until it runs, a time that
        // its code sets: only a periodic one can keep it for the life of
        // the app.
        if (type != 'Timer' ||
            constructor != 'periodic' ||
            !(types.classInfo(type, location).location ?? '').contains(
              '/async/',
            )) {
          return null;
        }
        final List<Expression> positional = _positional(
          call is MethodInvocation
              ? call.argumentList
              : (call as InstanceCreationExpression).argumentList,
        );
        if (positional.length < 2 || !_readsContext(positional[1])) {
          return null;
        }
        final String shown = constructor.isEmpty
            ? 'Timer'
            : 'Timer.$constructor';
        if (_releasedResult(call)) {
          return null;
        }
        return (
          key: shown,
          keeps: _Keeps.yes,
          why: 'it is given to a `$shown` that is never cancelled',
          fix: 'keep the timer in a field and call `cancel()` in `dispose()`',
        );
      }
    }
    if (call is! MethodInvocation) {
      return null;
    }
    final Expression? target = call.realTarget;
    if (target == null ||
        target is ThisExpression ||
        target is SuperExpression ||
        _isClassName(target)) {
      // A function of the class itself, or a constructor such as
      // `TextButton.icon(onPressed: ...)`: no object keeps the function.
      return null;
    }
    final String methodName = call.methodName.name;
    final List<Expression> positional = _positional(call.argumentList);
    final List<Expression> functions = <Expression>[
      for (final Argument a in call.argumentList.arguments)
        if (_function(
              a is NamedArgument ? a.argumentExpression : a as Expression,
            )
            case final Expression f)
          f,
    ];
    final Expression? f = functions.where(_readsContext).firstOrNull;
    if (f == null) {
      return null;
    }
    if (_owned(target, method) || _calledInDispose(target)) {
      return null;
    }
    final String key = '${target.toSource()}.$methodName';
    final _Type? type = _typeOf(target, method);
    if (methodName == 'listen' && positional.length == 1) {
      if (_releasedResult(call)) {
        return null;
      }
      if (type == null) {
        if (_valueUsed(call)) {
          return null;
        }
        return (
          key: key,
          keeps: _Keeps.unknown,
          why: 'the type of `${target.toSource()}` is not read',
          fix: '',
        );
      }
      if (!types.classInfo(type.type, type.location).chain.contains('Stream')) {
        return null;
      }
      return (
        key: key,
        keeps: _Keeps.yes,
        why:
            'it listens to `${target.toSource()}`, and the subscription is '
            'never cancelled',
        fix:
            'keep the subscription in a field and call `cancel()` on it in '
            '`dispose()`',
      );
    }
    if (_removedLater(call, target, f)) {
      return null;
    }
    if (type == null) {
      if (_valueUsed(call)) {
        return null;
      }
      return (
        key: key,
        keeps: _Keeps.unknown,
        why: 'the type of `${target.toSource()}` is not read',
        fix: '',
      );
    }
    final ClassInfo info = types.classInfo(type.type, type.location);
    // A future calls its function once (`context` after an await is for the
    // lint use_build_context_synchronously); a collection, a stream that is
    // not listened to, or a BuildContext call it at once or while it is
    // read: they keep no function for the life of the app.
    if (info.chain.any(
      (String t) => const <String>{
        'Future',
        'Iterable',
        'Map',
        'Stream',
        'BuildContext',
      }.contains(t),
    )) {
      return null;
    }
    if (methodName == 'addListener' && info.chain.contains('Listenable')) {
      return (
        key: key,
        keeps: _Keeps.yes,
        why:
            'it is added to the listeners of `${target.toSource()}`, and '
            'never removed',
        fix: 'call `removeListener` with the same function in `dispose()`',
      );
    }
    // The code of a method of the project is read to know whether it keeps
    // the function. The methods of Flutter and of the packages often keep a
    // function only until they call it (`addPostFrameCallback`): the model
    // decides them.
    if (!(info.location ?? '').startsWith('project:')) {
      if (_valueUsed(call)) {
        return null;
      }
      return (
        key: key,
        keeps: _Keeps.unknown,
        why:
            '`${type.type}.$methodName` is not in the project: the code does '
            'not read whether it keeps the function',
        fix: '',
      );
    }
    final _Keeps keeps = _keepsParameter(type, methodName, call, f, 0);
    return (
      key: key,
      keeps: keeps,
      why: keeps == _Keeps.yes
          ? 'it is given to `${target.toSource()}.$methodName`, which keeps '
                'it, and it is never removed'
          : 'the code of `${type.type}.$methodName` does not show whether it '
                'keeps the function',
      fix: 'remove it from `${target.toSource()}` in `dispose()`',
    );
  }

  /// Whether `m` of [type] keeps, in a field of its object, the function
  /// that [call] gives it as [f].
  _Keeps _keepsParameter(
    _Type type,
    String methodName,
    MethodInvocation call,
    Expression f,
    int depth,
  ) {
    if (depth > 2) {
      return _Keeps.unknown;
    }
    final ({ClassMember member, String location})? found = types.member(
      type.type,
      methodName,
      type.location,
    );
    final ClassMember? member = found?.member;
    if (found == null ||
        member is! MethodDeclaration ||
        member.body is EmptyFunctionBody ||
        !member.isComplete ||
        member.externalKeyword != null) {
      return _Keeps.unknown;
    }
    final String? parameter = _parameterFor(member, call, f);
    if (parameter == null) {
      return _Keeps.unknown;
    }
    return _keepsIn(member, parameter, found.location, depth);
  }

  /// Whether the body of [method] keeps [parameter] in a field of its
  /// object, read in the file at [file].
  _Keeps _keepsIn(
    MethodDeclaration method,
    String parameter,
    String file,
    int depth,
  ) {
    final Set<String> locals = <String>{
      for (final FormalParameter p
          in method.parameters?.parameters ?? <FormalParameter>[])
        ?p.name?.lexeme,
    };
    method.body.accept(_Locals(locals));
    final ClassDeclaration? owner = method
        .thisOrAncestorOfType<ClassDeclaration>();
    final Map<String, String?> ownerFields = <String, String?>{
      if (owner?.body case final BlockClassBody ownerBody)
        for (final ClassMember m in ownerBody.members)
          if (m is FieldDeclaration && !m.isStatic)
            for (final VariableDeclaration v in m.fields.variables)
              v.name.lexeme: switch (m.fields.type) {
                final NamedType t => t.name.lexeme,
                _ => null,
              },
    };
    bool isField(Expression? e) {
      final String? n = _name(e);
      return n != null && !locals.contains(n) && ownerFields.containsKey(n);
    }

    bool uses(AstNode node) {
      bool found = false;
      node.accept(
        _Identifiers((SimpleIdentifier i) {
          if (i.name == parameter) {
            found = true;
          }
        }),
      );
      return found;
    }

    _Keeps result = _Keeps.no;
    method.body.accept(
      _Uses(
        parameter,
        onUse: (SimpleIdentifier use) {
          if (result == _Keeps.yes) {
            return;
          }
          // Called at once: not kept.
          if (use.parent is MethodInvocation &&
              (use.parent! as MethodInvocation).methodName == use) {
            return;
          }
          AstNode? node = use.parent;
          while (node != null && node != method.body) {
            if (node is AssignmentExpression && uses(node.rightHandSide)) {
              final Expression left = node.leftHandSide;
              if (isField(left) ||
                  (left is IndexExpression && isField(left.realTarget))) {
                result = _Keeps.yes;
              } else {
                result = _Keeps.unknown;
              }
              return;
            }
            if (node is MethodInvocation &&
                node.argumentList.arguments.any(uses)) {
              final Expression? target = node.realTarget;
              if (target != null && isField(target)) {
                final String? fieldType = ownerFields[_name(target)];
                final ClassInfo info = fieldType == null
                    ? (
                        location: null,
                        chain: <String>[],
                        methods: <String>{},
                        unknown: 'no type',
                      )
                    : types.classInfo(fieldType, file);
                if (info.chain.any(
                  (String t) => const <String>{
                    'Iterable',
                    'Map',
                    'Set',
                    'List',
                    'Queue',
                  }.contains(t),
                )) {
                  result = _Keeps.yes;
                  return;
                }
              }
              if (result == _Keeps.no) {
                result = _Keeps.unknown;
              }
              return;
            }
            if (node is ReturnStatement || node is ExpressionFunctionBody) {
              if (result == _Keeps.no) {
                result = _Keeps.unknown;
              }
              return;
            }
            node = node.parent;
          }
        },
      ),
    );
    return result;
  }

  /// The name of the parameter of [method] that [f] is given to in [call].
  String? _parameterFor(
    MethodDeclaration method,
    MethodInvocation call,
    Expression f,
  ) {
    final List<FormalParameter> parameters =
        method.parameters?.parameters ?? <FormalParameter>[];
    AstNode argument = f;
    while (argument.parent is ParenthesizedExpression) {
      argument = argument.parent!;
    }
    if (argument.parent case final NamedArgument named) {
      return parameters
          .where((FormalParameter p) => p.name?.lexeme == named.name.lexeme)
          .firstOrNull
          ?.name
          ?.lexeme;
    }
    final int index = _positional(call.argumentList)
        .indexOf(argument as Expression);
    final List<FormalParameter> positional = <FormalParameter>[
      for (final FormalParameter p in parameters)
        if (p.isPositional) p,
    ];
    return index >= 0 && index < positional.length
        ? positional[index].name?.lexeme
        : null;
  }

  /// Whether the value of [call] is used by an expression: given to a
  /// call, put in a collection, returned, or called on, as in
  /// `items.map((i) => ...).toList()` or `async.when(data: ...)` in a widget.
  /// A function given to such a call is read to make that value, not kept
  /// by an object: a call whose type the code cannot read is then not sent
  /// to the model. A registration is a statement, or kept in a variable.
  bool _valueUsed(AstNode call) {
    AstNode node = call;
    while (node.parent is ParenthesizedExpression ||
        (node.parent is CascadeExpression &&
            (node.parent! as CascadeExpression).target == node)) {
      node = node.parent!;
    }
    final AstNode? parent = node.parent;
    return switch (parent) {
      ExpressionStatement() ||
      AssignmentExpression() ||
      VariableDeclaration() ||
      ExpressionFunctionBody() => false,
      _ => true,
    };
  }

  /// Whether `dispose()` calls [target], as `widget.controller.unbind(token)`
  /// or `appMessages.close()`: the class ends what it gave to it.
  bool _calledInDispose(Expression target) {
    final MethodDeclaration? dispose = methods['dispose'];
    if (dispose == null) {
      return false;
    }
    final String source = target.toSource();
    final List<AstNode> calls = <AstNode>[];
    dispose.body.accept(_Calls(calls));
    return calls.any(
      (AstNode c) =>
          c is MethodInvocation && c.realTarget?.toSource() == source,
    );
  }

  /// Whether [e] names a class, not an object: `TextButton` in
  /// `TextButton.icon(...)`, or `m.TextButton` with an import prefix.
  bool _isClassName(Expression e) {
    final String? n = switch (e) {
      SimpleIdentifier() => e.name,
      PrefixedIdentifier() when prefixes.contains(e.prefix.name) =>
        e.identifier.name,
      _ => null,
    };
    return n != null &&
        RegExp(r'^[A-Z]').hasMatch(n) &&
        !fieldTypes.containsKey(n) &&
        !methods.containsKey(n);
  }

  /// Whether [target] belongs to the class or to the method: a field that
  /// the class creates, or a variable that the method creates.
  bool _owned(Expression target, MethodDeclaration method) {
    Expression root = target;
    while (true) {
      if (root is PropertyAccess && root.realTarget is! ThisExpression) {
        root = root.realTarget;
      } else if (root is PrefixedIdentifier) {
        root = root.prefix;
      } else if (root is MethodInvocation && root.realTarget != null) {
        root = root.realTarget!;
      } else if (root is ParenthesizedExpression) {
        root = root.expression;
      } else if (root is PostfixExpression) {
        root = root.operand;
      } else {
        break;
      }
    }
    final String? n = _name(root);
    if (n == null) {
      return false;
    }
    if (owned.contains(n)) {
      return true;
    }
    bool local = false;
    method.body.accept(
      _Declarations((VariableDeclaration v) {
        if (v.name.lexeme == n && _created(v.initializer) != null) {
          local = true;
        }
      }),
    );
    return local;
  }

  /// The type of [e] as the code can read it: a field, a variable or a
  /// parameter with a type, a top-level variable of the project, `widget`
  /// of a `State`, a member of a type that the code reads, or an object
  /// created there.
  _Type? _typeOf(Expression e, MethodDeclaration method) {
    if (e is ParenthesizedExpression) {
      return _typeOf(e.expression, method);
    }
    if (e is PostfixExpression) {
      return _typeOf(e.operand, method);
    }
    if (_created(e) case final String type) {
      return (type: type, location: location);
    }
    if (e is SimpleIdentifier) {
      final String n = e.name;
      if (_localType(n, method) case final String type) {
        return (type: type, location: location);
      }
      if (n == 'widget' && widget != null) {
        return (type: widget!, location: location);
      }
      if (fieldTypes.containsKey(n)) {
        // [owned] also sets the type of a field that only its initializer
        // shows: `final _c = TextEditingController();`.
        owned.length;
        final String? type = fieldTypes[n];
        return type == null ? null : (type: type, location: location);
      }
      return types.variableType(n, location);
    }
    final (Expression? owner, String? member) = switch (e) {
      PrefixedIdentifier() => (e.prefix, e.identifier.name),
      PropertyAccess() => (e.realTarget, e.propertyName.name),
      MethodInvocation(:final Expression? realTarget) when realTarget != null =>
        (realTarget, e.methodName.name),
      _ => (null, null),
    };
    if (owner == null || member == null) {
      return null;
    }
    // A static member: `SyncService.instance`.
    if (owner is SimpleIdentifier &&
        RegExp(r'^[A-Z]').hasMatch(owner.name) &&
        !fieldTypes.containsKey(owner.name)) {
      return types.memberType(owner.name, member, location);
    }
    final _Type? ownerType = _typeOf(owner, method);
    if (ownerType == null) {
      return null;
    }
    return types.memberType(ownerType.type, member, ownerType.location);
  }

  String? _localType(String n, MethodDeclaration method) {
    for (final FormalParameter p
        in method.parameters?.parameters ?? <FormalParameter>[]) {
      if (p.name?.lexeme == n) {
        if (p.type case final NamedType t) {
          return t.name.lexeme;
        }
        return null;
      }
    }
    String? found;
    method.body.accept(
      _Declarations((VariableDeclaration v) {
        if (v.name.lexeme != n || found != null) {
          return;
        }
        if (v.parent case VariableDeclarationList(type: final NamedType t)) {
          found = t.name.lexeme;
        } else {
          found = _created(v.initializer);
        }
      }),
    );
    return found;
  }

  /// [e] as a function: a closure, or a method of the class given by name.
  Expression? _function(Expression e) => switch (e) {
    FunctionExpression() => e,
    SimpleIdentifier() when methods.containsKey(e.name) => e,
    PropertyAccess(target: ThisExpression())
        when methods.containsKey(e.propertyName.name) =>
      e,
    _ => null,
  };

  /// Whether [f] reads `context`: a closure that uses it (and does not take
  /// a parameter of that name), or a method of the class that uses it.
  bool _readsContext(Expression? f) {
    final Expression? function = f == null ? null : _function(f);
    final AstNode? body = switch (function) {
      final FunctionExpression c => c,
      final SimpleIdentifier i => methods[i.name]?.body,
      final PropertyAccess p => methods[p.propertyName.name]?.body,
      _ => null,
    };
    if (body == null) {
      return false;
    }
    bool reads = false;
    body.accept(
      _Context(() {
        reads = true;
      }),
    );
    return reads;
  }

  /// Whether the result of [call] (a subscription, a timer) is kept, and
  /// released somewhere in the class: `_sub.cancel()`.
  bool _releasedResult(AstNode call) {
    AstNode node = call;
    while (node.parent is CascadeExpression ||
        node.parent is ParenthesizedExpression) {
      node = node.parent!;
    }
    final String? kept = switch (node.parent) {
      final AssignmentExpression a when a.rightHandSide == node => _name(
        a.leftHandSide,
      ),
      final VariableDeclaration v when v.initializer == node => v.name.lexeme,
      _ => null,
    };
    if (kept == null) {
      return false;
    }
    return _allCalls.any(
      (AstNode c) =>
          c is MethodInvocation &&
          const <String>{
            'cancel',
            'dispose',
            'close',
          }.contains(c.methodName.name) &&
          _name(c.realTarget) == kept,
    );
  }

  /// Whether the class gives [f] again to [target] in another call, such
  /// as `removeListener(f)`. Only a function with a name can be given again.
  bool _removedLater(MethodInvocation call, Expression target, Expression f) {
    final String? fn = _name(f);
    if (fn == null) {
      return false;
    }
    final String targetSource = target.toSource();
    return _allCalls.any(
      (AstNode c) =>
          c is MethodInvocation &&
          !identical(c, call) &&
          c.realTarget?.toSource() == targetSource &&
          c.argumentList.arguments.any(
            (Argument a) =>
                _name(
                  a is NamedArgument ? a.argumentExpression : a as Expression,
                ) ==
                fn,
          ),
    );
  }
}

List<Expression> _positional(ArgumentList arguments) => <Expression>[
  for (final Argument a in arguments.arguments)
    if (a is! NamedArgument) a as Expression,
];

/// The name in [e]: `_c`, `this._c`, `_c!`.
String? _name(Expression? e) => switch (e) {
  SimpleIdentifier() => e.name,
  PropertyAccess(target: ThisExpression()) => e.propertyName.name,
  PostfixExpression() => _name(e.operand),
  ParenthesizedExpression() => _name(e.expression),
  _ => null,
};

class _Calls extends RecursiveAstVisitor<void> {
  _Calls(this.calls);

  final List<AstNode> calls;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    calls.add(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    calls.add(node);
    super.visitInstanceCreationExpression(node);
  }
}

/// Calls [onRead] when the code reads the `context` of the widget: not in
/// a function that takes its own `context`.
class _Context extends RecursiveAstVisitor<void> {
  _Context(this.onRead);

  final void Function() onRead;

  @override
  void visitFunctionExpression(FunctionExpression node) {
    final bool own =
        node.parameters?.parameters.any(
          (FormalParameter p) => p.name?.lexeme == 'context',
        ) ??
        false;
    // The closure given to the check is itself a FunctionExpression: its
    // own parameters count.
    if (own) {
      return;
    }
    super.visitFunctionExpression(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'context') {
      onRead();
    }
    super.visitSimpleIdentifier(node);
  }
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

class _Declarations extends RecursiveAstVisitor<void> {
  _Declarations(this.on);

  final void Function(VariableDeclaration) on;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    on(node);
    super.visitVariableDeclaration(node);
  }
}

class _Locals extends RecursiveAstVisitor<void> {
  _Locals(this.names);

  final Set<String> names;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    names.add(node.name.lexeme);
    super.visitVariableDeclaration(node);
  }

  @override
  void visitFormalParameterList(FormalParameterList node) {
    for (final FormalParameter p in node.parameters) {
      if (p.name case final name?) {
        names.add(name.lexeme);
      }
    }
    super.visitFormalParameterList(node);
  }
}

class _Identifiers extends RecursiveAstVisitor<void> {
  _Identifiers(this.on);

  final void Function(SimpleIdentifier) on;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    on(node);
    super.visitSimpleIdentifier(node);
  }
}

class _Uses extends RecursiveAstVisitor<void> {
  _Uses(this.name, {required this.onUse});

  final String name;
  final void Function(SimpleIdentifier) onUse;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == name) {
      onUse(node);
    }
    super.visitSimpleIdentifier(node);
  }
}
