import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'disposal.dart';
import 'type_lookup.dart';

/// A type read in the code, with the file from which it is read.
typedef ReadType = ({String type, String location});

/// The type of an expression of a file, as the code can read it, with no
/// compiler: a variable or a parameter in scope with a type or an
/// initializer that shows it, a member of the class (or of its parents),
/// `widget` of a `State<W>`, a top-level variable or function of the
/// project, a member of a type that the code reads, an object created
/// there, or the result of a call of a method or a function with a declared
/// return type. Only the name of the type: `List` for `List<Release>`.
/// Null when the code cannot read it, or when it is a type parameter.
class ExpressionTypes {
  ExpressionTypes({
    required this.types,
    required this.location,
    required this.unit,
  }) : prefixes = importPrefixes(unit);

  final TypeIndex types;

  /// The location of the file, as [TypeIndex] reads it.
  final String location;
  final CompilationUnit unit;
  final Set<String> prefixes;

  ReadType? typeOf(Expression e, [int depth = 0]) {
    if (depth > 8) {
      return null;
    }
    switch (e) {
      case ParenthesizedExpression():
        return typeOf(e.expression, depth + 1);
      case PostfixExpression():
        return typeOf(e.operand, depth + 1);
      case CascadeExpression():
        return typeOf(e.target, depth + 1);
      case AsExpression(:final TypeAnnotation type):
        return _named(type, location);
      // `a ?? []`: the type of `a`, or of what is given when it is null.
      case BinaryExpression(
            :final Expression leftOperand,
            :final Expression rightOperand,
            :final Token operator,
          )
          when operator.lexeme == '??':
        return typeOf(leftOperand, depth + 1) ??
            typeOf(rightOperand, depth + 1);
      case ListLiteral():
        return (type: 'List', location: location);
      case SetOrMapLiteral(
        :final TypeArgumentList? typeArguments,
        :final NodeList<CollectionElement> elements,
      ):
        // `{}` with no type and no element is a map; `{...x}` is either.
        final bool? set = switch (typeArguments?.arguments.length) {
          1 => true,
          2 => false,
          _ => switch (elements.firstOrNull) {
            null || MapLiteralEntry() => false,
            Expression() => true,
            _ => null,
          },
        };
        if (set == null) {
          return null;
        }
        return (type: set ? 'Set' : 'Map', location: location);
      default:
        break;
    }
    if (createdType(e, prefixes: prefixes, types: types, location: location)
        case (final String type, _)) {
      return (type: type, location: location);
    }
    switch (e) {
      case SimpleIdentifier():
        return _identifier(e, depth);
      case ThisExpression():
        final ClassDeclaration? c = e.thisOrAncestorOfType<ClassDeclaration>();
        return c == null
            ? null
            : (type: c.namePart.typeName.lexeme, location: location);
      case MethodInvocation(realTarget: null):
        return _called(e.methodName, depth);
      default:
        break;
    }
    final (Expression? owner, String? member) = switch (e) {
      PrefixedIdentifier() => (e.prefix, e.identifier.name),
      PropertyAccess() => (e.realTarget, e.propertyName.name),
      MethodInvocation(:final Expression? realTarget) => (
        realTarget,
        e.methodName.name,
      ),
      _ => (null, null),
    };
    if (owner == null || member == null) {
      return null;
    }
    // A static member: `SyncService.instance`.
    if (owner is SimpleIdentifier &&
        RegExp(r'^[A-Z]').hasMatch(owner.name) &&
        _declared(owner) == null) {
      return types.memberType(owner.name, member, location);
    }
    final ReadType? ownerType = typeOf(owner, depth + 1);
    if (ownerType == null) {
      return null;
    }
    return types.memberType(ownerType.type, member, ownerType.location);
  }

  /// The type of [name] where it is used: a variable or a parameter in
  /// scope, a member of the class, `widget`, a top-level variable or getter.
  ReadType? _identifier(SimpleIdentifier name, int depth) {
    final Object? declaration = _declared(name);
    switch (declaration) {
      case VariableDeclaration(:final AstNode? parent):
        if (parent case VariableDeclarationList(:final TypeAnnotation type)) {
          return _named(type, location);
        }
        final Expression? initializer = declaration.initializer;
        return initializer == null ? null : typeOf(initializer, depth + 1);
      case FormalParameter(:final TypeAnnotation? type):
        return type == null ? null : _named(type, location);
      case DeclaredIdentifier(:final TypeAnnotation? type):
        return type == null ? null : _named(type, location);
      case MemberOf(:final String cls):
        return _member(cls, name.name, depth);
      default:
        break;
    }
    return types.variableType(name.name, location) ??
        switch (types.function(name.name, location)) {
          (
            declaration: FunctionDeclaration(
              isGetter: true,
              :final TypeAnnotation returnType,
            ),
            :final String location,
          ) =>
            _named(returnType, location),
          _ => null,
        };
  }

  /// The return type of the function or method [name], called with no
  /// target: a method of the class, a function of the file or of the
  /// project.
  ReadType? _called(SimpleIdentifier name, int depth) {
    final Object? declaration = _declared(name);
    switch (declaration) {
      case FunctionDeclarationStatement(
        functionDeclaration: FunctionDeclaration(
          :final TypeAnnotation returnType,
        ),
      ):
        return _named(returnType, location);
      case MemberOf(:final String cls):
        return types.memberType(cls, name.name, location);
      case null:
        break;
      default:
        // A variable that holds a function.
        return null;
    }
    if (types.function(name.name, location) case (
      declaration: FunctionDeclaration(:final TypeAnnotation returnType),
      :final String location,
    )) {
      return _named(returnType, location);
    }
    return null;
  }

  /// A member of the class [cls]: its declared type, or the type of the
  /// object that its initializer creates. `widget` of a `State<W>` is a
  /// `W`.
  ReadType? _member(String cls, String name, int depth) {
    final ClassDeclaration? c = _class(cls);
    if (c != null && name == 'widget') {
      if (c.extendsClause?.superclass
          case NamedType(
            name: final nameToken,
            :final TypeArgumentList? typeArguments,
          )
          when nameToken.lexeme == 'State') {
        if (typeArguments?.arguments case [final NamedType w]) {
          return _named(w, location);
        }
      }
    }
    if (types.memberType(cls, name, location) case final ReadType t) {
      return t;
    }
    final ClassBody? body = c?.body;
    if (body is BlockClassBody) {
      for (final ClassMember m in body.members) {
        if (m is! FieldDeclaration || m.fields.type != null) {
          continue;
        }
        for (final VariableDeclaration v in m.fields.variables) {
          if (v.name.lexeme == name && v.initializer != null) {
            return typeOf(v.initializer!, depth + 1);
          }
        }
      }
    }
    return null;
  }

  /// Whether [name] is a member of the class around it, not a variable or
  /// a parameter.
  bool isMember(SimpleIdentifier name) => _declared(name) is MemberOf;

  /// What [name] refers to where it is used: a [VariableDeclaration], a
  /// [FormalParameter] or a [DeclaredIdentifier] in scope, a
  /// [FunctionDeclarationStatement], a [MemberOf] the class around it, or
  /// null for a top-level name.
  Object? declarationOf(SimpleIdentifier name) => _declared(name);

  ClassDeclaration? _class(String name) => unit.declarations
      .whereType<ClassDeclaration>()
      .where((ClassDeclaration c) => c.namePart.typeName.lexeme == name)
      .firstOrNull;

  /// What [name] refers to where it is used: a local variable declared
  /// before it, a parameter or a loop variable of a function around it, a
  /// local function (an [AstNode]), or a member of the class around it (a
  /// [MemberOf]). Null when it is none of them: a top-level name.
  Object? _declared(SimpleIdentifier name) {
    final String n = name.name;
    AstNode child = name;
    for (AstNode? node = name.parent; node != null; node = node.parent) {
      switch (node) {
        case Block(:final List<Statement> statements):
          for (final Statement s in statements) {
            if (s == child) {
              break;
            }
            if (s case VariableDeclarationStatement(
              :final VariableDeclarationList variables,
            )) {
              for (final VariableDeclaration v in variables.variables) {
                if (v.name.lexeme == n) {
                  return v;
                }
              }
            }
            if (s
                case FunctionDeclarationStatement(
                  :final FunctionDeclaration functionDeclaration,
                )
                when functionDeclaration.name.lexeme == n) {
              return s;
            }
          }
        case ForEachPartsWithDeclaration(:final DeclaredIdentifier loopVariable)
            when loopVariable.name.lexeme == n:
          return loopVariable;
        case ForPartsWithDeclarations(:final VariableDeclarationList variables):
          for (final VariableDeclaration v in variables.variables) {
            if (v.name.lexeme == n) {
              return v;
            }
          }
        case ForStatement(:final ForLoopParts forLoopParts) ||
            ForElement(:final ForLoopParts forLoopParts):
          if (forLoopParts
              case ForEachPartsWithDeclaration(
                :final DeclaredIdentifier loopVariable,
              )
              when loopVariable.name.lexeme == n) {
            return loopVariable;
          }
        case FunctionExpression() ||
            MethodDeclaration() ||
            ConstructorDeclaration():
          final FormalParameterList? parameters = switch (node) {
            FunctionExpression(:final FormalParameterList? parameters) ||
            MethodDeclaration(
              :final FormalParameterList? parameters,
            ) => parameters,
            ConstructorDeclaration(:final FormalParameterList parameters) =>
              parameters,
            _ => null,
          };
          for (final FormalParameter p
              in parameters?.parameters ?? <FormalParameter>[]) {
            if (p.name?.lexeme == n) {
              return p;
            }
          }
        case ClassDeclaration():
          final ClassBody body = node.body;
          final String cls = node.namePart.typeName.lexeme;
          if (body is BlockClassBody) {
            for (final ClassMember m in body.members) {
              final bool declares = switch (m) {
                FieldDeclaration() => m.fields.variables.any(
                  (VariableDeclaration v) => v.name.lexeme == n,
                ),
                MethodDeclaration() => m.name.lexeme == n,
                _ => false,
              };
              if (declares) {
                return MemberOf(cls);
              }
            }
          }
          // A member of a parent, or `widget` of a `State`.
          if (n == 'widget' || types.member(cls, n, location) != null) {
            return MemberOf(cls);
          }
          return null;
        case CompilationUnit():
          return null;
        default:
          break;
      }
      child = node;
    }
    return null;
  }

  /// The class of a type annotation that names one, read from [from]: not
  /// a function type, and not a type parameter.
  ReadType? _named(TypeAnnotation? type, String from) {
    if (type is! NamedType) {
      return null;
    }
    final String name = switch (type.importPrefix) {
      final ImportPrefixReference p => '${p.name.lexeme}.${type.name.lexeme}',
      null => type.name.lexeme,
    };
    if (types.classInfo(name, from).location == null) {
      return null;
    }
    return (type: name, location: from);
  }
}

/// A member of the class [cls], as [ExpressionTypes.declarationOf] finds
/// it.
class MemberOf {
  const MemberOf(this.cls);

  final String cls;
}
