import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

// Each case is a new file `lib/a.dart`. A line that ends with `//<` must get
// a P5 remark; no other line may.
const List<(String, String)> _cases = <(String, String)>[
  (
    'for over a parameter',
    '''
class A extends StatelessWidget {
  const A({required this.items});
  final List<String> items;
  Widget build(BuildContext c) => ListView( //<
    children: <Widget>[for (final String i in items) Text(i)],
  );
}
''',
  ),
  (
    'map over a field, toList',
    '''
class A extends StatelessWidget {
  A(this.items);
  final List<String> items;
  Widget build(BuildContext c) => ListView(children: items.map(Text.new).toList()); //<
}
''',
  ),
  (
    'spread of a map',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => ListView( //<
    children: <Widget>[const Text('Head'), ...items.map(Text.new)],
  );
}
''',
  ),
  (
    'GridView.count',
    '''
class A extends StatelessWidget {
  final List<Release> releases;
  Widget build(BuildContext c) => GridView.count( //<
    crossAxisCount: 2,
    children: <Widget>[for (final Release r in releases) Tile(r)],
  );
}
''',
  ),
  (
    'GridView.extent and GridView',
    '''
class A extends StatelessWidget {
  final List<Release> releases;
  Widget build(BuildContext c) => Column(children: <Widget>[
    GridView.extent(maxCrossAxisExtent: 100, children: releases.map(Tile.new).toList()), //<
    GridView(gridDelegate: d, children: releases.map(Tile.new).toList()), //<
  ]);
}
''',
  ),
  (
    'SliverChildListDelegate and SliverGrid.count',
    '''
class A extends StatelessWidget {
  final List<Release> releases;
  Widget build(BuildContext c) => CustomScrollView(slivers: <Widget>[
    SliverList(delegate: SliverChildListDelegate([for (final r in releases) Tile(r)])), //<
    SliverGrid.count(crossAxisCount: 2, children: releases.map(Tile.new).toList()), //<
  ]);
}
''',
  ),
  (
    'Column in a SingleChildScrollView (#5)',
    '''
class A extends StatelessWidget {
  final Release release;
  Widget build(BuildContext c) => SingleChildScrollView(
    child: Column(children: <Widget>[
      Text(release.title),
      Column(children: release.knownIssues.map(Text.new).toList()), //<
    ]),
  );
}
''',
  ),
  (
    'Column under a Padding in a scroll view',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => SingleChildScrollView(
    child: Padding(
      padding: p,
      child: Column(children: <Widget>[for (final i in items) Text(i)]), //<
    ),
  );
}
''',
  ),
  (
    'Row in a horizontal scroll view, ListBody in a vertical one',
    '''
class A extends StatelessWidget {
  final List<String> tags;
  Widget build(BuildContext c) => Column(children: <Widget>[
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: tags.map(Chip.new).toList()), //<
    ),
    SingleChildScrollView(child: ListBody(children: tags.map(Text.new).toList())), //<
  ]);
}
''',
  ),
  (
    'a variable of build() made with map',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) {
    final List<Widget> tiles = items.map(Text.new).toList();
    return ListView(children: tiles); //<
  }
}
''',
  ),
  (
    'List.generate and a classic for over data',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => Column(children: <Widget>[
    ListView(children: List.generate(items.length, (int i) => Text(items[i]))), //<
    ListView(children: <Widget>[for (int i = 0; i < items.length; i++) Text(items[i])]), //<
  ]);
}
''',
  ),
  (
    'in a builder function inside the scroll view',
    '''
class A extends StatelessWidget {
  Widget build(BuildContext c) => SingleChildScrollView(
    child: Consumer<Model>(
      builder: (BuildContext c, Model m, Widget? child) => Column( //<
        children: m.items.map(Text.new).toList(),
      ),
    ),
  );
}
''',
  ),
  (
    'split, watch, where, entries',
    '''
class A extends StatelessWidget {
  final String notes;
  final Map<String, int> counts;
  Widget build(BuildContext c) => Column(children: <Widget>[
    ListView(children: notes.split('\\n').map(Text.new).toList()), //<
    ListView(children: c.watch<Model>().items.map(Text.new).toList()), //<
    ListView(children: counts.entries.where((e) => e.value > 0).map((e) => Text(e.key)).toList()), //<
  ]);
}
''',
  ),
  (
    'a loop in an if, and a condition',
    '''
class A extends StatelessWidget {
  final List<String> items;
  final bool show;
  Widget build(BuildContext c) => Column(children: <Widget>[
    ListView(children: <Widget>[if (show) for (final i in items) Text(i)]), //<
    ListView(children: show ? <Widget>[for (final i in items) Text(i)] : <Widget>[]), //<
  ]);
}
''',
  ),
  (
    'a var list changed by the code',
    '''
class A extends StatelessWidget {
  Widget build(BuildContext c) {
    var names = <String>[];
    names.addAll(load());
    return ListView(children: <Widget>[for (final n in names) Text(n)]); //<
  }
}
''',
  ),
  (
    'a nested list: only the outer list widget',
    '''
class A extends StatelessWidget {
  final List<Group> groups;
  Widget build(BuildContext c) => ListView( //<
    children: <Widget>[
      for (final Group g in groups)
        Column(children: <Widget>[for (final i in g.items) Text(i)]),
    ],
  );
}
''',
  ),
  (
    'Iterable.generate with a parameter',
    '''
class A extends StatelessWidget {
  final int count;
  Widget build(BuildContext c) => SingleChildScrollView(
    child: Column(children: Iterable<int>.generate(count).map((int i) => Text('\$i')).toList()), //<
  );
}
''',
  ),
  (
    'widget.items, indexed, List.from, a cascade',
    '''
class _AState extends State<A> {
  Widget build(BuildContext c) => Column(children: <Widget>[
    ListView(children: widget.items.map(Text.new).toList()), //<
    ListView(children: <Widget>[for (final (int i, String x) in widget.items.indexed) Text('\$i \$x')]), //<
    ListView(children: List<Widget>.from(widget.items.map(Text.new))), //<
    ListView(children: widget.items.map(Text.new).toList()..add(const Divider())), //<
  ]);
}
''',
  ),
  (
    'a method of the class that returns the children',
    '''
class A extends StatelessWidget {
  final List<String> items;
  List<Widget> _tiles() => items.map(Text.new).toList();
  List<Widget> _fixed() => const <Widget>[Text('a')];
  Widget build(BuildContext c) => Column(children: <Widget>[
    ListView(children: _tiles()), //<
    ListView(children: _fixed()),
  ]);
}
''',
  ),
  (
    'a Column in a SliverToBoxAdapter of a CustomScrollView',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => CustomScrollView(slivers: <Widget>[
    SliverToBoxAdapter(child: Column(children: items.map(Text.new).toList())), //<
    SliverToBoxAdapter(child: Row(children: items.map(Text.new).toList())),
  ]);
}
''',
  ),
  (
    'snapshot data, a null-aware spread, a sorted copy of a field map',
    '''
class A extends StatelessWidget {
  final Map<String, int> counts;
  final List<String>? maybe;
  Widget build(BuildContext c) => StreamBuilder<List<String>>(
    stream: s,
    builder: (BuildContext c, AsyncSnapshot<List<String>> snapshot) => Column(children: <Widget>[
      ListView(children: snapshot.data!.map(Text.new).toList()), //<
      ListView(children: <Widget>[...?maybe?.map(Text.new)]), //<
      ListView(children: <Widget>[for (final e in counts.entries.toList()..sort(f)) Text(e.key)]), //<
    ]),
  );
}
''',
  ),
  (
    'a constructor in the header of the class',
    '''
class A({required final List<String> names}) extends StatelessWidget {
  Widget build(BuildContext c) => ListView(children: <Widget>[for (final n in names) Text(n)]); //<
}
''',
  ),
  (
    'PageView, ReorderableListView, SliverList.list, SliverGrid.list',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => Column(children: <Widget>[
    PageView(children: items.map(Text.new).toList()), //<
    ReorderableListView(onReorder: f, children: <Widget>[for (final i in items) Text(i, key: ValueKey(i))]), //<
    CustomScrollView(slivers: <Widget>[
      SliverList.list(children: items.map(Text.new).toList()), //<
      SliverGrid.list(gridDelegate: d, children: items.map(Text.new).toList()), //<
      SliverFixedExtentList.list(itemExtent: 40, children: items.map(Text.new).toList()), //<
      SliverVariedExtentList.list(itemExtentBuilder: e, children: items.map(Text.new).toList()), //<
    ]),
  ]);
}
''',
  ),
  // ---- no remark ----
  (
    'children written one by one',
    '''
class A extends StatelessWidget {
  Widget build(BuildContext c) => ListView(children: const <Widget>[Text('a'), Text('b')]);
}
''',
  ),
  (
    'ListView.builder',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => ListView.builder(
    itemCount: items.length,
    itemBuilder: (BuildContext c, int i) => Text(items[i]),
  );
}
''',
  ),
  (
    'a Column with no scroll view, a Column in a ListView item',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => Column(children: <Widget>[
    Column(children: items.map(Text.new).toList()),
    ListView.builder(itemBuilder: (c, i) => Column(children: items.map(Text.new).toList())),
  ]);
}
''',
  ),
  (
    'a const list, enum values, List.generate(3)',
    '''
enum Channel { stable, beta }
class A extends StatelessWidget {
  Widget build(BuildContext c) => Column(children: <Widget>[
    ListView(children: <Widget>[for (final String s in const <String>['a', 'b']) Text(s)]),
    ListView(children: Channel.values.map((Channel ch) => Text(ch.name)).toList()),
    ListView(children: List.generate(3, (int i) => Text('\$i'))),
    ListView(children: <Widget>[for (int i = 0; i < 3; i++) Text('\$i')]),
  ]);
}
''',
  ),
  (
    'a final literal list, a static const field',
    '''
class A extends StatelessWidget {
  static const List<String> sections = <String>['General', 'About'];
  Widget build(BuildContext c) {
    final List<String> tabs = <String>['One', 'Two'];
    return Column(children: <Widget>[
      ListView(children: <Widget>[for (final t in tabs) Text(t)]),
      ListView(children: sections.map(Text.new).toList()),
    ]);
  }
}
''',
  ),
  (
    'a static member of a class of another file: not decided',
    '''
class A extends StatelessWidget {
  Widget build(BuildContext c) => ListView(
    children: AppLocalizations.supportedLocales.map((l) => Text('\$l')).toList(),
  );
}
''',
  ),
  (
    'a Stack, a popup menu, a Wrap, a TabBarView, a dropdown, an ExpansionTile',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => SingleChildScrollView(child: Column(children: <Widget>[
    const Text('x'),
    Stack(children: items.map(Text.new).toList()),
    PopupMenuButton<String>(itemBuilder: (c) => <PopupMenuEntry<String>>[for (final i in items) PopupMenuItem(value: i, child: Text(i))]),
    Wrap(children: items.map(Chip.new).toList()),
    TabBarView(children: items.map(Text.new).toList()),
    DropdownButton<String>(items: items.map((i) => DropdownMenuItem(value: i, child: Text(i))).toList(), onChanged: f),
  ]));
}
''',
  ),
  (
    'a Column in a horizontal scroll view, a Row in a vertical one',
    '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => Column(children: <Widget>[
    SingleChildScrollView(scrollDirection: Axis.horizontal, child: Column(children: items.map(Text.new).toList())),
    SingleChildScrollView(child: Row(children: items.map(Text.new).toList())),
  ]);
}
''',
  ),
  (
    'pages written one by one, slivers written one by one',
    '''
class A extends StatelessWidget {
  Widget build(BuildContext c) => Column(children: <Widget>[
    PageView(children: const <Widget>[Intro(), Setup(), Done()]),
    CustomScrollView(slivers: <Widget>[SliverList.list(children: const <Widget>[Header(), Body()])]),
  ]);
}
''',
  ),
  (
    'children given by the caller',
    '''
class Section extends StatelessWidget {
  const Section({required this.children});
  final List<Widget> children;
  Widget build(BuildContext c) => ListView(children: children);
}
''',
  ),
  (
    'take(10), shrinkWrap',
    '''
class A extends StatelessWidget {
  final List<String> names;
  Widget build(BuildContext c) => Column(children: <Widget>[
    ListView(children: <Widget>[for (final n in names.take(10)) Text(n)]),
    ListView(shrinkWrap: true, children: names.map(Text.new).toList()),
  ]);
}
''',
  ),
];

/// The diff of a pull request that adds [source] as a new file at [path].
String _newFile(String source, {String path = 'lib/a.dart'}) {
  final List<String> lines = source.trimRight().split('\n');
  return <String>[
    'diff --git a/$path b/$path',
    'new file mode 100644',
    '--- /dev/null',
    '+++ b/$path',
    '@@ -0,0 +1,${lines.length} @@',
    for (final String line in lines) '+$line',
  ].join('\n');
}

Set<int> _lines(List<Finding> findings) => <int>{
  for (final Finding f in findings) f.line,
};

String? _none(String path) => null;

const String _pages = '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => PageView(children: items.map(Text.new).toList());
}
''';

void main() {
  group('P5 on a new file', () {
    for (final (String name, String source) in _cases) {
      test(name, () {
        final List<String> lines = source.trimRight().split('\n');
        final Set<int> expected = <int>{
          for (int i = 0; i < lines.length; i++)
            if (lines[i].trimRight().endsWith('//<')) i + 1,
        };
        final CodeDecision decision = longLists(
          parseDiff(_newFile(source)),
          <String, String>{'lib/a.dart': source},
          _none,
        );
        expect(_lines(decision.findings), expected);
      });
    }
  });

  group('P5 compares with the code before the pull request', () {
    const List<(String, String, String, Set<int>)> changes =
        <(String, String, String, Set<int>)>[
          (
            'builder-to-children',
            r'''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,7 +1,6 @@
 class A extends StatelessWidget {
   final List<String> items;
-  Widget build(BuildContext c) => ListView.builder(
-    itemCount: items.length,
-    itemBuilder: (c, i) => Text(items[i]),
+  Widget build(BuildContext c) => ListView(
+    children: items.map(Text.new).toList(),
   );
 }
''',
            r'''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => ListView(
    children: items.map(Text.new).toList(),
  );
}
''',
            <int>{3},
          ),
          (
            'children-to-builder',
            r'''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,6 +1,7 @@
 class A extends StatelessWidget {
   final List<String> items;
-  Widget build(BuildContext c) => ListView(
-    children: items.map(Text.new).toList(),
+  Widget build(BuildContext c) => ListView.builder(
+    itemCount: items.length,
+    itemBuilder: (c, i) => Text(items[i]),
   );
 }
''',
            r'''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => ListView.builder(
    itemCount: items.length,
    itemBuilder: (c, i) => Text(items[i]),
  );
}
''',
            <int>{},
          ),
          (
            'column-wrapped-in-scroll-view',
            r'''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,5 +1,6 @@
 class A extends StatelessWidget {
   final List<String> items;
-  Widget build(BuildContext c) =>
-    Column(children: items.map(Text.new).toList());
+  Widget build(BuildContext c) => SingleChildScrollView(
+    child: Column(children: items.map(Text.new).toList()),
+  );
 }
''',
            r'''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => SingleChildScrollView(
    child: Column(children: items.map(Text.new).toList()),
  );
}
''',
            <int>{4},
          ),
          (
            'item-changed-in-old-loop',
            r'''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -2,7 +2,7 @@
   final List<String> items;
   Widget build(BuildContext c) => ListView(
     children: <Widget>[
-      for (final String i in items) Text(i),
+      for (final String i in items) Text(i, maxLines: 1),
     ],
   );
 }
''',
            r'''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => ListView(
    children: <Widget>[
      for (final String i in items) Text(i, maxLines: 1),
    ],
  );
}
''',
            <int>{},
          ),
        ];
    for (final (String name, String diff, String source, Set<int> expected)
        in changes) {
      test(name, () {
        final CodeDecision decision = longLists(
          parseDiff(diff),
          <String, String>{'lib/a.dart': source},
          _none,
        );
        expect(_lines(decision.findings), expected);
      });
    }
  });

  test('reads a collection declared in an imported file', () {
    const String page = '''
import 'package:app/data.dart';

class A extends StatelessWidget {
  Widget build(BuildContext c) => ListView(
    children: releases.map(Text.new).toList(),
  );
}
''';
    String? read(String path) => switch (path) {
      // A list that the code of the app fills.
      'lib/data.dart' => 'List<String> releases = <String>[];',
      _ => null,
    };
    final CodeDecision decision = longLists(
      parseDiff(_newFile(page)),
      <String, String>{'lib/a.dart': page},
      read,
    );
    expect(_lines(decision.findings), <int>{4});

    // A collection that is not found in the project is not decided.
    expect(
      longLists(parseDiff(_newFile(page)), <String, String>{
        'lib/a.dart': page,
      }, _none).findings,
      isEmpty,
    );
  });

  test('checks the code of the app, not its tests', () {
    const String source = '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => ListView(children: items.map(Text.new).toList());
}
''';
    final CodeDecision decision = longLists(
      parseDiff(_newFile(source, path: 'test/a_test.dart')),
      <String, String>{'test/a_test.dart': source},
      _none,
    );
    expect(decision.applies, isFalse);
    expect(decision.findings, isEmpty);
  });

  test('proposes the builder that fits the list widget', () {
    const String source = '''
class A extends StatelessWidget {
  final List<String> items;
  Widget build(BuildContext c) => Column(children: <Widget>[
    ListView(children: items.map(Text.new).toList()),
    GridView.count(crossAxisCount: 2, children: items.map(Text.new).toList()),
    SingleChildScrollView(child: Column(children: items.map(Text.new).toList())),
    CustomScrollView(slivers: <Widget>[
      SliverToBoxAdapter(child: Column(children: items.map(Text.new).toList())),
    ]),
  ]);
}
''';
    final List<Finding> findings = longLists(
      parseDiff(_newFile(source)),
      <String, String>{'lib/a.dart': source},
      _none,
    ).findings;
    expect(findings.map((Finding f) => f.line), <int>[4, 5, 6, 8]);
    expect(findings[0].message, contains('Use `ListView.builder`'));
    expect(findings[0].message, contains('they come from `items`'));
    expect(findings[1].message, contains('Use `GridView.builder`'));
    expect(
      findings[2].message,
      contains('in place of the `SingleChildScrollView` and its `Column`'),
    );
    expect(findings[3].message, contains('Use a `SliverList.builder`'));
    expect(
      longLists(parseDiff(_newFile(_pages)), <String, String>{
        'lib/a.dart': _pages,
      }, _none).findings.single.message,
      contains('Use `PageView.builder`'),
    );
    expect(findings[0].evidence, startsWith('ListView('));
  });
}
