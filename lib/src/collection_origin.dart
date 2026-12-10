import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'expression_types.dart';
import 'type_lookup.dart';

/// The methods of `Iterable` whose result has at most the elements of the
/// collection they are called on, as the SDK documents them: a collection
/// written in the code stays one.
const Set<String> _keepsElements = <String>{
  'where',
  'whereType',
  'map',
  'toList',
  'toSet',
  'take',
  'skip',
  'takeWhile',
  'skipWhile',
  'cast',
};

/// The constructors of `List`, `Set` and `Map` that copy a collection:
/// `List.of(x)` has the elements of `x`.
const Set<String> _copies = <String>{'of', 'from', 'unmodifiable'};

/// Where the elements of a collection come from: written in the code (a
/// list written in the code, the `values` of an enum, or a collection made
/// from them), or data (a parameter, a field of the widget, the state, the
/// result of a call that the code does not read). A collection written in
/// the code has the size that the code gives it: it does not grow with the
/// data of the app.
class CollectionOrigins {
  CollectionOrigins(this.types);

  final TypeIndex types;
  final Map<String, ExpressionTypes> _files = <String, ExpressionTypes>{};

  /// Whether the elements of [e], in the file at [location], are written in
  /// the code. False when the code cannot tell.
  bool writtenInCode(Expression e, String location) =>
      _written(e, location, 0, <AstNode>{});

  ExpressionTypes _scope(AstNode node, String location) {
    final CompilationUnit unit = node.root as CompilationUnit;
    final ExpressionTypes? known = _files[location];
    if (known != null && known.unit == unit) {
      return known;
    }
    return _files[location] = ExpressionTypes(
      types: types,
      location: location,
      unit: unit,
    );
  }

  bool _written(Expression e, String location, int depth, Set<AstNode> seen) {
    if (depth > 8) {
      return false;
    }
    bool written(Expression x) => _written(x, location, depth + 1, seen);
    switch (e) {
      case ParenthesizedExpression(:final Expression expression):
        return written(expression);
      case PostfixExpression(:final Expression operand):
        return written(operand);
      case AsExpression(:final Expression expression):
        return written(expression);
      case CascadeExpression(:final Expression target):
        return written(target);
      case ListLiteral(:final NodeList<CollectionElement> elements):
        return elements.every((CollectionElement c) => _element(c, written));
      case SetOrMapLiteral(:final NodeList<CollectionElement> elements):
        return elements.every((CollectionElement c) => _element(c, written));
      case PrefixedIdentifier(
        :final SimpleIdentifier prefix,
        :final SimpleIdentifier identifier,
      ):
        return identifier.name == 'values' &&
            types.isEnum(prefix.name, location);
      case PropertyAccess(
        target: ThisExpression(),
        :final SimpleIdentifier propertyName,
      ):
        return _named(propertyName, location, depth, seen);
      case InstanceCreationExpression(
        :final ConstructorName constructorName,
        :final ArgumentList argumentList,
      ):
        return _copies.contains(constructorName.name?.name) &&
            argumentList.arguments.length == 1 &&
            written(argumentList.arguments.first.argumentExpression);
      case MethodInvocation(
        :final Expression? realTarget,
        :final SimpleIdentifier methodName,
        :final ArgumentList argumentList,
      ):
        if (realTarget == null) {
          return _returns(methodName, location, depth, seen);
        }
        if (realTarget is SimpleIdentifier &&
            RegExp(r'^[A-Z]').hasMatch(realTarget.name) &&
            _copies.contains(methodName.name)) {
          return argumentList.arguments.length == 1 &&
              written(argumentList.arguments.first.argumentExpression);
        }
        return _keepsElements.contains(methodName.name) && written(realTarget);
      case SimpleIdentifier():
        return _named(e, location, depth, seen);
      default:
        return false;
    }
  }

  /// An element of a collection written in the code: one element, or the
  /// elements of a collection written in the code.
  bool _element(CollectionElement c, bool Function(Expression) written) =>
      switch (c) {
        SpreadElement(:final Expression expression) => written(expression),
        IfElement(
          :final CollectionElement thenElement,
          :final CollectionElement? elseElement,
        ) =>
          _element(thenElement, written) &&
              (elseElement == null || _element(elseElement, written)),
        ForElement(
          forLoopParts: ForEachParts(:final Expression iterable),
          :final CollectionElement body,
        ) =>
          written(iterable) && _element(body, written),
        ForElement() => false,
        _ => true,
      };

  /// A variable, a field, a getter or a top-level variable [name]: what it
  /// is set to, each time.
  bool _named(
    SimpleIdentifier name,
    String location,
    int depth,
    Set<AstNode> seen,
  ) {
    final Object? declaration = _scope(name, location).declarationOf(name);
    switch (declaration) {
      case VariableDeclaration():
        final FunctionBody? body = declaration
            .thisOrAncestorOfType<FunctionBody>();
        return _variable(declaration, body, location, depth, seen);
      case MemberOf(:final String cls):
        final ClassDeclaration? c = (name.root as CompilationUnit).declarations
            .whereType<ClassDeclaration>()
            .where((ClassDeclaration d) => d.namePart.typeName.lexeme == cls)
            .firstOrNull;
        final ClassBody? body = c?.body;
        if (body is! BlockClassBody) {
          return false;
        }
        for (final ClassMember m in body.members) {
          if (m is FieldDeclaration) {
            for (final VariableDeclaration v in m.fields.variables) {
              if (v.name.lexeme == name.name) {
                return _variable(v, body, location, depth, seen, kept: true);
              }
            }
          }
          if (m is MethodDeclaration &&
              m.isGetter &&
              m.name.lexeme == name.name) {
            return _body(m.body, location, depth, seen);
          }
        }
        return false;
      case null:
        if (types.variable(name.name, location) case (
          :final VariableDeclaration declaration,
          :final String location,
        )) {
          return _variable(
            declaration,
            declaration.root,
            location,
            depth,
            seen,
            kept: true,
          );
        }
        return _returns(name, location, depth, seen);
      default:
        // A parameter, a loop variable: data.
        return false;
    }
  }

  /// A variable, written in the code when its initializer is, and each
  /// value given to it in [scope], and each element added to it there.
  /// [kept]: a field or a top-level variable, which keeps what is added to
  /// it each time a method runs.
  bool _variable(
    VariableDeclaration v,
    AstNode? scope,
    String location,
    int depth,
    Set<AstNode> seen, {
    bool kept = false,
  }) {
    if (!seen.add(v)) {
      return true;
    }
    final Expression? initializer = v.initializer;
    bool written(Expression x) => _written(x, location, depth + 1, seen);
    if (initializer != null && !written(initializer)) {
      return false;
    }
    bool set = initializer != null;
    bool all = true;
    scope?.accept(
      _Changes(v.name.lexeme, (Expression? value, AstNode at) {
        set = true;
        // One element added in a loop or in a function: as many as the
        // loop runs.
        if (value == null) {
          all &= !kept && !_inLoop(at, scope);
        } else {
          all &= written(value);
        }
      }),
    );
    return set && all;
  }

  /// A function or a method called with no target: what it returns, each
  /// time.
  bool _returns(
    SimpleIdentifier name,
    String location,
    int depth,
    Set<AstNode> seen,
  ) {
    final CompilationUnit unit = name.root as CompilationUnit;
    FunctionBody? body;
    String from = location;
    final Object? declaration = _scope(name, location).declarationOf(name);
    if (declaration is MemberOf) {
      for (final ClassDeclaration c
          in unit.declarations.whereType<ClassDeclaration>()) {
        if (c.namePart.typeName.lexeme != declaration.cls) {
          continue;
        }
        final ClassBody b = c.body;
        if (b is BlockClassBody) {
          for (final ClassMember m in b.members) {
            if (m is MethodDeclaration && m.name.lexeme == name.name) {
              body = m.body;
            }
          }
        }
      }
    } else if (declaration == null) {
      if (types.function(name.name, location) case (
        :final FunctionDeclaration declaration,
        :final String location,
      )) {
        body = declaration.functionExpression.body;
        from = location;
      }
    }
    return body != null && _body(body, from, depth, seen);
  }

  /// What a function body returns, each time: written in the code.
  bool _body(FunctionBody body, String location, int depth, Set<AstNode> seen) {
    if (!seen.add(body) || body.isAsynchronous || body.isGenerator) {
      return false;
    }
    bool written(Expression x) => _written(x, location, depth + 1, seen);
    if (body case ExpressionFunctionBody(:final Expression expression)) {
      return written(expression);
    }
    final List<Expression> returned = <Expression>[];
    body.accept(_Returns(returned));
    return returned.isNotEmpty && returned.every(written);
  }

  static bool _inLoop(AstNode node, AstNode scope) {
    for (AstNode? n = node.parent; n != null && n != scope; n = n.parent) {
      if (n is ForStatement ||
          n is ForElement ||
          n is WhileStatement ||
          n is DoStatement ||
          n is FunctionExpression) {
        return true;
      }
    }
    return false;
  }
}

/// The values given to the variable [name], and the elements added to it:
/// `name = x` and `name.addAll(x)` give `x`; `name.add(e)` gives null.
class _Changes extends RecursiveAstVisitor<void> {
  _Changes(this.name, this.on);

  final String name;
  final void Function(Expression? value, AstNode at) on;

  bool _isName(Expression? e) => switch (e) {
    SimpleIdentifier() => e.name == name,
    PropertyAccess(target: ThisExpression()) => e.propertyName.name == name,
    _ => false,
  };

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    if (_isName(node.leftHandSide)) {
      on(node.rightHandSide, node);
    }
    super.visitAssignmentExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_isName(node.realTarget)) {
      final List<Argument> arguments = node.argumentList.arguments;
      switch (node.methodName.name) {
        case 'add' || 'insert':
          on(null, node);
        case 'addAll' || 'insertAll' when arguments.isNotEmpty:
          on(arguments.last.argumentExpression, node);
        default:
          break;
      }
    }
    super.visitMethodInvocation(node);
  }
}

/// The expressions that a function body returns, not the ones of the
/// functions inside it.
class _Returns extends RecursiveAstVisitor<void> {
  _Returns(this.returned);

  final List<Expression> returned;

  @override
  void visitReturnStatement(ReturnStatement node) {
    if (node.expression case final Expression e) {
      returned.add(e);
    }
    super.visitReturnStatement(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}
