import 'dart:io';

import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

import 'type_fixtures.dart';

// Each case is a new file lib/a.dart. A line that ends with `//<` must get
// MEM1, and no other line; a line that ends with `//?` is left to the model.
const String _h =
    "import 'dart:async';\nimport 'package:flutter/material.dart';\n";

const List<(String, String)> _cases = <(String, String)>[
  // ---- 1. a class with no dispose() ----
  (
    'field, State with no dispose',
    '''
${_h}class _AState extends State<A> {
  final TextEditingController _search = TextEditingController(); //<
  Widget build(BuildContext context) => TextField(controller: _search);
}
''',
  ),
  (
    'initState, State with no dispose',
    '''
${_h}class _AState extends State<A> with SingleTickerProviderStateMixin {
  late AnimationController _c;
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(seconds: 1)); //<
  }
  Widget build(BuildContext context) => FadeTransition(opacity: _c, child: const Text('a'));
}
''',
  ),
  (
    'late final field, without a declared type',
    '''
${_h}class _AState extends State<A> {
  late final _focus = FocusNode(); //<
  late final ScrollController _scroll = ScrollController(); //<
  Widget build(BuildContext context) => ListView(controller: _scroll);
}
''',
  ),
  // ---- 2. a dispose() that forgets the object ----
  (
    'dispose() forgets one of two',
    '''
${_h}class _AState extends State<A> {
  final _name = TextEditingController();
  final _email = TextEditingController(); //<
  void dispose() {
    _name.dispose();
    super.dispose();
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'only removeListener in dispose()',
    '''
${_h}class _AState extends State<A> {
  final FocusNode _focus = FocusNode(); //<
  void initState() { super.initState(); _focus.addListener(_onFocus); }
  void _onFocus() {}
  void dispose() {
    _focus.removeListener(_onFocus);
    super.dispose();
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'a ValueNotifier, a TabController, a PageController',
    '''
${_h}class _AState extends State<A> with TickerProviderStateMixin {
  final ValueNotifier<int> _count = ValueNotifier<int>(0); //<
  late final TabController _tabs = TabController(length: 2, vsync: this); //<
  final _pages = PageController(); //<
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  // ---- 4. Timer.periodic ----
  (
    'Timer.periodic kept and never cancelled',
    '''
${_h}class _AState extends State<A> {
  Timer? _timer;
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {})); //<
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'Timer.periodic not kept',
    '''
${_h}class _AState extends State<A> {
  void initState() {
    super.initState();
    Timer.periodic(const Duration(seconds: 1), (_) => setState(() {})); //<
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  // ---- C. a StatelessWidget ----
  (
    'a controller in a StatelessWidget',
    '''
${_h}class A extends StatelessWidget {
  A({super.key});
  final TextEditingController _controller = TextEditingController(); //<
  Widget build(BuildContext context) => TextField(controller: _controller);
}
''',
  ),
  // ---- D. a class that is not a widget ----
  (
    'a ChangeNotifier that forgets its controller',
    '''
${_h}class SearchModel extends ChangeNotifier {
  final TextEditingController query = TextEditingController(); //<
  final FocusNode focus = FocusNode();
  void dispose() {
    focus.dispose();
    super.dispose();
  }
}
''',
  ),
  // ---- no remark ----
  (
    'disposed in dispose(), with ?. ! and a cascade',
    '''
${_h}class _AState extends State<A> {
  final _a = TextEditingController();
  FocusNode? _b = FocusNode();
  late ScrollController _c;
  final _d = ValueNotifier<bool>(false);
  void initState() { super.initState(); _c = ScrollController(); }
  void _onScroll() {}
  void dispose() {
    _a.dispose();
    _b?.dispose();
    _c..removeListener(_onScroll)..dispose();
    this._d.dispose();
    super.dispose();
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'Timer.periodic cancelled',
    '''
${_h}class _AState extends State<A> {
  late final Timer _timer = Timer.periodic(const Duration(seconds: 1), (_) {});
  void dispose() { _timer.cancel(); super.dispose(); }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'A. disposed in another method',
    '''
${_h}class _AState extends State<A> {
  final _a = TextEditingController();
  void _release() => _a.dispose();
  void dispose() { _release(); super.dispose(); }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'B. disposed in a loop over a list, or forEach',
    '''
${_h}class _AState extends State<A> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  final _c = FocusNode();
  final _d = FocusNode();
  void dispose() {
    for (final TextEditingController c in [_a, _b]) {
      c.dispose();
    }
    [_c, _d].forEach((FocusNode n) => n.dispose());
    super.dispose();
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'a tear-off given to another object',
    '''
${_h}class _AState extends State<A> {
  final _a = TextEditingController();
  void initState() { super.initState(); registry.onDispose(_a.dispose); }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'passed from outside, a hook, created in build()',
    '''
${_h}class _AState extends State<A> {
  late final TextEditingController _a = widget.controller;
  final ScrollController _b;
  _AState(this._b);
  Widget build(BuildContext context) {
    final c = TextEditingController();
    final d = useAnimationController();
    return TextField(controller: c);
  }
}
''',
  ),
  (
    'a type with no dispose(): GlobalKey, MenuController, Completer, a project class',
    '''
${_h}class FeedActionController { void go() {} }
class _AState extends State<A> {
  final _key = GlobalKey<FormState>();
  final _menu = MenuController();
  final _done = Completer<void>();
  final _actions = FeedActionController();
  final _timer = Timer(const Duration(seconds: 1), () {});
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'a static field and a top-level variable',
    '''
${_h}final TextEditingController globalSearch = TextEditingController();
class _AState extends State<A> {
  static final ScrollController shared = ScrollController();
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'a CurvedAnimation on a controller that the class disposes',
    '''
${_h}class _AState extends State<A> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  late final CurvedAnimation _curve = CurvedAnimation(parent: _c, curve: Curves.easeIn);
  void dispose() { _c.dispose(); super.dispose(); }
  Widget build(BuildContext context) => FadeTransition(opacity: _curve, child: const Text('a'));
}
''',
  ),
  (
    'D. a class with no dispose() that releases one object in another method',
    '''
${_h}class EvaluationService {
  final ValueNotifier<int> _state = ValueNotifier<int>(0);
  final ValueNotifier<double> _progress = ValueNotifier<double>(0); //<
  void _dispose() {
    _state.dispose();
  }
}
''',
  ),
  (
    'D. a cancel() of an object whose release is dispose() releases nothing',
    // As in Kazumi #2736: a singleton cancels a task of its dialog
    // controller; it releases none of its objects.
    '''
${_h}class DialogController extends ChangeNotifier {
  void cancel() {}
}
class AppDeepLinks {
  final _dialogs = DialogController();
  void open() {
    _dialogs.cancel();
  }
}
''',
  ),
  (
    'D. a plain class with no dispose() of its own',
    '''
${_h}class Job {
  final ValueNotifier<double> progress = ValueNotifier<double>(0);
  void run() {}
}
''',
  ),
  (
    'a class of the project that has a dispose()',
    '''
${_h}class Analyser { void dispose() {} }
class _AState extends State<A> {
  final _analyser = Analyser(); //<
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'a type read through an import prefix',
    '''
${_h}import 'raw.dart' as raw;
class _AState extends State<A> {
  final _raw = raw.Image(); //<
  final _rawNew = new raw.Image(); //<
  final _widget = Image();
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  // ---- undecided ----
  (
    'a helper outside the class',
    '''
${_h}class _AState extends State<A> {
  final _a = TextEditingController(); //?
  void dispose() { disposeAll([_a]); super.dispose(); }
  Widget build(BuildContext context) => const SizedBox();
}
''',
  ),
  (
    'a type that cannot be found',
    '''
${_h}import 'package:unknown_package/unknown_package.dart';
class _AState extends State<A> {
  final _a = MysteryController(); //?
  Widget build(BuildContext context) => const SizedBox();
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
    return undisposedObjects(
      files: parseDiff(diff),
      deleted: parseDeletedFiles(diff),
      sources: files,
      types: fixtures.index(<String, String>{
        ...files,
        'lib/raw.dart': 'class Image { Image(); void dispose() {} }',
      }),
    );
  }

  group('MEM1 on a new file', () {
    for (final (String name, String source) in _cases) {
      test(name, () {
        final CodeAnswer answer = check(_newFile(source), source);
        expect(<int>{
          for (final Finding f in answer.findings) f.line,
        }, _marked(source, '//<'));
        expect(
          answer.undecided['lib/a.dart'] ?? <int>{},
          containsAll(_marked(source, '//?')),
        );
        if (_marked(source, '//?').isEmpty) {
          expect(answer.undecided, isEmpty);
        }
      });
    }
  });

  group('MEM1 compares with the code before the pull request', () {
    const List<(String, String, String, Set<int>)> changes =
        <(String, String, String, Set<int>)>[
          (
            'dispose-removed',
            r'''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,9 +1,8 @@
 import 'package:flutter/material.dart';
 class _AState extends State<A> {
   final _a = TextEditingController();
   void dispose() {
-    _a.dispose();
     super.dispose();
   }
   Widget build(BuildContext context) => const SizedBox();
 }
''',
            r'''
import 'package:flutter/material.dart';
class _AState extends State<A> {
  final _a = TextEditingController();
  void dispose() {
    super.dispose();
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
            <int>{3},
          ),
          (
            'leak-there-before',
            r'''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,5 +1,5 @@
 import 'package:flutter/material.dart';
 class _AState extends State<A> {
   final _a = TextEditingController();
-  Widget build(BuildContext context) => const Text('a');
+  Widget build(BuildContext context) => const Text('b');
 }
''',
            r'''
import 'package:flutter/material.dart';
class _AState extends State<A> {
  final _a = TextEditingController();
  Widget build(BuildContext context) => const Text('b');
}
''',
            <int>{},
          ),
          (
            'new-field-in-old-class',
            r'''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,9 +1,10 @@
 import 'package:flutter/material.dart';
 class _AState extends State<A> {
   final _a = TextEditingController();
+  final _b = FocusNode();
   void dispose() {
     _a.dispose();
     super.dispose();
   }
   Widget build(BuildContext context) => const SizedBox();
 }
''',
            r'''
import 'package:flutter/material.dart';
class _AState extends State<A> {
  final _a = TextEditingController();
  final _b = FocusNode();
  void dispose() {
    _a.dispose();
    super.dispose();
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
            <int>{4},
          ),
          (
            'dispose-added',
            r'''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,4 +1,8 @@
 import 'package:flutter/material.dart';
 class _AState extends State<A> {
   final _a = TextEditingController();
+  void dispose() {
+    _a.dispose();
+    super.dispose();
+  }
   Widget build(BuildContext context) => const SizedBox();
 }
''',
            r'''
import 'package:flutter/material.dart';
class _AState extends State<A> {
  final _a = TextEditingController();
  void dispose() {
    _a.dispose();
    super.dispose();
  }
  Widget build(BuildContext context) => const SizedBox();
}
''',
            <int>{},
          ),
        ];
    for (final (String name, String diff, String source, Set<int> expected)
        in changes) {
      test(name, () {
        expect(<int>{
          for (final Finding f in check(diff, source).findings) f.line,
        }, expected);
      });
    }

    test('code moved to another file, with a field renamed', () {
      const String moved = '''
import 'package:flutter/material.dart';
class _AState extends State<A> {
  final _query = TextEditingController();
  Widget build(BuildContext context) => const SizedBox();
}''';
      final String diff = <String>[
        'diff --git a/lib/old.dart b/lib/old.dart',
        'deleted file mode 100644',
        '--- a/lib/old.dart',
        '+++ /dev/null',
        '@@ -1,5 +0,0 @@',
        "-import 'package:flutter/material.dart';",
        '-class _AState extends State<A> {',
        '-  final _search = TextEditingController();',
        '-  Widget build(BuildContext context) => const SizedBox();',
        '-}',
        _newFile(moved),
      ].join('\n');
      expect(check(diff, moved).findings, isEmpty);
    });
  });

  test('tells why, and puts the remark on the line of the object', () {
    final String source = _cases.first.$2;
    final CodeAnswer answer = check(_newFile(source), source);
    expect(answer.applies, isTrue);
    expect(answer.findings.single.rule, 'MEM1');
    expect(
      answer.findings.single.message,
      contains(
        '`_search` is a `TextEditingController`, which has a '
        '`dispose()`',
      ),
    );
    expect(
      answer.findings.single.evidence,
      startsWith('final TextEditingController _search'),
    );
    expect(answer.reason, contains('lib/a.dart, line 4'));
  });

  test('does not apply when no class creates such an object', () {
    const String source = '''
import 'package:flutter/material.dart';
class _AState extends State<A> {
  final _key = GlobalKey();
  Widget build(BuildContext context) => const SizedBox();
}''';
    expect(check(_newFile(source), source).applies, isFalse);
  });

  test('checks the code of the app, not its tests', () {
    const String source = '''
import 'package:flutter/material.dart';
class _AState extends State<A> {
  final _a = TextEditingController();
}''';
    final String diff = _newFile(source)
        .replaceAll('lib/a.dart', 'test/a_test.dart');
    final Map<String, String> files = <String, String>{
      'test/a_test.dart': source,
    };
    expect(
      undisposedObjects(
        files: parseDiff(diff),
        deleted: const <DiffFile>[],
        sources: files,
        types: fixtures.index(files),
      ).applies,
      isFalse,
    );
  });

  test('leaves every object to the model with no Flutter to read', () {
    final String source = _cases.first.$2;
    final Map<String, String> files = <String, String>{'lib/a.dart': source};
    final CodeAnswer answer = undisposedObjects(
      files: parseDiff(_newFile(source)),
      deleted: const <DiffFile>[],
      sources: files,
      types: TypeIndex(
        read: (String path) => files[path],
        packages: const <String, String>{'app': ''},
        sources: TypeSources(
          dartSdk: fixtures.dart,
          pubCaches: const <String>[],
        ),
      ),
    );
    expect(answer.findings, isEmpty);
    expect(answer.undecided['lib/a.dart'], contains(4));
  });

  test('reads the files of the project that the file imports', () {
    const String page = '''
import 'package:app/analyser.dart';
import 'package:flutter/material.dart';
class _AState extends State<A> {
  final _analyser = Analyser();
  Widget build(BuildContext context) => const SizedBox();
}''';
    final Map<String, String> files = <String, String>{
      'lib/a.dart': page,
      'lib/analyser.dart': "export 'src/analyser.dart';",
      'lib/src/analyser.dart': 'class Analyser { void dispose() {} }',
    };
    expect(
      undisposedObjects(
        files: parseDiff(_newFile(page)),
        deleted: const <DiffFile>[],
        sources: <String, String>{'lib/a.dart': page},
        types: fixtures.index(files),
      ).findings.single.line,
      4,
    );
    expect(Directory(fixtures.flutter).existsSync(), isTrue);
  });
}
