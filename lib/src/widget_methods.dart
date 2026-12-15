import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'code_rules.dart';
import 'diff.dart';
import 'findings.dart';
import 'packages.dart';
import 'syntax.dart';

/// The arguments of Flutter widgets that hold other widgets: a widget given
/// there makes a tree.
const Set<String> _widgetSlots = <String>{
  'child',
  'children',
  'slivers',
  'body',
  'appBar',
  'title',
  'subtitle',
  'leading',
  'trailing',
  'content',
  'actions',
  'icon',
  'label',
  'header',
  'footer',
  'prefix',
  'suffix',
  'prefixIcon',
  'suffixIcon',
  'floatingActionButton',
  'bottomNavigationBar',
  'bottomSheet',
  'drawer',
  'endDrawer',
  'flexibleSpace',
  'bottom',
  'avatar',
  'secondary',
  'placeholder',
  'background',
  'navigationBar',
  'middle',
};

/// P3: a method of a widget or of a `State` that the pull request adds, and
/// that returns a `Widget` that holds other widgets, or that is called from
/// two places or more.
///
/// A widget class is a class with a `build(BuildContext ...)` method, as a
/// `StatelessWidget`, a `State` or a `ConsumerWidget`. Left out: `build()`,
/// the methods marked `@override`, the functions given to an argument
/// (`itemBuilder: (context, index) => ...`) and the methods given as one
/// (`builder: _buildList`), the functions out of a class, and the tests.
CodeDecision widgetMethods(List<DiffFile> files, Map<String, String> sources) {
  bool applies = false;
  final List<Finding> findings = <Finding>[];
  final List<String> notes = <String>[];
  for (final DiffFile file in files) {
    final String? source = sources[file.path];
    if (source == null ||
        !file.path.endsWith('.dart') ||
        !inPackage(file.path).startsWith('lib/')) {
      continue;
    }
    final CompilationUnit unit = parseString(
      content: source,
      throwIfDiagnostics: false,
    ).unit;
    int lineOf(int offset) => unit.lineInfo.getLocation(offset).lineNumber;
    for (final ClassDeclaration c
        in unit.declarations.whereType<ClassDeclaration>()) {
      final ClassBody body = c.body;
      if (body is! BlockClassBody || !_isWidgetClass(body)) {
        continue;
      }
      for (final MethodDeclaration m
          in body.members.whereType<MethodDeclaration>()) {
        final int line = lineOf(m.name.offset);
        if (m.name.lexeme == 'build' ||
            _overrides(m) ||
            !_returnsWidget(m) ||
            !file.addedLines.contains(line)) {
          continue;
        }
        applies = true;
        final String name = m.name.lexeme;
        // A method given as a function, such as `LayoutBuilder(builder:
        // _buildList)`, is the builder itself, as a function written there:
        // the framework calls it, not a build().
        if (!m.isGetter && _givenAsFunction(body, name)) {
          notes.add(
            '`$name` (${file.path}, line $line) is given as a function: a '
            'builder, not a method that a build() calls',
          );
          continue;
        }
        final int calls = _calls(body, name);
        final String? tree = _tree(m.body);
        if (tree == null && calls < 2) {
          notes.add(
            '`$name` (${file.path}, line $line) returns one widget with no '
            'widget inside it, and is called ${calls == 1 ? 'once' : '$calls times'}',
          );
          continue;
        }
        notes.add(
          '`$name` (${file.path}, line $line) '
          '${tree != null ? 'returns a tree ($tree)' : 'is called $calls times'}',
        );
        findings.add(
          Finding(
            rule: 'P3',
            file: file.path,
            line: line,
            message:
                '`$name` ${tree != null ? 'returns a widget tree (`$tree`)' : 'returns a widget, and is called from $calls places'}, '
                'built again with all the code that calls it. Make it a '
                'widget class (a `StatelessWidget` whose constructor takes '
                'what it needs): Flutter then updates only the parts that '
                'change, and skips it when it is `const`.',
            evidence: file.newLineText[line]?.trim() ?? '',
          ),
        );
      }
    }
  }
  return (
    applies: applies,
    findings: findings,
    reason: applies
        ? 'Checked by the code of the agent: ${notes.join('; ')}.'
        : 'Checked by the code of the agent: the pull request adds no method '
              'that returns a `Widget` in a widget class under `lib/`.',
  );
}

/// Whether the class has a `build(BuildContext ...)` method: a widget, a
/// `State`, a `ConsumerWidget`...
bool _isWidgetClass(BlockClassBody body) =>
    body.members.whereType<MethodDeclaration>().any(
      (MethodDeclaration m) =>
          m.name.lexeme == 'build' &&
          (m.parameters?.parameters.isNotEmpty ?? false) &&
          _returnsWidget(m),
    );

bool _overrides(MethodDeclaration m) =>
    m.metadata.any((Annotation a) => a.name.name == 'override');

/// Whether the declared return type of [m] is a widget: `Widget`,
/// `Widget?`, `PreferredSizeWidget`.
bool _returnsWidget(MethodDeclaration m) => switch (m.returnType) {
  NamedType(:final Token name) => name.lexeme.endsWith('Widget'),
  _ => false,
};

/// How many times the class calls the method [name], or reads it as a
/// getter or a tear-off.
int _calls(BlockClassBody body, String name) => <AstNode>[
  for (final AstNode n in allNodes(body))
    if (n is SimpleIdentifier &&
        n.name == name &&
        n.parent is! MethodDeclaration &&
        !(n.parent is PropertyAccess &&
            (n.parent! as PropertyAccess).target is! ThisExpression) &&
        !(n.parent is PrefixedIdentifier &&
            (n.parent! as PrefixedIdentifier).identifier == n))
      n,
].length;

/// Whether the class gives the method [name] as a function (a tear-off,
/// such as `builder: _buildList`) instead of calling it.
bool _givenAsFunction(BlockClassBody body, String name) => allNodes(body).any(
  (AstNode n) =>
      n is SimpleIdentifier &&
      n.name == name &&
      n.parent is! MethodDeclaration &&
      !(n.parent is MethodInvocation &&
          (n.parent! as MethodInvocation).methodName == n) &&
      !(n.parent is PropertyAccess &&
          (n.parent! as PropertyAccess).target is! ThisExpression) &&
      !(n.parent is PrefixedIdentifier &&
          (n.parent! as PrefixedIdentifier).identifier == n),
);

/// The tree that [body] returns, as `Padding > Row`, or `null` when each
/// widget that it returns holds no other widget.
String? _tree(FunctionBody body) {
  final List<Expression> returned = switch (body) {
    ExpressionFunctionBody(:final Expression expression) => <Expression>[
      expression,
    ],
    BlockFunctionBody(:final Block block) => <Expression>[
      for (final AstNode n in allNodes(block))
        if (n is ReturnStatement &&
            n.expression != null &&
            n.thisOrAncestorOfType<FunctionExpression>() == null)
          n.expression!,
    ],
    _ => const <Expression>[],
  };
  for (final Expression e in returned) {
    for (final Expression w in _branches(e)) {
      if (_inner(w) case final String inner) {
        return '${_name(w)} > $inner';
      }
    }
  }
  return null;
}

/// The widgets that [e] can be: both branches of a `? :`, the cases of a
/// `switch`, `a ?? b`.
List<Expression> _branches(Expression e) => switch (e.unParenthesized) {
  ConditionalExpression(
    :final Expression thenExpression,
    :final Expression elseExpression,
  ) =>
    <Expression>[..._branches(thenExpression), ..._branches(elseExpression)],
  SwitchExpression(:final List<SwitchExpressionCase> cases) => <Expression>[
    for (final SwitchExpressionCase c in cases) ..._branches(c.expression),
  ],
  BinaryExpression(
    :final Token operator,
    :final Expression leftOperand,
    :final Expression rightOperand,
  )
      when operator.lexeme == '??' =>
    <Expression>[..._branches(leftOperand), ..._branches(rightOperand)],
  final Expression x => <Expression>[x],
};

/// The name of the first widget that the widget [e] holds in one of its
/// widget arguments, or `null` when it holds none. A function given to an
/// argument (`builder:`) builds widgets.
String? _inner(Expression e) {
  final ArgumentList? arguments = argumentsOf(e);
  if (_name(e) == null || arguments == null) {
    return null;
  }
  for (final Argument a in arguments.arguments) {
    if (a is! NamedArgument) {
      continue;
    }
    final Expression value = a.argumentExpression.unParenthesized;
    if (value is FunctionExpression &&
        RegExp(r'[bB]uilder$').hasMatch(a.name.lexeme)) {
      return a.name.lexeme;
    }
    if (!_widgetSlots.contains(a.name.lexeme)) {
      continue;
    }
    final List<Expression> held = switch (value) {
      ListLiteral(:final NodeList<CollectionElement> elements) => <Expression>[
        for (final CollectionElement x in elements)
          if (x is Expression) x,
      ],
      _ => _branches(value),
    };
    for (final Expression h in held) {
      if (_name(h) case final String name) {
        return name;
      }
    }
  }
  return null;
}

/// The name of the class that [e] builds, when it is a widget-like name:
/// `Padding` for `Padding(...)`, `ListView` for `ListView.builder(...)`,
/// `Material` for `prefix.Material(...)`.
String? _name(Expression e) {
  final Expression x = e.unParenthesized;
  if (x
      case MethodInvocation(
        target: SimpleIdentifier(:final String name),
        :final SimpleIdentifier methodName,
      )
      when !isTypeName(name) && isTypeName(methodName.name)) {
    return methodName.name;
  }
  return constructionName(x)?.split('.').first;
}
