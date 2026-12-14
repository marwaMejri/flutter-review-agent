import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'changes.dart';
import 'diff.dart';
import 'findings.dart';
import 'packages.dart';
import 'prompt.dart';
import 'syntax.dart';

/// A behavior that a pull request adds under `lib/`, that a test can check
/// (T3): its file, its line, what it is, and the code of the line.
typedef Behavior = ({String file, int line, String kind, String code});

/// What a [Behavior] is, in a remark.
const Map<String, String> behaviorKinds = <String, String>{
  'condition': 'a condition',
  'switch': 'a case of a `switch`',
  'loop': 'a loop',
  'action': 'an action, run on an event',
  'state': 'a change of state',
  'method': 'a new method',
  'getter': 'a new getter',
  'changedMethod': 'a change to a method',
  'changedGetter': 'a change to a getter',
  'computation': 'a changed computation',
};

/// The methods that only describe the data of a class, as `==`,
/// `hashCode`, `copyWith` or `toJson`, or compare an old object with the new
/// one, as `shouldRepaint`: their code is not a behavior of the app that a
/// test checks.
const Set<String> _describeData = <String>{
  '==',
  'hashCode',
  'props',
  'copyWith',
  'toString',
  'toJson',
  'fromJson',
  'debugFillProperties',
  // They only compare the old object with the new one, as `==` does.
  'updateShouldNotify',
  'shouldRepaint',
  'shouldRebuild',
  'shouldReclip',
};

/// The methods of the life of a widget or of a `State`: a new one is
/// wiring, not a behavior; a condition or an action in it is one.
const Set<String> _lifecycle = <String>{
  'build',
  'createState',
  'createElement',
  'initState',
  'dispose',
  'didUpdateWidget',
  'didChangeDependencies',
  'deactivate',
  'activate',
  'reassemble',
  'paint',
};

/// The behaviors that [files] add under `lib/`, read with the Dart
/// analyzer in the added lines (not the lines that are only re-indented):
///
/// - a condition: the condition of an `if` or a `while`, a `? :`, a `??`, a
///   comparison (`==`, `<`, `is`, `compareTo`...), `&&`, `||` or `!`, also
///   in the argument of a widget (`visible: count > 0`) or in a sort; not a
///   choice of style for an argument, between numbers, constants of a class
///   or values of the theme (`elevation: isIOS ? 0 : 1`,
///   `color: widget.color ?? Colors.grey`), nor a look chosen by the
///   brightness of the theme alone (`isDark ? dark : light`);
/// - a `switch`, or a case of one;
/// - a `for`, `while` or `do` statement (not a `for` in a list of widgets,
///   which only builds them: rule P5);
/// - an action: a function given to an argument named `on...`
///   (`onPressed:`), or an added statement in one; not an empty function,
///   a function that the widget is given and only passes on
///   (`onPressed: onTap`, `onTap: widget.onTap`), nor a function that only
///   closes the screen with no value (`() => Navigator.of(context).pop()`);
/// - a change of state: `setState`, `notifyListeners`, `emit`;
/// - a new public method, function or getter with a body, that does more
///   than give the result of one call (`=> _remote.fetch(id)`) or a value
///   (`=> _items`, `=> true`), and does not return a widget; a method that
///   the file had before, with other parameters, is a changed method;
/// - a changed computation: an added line with an arithmetic operator that
///   replaces removed lines with one, such as `a + b` changed to `a * b`.
///
/// Not a behavior: a constant, an import or an export, a `copyWith` by
/// another name, a method that only sets a value, `if (!mounted) return;`,
/// an entry of literal value added to a `switch` that is already there, a
/// widget that only
/// shows a value, a widget wrapped in another one, a new `initState` or
/// `dispose` (a condition or an action in it is a behavior), the methods
/// that describe data (`==`,
/// `copyWith`, `toJson`), a generated file, and code that the pull request
/// moves: the same line, spaces aside, removed in a file of the pull
/// request.
List<Behavior> addedBehaviors({
  required List<DiffFile> files,
  required List<DiffFile> deleted,
  required Map<String, String> sources,
}) {
  final Set<String> removed = <String>{
    for (final DiffFile f in files)
      for (final List<String> lines in f.removedBefore.values)
        for (final String line in lines) _normalized(line),
    for (final DiffFile f in deleted)
      for (final String line in deletedSource(f).split('\n')) _normalized(line),
  }..remove('');
  final List<Behavior> behaviors = <Behavior>[];
  for (final DiffFile file in files) {
    final String? source = sources[file.path];
    if (file.deleted ||
        source == null ||
        !file.path.endsWith('.dart') ||
        isTestFile(file.path) ||
        !inPackage(file.path).startsWith('lib/') ||
        isGeneratedFile(file.path, source)) {
      continue;
    }
    final result = parseString(content: source, throwIfDiagnostics: false);
    int lineOf(int offset) => result.lineInfo.getLocation(offset).lineNumber;
    final Map<int, String> found = <int, String>{};
    result.unit.accept(
      _Finder(lineOf, file.addedLines, _replacesComputation(file), (
        int line,
        String kind,
      ) {
        final String code = file.newLineText[line] ?? '';
        if (!found.containsKey(line) && !removed.contains(_normalized(code))) {
          // A method that the file had before, with other parameters, is
          // changed, not new.
          found[line] = switch (kind) {
            'method' when _hadBefore(file, code) => 'changedMethod',
            'getter' when _hadBefore(file, code) => 'changedGetter',
            _ => kind,
          };
        }
      }),
    );
    for (final int line in found.keys.toList()..sort()) {
      behaviors.add((
        file: file.path,
        line: line,
        kind: found[line]!,
        code: (file.newLineText[line] ?? '').trim(),
      ));
    }
  }
  return behaviors;
}

/// Whether the removed lines of [file] declare the method or the getter
/// that the added line [code] declares: `castVideo(String video, String
/// referer)` before `castVideo(String video, {required String title})`.
bool _hadBefore(DiffFile file, String code) {
  final RegExpMatch? m = RegExp(
    r'(?:\bget\s+)?([A-Za-z_]\w*)\s*(?:<[^>]*>)?\s*(?:\(|=>|\{)',
  ).firstMatch(code.replaceFirst(RegExp(r'^\s*(?:static\s+)?'), ''));
  final String? name = m?.group(1);
  if (name == null) {
    return false;
  }
  final RegExp declaration = RegExp(
    '(?:\\bget\\s+|[\\w>?\\]]\\s+)${RegExp.escape(name)}\\s*(?:<[^>]*>)?\\s*(?:\\(|=>|\\{)',
  );
  return file.removedBefore.values.any(
    (List<String> lines) => lines.any(declaration.hasMatch),
  );
}

/// Whether [path], with its code [source], is made by a tool: Dart code
/// generated from another file (`*.g.dart`, `*.freezed.dart`...), the
/// localizations, or a file that says it is generated.
bool isGeneratedFile(String path, String source) =>
    RegExp(r'\.(g|freezed|gr|mocks|config|pb|pbenum|pbjson|pbserver)\.dart$')
        .hasMatch(path) ||
    path.contains('/l10n/') ||
    path.contains('/generated/') ||
    source.trimLeft().startsWith('// GENERATED') ||
    source.contains('// GENERATED CODE - DO NOT MODIFY') ||
    _generatedHeader(source);

/// Whether the comment at the top of [source] says that a tool wrote the
/// file and that it is not edited by hand: `// AUTO GENERATED FILE, DO NOT
/// EDIT.` (ffigen), `// Autogenerated by jnigen. DO NOT EDIT!`,
/// `// GENERATED BY drift_dev, DO NOT MODIFY.`
bool _generatedHeader(String source) {
  final String header = source
      .split('\n')
      .take(10)
      .takeWhile(
        (String l) => l.trim().isEmpty || l.trimLeft().startsWith('//'),
      )
      .join('\n')
      .toLowerCase();
  return RegExp(r'auto-?\s?generated|generated (by|from|file|code)')
          .hasMatch(header) &&
      RegExp(r'do not (edit|modify)').hasMatch(header);
}

String _normalized(String line) =>
    line.replaceAll(RegExp(r'\s+'), '').replaceAll(RegExp(r',$'), '');

/// The expression that [body] gives, when it is all the body:
/// `=> e`, `{ return e; }` or `{ e; }`.
Expression? _onlyExpression(FunctionBody body) => switch (body) {
  ExpressionFunctionBody(:final Expression expression) => expression,
  BlockFunctionBody(block: Block(:final List<Statement> statements))
      when statements.length == 1 =>
    switch (statements.single) {
      ReturnStatement(:final Expression? expression) => expression,
      ExpressionStatement(:final Expression expression) => expression,
      _ => null,
    },
  _ => null,
};

/// Whether [body] only gives a value, with no computation: a name, a field
/// (`_items`, `this.items`, `_settings.theme`), `this`, or a number, a text
/// with no `$`, `true`, `false` or `null`.
bool _givesValue(FunctionBody body) => switch (_onlyExpression(body)) {
  final Expression e => _isValue(e),
  null => false,
};

bool _isValue(Expression e) => switch (e) {
  Identifier() || ThisExpression() => true,
  // A text made of values only: `'assets/reactions/$type.svg'`.
  StringInterpolation(:final NodeList<InterpolationElement> elements) =>
    elements.every(
      (InterpolationElement x) =>
          x is! InterpolationExpression || _isValue(x.expression),
    ),
  PropertyAccess(:final Expression? target) =>
    target != null && _isValue(target),
  BooleanLiteral() || IntegerLiteral() || DoubleLiteral() => true,
  NullLiteral() || SimpleStringLiteral() => true,
  _ => false,
};

/// Whether [body] only gives the result of one call, whose arguments are
/// names, values or such calls: `=> _remote.fetch(id)`,
/// `{ return _repository.save(Release(id: id)); }`. No condition, no
/// operator, no function.
bool _givesOneCall(FunctionBody body) {
  Expression? e = _onlyExpression(body);
  if (e is AwaitExpression) {
    e = e.expression;
  }
  bool simple(Expression x) => switch (x) {
    SimpleIdentifier() || PrefixedIdentifier() || Literal() => true,
    ThisExpression() => true,
    PropertyAccess(:final Expression? target) =>
      target == null || simple(target),
    MethodInvocation(
      :final Expression? realTarget,
      :final ArgumentList argumentList,
    ) =>
      (realTarget == null || simple(realTarget)) &&
          argumentList.arguments.every(
            (Argument a) => simple(a.argumentExpression),
          ),
    InstanceCreationExpression(:final ArgumentList argumentList) =>
      argumentList.arguments.every(
        (Argument a) => simple(a.argumentExpression),
      ),
    _ => false,
  };
  return (e is MethodInvocation || e is InstanceCreationExpression) &&
      simple(e!);
}

/// Whether the added line `line` of [file] replaces removed lines with an
/// arithmetic operator: `a + b` changed to `a * b`.
bool Function(int line) _replacesComputation(DiffFile file) => (int line) {
  // The removed lines are kept before the first added line of the run.
  int start = line;
  while (file.addedLines.contains(start - 1)) {
    start--;
  }
  return (file.removedBefore[start] ?? const <String>[]).any(
    RegExp(r'\s(\+|-|\*|/|~/|%)\s').hasMatch,
  );
};

class _Finder extends RecursiveAstVisitor<void> {
  _Finder(this.lineOf, this.added, this.replacesComputation, this.on);

  final int Function(int offset) lineOf;
  final Set<int> added;
  final bool Function(int line) replacesComputation;
  final void Function(int line, String kind) on;

  /// The first added line of [node], if any.
  int? _addedLine(AstNode node) {
    final int last = lineOf(node.end);
    for (int line = lineOf(node.offset); line <= last; line++) {
      if (added.contains(line)) {
        return line;
      }
    }
    return null;
  }

  void _onLine(AstNode node, String kind) => _onOffset(node.offset, kind);

  void _onOffset(int offset, String kind) {
    final int line = lineOf(offset);
    if (added.contains(line)) {
      on(line, kind);
    }
  }

  void _condition(Expression condition) {
    if (_addedLine(condition) case final int line) {
      on(line, 'condition');
    }
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final String name = node.name.lexeme;
    if (_describeData.contains(name) || node.isSetter || _copiesItself(node)) {
      return;
    }
    if (!_lifecycle.contains(name)) {
      _declaration(
        node.name,
        node.body,
        node.returnType,
        getter: node.isGetter,
      );
    }
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.isSetter) {
      return;
    }
    if (node.parent is CompilationUnit) {
      _declaration(
        node.name,
        node.functionExpression.body,
        node.returnType,
        getter: node.isGetter,
      );
    }
    super.visitFunctionDeclaration(node);
  }

  void _declaration(
    Token name,
    FunctionBody body,
    TypeAnnotation? returnType, {
    required bool getter,
  }) {
    if (name.lexeme.startsWith('_') ||
        body is EmptyFunctionBody ||
        body is NativeFunctionBody ||
        !added.contains(lineOf(name.offset))) {
      return;
    }
    // A new name or new parameters for a body that the pull request does
    // not change: a rename, not a new behavior.
    if (body is BlockFunctionBody &&
        !body.block.statements.any((Statement s) => _addedLine(s) != null)) {
      return;
    }
    final String type = switch (returnType) {
      NamedType(:final Token name) => name.lexeme,
      _ => '',
    };
    if (type.endsWith('Widget')) {
      return;
    }
    // A getter or a method that only gives a value (`=> _items`, `=> this`,
    // `=> true`), or the result of one call: they pass on a behavior that
    // has its own code, or have none.
    if (_givesValue(body) || _givesOneCall(body) || _onlyAssigns(body)) {
      return;
    }
    on(lineOf(name.offset), getter ? 'getter' : 'method');
  }

  @override
  void visitIfStatement(IfStatement node) {
    // `if (!mounted) return;`: the guard that Flutter asks for after an
    // `await`, not a behavior.
    if (_onlyMounted(node.expression)) {
      node.thenStatement.accept(this);
      node.elseStatement?.accept(this);
      return;
    }
    _condition(node.expression);
    super.visitIfStatement(node);
  }

  @override
  void visitIfElement(IfElement node) {
    _condition(node.expression);
    super.visitIfElement(node);
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    _onLine(node, 'loop');
    _condition(node.condition);
    super.visitWhileStatement(node);
  }

  @override
  void visitDoStatement(DoStatement node) {
    _onLine(node, 'loop');
    super.visitDoStatement(node);
  }

  @override
  void visitForStatement(ForStatement node) {
    _onLine(node, 'loop');
    super.visitForStatement(node);
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    // A choice of style for an argument: `elevation: isIOS ? 0 : 1`.
    if (_argumentOf(node) case final String argument
        when _styleValue(node.thenExpression, argument) &&
            _styleValue(node.elseExpression, argument)) {
      return;
    }
    // A look chosen by the brightness of the theme:
    // `Theme.of(context).brightness == Brightness.dark ? dark : light`.
    if (_readsOnlyBrightness(node.condition)) {
      return;
    }
    if (_onlyMounted(node.condition)) {
      node.thenExpression.accept(this);
      node.elseExpression.accept(this);
      return;
    }
    // The condition, or the `?` of a condition that is already there.
    if (_addedLine(node.condition) case final int line) {
      on(line, 'condition');
    } else {
      _onOffset(node.question.offset, 'condition');
    }
    super.visitConditionalExpression(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    // A default style for an argument: `color: widget.color ?? Colors.grey`.
    if (node.operator.lexeme == '??') {
      if (_argumentOf(node) case final String argument
          when _styleValue(node.rightOperand, argument)) {
        return;
      }
    }
    const Set<String> conditions = <String>{
      '==',
      '!=',
      '<',
      '>',
      '<=',
      '>=',
      '&&',
      '||',
      '??',
    };
    final String operator = node.operator.lexeme;
    if (conditions.contains(operator) && _readsOnlyBrightness(node)) {
      return;
    }
    if (conditions.contains(operator)) {
      _onOffset(node.operator.offset, 'condition');
    } else if (const <String>{
      '+',
      '-',
      '*',
      '/',
      '~/',
      '%',
    }.contains(operator)) {
      // A computation that the pull request changes; a new one in a new
      // method is part of that method.
      final int line = lineOf(node.operator.offset);
      if (added.contains(line) && replacesComputation(line)) {
        on(line, 'computation');
      }
    }
    super.visitBinaryExpression(node);
  }

  @override
  void visitIsExpression(IsExpression node) {
    _onOffset(node.isOperator.offset, 'condition');
    super.visitIsExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    if (node.operator.lexeme == '!') {
      _onLine(node, 'condition');
    }
    super.visitPrefixExpression(node);
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    _onLine(node, 'switch');
    for (final SwitchMember member in node.members) {
      _onLine(member, 'switch');
    }
    super.visitSwitchStatement(node);
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    _onLine(node, 'switch');
    // An entry that gives a literal, added to a `switch` that is already
    // there, is data (`'ko' => '한국어'` in a table of languages). In a new
    // `switch`, each case is a decision (`0 => 'none', _ => 'some'`).
    final bool table = !added.contains(lineOf(node.offset));
    for (final SwitchExpressionCase c in node.cases) {
      if (!(table && _isLiteral(c.expression))) {
        _onLine(c, 'switch');
      }
    }
    super.visitSwitchExpression(node);
  }

  @override
  void visitNamedArgument(NamedArgument node) {
    if (RegExp(r'^on[A-Z]').hasMatch(node.name.lexeme)) {
      final int line = lineOf(node.offset);
      final Expression value = node.argumentExpression;
      if (added.contains(line) && !_noAction(value, node.name.lexeme)) {
        on(line, 'action');
      } else if (value is FunctionExpression) {
        // A statement added in an action that is already there.
        value.body.accept(_Statements(lineOf, added, on));
      }
    }
    super.visitNamedArgument(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    // A comparison written with `Comparable.compareTo`, as in a sort.
    if (node.methodName.name == 'compareTo') {
      _onLine(node.methodName, 'condition');
    }
    if (const <String>{
      'setState',
      'notifyListeners',
      'emit',
    }.contains(node.methodName.name)) {
      _onLine(node.methodName, 'state');
    }
    super.visitMethodInvocation(node);
  }
}

/// Whether [value], given to the argument [argument] (`onPressed`), runs
/// nothing of its own: `null`, a function with an empty body (`(_) {}`), or
/// a function that the widget is given and only passes on: a field of its
/// class or a parameter (`onPressed: onTap`, `onTap: widget.onTap`).
bool _noAction(Expression value, String argument) => switch (value) {
  NullLiteral() => true,
  FunctionExpression(
    body: BlockFunctionBody(block: Block(:final List<Statement> statements)),
  )
      when statements.isEmpty =>
    true,
  FunctionExpression(:final FunctionBody body) => _onlyCloses(body),
  SimpleIdentifier(:final String name) =>
    name == argument || _givenNames(value).contains(name),
  PrefixedIdentifier(
    :final SimpleIdentifier prefix,
    :final SimpleIdentifier identifier,
  ) =>
    prefix.name == 'widget' || identifier.name == argument,
  PropertyAccess(:final Expression? target) => target is ThisExpression,
  _ => false,
};

/// The names that read the brightness of the theme, and nothing else:
/// `Theme.of(context).brightness == Brightness.dark`,
/// `MediaQuery.platformBrightnessOf(context) == .dark`.
const Set<String> _brightnessNames = <String>{
  'Theme',
  'CupertinoTheme',
  'MediaQuery',
  'of',
  'context',
  'brightness',
  'platformBrightness',
  'platformBrightnessOf',
  'colorScheme',
  'Brightness',
  'dark',
  'light',
};

/// Whether [e] is a literal value: a text with no `\$`, a number, `true`,
/// `false` or `null`.
bool _isLiteral(Expression e) => switch (e.unParenthesized) {
  SimpleStringLiteral() || IntegerLiteral() || DoubleLiteral() => true,
  BooleanLiteral() || NullLiteral() => true,
  AdjacentStrings(:final List<StringLiteral> strings) => strings.every(
    (StringLiteral s) => s is SimpleStringLiteral,
  ),
  _ => false,
};

/// Whether [e] only reads whether the widget is still on screen: `mounted`,
/// `!mounted`, `context.mounted`, `!context.mounted`.
bool _onlyMounted(Expression e) => switch (e.unParenthesized) {
  SimpleIdentifier(name: 'mounted') => true,
  PrefixedIdentifier(identifier: SimpleIdentifier(name: 'mounted')) => true,
  PropertyAccess(propertyName: SimpleIdentifier(name: 'mounted')) => true,
  PrefixExpression(:final Token operator, :final Expression operand)
      when operator.lexeme == '!' =>
    _onlyMounted(operand),
  _ => false,
};

/// Whether [m] is a `copyWith` by another name: it gives a new object of
/// its own class whose arguments are its parameters or its fields
/// (`ThemeModel(mode: mode ?? this.mode, ...)`).
bool _copiesItself(MethodDeclaration m) {
  final ClassDeclaration? c = m.thisOrAncestorOfType<ClassDeclaration>();
  final Expression? e = _onlyExpression(m.body);
  final ArgumentList? arguments = e == null ? null : argumentsOf(e);
  if (c == null || e == null || arguments == null) {
    return false;
  }
  final String? built = constructionName(e)?.split('.').first;
  bool copied(Expression x) => switch (x.unParenthesized) {
    SimpleIdentifier() => true,
    PropertyAccess(target: ThisExpression()) => true,
    BinaryExpression(
      :final Token operator,
      :final Expression leftOperand,
      :final Expression rightOperand,
    )
        when operator.lexeme == '??' =>
      copied(leftOperand) && copied(rightOperand),
    _ => false,
  };
  return built == c.namePart.typeName.lexeme &&
      arguments.arguments.isNotEmpty &&
      arguments.arguments.every((Argument a) => copied(a.argumentExpression)) &&
      arguments.arguments.any(
        (Argument a) => switch (a.argumentExpression.unParenthesized) {
          BinaryExpression(:final Token operator) => operator.lexeme == '??',
          _ => false,
        },
      );
}

/// Whether [body] only sets a value: `=> _limit = value`,
/// `=> state = state.copyWith(limit: value)`.
bool _onlyAssigns(FunctionBody body) {
  // `{ _view = view; _rect = rect; }`: each statement sets a value.
  if (body
      case BlockFunctionBody(block: Block(:final List<Statement> statements))
      when statements.length > 1) {
    return statements.every(
      (Statement st) => switch (st) {
        ExpressionStatement(
          expression: AssignmentExpression(
            :final Token operator,
            :final Expression rightHandSide,
          ),
        ) =>
          operator.lexeme == '=' && _isValue(rightHandSide.unParenthesized),
        _ => false,
      },
    );
  }
  final Expression? e = _onlyExpression(body);
  if (e is! AssignmentExpression || e.operator.lexeme != '=') {
    return false;
  }
  final Expression value = e.rightHandSide.unParenthesized;
  if (_isValue(value)) {
    return true;
  }
  return value is MethodInvocation &&
      value.methodName.name == 'copyWith' &&
      (value.realTarget == null || _isValue(value.realTarget!)) &&
      value.argumentList.arguments.every(
        (Argument a) => _isValue(a.argumentExpression),
      );
}

/// The names that read the brightness itself.
const Set<String> _brightness = <String>{
  'brightness',
  'platformBrightness',
  'platformBrightnessOf',
};

/// Whether [e] reads the brightness of the theme and nothing else: the
/// names of [_brightnessNames], or variables of the function computed from
/// them (`final bool isDark = theme.brightness == Brightness.dark;`).
bool _readsOnlyBrightness(Expression e) {
  bool brightness = false;
  for (final SimpleIdentifier n in allNodes(e).whereType<SimpleIdentifier>()) {
    if (_brightness.contains(n.name)) {
      brightness = true;
    } else if (!_brightnessNames.contains(n.name)) {
      switch (_themeVariable(n)) {
        case null:
          return false;
        case final bool readsBrightness:
          brightness = brightness || readsBrightness;
      }
    }
  }
  return brightness;
}

/// For a variable of its function whose value reads only the theme
/// (`final ThemeData theme = Theme.of(context);`), whether that value reads
/// the brightness; `null` for any other name.
bool? _themeVariable(SimpleIdentifier name, [int depth = 0]) {
  for (AstNode? n = name.parent; n != null; n = n.parent) {
    if (n is! Block) {
      continue;
    }
    for (final VariableDeclarationStatement s
        in n.statements.whereType<VariableDeclarationStatement>()) {
      for (final VariableDeclaration v in s.variables.variables) {
        final Expression? value = v.initializer;
        if (v.name.lexeme != name.name || value == null) {
          continue;
        }
        // Its value may read another such variable:
        // `final bool isDark = theme.brightness == Brightness.dark;`.
        bool readsBrightness = false;
        for (final SimpleIdentifier i in allNodes(
          value,
        ).whereType<SimpleIdentifier>()) {
          if (_brightness.contains(i.name)) {
            readsBrightness = true;
          } else if (!_brightnessNames.contains(i.name)) {
            if (depth > 3) {
              return null;
            }
            switch (_themeVariable(i, depth + 1)) {
              case null:
                return null;
              case final bool b:
                readsBrightness = readsBrightness || b;
            }
          }
        }
        return readsBrightness;
      }
    }
  }
  return null;
}

/// Whether [body] only closes the screen or the dialog, with no value:
/// `Navigator.of(context).pop()`, `Navigator.pop(context)`, `context.pop()`.
/// Closing is the work of the navigator, not a behavior of the app; closing
/// with a value (`context.pop(choice)`) gives a result, and is one.
bool _onlyCloses(FunctionBody body) {
  final Expression? e = _onlyExpression(body);
  return e is MethodInvocation &&
      (e.methodName.name == 'pop' || e.methodName.name == 'maybePop') &&
      e.argumentList.arguments.every(
        (Argument a) => switch (a.argumentExpression) {
          SimpleIdentifier(name: 'context') => true,
          _ => false,
        },
      );
}

/// The names given to the code around [node]: the fields of its class and
/// the parameters of its functions.
Set<String> _givenNames(AstNode node) {
  final Set<String> names = <String>{};
  void addAll(FormalParameterList? list) {
    for (final FormalParameter p in list?.parameters ?? <FormalParameter>[]) {
      if (p.name case final Token name) {
        names.add(name.lexeme);
      }
    }
  }

  for (AstNode? n = node.parent; n != null; n = n.parent) {
    switch (n) {
      case FunctionExpression(:final FormalParameterList? parameters):
        addAll(parameters);
      case MethodDeclaration(:final FormalParameterList? parameters):
        addAll(parameters);
      case ClassDeclaration(:final ClassBody body) when body is BlockClassBody:
        for (final ClassMember m in body.members) {
          if (m is FieldDeclaration) {
            for (final VariableDeclaration v in m.fields.variables) {
              names.add(v.name.lexeme);
            }
          }
        }
    }
  }
  return names;
}

/// The name of the argument that [e] is the value of, as `color` in
/// `color: a ? b : c`, or `null` when [e] is not the value of a named
/// argument.
String? _argumentOf(Expression e) {
  AstNode node = e;
  while (node.parent is ParenthesizedExpression) {
    node = node.parent!;
  }
  return switch (node.parent) {
    NamedArgument(:final Token name) => name.lexeme,
    _ => null,
  };
}

/// The classes of Flutter whose constants only choose a look: a color, an
/// icon, a font, an alignment, a space, a curve.
const Set<String> _styleClasses = {
  'Colors',
  'CupertinoColors',
  'Icons',
  'CupertinoIcons',
  'FontWeight',
  'FontStyle',
  'TextAlign',
  'TextOverflow',
  'TextDecoration',
  'TextBaseline',
  'Alignment',
  'AlignmentDirectional',
  'MainAxisAlignment',
  'CrossAxisAlignment',
  'MainAxisSize',
  'WrapAlignment',
  'VerticalDirection',
  'BoxFit',
  'BoxShape',
  'BorderStyle',
  'BlendMode',
  'Clip',
  'Curves',
  'EdgeInsets',
  'EdgeInsetsDirectional',
  'BorderRadius',
  'Radius',
  'StackFit',
  'FlexFit',
};

/// The classes of Flutter that give the values of the theme.
const Set<String> _themeClasses = {
  'Theme',
  'CupertinoTheme',
  'ColorScheme',
  'TextTheme',
  'IconTheme',
  'DefaultTextStyle',
};

/// The arguments of Flutter widgets whose number only sets a look: a size, a
/// space, a shadow, a transparency.
const Set<String> _styleArguments = {
  'elevation',
  'opacity',
  'width',
  'height',
  'size',
  'iconSize',
  'fontSize',
  'radius',
  'spacing',
  'runSpacing',
  'mainAxisSpacing',
  'crossAxisSpacing',
  'strokeWidth',
  'thickness',
  'indent',
  'endIndent',
  'letterSpacing',
  'wordSpacing',
  'blurRadius',
  'spreadRadius',
  'scrolledUnderElevation',
  'maxLines',
};

/// Whether [e], given to the argument [argument], is a value of style: a
/// constant of a class of style (`Colors.grey`, `FontWeight.bold`,
/// `EdgeInsets.zero`), a value read from the theme
/// (`Theme.of(context).colorScheme.primary`), `null`, or a number given to
/// an argument of style (`elevation:`, `fontSize:`). Not a text, a widget, a
/// function, a variable, or a constant of an other class, such as an `enum`
/// of the app, which can choose what the app does.
bool _styleValue(Expression e, String argument) => switch (e) {
  NullLiteral() => true,
  IntegerLiteral() || DoubleLiteral() => _styleArguments.contains(argument),
  PrefixExpression(:final Expression operand, :final Token operator)
      when operator.lexeme == '-' =>
    _styleValue(operand, argument),
  ParenthesizedExpression(:final Expression expression) => _styleValue(
    expression,
    argument,
  ),
  PrefixedIdentifier(:final SimpleIdentifier prefix) => _styleClasses.contains(
    prefix.name,
  ),
  PropertyAccess(:final Expression? target) =>
    target != null && _readsTheme(target),
  _ => false,
};

/// A chain of reads that starts from a class of the theme, as
/// `Theme.of(context)` or `Theme.of(context).colorScheme`.
bool _readsTheme(Expression e) => switch (e) {
  SimpleIdentifier(:final String name) => _themeClasses.contains(name),
  PrefixedIdentifier(:final SimpleIdentifier prefix) => _themeClasses.contains(
    prefix.name,
  ),
  PropertyAccess(:final Expression? target) =>
    target != null && _readsTheme(target),
  MethodInvocation(
    :final Expression? target,
    :final ArgumentList argumentList,
  ) =>
    target != null &&
        _readsTheme(target) &&
        argumentList.arguments.every(
          (Argument a) => a.argumentExpression is SimpleIdentifier,
        ),
  _ => false,
};

/// The added statements of the body of an action.
class _Statements extends RecursiveAstVisitor<void> {
  _Statements(this.lineOf, this.added, this.on);

  final int Function(int offset) lineOf;
  final Set<int> added;
  final void Function(int line, String kind) on;

  @override
  void visitExpressionStatement(ExpressionStatement node) {
    final int line = lineOf(node.offset);
    if (added.contains(line)) {
      on(line, 'action');
    }
    super.visitExpressionStatement(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}

/// T3 decided by the code: the behaviors that the pull request adds (see
/// [addedBehaviors]). None: T3 does not apply. Some, and no test file of
/// the pull request has an added check (`expect`, `verify`): no test of
/// the pull request can check them, and the remark goes on one: a new
/// method, an action or a case first, then a condition.
/// Some, and a test has an added check: whether the checks test the
/// behaviors is a judgment, left to the model, on the lines of the
/// behaviors only.
({
  bool applies,
  List<Finding> findings,
  String reason,
  Map<String, Set<int>> undecided,
})
untestedBehaviors({
  required List<DiffFile> files,
  required List<DiffFile> deleted,
  required Map<String, String> sources,
}) {
  final List<Behavior> behaviors = addedBehaviors(
    files: files,
    deleted: deleted,
    sources: sources,
  );
  if (behaviors.isEmpty) {
    return (
      applies: false,
      findings: const <Finding>[],
      reason:
          'Checked by the code of the agent: no added line under lib/ adds '
          'a behavior (moved code, generated files and wiring left out).',
      undecided: const <String, Set<int>>{},
    );
  }
  final List<String> checks = addedExpects(files);
  String described(Behavior b) =>
      '${behaviorKinds[b.kind]} at ${b.file}, line ${b.line} (`${b.code}`)';
  if (checks.isNotEmpty) {
    return (
      applies: true,
      findings: const <Finding>[],
      reason:
          'Checked by the code of the agent: ${behaviors.length} added '
          'behavior(s), the first ${described(behaviors.first)}; the tests of '
          'the pull request have ${checks.length} added check(s): whether '
          'they test the behaviors is left to the model.',
      undecided: <String, Set<int>>{
        for (final String path in <String>{
          for (final Behavior b in behaviors) b.file,
        })
          path: <int>{
            for (final Behavior b in behaviors)
              if (b.file == path) b.line,
          },
      },
    );
  }
  // The remark goes on the behavior that says the most: a new method, an
  // action, a case of a switch, before a condition, a loop or a change of
  // state; then on the first one.
  // A method that the pull request changes says as much as a new one.
  const Map<String, int> order = <String, int>{
    'method': 0,
    'changedMethod': 0,
    'getter': 1,
    'changedGetter': 1,
    'action': 2,
    'switch': 3,
    'condition': 4,
    'computation': 5,
    'loop': 6,
    'state': 7,
  };
  final Behavior first = behaviors.reduce(
    (Behavior a, Behavior b) => order[b.kind]! < order[a.kind]! ? b : a,
  );
  final DiffFile file = files.firstWhere((DiffFile f) => f.path == first.file);
  final String others = behaviors.length == 1
      ? ''
      : ' The pull request adds ${behaviors.length - 1} other '
            'behavior${behaviors.length == 2 ? '' : 's'} under `lib/`.';
  return (
    applies: true,
    findings: <Finding>[
      Finding(
        rule: 'T3',
        file: first.file,
        line: first.line,
        message:
            'This adds ${behaviorKinds[first.kind]} (`${first.code}`), and no '
            'test of this pull request checks it: no test file has an added '
            'check (`expect`, `verify`).$others Add a test whose check fails '
            'without this code.',
        evidence: file.newLineText[first.line]?.trim() ?? '',
      ),
    ],
    reason:
        'Checked by the code of the agent: ${behaviors.length} added '
        'behavior(s), among them ${described(first)}; no test file of the pull '
        'request has an added check.',
    undecided: const <String, Set<int>>{},
  );
}
