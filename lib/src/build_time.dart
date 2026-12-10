import 'package:analyzer/dart/ast/ast.dart';

/// The methods that iterate a collection and run their function at once:
/// `items.map((i) => ...)` in a `build()` runs during the build.
const Set<String> iteratingMethods = <String>{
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
enum Runs { duringBuild, later, unknown }

/// When the function [f], written inside a `build()`, runs: during the
/// build (a `builder`, or `items.map(...)`), later (an `on...` callback such
/// as `onPressed`), or the code cannot tell.
Runs runsOf(FunctionExpression f) {
  final AstNode? parent = f.parent;
  if (parent is NamedArgument) {
    final String name = parent.name.lexeme;
    if (RegExp(r'^on[A-Z]').hasMatch(name)) {
      return Runs.later;
    }
    if (name.endsWith('builder') || name.endsWith('Builder')) {
      return Runs.duringBuild;
    }
    return Runs.unknown;
  }
  if (parent is ArgumentList) {
    final AstNode? call = parent.parent;
    if (call is MethodInvocation &&
        iteratingMethods.contains(call.methodName.name)) {
      return Runs.duringBuild;
    }
  }
  return Runs.unknown;
}

/// Whether [m] is the `build(BuildContext ...)` of a widget or a `State`:
/// its first parameter is a `BuildContext`. The `build()` of a Riverpod
/// `Notifier` has none.
bool isWidgetBuild(MethodDeclaration m) {
  if (m.name.lexeme != 'build' || m.isStatic) {
    return false;
  }
  final FormalParameter? first = m.parameters?.parameters.firstOrNull;
  return switch (first?.type) {
    final NamedType t => t.name.lexeme == 'BuildContext',
    _ => false,
  };
}
