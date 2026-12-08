import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

import 'type_fixtures.dart';

// Each case is a new file lib/a.dart. A line that ends with `//<` must get
// B2, and no other line; a line that ends with `//?` is left to the model.
const String _h =
    "import 'dart:async';\nimport 'package:flutter/material.dart';\n";

const List<(String, String)> _cases = <(String, String)>[
  // ---- remarks ----
  (
    'a variable of build()',
    '''
${_h}class _AState extends State<A> {
  Widget build(BuildContext context) {
    final TextEditingController controller = TextEditingController(); //<
    return TextField(controller: controller);
  }
}
''',
  ),
  (
    'given to a widget',
    '''
${_h}class _AState extends State<A> {
  Widget build(BuildContext context) =>
      TextField(controller: TextEditingController(), focusNode: FocusNode()); //<
}
''',
  ),
  (
    'the build() of a StatelessWidget',
    '''
${_h}class A extends StatelessWidget {
  Widget build(BuildContext context) => TextField(focusNode: FocusNode()); //<
}
''',
  ),
  (
    'in a builder and in a map',
    '''
${_h}class _AState extends State<A> {
  List<String> items = <String>[];
  Widget build(BuildContext context) => Column(children: <Widget>[
    Builder(builder: (BuildContext c) => TextField(controller: TextEditingController())), //<
    ...items.map((String i) => TextField(focusNode: FocusNode())), //<
    ListView.builder(itemBuilder: (BuildContext c, int i) => TextField(focusNode: FocusNode())), //<
  ]);
}
''',
  ),
  (
    'a recognizer of a TextSpan',
    '''
${_h}class A extends StatelessWidget {
  Widget build(BuildContext context) => RichText(
    text: TextSpan(text: 'a', recognizer: TapGestureRecognizer()..onTap = () {}), //<
  );
}
''',
  ),
  (
    'a StreamController and a Timer',
    '''
${_h}class _AState extends State<A> {
  Widget build(BuildContext context) {
    final StreamController<int> events = StreamController(); //<
    Timer(const Duration(seconds: 1), () {}); //<
    return Text('\${events.hashCode}');
  }
}
''',
  ),
  (
    'listen() on a stream',
    '''
${_h}class _AState extends State<A> {
  Stream<int> numbers = Stream.periodic(const Duration(seconds: 1));
  Widget build(BuildContext context) {
    numbers.listen((int n) {}); //<
    return const SizedBox();
  }
}
''',
  ),
  (
    'a method that build() calls, also as a builder',
    '''
${_h}class _AState extends State<A> {
  Widget build(BuildContext context) =>
      Column(children: <Widget>[_field(), ListView.builder(itemBuilder: _item)]);
  Widget _field() => TextField(controller: TextEditingController()); //<
  Widget _item(BuildContext c, int i) => TextField(focusNode: FocusNode()); //<
}
''',
  ),
  // ---- no remark ----
  (
    'created once in initState',
    '''
${_h}class _AState extends State<A> {
  late final TextEditingController _c;
  void initState() {
    super.initState();
    _c = TextEditingController();
  }
  void dispose() {
    _c.dispose();
    super.dispose();
  }
  Widget build(BuildContext context) => TextField(controller: _c);
}
''',
  ),
  (
    'in a callback, also in a builder inside it',
    '''
${_h}class _AState extends State<A> {
  Widget build(BuildContext context) => ElevatedButton(
    onPressed: () {
      final TextEditingController c = TextEditingController();
      Builder(builder: (BuildContext x) => TextField(controller: c, focusNode: FocusNode()));
      _later();
    },
    child: const SizedBox(),
  );
  void _later() => FocusNode();
}
''',
  ),
  (
    'a factory: the function returns the object',
    '''
${_h}class Model extends ChangeNotifier {}
class Provider extends StatelessWidget { Provider({required Object create}); }
class A extends StatelessWidget {
  Widget build(BuildContext context) {
    Provider(create: (BuildContext c) => Model());
    return Provider(create: (BuildContext c) {
      return Model();
    });
  }
}
''',
  ),
  (
    'created once with ??=',
    '''
${_h}class _AState extends State<A> {
  TextEditingController? _c;
  Widget build(BuildContext context) {
    _c ??= TextEditingController();
    return TextField(controller: _c);
  }
}
''',
  ),
  (
    'released in build()',
    '''
${_h}class A extends StatelessWidget {
  Widget build(BuildContext context) {
    final FocusNode node = FocusNode();
    node.dispose();
    return const SizedBox();
  }
}
''',
  ),
  (
    'the build() of a Riverpod Notifier, and ref.listen',
    '''
${_h}class WidgetRef { void listen(Object provider, Object f) {} }
class Counter {
  ValueNotifier<int> build() => ValueNotifier<int>(0);
}
class A extends StatelessWidget {
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(0, (Object? a, Object b) {});
    return const SizedBox();
  }
}
''',
  ),
  (
    'a const object, also of a type that cannot be read',
    '''
${_h}import 'package:unknown_package/unknown_package.dart';
class A extends StatelessWidget {
  Widget build(BuildContext context) =>
      const Column(children: <Widget>[MysteryWidget(), SizedBox()]);
}
''',
  ),
  (
    'a close() that is not of a Sink, and a widget',
    '''
${_h}class Drawer { Drawer(); void close() {} }
class A extends StatelessWidget {
  Widget build(BuildContext context) {
    Drawer();
    return Text('a');
  }
}
''',
  ),
  // ---- undecided ----
  (
    'given to a method that may keep it',
    '''
${_h}class A extends StatelessWidget {
  Widget build(BuildContext context) {
    Navigator.push(context, MaterialPageRoute()); //?
    return const SizedBox();
  }
}
''',
  ),
  (
    'set in a field',
    '''
${_h}class _AState extends State<A> {
  TextEditingController? _c;
  Widget build(BuildContext context) {
    _c = TextEditingController(); //?
    return TextField(controller: _c);
  }
}
''',
  ),
  (
    'a function that may not run during the build',
    '''
${_h}class _AState extends State<A> {
  Widget build(BuildContext context) {
    void reset() {
      FocusNode(); //?
    }
    Future<void>.delayed(const Duration(seconds: 1), () => TextField(focusNode: FocusNode())); //?
    return const SizedBox();
  }
}
''',
  ),
  (
    'a type that cannot be read, where only a widget can go',
    '''
${_h}import 'package:unknown_package/unknown_package.dart';
class _AState extends State<A> {
  List<int> items = <int>[];
  MysteryController? _m;
  Widget build(BuildContext context) {
    _m ??= MysteryController();
    return Column(children: <Widget>[
      MysteryTile(),
      for (final int i in items) MysteryTile(),
      if (items.isEmpty) MysteryTile(),
      Builder(builder: (BuildContext c) => MysteryTile()),
      ElevatedButton(onPressed: null, child: MysteryTile()),
      MysteryTile(controller: MysteryController()), //?
    ]);
  }
}
''',
  ),
  (
    'a type that cannot be found, and a stream of a getter',
    '''
${_h}import 'package:unknown_package/unknown_package.dart';
class _AState extends State<A> {
  Widget build(BuildContext context) {
    final c = MysteryController(); //?
    widget.events.listen((int e) {}); //?
    return const SizedBox();
  }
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
    return resourcesInBuild(
      files: parseDiff(diff),
      deleted: parseDeletedFiles(diff),
      sources: files,
      types: fixtures.index(files),
    );
  }

  group('B2 on a new file', () {
    for (final (String name, String source) in _cases) {
      test(name, () {
        final CodeAnswer answer = check(_newFile(source), source);
        expect(<int>{
          for (final Finding f in answer.findings) f.line,
        }, _marked(source, '//<'));
        expect(
          answer.undecided['lib/a.dart'] ?? <int>{},
          _marked(source, '//?'),
        );
      });
    }
  });

  test('B2 on the call of a method that build() did not call before', () {
    const String source = '''
import 'package:flutter/material.dart';
class A extends StatelessWidget {
  Widget build(BuildContext context) {
    return Column(children: <Widget>[_field()]);
  }
  Widget _field() => TextField(controller: TextEditingController());
}''';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -3,3 +3,3 @@
   Widget build(BuildContext context) {
-    return Column(children: <Widget>[]);
+    return Column(children: <Widget>[_field()]);
   }''';
    final CodeAnswer answer = check(diff, source);
    expect(<int>[for (final Finding f in answer.findings) f.line], <int>[4]);
    expect(answer.findings.single.message, contains('`_field()`'));
  });

  test('B2 leaves what was there before the pull request', () {
    const String source = '''
import 'package:flutter/material.dart';
class A extends StatelessWidget {
  Widget build(BuildContext context) {
    final FocusNode node = FocusNode();
    return TextField(focusNode: node, controller: TextEditingController());
  }
}''';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -3,6 +3,6 @@
   Widget build(BuildContext context) {
     final FocusNode node = FocusNode();
-    return TextField(focusNode: node);
+    return TextField(focusNode: node, controller: TextEditingController());
   }
 }''';
    final CodeAnswer answer = check(diff, source);
    expect(<int>[for (final Finding f in answer.findings) f.line], <int>[5]);
    expect(answer.findings.single.message, contains('TextEditingController'));
  });
}
