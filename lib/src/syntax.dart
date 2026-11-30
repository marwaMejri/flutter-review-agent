import 'package:analyzer/dart/ast/ast.dart';

/// Every node under [node], [node] included, in the order of the code.
List<AstNode> allNodes(AstNode node) {
  final List<AstNode> nodes = <AstNode>[];
  void walk(AstNode n) {
    nodes.add(n);
    for (final Object child in n.childEntities) {
      if (child is AstNode) {
        walk(child);
      }
    }
  }

  walk(node);
  return nodes;
}

/// Whether [name] is the name of a type, such as `Text` or `_Badge`.
bool isTypeName(String name) {
  final String bare = name.replaceFirst(RegExp(r'^_+'), '');
  return bare.isNotEmpty && bare[0].toLowerCase() != bare[0];
}

/// The name of the class that [e] builds, with its named constructor:
/// `ListView` for `ListView(...)` and `const ListView(...)`,
/// `GridView.count` for `GridView.count(...)`, `Text` for `prefix.Text(...)`.
/// Null when [e] builds no object, such as `items.map(...)`.
String? constructionName(Expression e) {
  switch (e) {
    case InstanceCreationExpression():
      final String type = e.constructorName.type.name.lexeme;
      final String? constructor = e.constructorName.name?.name;
      return constructor == null ? type : '$type.$constructor';
    case MethodInvocation(:final Expression? target):
      final String name = e.methodName.name;
      if (target == null) {
        return isTypeName(name) ? name : null;
      }
      if (target is SimpleIdentifier && isTypeName(target.name)) {
        return isTypeName(name) ? name : '${target.name}.$name';
      }
      return null;
    default:
      return null;
  }
}

/// The arguments of a construction or a call.
ArgumentList? argumentsOf(Expression e) => switch (e) {
  InstanceCreationExpression() => e.argumentList,
  MethodInvocation() => e.argumentList,
  _ => null,
};

/// The expression given to the argument [name] of [arguments].
Expression? namedArgument(ArgumentList arguments, String name) {
  for (final Argument argument in arguments.arguments) {
    if (argument is NamedArgument && argument.name.lexeme == name) {
      return argument.argumentExpression;
    }
  }
  return null;
}

/// The expression of the positional argument number [index] of [arguments].
Expression? positionalArgument(ArgumentList arguments, int index) {
  final List<Argument> positional = <Argument>[
    for (final Argument argument in arguments.arguments)
      if (argument is! NamedArgument) argument,
  ];
  return index < positional.length
      ? positional[index].argumentExpression
      : null;
}
