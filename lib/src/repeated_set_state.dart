import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'code_rules.dart';
import 'diff.dart';
import 'findings.dart';
import 'packages.dart';
import 'syntax.dart';

/// The widgets that hold the sections of a screen (P2, step 1).
const Set<String> _screens = <String>{
  'Scaffold',
  'CupertinoPageScaffold',
  'Column',
  'ListView',
  'CustomScrollView',
};

/// The arguments that hold one widget of a screen.
const Set<String> _widgetArguments = <String>{
  'child',
  'body',
  'appBar',
  'floatingActionButton',
  'bottomNavigationBar',
  'bottomSheet',
  'drawer',
  'endDrawer',
  'navigationBar',
};

/// The arguments that hold a list of widgets.
const Set<String> _widgetLists = <String>{'children', 'slivers'};

/// P2: a `setState` added by the pull request that runs again and again (in
/// a `Timer.periodic`, a listener given to `addListener`, a stream given to
/// `listen`, a ticker), in a `State` whose `build()` returns a screen (a
/// `Scaffold`, a `Column`, a `ListView` or a `CustomScrollView`) of which
/// one part only reads what the `setState` changes.
///
/// A `setState` that runs on an event of the user, such as a tap, rebuilds
/// the screen once: no remark. When the code cannot read what changes, or
/// what `build()` returns, there is no remark either, and the reason says
/// why.
CodeDecision repeatedSetStates(
  List<DiffFile> files,
  Map<String, String> sources,
) {
  bool applies = false;
  final List<Finding> findings = <Finding>[];
  final List<String> notes = <String>[];
  int once = 0;
  for (final DiffFile file in files) {
    final String? source = sources[file.path];
    // The code of the app, not its tests.
    if (source == null ||
        !inPackage(file.path).startsWith('lib/') ||
        !source.contains('setState')) {
      continue;
    }
    final CompilationUnit unit = parseString(
      content: source,
      throwIfDiagnostics: false,
    ).unit;
    int lineOf(int offset) => unit.lineInfo.getLocation(offset).lineNumber;
    for (final ClassDeclaration state
        in unit.declarations.whereType<ClassDeclaration>()) {
      final ClassBody body = state.body;
      if (state.extendsClause?.superclass.name.lexeme != 'State' ||
          body is! BlockClassBody) {
        continue;
      }
      final List<MethodInvocation> added = <MethodInvocation>[
        for (final AstNode n in allNodes(state))
          if (n is MethodInvocation &&
              n.methodName.name == 'setState' &&
              (n.target == null || n.target is ThisExpression) &&
              file.addedLines.contains(lineOf(n.methodName.offset)))
            n,
      ];
      if (added.isEmpty) {
        continue;
      }
      applies = true;
      final _State s = _State(body);
      for (final MethodInvocation setState in added) {
        final int line = lineOf(setState.methodName.offset);
        final String where = '${file.path}, line $line';
        final _Repeat? repeat = _repeat(setState, s);
        if (repeat == null) {
          once++;
          continue;
        }
        final Set<String> changed = <String>{
          ..._changedFields(setState, s.fields),
          ...repeat.listened,
        };
        if (changed.isEmpty) {
          notes.add(
            'the `setState` at $where runs ${repeat.how}, but the code '
            'cannot read what it changes',
          );
          continue;
        }
        final _Verdict verdict = _decide(s, changed, lineOf);
        if (verdict.part == null) {
          notes.add(
            'the `setState` at $where runs ${repeat.how}: ${verdict.why}',
          );
          continue;
        }
        notes.add(
          'the `setState` at $where runs ${repeat.how}, and rebuilds the '
          'whole `${verdict.screen}`: only its part at line '
          '${verdict.part} reads what changes',
        );
        findings.add(
          Finding(
            rule: 'P2',
            file: file.path,
            line: line,
            message:
                'This `setState` runs ${repeat.how}, and each time it '
                'rebuilds the whole `${verdict.screen}` of `build()`, while '
                'only one of its parts reads what it changes '
                '(${_names(changed)}, line ${verdict.part}). Move that part '
                'and its state into a widget of its own, so that only it '
                'rebuilds${repeat.fix}.',
            evidence: file.newLineText[line]?.trim() ?? '',
          ),
        );
      }
    }
  }
  return (
    applies: applies,
    findings: findings,
    reason: !applies
        ? 'Checked by the code of the agent: the pull request adds no '
              '`setState` in a `State` under `lib/`.'
        : 'Checked by the code of the agent: '
              '${switch (once) {
                0 => '',
                1 => 'one `setState` runs on an event, such as a tap, and rebuilds once: no remark',
                _ => '$once `setState` calls run on an event, such as a tap, and rebuild once: no remark',
              }}'
              '${once > 0 && notes.isNotEmpty ? '; ' : ''}'
              '${notes.join('; ')}.',
  );
}

String _names(Set<String> names) => names.map((String n) => '`$n`').join(', ');

/// The members of a `State` that P2 reads.
class _State {
  _State(BlockClassBody body)
    : fields = <String>{
        for (final ClassMember m in body.members)
          if (m is FieldDeclaration && !m.isStatic)
            for (final VariableDeclaration v in m.fields.variables)
              v.name.lexeme,
      },
      methods = <String, MethodDeclaration>{
        for (final ClassMember m in body.members)
          if (m is MethodDeclaration) m.name.lexeme: m,
      },
      node = body;

  final Set<String> fields;
  final Map<String, MethodDeclaration> methods;
  final BlockClassBody node;
}

/// How a `setState` runs again and again: [how] for the remark, [listened]
/// the field whose notifications run it (`_controller` of
/// `_controller.addListener(...)`), [fix] the builder of Flutter that can
/// replace the `setState`.
typedef _Repeat = ({String how, Set<String> listened, String fix});

_Repeat? _repeatOf(AstNode call) {
  final ({String name, Expression? target})? c = switch (call) {
    MethodInvocation(:final SimpleIdentifier methodName) => (
      name: methodName.name,
      target: call.realTarget,
    ),
    InstanceCreationExpression(:final ConstructorName constructorName) => (
      name: constructorName.name?.name ?? constructorName.type.name.lexeme,
      target: null,
    ),
    _ => null,
  };
  if (c == null) {
    return null;
  }
  switch (c.name) {
    case 'periodic':
      return c.target is SimpleIdentifier &&
                  (c.target! as SimpleIdentifier).name == 'Timer' ||
              call is InstanceCreationExpression
          ? (
              how: 'each time a `Timer.periodic` ticks',
              listened: const <String>{},
              fix: '',
            )
          : null;
    case 'createTicker' || 'Ticker':
      return (
        how: 'on each tick of a `Ticker`',
        listened: const <String>{},
        fix: '',
      );
    case 'addListener':
      final String? listened = _listened(call, c.target);
      return (
        how: listened == null
            ? 'on each notification of a listener (`addListener`)'
            : 'on each notification of `$listened` (`addListener`)',
        listened: <String>{?listened},
        fix:
            ', or build that part in a `ListenableBuilder` (an '
            '`AnimatedBuilder` for an animation) and remove the `setState`',
      );
    case 'listen':
      final String? listened = _listened(call, c.target);
      return (
        how: 'on each event of a stream (`listen`)',
        listened: <String>{?listened},
        fix: ', or build that part in a `StreamBuilder`',
      );
  }
  return null;
}

/// The field that [call] listens to: `_controller` for
/// `_controller.addListener(f)`, `widget.controller.addListener(f)` and
/// `_controller = AnimationController(...)..addListener(f)`.
String? _listened(AstNode call, Expression? target) {
  Expression? t = target;
  if (call is MethodInvocation && call.isCascaded) {
    final AstNode? cascade = call.parent;
    final AstNode? assignment = cascade?.parent;
    if (cascade is CascadeExpression &&
        assignment is AssignmentExpression &&
        assignment.rightHandSide == cascade) {
      t = assignment.leftHandSide;
    }
  }
  while (true) {
    switch (t) {
      case SimpleIdentifier(:final String name):
        return name;
      case PrefixedIdentifier(:final SimpleIdentifier prefix):
        return prefix.name == 'widget' ? t.identifier.name : prefix.name;
      case PropertyAccess(
        :final Expression? target,
        :final SimpleIdentifier propertyName,
      ):
        if (target is ThisExpression) {
          return propertyName.name;
        }
        t = target;
      default:
        return null;
    }
  }
}

/// How [setState] runs again and again, or `null` when it runs on an event:
/// it is in a function given to a call of [_repeating], or in a method of
/// the `State` that such a call is given or calls.
_Repeat? _repeat(MethodInvocation setState, _State s) {
  for (AstNode? n = setState.parent; n != null; n = n.parent) {
    if (n is FunctionExpression) {
      AstNode? argument = n.parent;
      if (argument is NamedArgument) {
        argument = argument.parent;
      }
      if (argument is ArgumentList) {
        if (_repeatOf(argument.parent!) case final _Repeat r) {
          return r;
        }
      }
    }
    if (n is MethodDeclaration) {
      final String name = n.name.lexeme;
      for (final AstNode call in allNodes(s.node)) {
        final ArgumentList? arguments = switch (call) {
          MethodInvocation(:final ArgumentList argumentList) => argumentList,
          InstanceCreationExpression(:final ArgumentList argumentList) =>
            argumentList,
          _ => null,
        };
        if (arguments == null ||
            !allNodes(arguments)
                .any((AstNode a) => a is SimpleIdentifier && a.name == name)) {
          continue;
        }
        if (_repeatOf(call) case final _Repeat r) {
          return r;
        }
      }
      return null;
    }
  }
  return null;
}

/// The fields that [setState] changes: assigned, incremented, or changed by
/// a call (`_items.add(x)`) in its function; for `setState(() {})`, in the
/// statements before it.
Set<String> _changedFields(MethodInvocation setState, Set<String> fields) {
  final Set<String> changed = <String>{};
  void target(Expression? t) {
    switch (t) {
      case SimpleIdentifier(:final String name) when fields.contains(name):
        changed.add(name);
      case PropertyAccess(
            target: ThisExpression(),
            :final SimpleIdentifier propertyName,
          )
          when fields.contains(propertyName.name):
        changed.add(propertyName.name);
      case IndexExpression():
        target(t.realTarget);
    }
  }

  void read(AstNode node) {
    for (final AstNode n in allNodes(node)) {
      switch (n) {
        case AssignmentExpression(:final Expression leftHandSide):
          target(leftHandSide);
        case PostfixExpression(:final Expression operand):
          target(operand);
        case PrefixExpression(:final Expression operand, :final Token operator)
            when operator.type == TokenType.PLUS_PLUS ||
                operator.type == TokenType.MINUS_MINUS:
          target(operand);
        case MethodInvocation():
          target(n.realTarget);
      }
    }
  }

  final Expression? function =
      setState.argumentList.arguments.firstOrNull?.argumentExpression;
  if (function is! FunctionExpression) {
    return changed;
  }
  read(function.body);
  final FunctionBody body = function.body;
  if (body is BlockFunctionBody && body.block.statements.isEmpty) {
    final AstNode? statement = setState.parent;
    final AstNode? block = statement?.parent;
    if (statement is Statement && block is Block) {
      for (final Statement before in block.statements) {
        if (before == statement) {
          break;
        }
        read(before);
      }
    }
  }
  return changed;
}

/// What [_decide] finds: [screen] and [part] (its line) when one part only
/// of the screen reads what changes, else [why].
typedef _Verdict = ({String? screen, int? part, String why});

_Verdict _no(String why) => (screen: null, part: null, why: why);

/// Whether one part only of what `build()` returns reads [changed].
_Verdict _decide(_State s, Set<String> changed, int Function(int) lineOf) {
  final MethodDeclaration? build = s.methods['build'];
  if (build == null) {
    return _no('the `State` has no `build()` method');
  }
  // What reads a changed field: the field, a member of the `State` that
  // reads it, a variable of `build()` computed from it.
  final Set<String> names = <String>{...changed};
  final FunctionBody body = build.body;
  for (bool grew = true; grew;) {
    grew = false;
    for (final MapEntry<String, MethodDeclaration> m in s.methods.entries) {
      if (m.key != 'build' &&
          !names.contains(m.key) &&
          _reads(m.value.body, names)) {
        names.add(m.key);
        grew = true;
      }
    }
    if (body is BlockFunctionBody) {
      for (final VariableDeclarationStatement statement
          in body.block.statements.whereType<VariableDeclarationStatement>()) {
        for (final VariableDeclaration v in statement.variables.variables) {
          if (!names.contains(v.name.lexeme) &&
              v.initializer != null &&
              _reads(v.initializer!, names)) {
            names.add(v.name.lexeme);
            grew = true;
          }
        }
      }
    }
  }

  Expression? screen;
  switch (body) {
    case ExpressionFunctionBody(:final Expression expression):
      screen = expression;
    case BlockFunctionBody(:final Block block):
      final List<ReturnStatement> returns = <ReturnStatement>[];
      block.accept(_Returns(returns));
      // The field chooses what `build()` returns.
      for (final ReturnStatement r in returns) {
        for (AstNode? p = r.parent; p != block; p = p?.parent) {
          if ((p is IfStatement && _reads(p.expression, names)) ||
              (p is SwitchStatement && _reads(p.expression, names))) {
            return _no('what changes chooses what `build()` returns');
          }
        }
      }
      // The other returns are for other values (`if (loading) return ...`):
      // the return that reads the field is the screen that it changes.
      final List<Expression> reading = <Expression>[
        for (final ReturnStatement r in returns)
          if (r.expression case final Expression e when _reads(e, names)) e,
      ];
      if (reading.length != 1) {
        return _no(
          reading.isEmpty
              ? '`build()` does not read what changes'
              : 'several returns of `build()` read what changes',
        );
      }
      screen = reading.single;
    default:
      return _no('`build()` has no body that the code can read');
  }

  // Down the widgets with one part (a `Padding`, a `Center`, a `Scaffold`
  // with a `body:` only, the function of a builder) to the screen.
  Expression e = screen;
  while (true) {
    e = e.unParenthesized;
    if ((e is ConditionalExpression && _reads(e.condition, names)) ||
        (e is SwitchExpression && _reads(e.expression, names))) {
      return _no('what changes chooses what `build()` returns');
    }
    final String? name = _widgetName(e);
    final ArgumentList? arguments = argumentsOf(e);
    if (name == null || arguments == null) {
      return _no('the code cannot read the widget that `build()` returns');
    }
    final List<AstNode> parts = _parts(arguments);
    bool readsOutside(bool Function(NamedArgument) part) =>
        arguments.arguments.any(
          (Argument a) => !(a is NamedArgument && part(a)) && _reads(a, names),
        );
    if (parts.isEmpty) {
      final Expression? built = _builtBy(arguments);
      if (built == null) {
        return _no(
          '`$name` is not a `Scaffold`, a `Column` or a list with several '
          'parts',
        );
      }
      if (readsOutside((NamedArgument a) => a.name.lexeme == 'builder')) {
        return _no('the whole widget that `build()` returns reads it');
      }
      e = built;
      continue;
    }
    if (parts.length == 1) {
      if (readsOutside(_isPart)) {
        return _no('the whole widget that `build()` returns reads it');
      }
      if (parts.single case final Expression child) {
        e = child;
        continue;
      }
      return _no('the code cannot read the widget that `build()` returns');
    }
    if (!_screens.contains(name)) {
      return _no(
        '`$name` is not a `Scaffold`, a `Column` or a list with several '
        'parts',
      );
    }
    final List<AstNode> reading = <AstNode>[
      for (final AstNode p in parts)
        if (_reads(p, names)) p,
    ];
    if (readsOutside(_isPart) || reading.length == parts.length) {
      return _no('every part of the `$name` reads what changes');
    }
    if (reading.isEmpty) {
      return _no('`build()` does not read what changes');
    }
    if (reading.length > 1) {
      return _no(
        '${reading.length} parts of the `$name` read what changes, out of '
        '${parts.length}',
      );
    }
    if (parts.every((AstNode p) => reading.contains(p) || _isConst(p))) {
      return _no(
        'the parts of the `$name` that do not read what changes are '
        '`const`: Flutter does not build them again',
      );
    }
    final AstNode part = reading.single;
    final AstNode? argument = part.parent;
    if (argument is NamedArgument &&
        argument.name.lexeme == 'body' &&
        part is Expression) {
      final Expression shown = part.unParenthesized;
      if ((shown is ConditionalExpression && _reads(shown.condition, names)) ||
          (shown is SwitchExpression && _reads(shown.expression, names))) {
        return _no('what changes chooses what the `body:` shows');
      }
    }
    return (screen: name, part: lineOf(_smallest(part, names).offset), why: '');
  }
}

/// The smallest part of [part] that reads [names]: down its widgets while
/// one of their parts only reads them, so that the remark names the widget
/// to move (`Text('$_seconds')`), not the whole `body:`.
AstNode _smallest(AstNode part, Set<String> names) {
  AstNode p = part;
  while (p is Expression) {
    final Expression e = p.unParenthesized;
    final ArgumentList? arguments = argumentsOf(e);
    if (_widgetName(e) == null || arguments == null) {
      return p;
    }
    List<AstNode> parts = _parts(arguments);
    bool Function(NamedArgument) isPart = _isPart;
    if (parts.isEmpty) {
      final Expression? built = _builtBy(arguments);
      if (built == null) {
        return p;
      }
      parts = <AstNode>[built];
      isPart = (NamedArgument a) => a.name.lexeme == 'builder';
    }
    final List<AstNode> reading = <AstNode>[
      for (final AstNode q in parts)
        if (_reads(q, names)) q,
    ];
    final bool readsItself = arguments.arguments.any(
      (Argument a) => !(a is NamedArgument && isPart(a)) && _reads(a, names),
    );
    if (readsItself || reading.length != 1) {
      return p;
    }
    p = reading.single;
  }
  return p;
}

/// Whether [part] is a `const` widget: `const Text('a')`, or a widget in a
/// `const` list or under a `const` widget.
bool _isConst(AstNode part) {
  for (AstNode? n = part; n != null && n is! FunctionBody; n = n.parent) {
    if ((n is InstanceCreationExpression && n.keyword?.lexeme == 'const') ||
        (n is TypedLiteral && n.constKeyword != null)) {
      return true;
    }
  }
  return false;
}

bool _isPart(NamedArgument a) =>
    _widgetArguments.contains(a.name.lexeme) ||
    _widgetLists.contains(a.name.lexeme);

/// The parts of a widget: the widgets of its arguments of [_widgetArguments],
/// and the elements of its lists of widgets.
List<AstNode> _parts(ArgumentList arguments) => <AstNode>[
  for (final Argument a in arguments.arguments)
    if (a is NamedArgument && _widgetArguments.contains(a.name.lexeme))
      a.argumentExpression
    else if (a is NamedArgument &&
        _widgetLists.contains(a.name.lexeme) &&
        a.argumentExpression is ListLiteral)
      ...(a.argumentExpression as ListLiteral).elements,
];

/// The name of the widget that [e] builds: `Scaffold` for `Scaffold(...)`,
/// `ListView` for `ListView.builder(...)`, `Material` for
/// `prefix.Material(...)`.
String? _widgetName(Expression e) {
  if (e
      case MethodInvocation(
        target: SimpleIdentifier(:final String name),
        :final SimpleIdentifier methodName,
      )
      when !isTypeName(name) && isTypeName(methodName.name)) {
    return methodName.name;
  }
  return constructionName(e)?.split('.').first;
}

/// What the function given to `builder:` returns, when it has one return.
Expression? _builtBy(ArgumentList arguments) {
  final Expression? builder = namedArgument(arguments, 'builder');
  if (builder is! FunctionExpression) {
    return null;
  }
  switch (builder.body) {
    case ExpressionFunctionBody(:final Expression expression):
      return expression;
    case BlockFunctionBody(:final Block block):
      final List<ReturnStatement> returns = <ReturnStatement>[];
      block.accept(_Returns(returns));
      return returns.length == 1 ? returns.single.expression : null;
    default:
      return null;
  }
}

/// Whether [node] reads one of [names] while it builds: not in the body of
/// a callback (`onPressed: () => ...`), which runs later; what chooses a
/// callback (`onTap: open ? close : null`) is read while it builds.
bool _reads(AstNode node, Set<String> names) {
  final _Reads reads = _Reads(names);
  node.accept(reads);
  return reads.found;
}

class _Reads extends RecursiveAstVisitor<void> {
  _Reads(this.names);

  final Set<String> names;
  bool found = false;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (!names.contains(node.name)) {
      return;
    }
    final AstNode? parent = node.parent;
    // `other._count` is not the field of this `State`; `widget.x` is.
    if (parent is PrefixedIdentifier &&
        parent.identifier == node &&
        parent.prefix.name != 'widget') {
      return;
    }
    if (parent is PropertyAccess &&
        parent.propertyName == node &&
        parent.target is! ThisExpression) {
      return;
    }
    found = true;
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    AstNode? argument = node.parent;
    if (argument is ConditionalExpression) {
      argument = argument.parent;
    }
    if (argument is NamedArgument &&
        RegExp(r'^on[A-Z]').hasMatch(argument.name.lexeme)) {
      return;
    }
    super.visitFunctionExpression(node);
  }
}

/// The return statements of a function, not of the functions inside it.
class _Returns extends RecursiveAstVisitor<void> {
  _Returns(this.returns);

  final List<ReturnStatement> returns;

  @override
  void visitReturnStatement(ReturnStatement node) => returns.add(node);

  @override
  void visitFunctionExpression(FunctionExpression node) {}

  @override
  void visitFunctionDeclarationStatement(FunctionDeclarationStatement node) {}
}
