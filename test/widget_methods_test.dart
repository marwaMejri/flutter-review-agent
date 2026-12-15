import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

// Each case is a new file. A line that ends with `//<` gets P3, and no other
// line.
const List<(String, String)> _cases = <(String, String)>[
  (
    'methods and getters that return a tree, or a widget called twice',
    '''
import 'package:flutter/material.dart';
class Settings extends StatelessWidget {
  const Settings({required this.title, super.key});
  final String title;
  Widget build(BuildContext context) => Scaffold(
    appBar: _appBar(),
    body: Column(children: <Widget>[_header(), _badge(), _footer, _badge(), _list(), _status(true)]),
  );
  Widget _header() { //<
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(children: <Widget>[const Icon(Icons.info), Text(title)]),
    );
  }
  Widget _badge() => Text(title); //<
  Widget get _footer => Column(children: <Widget>[Text(title)]); //<
  PreferredSizeWidget _appBar() => AppBar(title: Text(title)); //<
  Widget _list() => ListView.builder(itemCount: 3, itemBuilder: (context, i) => Text('\$i')); //<
  Widget? _status(bool on) => on ? const SizedBox() : Card(child: Text(title)); //<
}
''',
  ),
  (
    'one widget with nothing inside, @override, build, out of a widget',
    '''
import 'package:flutter/material.dart';
class Downloads extends StatelessWidget {
  const Downloads({required this.stub, super.key});
  final Stub stub;
  Widget build(BuildContext context) => Row(children: <Widget>[_actions()!, _icon()]);
  // As in finamp #1824: one widget of a class, with no widget inside it.
  Widget? _actions() {
    if (stub.done) return null;
    return _ActionsMenu(stub: stub, canDelete: true);
  }
  Widget _icon() => const Icon(Icons.download);
}
abstract class MenuEntry extends StatelessWidget {
  const MenuEntry({super.key});
  Widget buildEntry(BuildContext context);
  Widget build(BuildContext context) => buildEntry(context);
}
class RedownloadEntry extends MenuEntry {
  const RedownloadEntry({super.key});
  @override
  Widget buildEntry(BuildContext context) => ListTile(title: const Text('Redownload'));
  @override
  Widget build(BuildContext context) => buildEntry(context);
}
class Dialogs {
  Widget confirm(String text) => AlertDialog(content: Text(text));
}
Widget artwork(String url) => ClipRRect(child: Image.network(url));
''',
  ),
  (
    'a method given as a builder, and the same tree called by build()',
    '''
import 'package:flutter/material.dart';
class Reader extends StatelessWidget {
  const Reader({required this.pages, super.key});
  final List<String> pages;
  // As in Venera-Next #253: the method is the builder of a LayoutBuilder.
  Widget build(BuildContext context) => Column(children: <Widget>[
    LayoutBuilder(builder: _buildList),
    _buildFooter(context, const BoxConstraints()),
  ]);
  Widget _buildList(BuildContext context, BoxConstraints viewport) {
    return ListView.builder(itemCount: pages.length, itemBuilder: (context, i) => Text(pages[i]));
  }
  Widget _buildFooter(BuildContext context, BoxConstraints viewport) { //<
    return ListView.builder(itemCount: pages.length, itemBuilder: (context, i) => Text(pages[i]));
  }
}
''',
  ),
];

String _newFile(String source, String path) {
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

CodeDecision _check(String source, [String path = 'lib/a.dart']) =>
    widgetMethods(parseDiff(_newFile(source, path)), <String, String>{
      path: source,
    });

void main() {
  for (final (String name, String source) in _cases) {
    test(name, () {
      expect(<int>{
        for (final Finding f in _check(source).findings) f.line,
      }, _marked(source));
    });
  }

  test('the remark names the tree, or the places that call it', () {
    final List<Finding> found = _check(_cases.first.$2).findings;
    expect(found.first.message, contains('`_header` returns a widget tree'));
    expect(found.first.message, contains('`Padding > Row`'));
    expect(
      found.firstWhere((Finding f) => f.message.contains('_badge')).message,
      contains('called from 2 places'),
    );
  });

  test('a test file is not checked', () {
    // As in proxypin #1032: a function that builds the app for pumpWidget.
    const String source = '''
import 'package:flutter/material.dart';
class Harness extends StatelessWidget {
  const Harness({super.key});
  Widget build(BuildContext context) => _app();
  Widget _app() => MaterialApp(home: Scaffold(body: Text('a')));
}
''';
    expect(_check(source, 'test/preview_test.dart').applies, isFalse);
  });

  test('a method that the pull request does not add gets no remark', () {
    const String source = '''
import 'package:flutter/material.dart';
class A extends StatelessWidget {
  const A({super.key});
  Widget build(BuildContext context) => _header();
  Widget _header() => Padding(padding: EdgeInsets.zero, child: Text('b'));
}
''';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -4,2 +4,2 @@
-  Widget build(BuildContext context) => _old();
+  Widget build(BuildContext context) => _header();
   Widget _header() => Padding(padding: EdgeInsets.zero, child: Text('b'));
''';
    final CodeDecision d = widgetMethods(parseDiff(diff), <String, String>{
      'lib/a.dart': source,
    });
    expect(d.findings, isEmpty);
  });
}
