import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

// Each case is a new file lib/a.dart. A line that ends with `//<` is a
// behavior, and no other line.
const List<(String, String)> _newFiles = <(String, String)>[
  // ---- behaviors ----
  (
    'conditions, in code and in the argument of a widget',
    '''
import 'package:flutter/material.dart';
class Badge extends StatelessWidget {
  const Badge(this.count, this.beta, {super.key});
  final int count;
  final bool beta;
  Widget build(BuildContext context) => Column(children: <Widget>[
    if (beta) const Text('Beta'), //<
    Visibility(visible: count > 0, child: Text('\$count')), //<
    Text(beta ? 'Beta' : 'Stable'), //<
    Opacity(opacity: !beta
        ? 1 : 0.5, child: beta ? const Text('x') : null), //<
  ]);
}
''',
  ),
  (
    'a choice of style is not a behavior',
    '''
import 'package:flutter/material.dart';
class Bubble extends StatelessWidget {
  const Bubble(this.you, this.ios, this.color, {super.key});
  final bool you;
  final bool ios;
  final Color? color;
  Widget build(BuildContext context) => Material(
    elevation: ios ? 0 : 1,
    color: you
        ? ColorScheme.of(context).secondary
        : ColorScheme.of(context).surface,
    shadowColor: color ?? Colors.grey,
    child: Text('x', style: TextStyle(
      fontWeight: you ? FontWeight.bold : FontWeight.normal,
      decoration: ios ? TextDecoration.lineThrough : null,
    )),
  );
}
''',
  ),
  (
    'a choice of a mode of the app, or of a number that is not a look',
    '''
import 'package:flutter/material.dart';
enum Mode { inline, columns }
class Tree extends StatelessWidget {
  const Tree(this.inline, this.premium, this.limit, {super.key});
  final bool inline;
  final bool premium;
  final int? limit;
  Widget build(BuildContext context) => Moves(
    mode: inline ? Mode.inline : Mode.columns, //<
    retries: premium ? 5 : 1, //<
    shown: limit ?? 10, //<
  );
}
''',
  ),
  (
    'a switch, a loop, an action and a change of state',
    '''
import 'package:flutter/material.dart';
class Counter extends StatefulWidget {
  const Counter({super.key});
  State<Counter> createState() => _CounterState();
}
class _CounterState extends State<Counter> {
  int _count = 0;
  String _label(int n) => switch (n) { //<
    0 => 'none', //<
    _ => 'some', //<
  };
  int _sum(List<int> items) {
    int total = 0;
    for (final int i in items) { //<
      total += i;
    }
    return total;
  }
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => _count++), //<
    child: Text(_label(_count + _sum(<int>[]))),
  );
}
''',
  ),
  (
    'a new public method, a getter that computes, and what passes on',
    '''
class ReleasesRepository {
  ReleasesRepository(this._remote);
  final Remote _remote;
  final List<int> _ids = <int>[];
  Future<List<int>> fetch() async { //<
    final List<int> ids = await _remote.ids();
    return ids.where((int id) => id > 0).toList(); //<
  }
  int get count => _ids.length + 1; //<
  List<int> _newestFirst(List<int> ids) =>
      List<int>.of(ids)..sort((int a, int b) => b.compareTo(a)); //<
  List<int> get ids => _ids;
  Future<List<int>> load() => _remote.ids();
  Future<void> save(int id) async {
    await _remote.save(id);
  }
}
abstract class Remote {
  Future<List<int>> ids();
  Future<void> save(int id);
}
''',
  ),
  // ---- no behavior ----
  (
    'a constant, an export, a widget that shows a text, a wrapper',
    '''
export 'package:flutter/material.dart';
import 'package:flutter/material.dart';
const String supportEmail = 'support@example.com';
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}
''',
  ),
  (
    'a getter or a method that only gives a value',
    '''
class Shareable {
  final List<int> _items = <int>[];
  Object get key => this;
  bool get enabled => true;
  List<int> get items {
    return _items;
  }
  bool shouldRepaint(Object old) => false;
  String get title => 'Shareable';
}
''',
  ),
  (
    'a function that the widget passes on, and an empty one',
    '''
import 'package:flutter/material.dart';
class Item extends StatelessWidget {
  const Item({required this.onTap, required this.onLongPress, super.key});
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  Widget build(BuildContext context) => Column(children: <Widget>[
    TextButton(onPressed: onTap, child: const Text('a')),
    Switch(value: true, onChanged: (_) {}),
    Row(children: <Widget>[Tile(onTap: this.onLongPress)]),
    Builder(builder: (BuildContext c) => Tile(onTap: onLongPress)),
  ]);
}
Widget button(VoidCallback onSelected) => TextButton(onPressed: onSelected, child: const Text('c'));
class Form1 extends StatefulWidget {
  const Form1({required this.onDone, super.key});
  final VoidCallback onDone;
  State<Form1> createState() => _Form1State();
}
class _Form1State extends State<Form1> {
  void _submit() {}
  Widget build(BuildContext context) => Row(children: <Widget>[
    TextButton(onPressed: _submit, child: const Text('a')), //<
    TextButton(onPressed: widget.onDone, child: const Text('b')),
  ]);
}
''',
  ),
  (
    'closing with no value, and a look chosen by the brightness',
    '''
import 'package:flutter/material.dart';
class Done extends StatelessWidget {
  const Done({super.key});
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool isDark = theme.brightness == Brightness.dark;
    return Column(children: <Widget>[
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('a')),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('b')),
      TextButton(onPressed: () => context.pop(), child: const Text('c')),
      Picture(path: Theme.of(context).brightness == Brightness.dark ? Pictures.dark : Pictures.light),
      Picture(path: isDark ? Pictures.dark : Pictures.light),
    ]);
  }
}
''',
  ),
  (
    'closing with a value, and a brightness chosen with a setting',
    '''
import 'package:flutter/material.dart';
class Picker extends StatelessWidget {
  const Picker(this.autoInvert, {super.key});
  final bool autoInvert;
  Widget build(BuildContext context) => Column(children: <Widget>[
    Choice(onChanged: (String value) => context.pop(value)), //<
    Paper(inverted: !autoInvert && Theme.of(context).brightness == Brightness.dark), //<
  ]);
}
''',
  ),
  (
    'the paint of a CustomPainter, and a condition in it',
    '''
import 'package:flutter/rendering.dart';
class Frame extends CustomPainter {
  Frame(this.image, this.cropped);
  final Image image;
  final bool cropped;
  void paint(Canvas canvas, Size size) {
    canvas.drawImage(image, Offset.zero, Paint());
    if (cropped) { //<
      canvas.drawRect(Offset.zero & size, Paint());
    }
  }
  bool shouldRepaint(Frame old) => old.image != image;
}
''',
  ),
  (
    'a copy, a setter, a table of values, a guard of mounted',
    '''
import 'package:flutter/material.dart';
class ThemeModel {
  ThemeModel({this.mode = 0, this.amoled = false});
  final int mode;
  final bool amoled;
  ThemeModel copy({int? mode, bool? amoled}) => ThemeModel(mode: mode ?? this.mode, amoled: amoled ?? this.amoled);
}
class Settings extends Notifier<Prefs> {
  int _limit = 0;
  void setLimit(int value) => _limit = value;
  void setRefresh(bool value) => state = state.copyWith(refresh: value);
}
class _PageState extends State<Page> {
  Future<void> _load() async {
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    if (context.mounted) Navigator.of(context).pop();
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'a method that only sets fields, a text made of values',
    '''
class HdrWindow {
  Object? _view;
  Rect? _rect;
  void textureShown(Object view, Rect rect) {
    _view = view;
    _rect = rect;
  }
  static String asset(String type) => 'assets/reactions/\$type.svg';
}
''',
  ),
  (
    'fields set with a computation, a text made with a call',
    '''
class Window {
  Rect? _rect;
  int _shown = 0;
  void show(Rect rect) { //<
    _rect = rect;
    _shown = _shown + 1;
  }
  String title(String name) => 'Hello \${name.toUpperCase()}'; //<
}
''',
  ),
  (
    'a setter that computes, a table with a computed text, mounted and more',
    '''
import 'package:flutter/material.dart';
class Cart extends ChangeNotifier {
  int _count = 0;
  void add(int n) => _count = _count + n; //<
  String label(int n) => switch (n) { //<
    0 => 'empty', //<
    _ => '\$n items', //<
  };
  Future<void> retry(BuildContext context, bool again) async { //<
    await Future<void>.delayed(Duration.zero);
    if (context.mounted && again) await retry(context, false); //<
  }
}
''',
  ),
  (
    'the wiring of a State, and the methods that describe data',
    '''
import 'package:flutter/material.dart';
class Model extends ChangeNotifier {}
class Page extends StatefulWidget {
  const Page({super.key});
  State<Page> createState() => _PageState();
}
class _PageState extends State<Page> {
  late final Model _model;
  void initState() {
    super.initState();
    _model = Model();
  }
  void dispose() {
    _model.dispose();
    super.dispose();
  }
  Widget build(BuildContext context) => Text('\$_model');
}
class Point {
  const Point(this.x);
  final int x;
  bool operator ==(Object other) => other is Point && other.x == x;
  int get hashCode => x.hashCode;
  Point copyWith({int? x}) => Point(x ?? this.x);
}
''',
  ),
];

String _newFile(String source, [String path = 'lib/a.dart']) {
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

Set<int> _marked(String source) {
  final List<String> lines = source.trimRight().split('\n');
  return <int>{
    for (int i = 0; i < lines.length; i++)
      if (lines[i].trimRight().endsWith('//<')) i + 1,
  };
}

List<Behavior> _behaviors(String diff, Map<String, String> sources) =>
    addedBehaviors(
      files: parseDiff(diff),
      deleted: parseDeletedFiles(diff),
      sources: sources,
    );

void main() {
  group('the behaviors of a new file', () {
    for (final (String name, String source) in _newFiles) {
      test(name, () {
        final List<Behavior> found = _behaviors(
          _newFile(source),
          <String, String>{'lib/a.dart': source},
        );
        expect(<int>{for (final Behavior b in found) b.line}, _marked(source));
      });
    }
  });

  test('a changed computation, and not a changed constant', () {
    const String source =
        'int total(int a, int b) {\n  return a * b;\n}\nconst int limit = 6;\n';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,4 +1,4 @@
 int total(int a, int b) {
-  return a + b;
+  return a * b;
 }
-const int limit = 5;
+const int limit = 6;''';
    final List<Behavior> found = _behaviors(diff, <String, String>{
      'lib/a.dart': source,
    });
    expect(found.map((Behavior b) => (b.line, b.kind)), <(int, String)>[
      (2, 'computation'),
    ]);
  });

  test('an entry added to a table of values that is already there', () {
    const String source = '''
String languageName(String code) => switch (code) {
  'fr' => 'Français',
  'ko' => '한국어',
  'ru' => 'Русский',
  _ => code,
};
String unitName(int n) => switch (n) {
  1 => 'one \${n.isEven}',
  2 => 'two',
  _ => 'many',
};
''';
    // The pull request adds `'ko'` to the first table, a computed case to
    // the second.
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,9 +1,10 @@
 String languageName(String code) => switch (code) {
   'fr' => 'Français',
+  'ko' => '한국어',
   'ru' => 'Русский',
   _ => code,
 };
 String unitName(int n) => switch (n) {
-  1 => 'one',
+  1 => 'one \${n.isEven}',
   2 => 'two',
   _ => 'many',
 };
''';
    final List<Behavior> found = _behaviors(diff, <String, String>{
      'lib/a.dart': source,
    });
    expect(<int>{for (final Behavior b in found) b.line}, <int>{8});
  });

  test('a method whose parameters change is a changed method', () {
    const String source = '''
class RemotePlay {
  Future<void> castVideo(String video, {required String title}) async {
    final List<String> found = await search(title);
    play(video, found);
  }
}
''';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,6 +1,6 @@
 class RemotePlay {
-  Future<void> castVideo(String video, String referer) async {
-    final List<String> found = await search(referer);
+  Future<void> castVideo(String video, {required String title}) async {
+    final List<String> found = await search(title);
     play(video, found);
   }
 }
''';
    final List<Behavior> found = _behaviors(diff, <String, String>{
      'lib/a.dart': source,
    });
    expect(found.single.line, 2);
    expect(found.single.kind, 'changedMethod');
    expect(
      untestedBehaviors(
        files: parseDiff(diff),
        deleted: parseDeletedFiles(diff),
        sources: <String, String>{'lib/a.dart': source},
      ).findings.single.message,
      contains('This adds a change to a method'),
    );
  });

  test('a renamed method, with the same body, is not a behavior', () {
    const String source =
        'int sum(List<int> items) {\n  return items.length;\n}\n';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,3 +1,3 @@
-int count(List<int> items) {
+int sum(List<int> items) {
   return items.length;
 }''';
    expect(_behaviors(diff, <String, String>{'lib/a.dart': source}), isEmpty);
  });

  test('code moved to another file is not a behavior', () {
    const String moved = '''
import 'package:flutter/material.dart';
class Tile extends StatelessWidget {
  const Tile(this.beta, {super.key});
  final bool beta;
  Widget build(BuildContext context) =>
      ListTile(title: Text(beta ? 'Beta' : 'Stable'), onTap: () {});
}
''';
    final String diff =
        '''
${_newFile(moved, 'lib/tile.dart')}
diff --git a/lib/page.dart b/lib/page.dart
--- a/lib/page.dart
+++ b/lib/page.dart
@@ -1,2 +1,2 @@
 Widget page(bool beta) =>
-      ListTile(title: Text(beta ? 'Beta' : 'Stable'), onTap: () {});
+    Tile(beta);
''';
    final List<Behavior> found = _behaviors(diff, <String, String>{
      'lib/tile.dart': moved,
      'lib/page.dart': 'Widget page(bool beta) =>\n    Tile(beta);\n',
    });
    expect(found, isEmpty);
  });

  test('a test file and a generated file have no behavior', () {
    const String source =
        'int f(int a) {\n  if (a > 0) return 1;\n  return 0;\n}\n';
    final String diff =
        '${_newFile(source, 'lib/a.g.dart')}\n'
        '${_newFile(source, 'test/a_test.dart')}';
    expect(
      _behaviors(diff, <String, String>{
        'lib/a.g.dart': source,
        'test/a_test.dart': source,
      }),
      isEmpty,
    );
  });

  test('a file whose header says that a tool wrote it has no behavior', () {
    const String body =
        'int f(int a) {\n  if (a > 0) return 1;\n  return 0;\n}\n';
    for (final String header in <String>[
      '// AUTO GENERATED FILE, DO NOT EDIT.\n//\n// Generated by `package:ffigen`.\n',
      '// Autogenerated by jnigen. DO NOT EDIT!\n',
      '// GENERATED BY drift_dev, DO NOT MODIFY.\n',
    ]) {
      final String source = '$header$body';
      expect(
        _behaviors(_newFile(source, 'lib/bindings.dart'), <String, String>{
          'lib/bindings.dart': source,
        }),
        isEmpty,
        reason: header,
      );
    }
    // A comment that only asks not to edit a part is not a generated file.
    const String own = '// Do not edit the order of the cases.\n$body';
    expect(
      _behaviors(_newFile(own, 'lib/own.dart'), <String, String>{
        'lib/own.dart': own,
      }),
      isNotEmpty,
    );
  });

  group('T3 decided by the code', () {
    const String code =
        'int sign(int a) {\n  if (a < 0) return -1;\n  return 1;\n}\n';

    CodeAnswer t3(String diff, Map<String, String> sources) =>
        untestedBehaviors(
          files: parseDiff(diff),
          deleted: parseDeletedFiles(diff),
          sources: sources,
        );

    test('a behavior and no added check: the remark, on the first one', () {
      final CodeAnswer answer = t3(_newFile(code), <String, String>{
        'lib/a.dart': code,
      });
      expect(answer.applies, isTrue);
      expect(answer.findings.single.line, 1);
      expect(answer.findings.single.rule, 'T3');
      expect(answer.findings.single.message, contains('a new method'));
      expect(answer.undecided, isEmpty);
    });

    test('a behavior and an added check: the model, on its lines', () {
      const String test =
          "import 'package:test/test.dart';\nvoid main() {\n"
          "  test('s', () => expect(1, 1));\n}\n";
      final String diff =
          '${_newFile(code)}\n${_newFile(test, 'test/a_test.dart')}';
      final CodeAnswer answer = t3(diff, <String, String>{
        'lib/a.dart': code,
        'test/a_test.dart': test,
      });
      expect(answer.applies, isTrue);
      expect(answer.findings, isEmpty);
      expect(answer.undecided, <String, Set<int>>{
        'lib/a.dart': <int>{1, 2},
      });
    });

    test('the remark goes on a new method before a condition', () {
      const String two =
          'int _abs(int a) => a < 0 ? -a : a;\n'
          'int sign(int a) {\n  return _abs(a) == a ? 1 : -1;\n}\n';
      final CodeAnswer answer = t3(_newFile(two), <String, String>{
        'lib/a.dart': two,
      });
      expect(answer.findings.single.line, 2);
    });

    test('no behavior: T3 does not apply', () {
      const String constant = "const String name = 'a';\n";
      final CodeAnswer answer = t3(_newFile(constant), <String, String>{
        'lib/a.dart': constant,
      });
      expect(answer.applies, isFalse);
      expect(answer.findings, isEmpty);
    });
  });
}
