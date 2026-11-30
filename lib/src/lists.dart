import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

import 'changes.dart';
import 'diff.dart';
import 'findings.dart';
import 'packages.dart';
import 'syntax.dart';

/// A list widget that builds every child of a collection whose size is
/// known only when the app runs (P5).
///
/// [widget] is the list widget, such as `ListView` or `Column`; [line] its
/// line; [collection] the code of the collection, such as `releases`;
/// [owner] the class and the member that hold the widget, such as
/// `_ReleasesState.build`.
typedef EagerList = ({
  int line,
  String widget,
  String collection,
  String owner,
  String? container,
});

/// The widgets whose `children:` build every child, even the ones off
/// screen. The documentation of each one points to a builder for many
/// children.
const Set<String> _eagerLists = <String>{
  'ListView',
  'GridView',
  'GridView.count',
  'GridView.extent',
  'SliverGrid.count',
  'SliverGrid.extent',
  'SliverList.list',
  'SliverGrid.list',
  'SliverFixedExtentList.list',
  'SliverVariedExtentList.list',
  'PageView',
  'ReorderableListView',
};

/// The widgets that lay out all their children, and do it in a scroll view
/// only in the direction of the scroll.
const Set<String> _wholeLayouts = <String>{'Column', 'Row', 'ListBody'};

/// The widgets that scroll, or that put a box in a scroll view.
const Set<String> _scrollables = <String>{
  'SingleChildScrollView',
  'SliverToBoxAdapter',
  'ListView',
  'ListView.builder',
  'ListView.separated',
  'ListView.custom',
  'GridView',
  'GridView.builder',
  'GridView.count',
  'GridView.extent',
  'GridView.custom',
  'CustomScrollView',
  'NestedScrollView',
  'PageView',
  'PageView.builder',
  'ReorderableListView',
  'ReorderableListView.builder',
  'ListWheelScrollView',
  'Scrollable',
};

/// The builder that the remark proposes for each list widget.
const Map<String, String> _builders = <String, String>{
  'ListView': '`ListView.builder`',
  'GridView': '`GridView.builder`',
  'GridView.count': '`GridView.builder`',
  'GridView.extent': '`GridView.builder`',
  'SliverGrid.count': '`SliverGrid.builder`',
  'SliverGrid.extent': '`SliverGrid.builder`',
  'SliverChildListDelegate': 'a `SliverChildBuilderDelegate`',
  'SliverList.list': '`SliverList.builder`',
  'SliverGrid.list': '`SliverGrid.builder`',
  'SliverFixedExtentList.list': '`SliverFixedExtentList.builder`',
  'SliverVariedExtentList.list': '`SliverVariedExtentList.builder`',
  'PageView': '`PageView.builder`',
  'ReorderableListView': '`ReorderableListView.builder`',
};

/// P5 decided by the code: a remark on each list widget that builds every
/// child of a collection whose size is known only when the app runs, when
/// the pull request makes that list: the same list was not there before it
/// (see [eagerLists]). [read] reads a file of the project, for the
/// collections declared in another file.
({bool applies, List<Finding> findings, String reason}) longLists(
  List<DiffFile> files,
  Map<String, String> sources,
  String? Function(String path) read,
) {
  bool applies = false;
  final List<Finding> findings = <Finding>[];
  final List<String> notes = <String>[];
  String? readFile(String path) => sources[path] ?? read(path);
  for (final DiffFile file in files) {
    final String? source = sources[file.path];
    // The code of the app, not its tests.
    if (source == null || !inPackage(file.path).startsWith('lib/')) {
      continue;
    }
    final ParseStringResult now = parseString(
      content: source,
      throwIfDiagnostics: false,
    );
    if (now.errors.isNotEmpty) {
      continue;
    }
    final _Lists lists = _Lists(
      now,
      imported: _importedUnits(file.path, now.unit, readFile),
    );
    final List<EagerList> found = lists.eagerLists();
    if (found.isEmpty) {
      notes.addAll(lists.undecided.map((String u) => '${file.path} $u'));
      continue;
    }
    // The same lists before the pull request. A list matches an old one
    // with the same widget and collection, wherever it is (code moved to a
    // State class), or the same widget in the same member (a collection
    // renamed or sorted).
    final ParseStringResult then = parseString(
      content: oldSource(source, file),
      throwIfDiagnostics: false,
    );
    final List<EagerList> old = then.errors.isNotEmpty
        ? <EagerList>[]
        : _Lists(
            then,
            imported: _importedUnits(file.path, then.unit, readFile),
          ).eagerLists();
    bool takeOld(EagerList list) {
      for (final bool Function(EagerList o) same
          in <bool Function(EagerList o)>[
            (EagerList o) =>
                o.widget == list.widget && o.collection == list.collection,
            (EagerList o) => o.widget == list.widget && o.owner == list.owner,
          ]) {
        final int i = old.indexWhere(same);
        if (i >= 0) {
          old.removeAt(i);
          return true;
        }
      }
      return false;
    }

    final Set<int> done = <int>{};
    for (final EagerList list in found) {
      applies = true;
      if (takeOld(list)) {
        notes.add(
          '`${list.widget}` (${file.path}, line ${list.line}) was there '
          'before the pull request',
        );
        continue;
      }
      if (done.add(list.line)) {
        findings.add(_remark(file, list));
      }
    }
    notes.addAll(lists.undecided.map((String u) => '${file.path} $u'));
  }
  final String found = findings.isEmpty
      ? 'no list widget made by the pull request builds every child of '
            'data'
      : <String>[
          for (final Finding f in findings)
            '${f.file}, line ${f.line}: ${f.evidence}',
        ].join('; ');
  return (
    applies: applies,
    findings: findings,
    reason:
        'Checked by the code of the agent: $found.'
        '${notes.isEmpty ? '' : ' ${notes.join('; ')}.'}',
  );
}

Finding _remark(DiffFile file, EagerList list) {
  final String fix = switch (list.container) {
    'SingleChildScrollView' =>
      'Use a `ListView.builder` in place of the `SingleChildScrollView` and '
          'its `${list.widget}`',
    'SliverToBoxAdapter' =>
      'Use a `SliverList.builder` in place of the `SliverToBoxAdapter` and '
          'its `${list.widget}`',
    _ => 'Use ${_builders[list.widget] ?? 'a builder'}',
  };
  return Finding(
    rule: 'P5',
    file: file.path,
    line: list.line,
    message:
        'This `${list.widget}` builds all its children, even the ones off '
        'screen, and they come from `${list.collection}`, whose size is '
        'known only when the app runs. $fix: it builds only the visible '
        'items.',
    evidence: file.newLineText[list.line]?.trim() ?? '',
  );
}

/// The files of the project that [unit], at [path], imports: the
/// `package:` imports, read in the `lib/` of the package of [path], and the
/// relative imports.
List<CompilationUnit> _importedUnits(
  String path,
  CompilationUnit unit,
  String? Function(String path) read,
) {
  final List<CompilationUnit> units = <CompilationUnit>[];
  final String root = packageRoot(path);
  for (final Directive directive in unit.directives) {
    if (directive is! ImportDirective) {
      continue;
    }
    final String uri = directive.uri.stringValue ?? '';
    String? target;
    if (uri.startsWith('package:')) {
      final int slash = uri.indexOf('/');
      if (slash < 0) {
        continue;
      }
      target = '${root}lib/${uri.substring(slash + 1)}';
    } else if (!uri.contains(':')) {
      final List<String> parts = path.split('/')..removeLast();
      for (final String part in uri.split('/')) {
        if (part == '..') {
          if (parts.isNotEmpty) {
            parts.removeLast();
          }
        } else if (part != '.') {
          parts.add(part);
        }
      }
      target = parts.join('/');
    }
    final String? code = target == null ? null : read(target);
    if (code == null) {
      continue;
    }
    final ParseStringResult parsed = parseString(
      content: code,
      throwIfDiagnostics: false,
    );
    if (parsed.errors.isEmpty) {
      units.add(parsed.unit);
    }
  }
  return units;
}

/// The list widgets of a file, and whether their collections come from
/// data.
class _Lists {
  _Lists(this.result, {this.imported = const <CompilationUnit>[]});

  final ParseStringResult result;

  /// The files of the project that the file imports: a collection declared
  /// at their top level is read too.
  final List<CompilationUnit> imported;

  /// Why some lists were not decided, for the log.
  final List<String> undecided = <String>[];

  CompilationUnit get unit => result.unit;

  int line(int offset) => result.lineInfo.getLocation(offset).lineNumber;

  /// The list widgets that build every child of a collection whose size is
  /// known only when the app runs:
  ///
  /// - `ListView`, `GridView`, `GridView.count`, `GridView.extent`,
  ///   `SliverGrid.count` and `SliverGrid.extent` with `children:`, and
  ///   `SliverChildListDelegate`; not with `shrinkWrap: true`, where a
  ///   builder is not shown to help;
  /// - a `Column`, a `Row` or a `ListBody` whose nearest scroll view is a
  ///   `SingleChildScrollView`, or a `SliverToBoxAdapter`, that scrolls in
  ///   its direction.
  ///
  /// Their children must be made by a `for`, a `.map`, an `.expand` or a
  /// `List.generate` over such a collection (see [_size]).
  List<EagerList> eagerLists() {
    final List<EagerList> lists = <EagerList>[];
    for (final AstNode node in allNodes(unit)) {
      if (node is! Expression) {
        continue;
      }
      final String? name = constructionName(node);
      final ArgumentList? arguments = argumentsOf(node);
      if (name == null || arguments == null) {
        continue;
      }
      Expression? children;
      String? container;
      if (_eagerLists.contains(name)) {
        if (namedArgument(arguments, 'shrinkWrap')?.toSource() == 'true') {
          undecided.add(
            'line ${line(node.offset)}: `$name` has `shrinkWrap: true`',
          );
          continue;
        }
        children = namedArgument(arguments, 'children');
      } else if (name == 'SliverChildListDelegate') {
        children = positionalArgument(arguments, 0);
      } else if (_wholeLayouts.contains(name)) {
        final ({String axis, String container})? scroll = _scrollAround(node);
        if (scroll == null) {
          continue;
        }
        final bool horizontal =
            name == 'Row' ||
            (name == 'ListBody' &&
                (namedArgument(arguments, 'mainAxis')?.toSource() ?? '')
                    .contains('horizontal'));
        if ((scroll.axis == 'horizontal') != horizontal) {
          continue;
        }
        container = scroll.container;
        children = namedArgument(arguments, 'children');
      }
      if (children == null) {
        continue;
      }
      for (final String collection in _loops(children, <String>{})) {
        lists.add((
          line: line(node.offset),
          widget: name,
          collection: collection,
          owner: _owner(node),
          container: container,
        ));
      }
    }
    return lists;
  }

  /// The nearest scroll view around [e], when it lays out its child whole:
  /// a `SingleChildScrollView`, or a `SliverToBoxAdapter` of a scroll view,
  /// with the direction of its scroll.
  ({String axis, String container})? _scrollAround(Expression e) {
    String axisOf(Expression n) =>
        (namedArgument(argumentsOf(n)!, 'scrollDirection')?.toSource() ?? '')
            .contains('horizontal')
        ? 'horizontal'
        : 'vertical';

    for (AstNode? n = e.parent; n != null; n = n.parent) {
      if (n is ClassDeclaration || n is CompilationUnit) {
        return null;
      }
      final String? name = n is Expression ? constructionName(n) : null;
      if (name == null || !_scrollables.contains(name)) {
        continue;
      }
      if (name == 'SingleChildScrollView') {
        return (axis: axisOf(n as Expression), container: name);
      }
      if (name == 'SliverToBoxAdapter') {
        for (AstNode? up = n.parent; up != null; up = up.parent) {
          if (up is Expression &&
              (constructionName(up) == 'CustomScrollView' ||
                  constructionName(up) == 'NestedScrollView')) {
            return (axis: axisOf(up), container: name);
          }
        }
        return (axis: 'vertical', container: name);
      }
      return null;
    }
    return null;
  }

  /// The files where a top-level name seen from [at] is searched.
  List<CompilationUnit> _units(AstNode at) => <CompilationUnit>[
    if (at.root case final CompilationUnit own) own,
    unit,
    ...imported,
  ];

  /// The declaration of the variable [name] seen from [at]: a variable of
  /// the functions around it, a field of its class, or a top-level variable
  /// of its file or of an imported file.
  VariableDeclaration? _variable(String name, AstNode at) {
    for (AstNode? n = at.parent; n != null; n = n.parent) {
      if (n is Block) {
        for (final Statement statement in n.statements) {
          if (statement is VariableDeclarationStatement) {
            for (final VariableDeclaration v in statement.variables.variables) {
              if (v.name.lexeme == name) {
                return v;
              }
            }
          }
        }
      }
      if (n is ClassDeclaration) {
        for (final ClassMember member in n.body.members) {
          if (member is FieldDeclaration) {
            for (final VariableDeclaration v in member.fields.variables) {
              if (v.name.lexeme == name) {
                return v;
              }
            }
          }
        }
      }
    }
    for (final CompilationUnit u in _units(at)) {
      for (final CompilationUnitMember member in u.declarations) {
        if (member is TopLevelVariableDeclaration) {
          for (final VariableDeclaration v in member.variables.variables) {
            if (v.name.lexeme == name) {
              return v;
            }
          }
        }
      }
    }
    return null;
  }

  /// The body of the method of the class around [at], or of the function
  /// of its file or of an imported file, named [name].
  FunctionBody? _function(String name, AstNode at) {
    for (AstNode? n = at.parent; n != null; n = n.parent) {
      if (n is ClassDeclaration) {
        for (final ClassMember member in n.body.members) {
          if (member is MethodDeclaration && member.name.lexeme == name) {
            return member.body;
          }
        }
      }
    }
    for (final CompilationUnit u in _units(at)) {
      for (final CompilationUnitMember member in u.declarations) {
        if (member is FunctionDeclaration && member.name.lexeme == name) {
          return member.functionExpression.body;
        }
      }
    }
    return null;
  }

  /// Whether [name], seen from [at], is a parameter, a loop variable, or a
  /// method or a getter of the class: its value comes from the app.
  bool _fromTheApp(String name, AstNode at) {
    bool named(FormalParameterList? list) =>
        list != null &&
        list.parameters.any((FormalParameter p) => p.name?.lexeme == name);
    for (AstNode? n = at.parent; n != null; n = n.parent) {
      final bool found = switch (n) {
        FunctionExpression() => named(n.parameters),
        MethodDeclaration() => named(n.parameters),
        ConstructorDeclaration() => named(n.parameters),
        ForElement(:final ForLoopParts forLoopParts) ||
        ForStatement(:final ForLoopParts forLoopParts) =>
          forLoopParts is ForEachPartsWithPattern ||
              (forLoopParts is ForEachPartsWithDeclaration &&
                  forLoopParts.loopVariable.name.lexeme == name),
        ClassDeclaration(:final ClassNamePart namePart) =>
          n.body.members.any(
                (ClassMember m) =>
                    m is MethodDeclaration && m.name.lexeme == name,
              ) ||
              // A parameter of a constructor in the header of the class.
              (namePart is PrimaryConstructorDeclaration &&
                  named(namePart.formalParameters)),
        _ => false,
      };
      if (found) {
        return true;
      }
    }
    return _function(name, at) != null;
  }

  /// Whether the size of the collection [e] is written in the code:
  /// `known`, `data` (known only when the app runs), or `unknown: why`.
  ///
  /// As the rule says, a list computed with a loop, a `map`, a `where` or a
  /// `split` is data, even from a list written in the code; a copy, a
  /// `toList()` or a `skip` keeps the size of its collection.
  String _size(Expression e, Set<String> seen) {
    const Set<String> sameItems = <String>{
      'entries',
      'keys',
      'values',
      'reversed',
      'indexed',
      'length',
    };
    const Set<String> keeps = <String>{
      'toList',
      'toSet',
      'skip',
      'take',
      'followedBy',
      'cast',
      'sublist',
      'sorted',
      'sortedBy',
      'asMap',
      'toSorted',
    };
    const Set<String> computes = <String>{
      'map',
      'where',
      'whereType',
      'expand',
      'split',
      'mapIndexed',
      'whereNot',
      'skipWhile',
      'takeWhile',
      'whereIndexed',
    };
    switch (e) {
      case ParenthesizedExpression():
        return _size(e.expression, seen);
      case ListLiteral() || SetOrMapLiteral():
        final List<CollectionElement> elements = e is ListLiteral
            ? e.elements
            : (e as SetOrMapLiteral).elements;
        String result = 'known';
        for (final CollectionElement element in elements) {
          if (element is ForElement) {
            return 'data';
          }
          if (element is SpreadElement) {
            final String inner = _size(element.expression, seen);
            if (inner == 'data') {
              return 'data';
            }
            if (inner != 'known') {
              result = inner;
            }
          }
        }
        return result;
      case CascadeExpression():
        return _size(e.target, seen);
      case AsExpression():
        return _size(e.expression, seen);
      case PostfixExpression():
        return _size(e.operand, seen);
      case IntegerLiteral():
        return 'known';
      case InstanceCreationExpression()
          when <String>[
            'from',
            'of',
            'unmodifiable',
          ].contains(e.constructorName.name?.name):
        final Expression? items = positionalArgument(e.argumentList, 0);
        return items == null ? 'data' : _size(items, seen);
      case ConditionalExpression():
        final String a = _size(e.thenExpression, seen);
        final String b = _size(e.elseExpression, seen);
        return a == 'data' || b == 'data'
            ? 'data'
            : a == 'known'
            ? b
            : a;
      case BinaryExpression() when e.operator.lexeme == '??':
        return _size(e.leftOperand, seen);
      case PrefixedIdentifier() when isTypeName(e.prefix.name):
        // `Channel.values`: the values of an enum.
        return e.identifier.name == 'values'
            ? 'known'
            : 'unknown: `${e.toSource()}` is in another file';
      case PrefixedIdentifier():
        return sameItems.contains(e.identifier.name)
            ? _size(e.prefix, seen)
            : 'data';
      case PropertyAccess():
        return sameItems.contains(e.propertyName.name)
            ? _size(e.target!, seen)
            : 'data';
      case SimpleIdentifier():
        if (seen.contains(e.name)) {
          return 'data';
        }
        if (_variable(e.name, e) case final VariableDeclaration v) {
          final AstNode? list = v.parent;
          if (list is VariableDeclarationList &&
              !list.isFinal &&
              !list.isConst) {
            return 'data';
          }
          final Expression? value = v.initializer;
          return value == null
              ? 'data'
              : _size(value, <String>{...seen, e.name});
        }
        return _fromTheApp(e.name, e)
            ? 'data'
            : 'unknown: `${e.name}` is not declared in the file or its '
                  'imports';
      case MethodInvocation(:final Expression? target):
        final String name = e.methodName.name;
        final bool onType =
            target is SimpleIdentifier && isTypeName(target.name);
        // `List.generate(n, ...)`, `List.of(items)`.
        if (onType && (name == 'generate' || name == 'filled')) {
          final Expression? n = positionalArgument(e.argumentList, 0);
          return n == null ? 'data' : _size(n, seen);
        }
        if (onType &&
            <String>['of', 'from', 'unmodifiable'].contains(name) &&
            <String>['List', 'Set', 'Iterable'].contains(target.name)) {
          final Expression? items = positionalArgument(e.argumentList, 0);
          return items == null ? 'data' : _size(items, seen);
        }
        // `items.take(10)`: at most 10 items.
        if (name == 'take' &&
            positionalArgument(e.argumentList, 0) is IntegerLiteral) {
          return 'known';
        }
        if (target != null && keeps.contains(name)) {
          return _size(target, seen);
        }
        if (target != null && computes.contains(name)) {
          return 'data';
        }
        // A static method, or a function that is not in the file: its
        // result is not known here.
        if (onType) {
          return 'unknown: `${e.toSource()}` is in another file';
        }
        if (target == null) {
          return _function(name, e) == null
              ? 'unknown: `$name()` is not in the file or its imports'
              : 'data';
        }
        // A method of an object: `ref.watch(...)`, `repository.items()`.
        return 'data';
      default:
        return 'data';
    }
  }

  /// The collections over data that make the children [e]: the iterable of
  /// a `for`, the collection of a `.map` or an `.expand`, the count of a
  /// `List.generate`.
  List<String> _loops(Expression e, Set<String> seen) {
    final List<String> found = <String>[];
    void check(Expression collection, int at) {
      final String size = _size(collection, seen);
      if (size == 'data') {
        found.add(collection.toSource());
      } else if (size != 'known') {
        undecided.add('line ${line(at)}: $size');
      }
    }

    void element(CollectionElement x) {
      switch (x) {
        case ForElement(:final ForLoopParts forLoopParts):
          if (forLoopParts is ForEachParts) {
            check(forLoopParts.iterable, x.offset);
          } else if (forLoopParts is ForParts &&
              forLoopParts.condition is BinaryExpression) {
            // `for (var i = 0; i < items.length; i++)`.
            check(
              (forLoopParts.condition! as BinaryExpression).rightOperand,
              x.offset,
            );
          }
        case SpreadElement(:final Expression expression):
          found.addAll(_loops(expression, seen));
        case IfElement():
          element(x.thenElement);
          if (x.elseElement case final CollectionElement other) {
            element(other);
          }
        default:
          break;
      }
    }

    switch (e) {
      case ListLiteral():
        e.elements.forEach(element);
      case ParenthesizedExpression():
        return _loops(e.expression, seen);
      case ConditionalExpression():
        return <String>[
          ..._loops(e.thenExpression, seen),
          ..._loops(e.elseExpression, seen),
        ];
      case BinaryExpression() when e.operator.lexeme == '??':
        return <String>[
          ..._loops(e.leftOperand, seen),
          ..._loops(e.rightOperand, seen),
        ];
      case CascadeExpression():
        return _loops(e.target, seen);
      case AsExpression():
        return _loops(e.expression, seen);
      case InstanceCreationExpression()
          when <String>['from', 'of'].contains(e.constructorName.name?.name):
        final Expression? items = positionalArgument(e.argumentList, 0);
        return items == null ? found : _loops(items, seen);
      case SimpleIdentifier() when !seen.contains(e.name):
        // `final List<Widget> tiles = items.map(...).toList();`.
        if (_variable(e.name, e)?.initializer case final Expression value) {
          return _loops(value, <String>{...seen, e.name});
        }
      case MethodInvocation(:final Expression? target):
        final String name = e.methodName.name;
        if ((name == 'from' || name == 'of') &&
            target is SimpleIdentifier &&
            isTypeName(target.name)) {
          final Expression? items = positionalArgument(e.argumentList, 0);
          return items == null ? found : _loops(items, seen);
        }
        // `children: _tiles()`: the children returned by a method of the
        // class or a function.
        if (target == null && !isTypeName(name) && !seen.contains('$name()')) {
          if (_function(name, e) case final FunctionBody body) {
            final Set<String> inner = <String>{...seen, '$name()'};
            if (body is ExpressionFunctionBody) {
              return _loops(body.expression, inner);
            }
            for (final AstNode n in allNodes(body)) {
              if (n is ReturnStatement && n.expression != null) {
                found.addAll(_loops(n.expression!, inner));
              }
            }
            return found;
          }
        }
        // A chain with `.map(`, `.expand(` or `List.generate(`.
        for (Expression? c = e; c is MethodInvocation; c = c.target) {
          final String step = c.methodName.name;
          final Expression? on = c.target;
          if (<String>[
                'map',
                'expand',
                'mapIndexed',
                'expandIndexed',
              ].contains(step) &&
              on != null) {
            check(on, c.methodName.offset);
            break;
          }
          if (step == 'generate' &&
              on is SimpleIdentifier &&
              isTypeName(on.name)) {
            if (positionalArgument(c.argumentList, 0) case final Expression n) {
              check(n, c.offset);
            }
            break;
          }
        }
      default:
        break;
    }
    return found;
  }

  /// The class and the member that hold [n], such as `_ReleasesState.build`.
  String _owner(AstNode n) {
    final List<String> names = <String>[];
    for (AstNode? up = n.parent; up != null; up = up.parent) {
      switch (up) {
        case MethodDeclaration():
          names.insert(0, up.name.lexeme);
        case FunctionDeclaration():
          names.insert(0, up.name.lexeme);
        case ClassDeclaration():
          names.insert(0, up.namePart.typeName.lexeme);
        default:
          break;
      }
    }
    return names.join('.');
  }
}
