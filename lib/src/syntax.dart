import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:pub_semver/pub_semver.dart';

/// Parses the Dart [code] of a file in the newest language version that
/// reads it with no error.
///
/// A file is written for the language version of its package: the lower
/// bound of `environment: sdk:` in its `pubspec.yaml`, or a `// @dart=`
/// comment. A newer version can take syntax away: since Dart 3.13, where
/// primary constructors came, a parameter that declares no field cannot be
/// `final`, so `void f(final int x)`, right in a package of Dart 3.12, is an
/// error in the latest version. The code is read in the latest version that
/// the analyzer of the agent knows and, when it has an error, in each older
/// version down to the first of the same major version: the first that reads
/// it with no error gives the tree that the analyzer gives in its package.
/// Code that no version reads, such as a syntax newer than the analyzer of
/// the agent, keeps the errors of the latest version (see [dartSyntaxError]).
ParseStringResult parseDart(String code) {
  final ParseStringResult latest = parseString(
    content: code,
    throwIfDiagnostics: false,
  );
  if (latest.errors.isEmpty) {
    return latest;
  }
  final Version top = latest.unit.languageVersion.package;
  for (int minor = top.minor - 1; minor >= 0; minor--) {
    final ParseStringResult older = parseString(
      content: code,
      featureSet: FeatureSet.fromEnableFlags2(
        sdkLanguageVersion: Version(top.major, minor, 0),
        flags: const <String>[],
      ),
      throwIfDiagnostics: false,
    );
    if (older.errors.isEmpty) {
      return older;
    }
  }
  return latest;
}

/// The latest language version that the analyzer of the agent knows, such
/// as `3.15.0`.
final Version latestDartLanguage = parseString(content: '')
    .unit
    .languageVersion
    .package;

/// The first error of the Dart [code] in every language version that the
/// analyzer of the agent knows, such as `line 12: Expected an identifier.`
/// Null when a version reads it (see [parseDart]).
String? dartSyntaxError(String code) {
  final ParseStringResult result = parseDart(code);
  if (result.errors.isEmpty) {
    return null;
  }
  final int line = result.lineInfo
      .getLocation(result.errors.first.offset)
      .lineNumber;
  return 'line $line: ${result.errors.first.message}';
}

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
