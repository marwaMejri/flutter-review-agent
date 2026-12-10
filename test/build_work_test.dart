import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

import 'type_fixtures.dart';

// Each case is a new file lib/a.dart. A line that ends with `//<` must get
// P1 as an issue, a line that ends with `//~` as a suggestion, and no other
// line; a line that ends with `//?` is left to the model.
// The types of `dart:core` and `dart:async` are read in the Dart SDK that
// runs the tests.
const String _h =
    "import 'dart:async';\nimport 'package:flutter/material.dart';\n";

const String _widget = '''
class A extends StatefulWidget {
  const A({required this.items, required this.notes});
  final List<int> items;
  final Map<String, int> notes;
}
class Api { Future<String> fetch() async => ''; }
enum Side { left, right }
''';

const List<(String, String)> _cases = <(String, String)>[
  // ---- remarks ----
  (
    'a sort and a filter of data, once in build()',
    '''
$_h${_widget}class _AState extends State<A> {
  Widget build(BuildContext context) {
    final List<int> sorted = List<int>.of(widget.items)..sort(); //~
    final Iterable<int> big = widget.items.where((int i) => i > 2); //~
    final List<int> copy = <int>[...widget.items]..sort(); //~
    final List<int> fixed = <int>[3, 1, 2]..sort();
    return Text('\$sorted \$big \$copy \$fixed');
  }
}
''',
  ),
  (
    'a search and a sum for each element: in a map and an itemBuilder',
    '''
$_h${_widget}class _AState extends State<A> {
  Widget build(BuildContext context) => Column(children: <Widget>[
    ...widget.items.map((int i) => Text('\${widget.items.any((int s) => s == i)}')), //<
    ListView.builder(itemBuilder: (BuildContext c, int i) =>
        Text('\${widget.items.fold<int>(0, (int a, int b) => a + b)}')), //<
  ]);
}
''',
  ),
  (
    'a Future given to a FutureBuilder',
    '''
$_h${_widget}class _AState extends State<A> {
  final Api api = Api();
  Future<int> _count() async => 1;
  Widget build(BuildContext context) => Column(children: <Widget>[
    FutureBuilder<int>(future: _count(), builder: (c, s) => Text('')), //<
    FutureBuilder<String>(future: api.fetch(), builder: (c, s) => Text('')), //<
  ]);
}
''',
  ),
  (
    'a Future started in build(), and its then()',
    '''
$_h${_widget}class _AState extends State<A> {
  final Api api = Api();
  Widget build(BuildContext context) {
    api.fetch().then((String s) => s); //<
    return Text('');
  }
}
''',
  ),
  (
    'the length of matches for each element, in a function of the file',
    '''
$_h${_widget}class _AState extends State<A> {
  Widget build(BuildContext context) => Column(children: <Widget>[
    for (final int i in widget.items) Text('\${_words('a b')} words'),
  ]);
}

int _words(String notes) {
  return RegExp(r'\\S+').allMatches(notes).length; //<
}
''',
  ),
  (
    'a getter and a method that build() reads and calls',
    '''
$_h${_widget}class _AState extends State<A> {
  List<int> get _sorted => List<int>.of(widget.items)..sort(); //~
  int _last() => widget.items.lastWhere((int i) => i > 0); //~
  Widget build(BuildContext context) => Text('\${_sorted.first} \${_last()}');
}
''',
  ),
  (
    'an async method given to future:, and not the work inside it',
    '''
$_h${_widget}class _AState extends State<A> {
  Future<int> _count() async {
    final List<int> sorted = List<int>.of(widget.items)..sort();
    return sorted.where((int i) => i > 0).length;
  }
  Iterable<int> _odd() sync* {
    for (final int i in widget.items) {
      if (i.isOdd) yield i;
    }
  }
  Widget build(BuildContext context) => Column(children: <Widget>[
    FutureBuilder<int>(future: _count(), builder: (c, s) => Text('')), //<
    Text('\${_odd().first}'),
  ]);
}
''',
  ),
  (
    'a sort asked with a named function, and not without it',
    '''
$_h${_widget}abstract class Bag extends Iterable<int> {
  Set<int> toSet({int Function(int a, int b)? compare});
}
class _AState extends State<A> {
  late Bag bag;
  Widget build(BuildContext context) => Text(
    '\${bag.toSet()} '
    '\${bag.toSet(compare: (int a, int b) => a - b)}', //~
  );
}
''',
  ),
  (
    'lists of data: a field that grows, a list filled in a loop',
    '''
$_h${_widget}class _AState extends State<A> {
  List<int> chosen = <int>[];
  void _choose(int i) => chosen.add(i);
  Widget build(BuildContext context) {
    final List<int> picks = <int>[];
    for (final int i in widget.items) {
      picks.add(i);
    }
    return Text('\${picks.any((int p) => p > 0)} \${chosen.any((int c) => c > 0)}'); //~
  }
}
''',
  ),
  // ---- no remark ----
  (
    'lists written in the code',
    '''
$_h${_widget}final List<int> options = <int>[1, 2, 3];
List<int> _defaults() => <int>[1, 2];
class _AState extends State<A> {
  List<int> empty = <int>[];
  Widget build(BuildContext context) {
    final List<Side> sides = Side.values.where((Side s) => s != Side.left).toList();
    final List<int> picks = <int>[];
    picks.add(1);
    return Column(children: <Widget>[
      Text('\${sides.any((Side s) => s == Side.right)} \${options.firstWhere((int o) => o > 1)}'),
      Text('\${<int>[..._defaults(), ...options].where((int i) => i > 0)} \${picks.any((int p) => p > 0)}'),
      for (final int o in options) Text('\${widget.items.isEmpty} \${empty.any((int e) => e == o)}'),
    ]);
  }
}
''',
  ),
  (
    'the length of a variable set again to a List',
    '''
$_h${_widget}class _AState extends State<A> {
  Widget build(BuildContext context) => Column(children: _tiles(<Widget>[]));
  List<Widget> _tiles(Iterable<Widget> tiles) {
    tiles = tiles.toList();
    return <Widget>[Text('\${tiles.length}')];
  }
}
''',
  ),
  (
    'the length of a class that declares its own',
    '''
$_h${_widget}abstract class Rows extends Iterable<int> {
  int get length => 0;
}
class _AState extends State<A> {
  late Rows rows;
  Widget build(BuildContext context) => Text('\${rows.length}');
}
''',
  ),
  (
    'widgets made from a list, and one value',
    '''
$_h${_widget}class _AState extends State<A> {
  late List<String> names = List<String>.of(widget.notes.keys);
  Widget build(BuildContext context) => Column(children: <Widget>[
    ...names.map((String n) => Text(n)),
    Text('\${names.length} \${names.join(', ')} \${names.contains('a')}'),
    Text('\${names.indexOf('a')} \${names.map((String n) => n).length}'),
    Text('\${widget.notes.keys.length} \${widget.notes.values.length}'),
  ]);
}
''',
  ),
  (
    'forEach, a list written in the code and the values of an enum',
    '''
$_h${_widget}class _AState extends State<A> {
  Widget build(BuildContext context) {
    final List<Widget> children = <Widget>[];
    widget.items.forEach((int i) => children.add(Text('\$i')));
    final Iterable<int> odd = <int>[1, 2, 3].where((int i) => i.isOdd);
    final Side side = Side.values.firstWhere((Side s) => s.name == 'left');
    return Column(children: <Widget>[...children, Text('\$odd \$side')]);
  }
}
''',
  ),
  (
    'a Future kept in a field',
    '''
$_h${_widget}class _AState extends State<A> {
  final Api api = Api();
  late Future<String> _text = api.fetch();
  Future<String>? _other;
  Widget build(BuildContext context) => Column(children: <Widget>[
    FutureBuilder<String>(future: _text, builder: (c, s) => Text('')),
    FutureBuilder<String>(future: _other ??= api.fetch(), builder: (c, s) => Text('')),
  ]);
}
''',
  ),
  (
    'work done outside build(), and in a callback',
    '''
$_h${_widget}class _AState extends State<A> {
  late List<int> _sorted;
  void initState() {
    _sorted = List<int>.of(widget.items)..sort();
  }
  Widget build(BuildContext context) => ElevatedButton(
    onPressed: () => widget.items.sort(),
    child: Text('\$_sorted'),
  );
}
''',
  ),
  // ---- the model decides ----
  (
    'a Future kept in a field by a method that build() calls',
    '''
$_h${_widget}class _AState extends State<A> {
  final Api api = Api();
  Future<String>? _text;
  String? _for;
  void _load(String id) {
    if (_text != null && _for == id) return;
    _for = id;
    _text = //?
        api.fetch(); //?
  }
  Widget build(BuildContext context) {
    _load('a');
    return FutureBuilder<String>(future: _text, builder: (c, s) => Text(''));
  }
}
''',
  ),
  // ---- no remark: what the code cannot read ----
  (
    'a collection whose type the code cannot read, and a loop',
    '''
$_h${_widget}class _AState extends State<A> {
  Widget build(BuildContext context) {
    int total = 0;
    for (final int i in widget.items) {
      total += i;
    }
    return Builder(builder: (context) => _row(total));
  }
  Widget _row(rows) => Text('\${rows.where((r) => r > 0)}');
}
''',
  ),
  (
    'a function that may run later, and an extension',
    '''
$_h${_widget}class _AState extends State<A> {
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.items.sort();
    });
    final sorted = widget.items.sortedBy((int i) => i);
    return Text('\$sorted');
  }
}
''',
  ),
  // ---- a call given to future:, whose return type is not read ----
  (
    'a call given to the Future field of a widget',
    '''
$_h${_widget}class _AState extends State<A> {
  late bool ready;
  Widget build(BuildContext context) => Column(children: <Widget>[
    FutureBuilder<int>(future: load(), builder: (c, s) => Text('')), //<
    FutureBuilder<int>(
      future: ready
          ? load() //<
          : null,
      builder: (c, s) => Text(''),
    ),
    Builder(builder: (c) => Text('\${load()}')),
  ]);
}
''',
  ),
];

String _newFile(String source) {
  final List<String> lines = source.trimRight().split('\n');
  return <String>[
    'diff --git a/lib/a.dart b/lib/a.dart',
    'new file mode 100644',
    '--- /dev/null',
    '+++ b/lib/a.dart',
    '@@ -0,0 +1,${lines.length} @@',
    for (final String line in lines) '+$line',
  ].join('\n');
}

Set<int> _marked(String source, String mark) {
  final List<String> lines = source.trimRight().split('\n');
  return <int>{
    for (int i = 0; i < lines.length; i++)
      if (lines[i].trimRight().endsWith(mark)) i + 1,
  };
}

void main() {
  late TypeFixtures fixtures;
  setUpAll(() => fixtures = TypeFixtures.create());
  tearDownAll(() => fixtures.delete());

  CodeAnswer check(String diff, String source) {
    final Map<String, String> files = <String, String>{'lib/a.dart': source};
    return workInBuild(
      files: parseDiff(diff),
      deleted: parseDeletedFiles(diff),
      sources: files,
      types: fixtures.index(files, dartOfThisProcess: true),
    );
  }

  group('P1 on a new file', () {
    for (final (String name, String source) in _cases) {
      test(name, () {
        final CodeAnswer answer = check(_newFile(source), source);
        expect(<int>{
          for (final Finding f in answer.findings)
            if (f.level == null) f.line,
        }, _marked(source, '//<'));
        expect(<int>{
          for (final Finding f in answer.findings)
            if (f.level == 'suggestion') f.line,
        }, _marked(source, '//~'));
        expect(
          answer.undecided['lib/a.dart'] ?? <int>{},
          _marked(source, '//?'),
        );
      });
    }
  });

  test('a remark for each element names the collection', () {
    final String source = _cases[4].$2;
    final Finding f = check(_newFile(source), source).findings.single;
    expect(f.message, contains('`_words()`'));
    expect(f.message, contains('for each element of `widget.items`'));
  });

  test('P1 leaves the work that was there before the pull request', () {
    const String source = '''
import 'package:flutter/material.dart';
class A extends StatelessWidget {
  A(this.items);
  final List<int> items;
  Widget build(BuildContext context) {
    final List<int> sorted = List<int>.of(items)..sort();
    return Text('\$sorted \${items.where((int i) => i > 0)}');
  }
}''';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -5,6 +5,6 @@
   Widget build(BuildContext context) {
     final List<int> sorted = List<int>.of(items)..sort();
-    return Text('\$sorted');
+    return Text('\$sorted \${items.where((int i) => i > 0)}');
   }
 }''';
    final CodeAnswer answer = check(diff, source);
    expect(<int>[for (final Finding f in answer.findings) f.line], <int>[7]);
    expect(answer.findings.single.message, contains('`where`'));
  });

  test('P1 leaves work that only gets a type that the code reads', () {
    const String source = '''
import 'package:flutter/material.dart';
class A extends StatelessWidget {
  A(this.items);
  final List<int> items;
  Widget build(BuildContext context) {
    return Text('\${items.where((int i) => i > 0)}');
  }
}''';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -5,5 +5,4 @@
   Widget build(BuildContext context) {
-    final rows = load();
-    return Text('\${rows.where((int i) => i > 0)}');
+    return Text('\${items.where((int i) => i > 0)}');
   }
 }''';
    final CodeAnswer answer = check(diff, source);
    expect(answer.findings, isEmpty);
    expect(answer.undecided, isEmpty);
  });

  test('P1 leaves work moved to a new widget', () {
    const String source = '''
import 'package:flutter/material.dart';
class A extends StatelessWidget {
  A(this.items);
  final List<int> items;
  Widget build(BuildContext context) => B(items);
}
class B extends StatelessWidget {
  B(this.items);
  final List<int> items;
  Widget build(BuildContext context) {
    return Text('\${items.where((int i) => i > 1)}');
  }
}''';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -3,6 +3,12 @@
   A(this.items);
   final List<int> items;
-  Widget build(BuildContext context) {
-    return Text('\${items.where((int i) => i > 0)}');
-  }
+  Widget build(BuildContext context) => B(items);
+}
+class B extends StatelessWidget {
+  B(this.items);
+  final List<int> items;
+  Widget build(BuildContext context) {
+    return Text('\${items.where((int i) => i > 1)}');
+  }
 }''';
    final CodeAnswer answer = check(diff, source);
    expect(answer.findings, isEmpty);
  });
}
