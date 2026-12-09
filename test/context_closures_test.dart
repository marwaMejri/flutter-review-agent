import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

import 'type_fixtures.dart';

// Each case is a new file lib/a.dart, with the files of _project. A line
// that ends with `//<` must get MEM3, and no other line; a line that ends
// with `//?` is left to the model.
const String _h =
    "import 'dart:async';\n"
    "import 'package:flutter/material.dart';\n"
    "import 'services.dart';\n";

/// Objects that live as long as the app, in the project.
const Map<String, String> _project = <String, String>{
  'lib/services.dart': '''
import 'dart:async';

final StreamController<String> appMessages = StreamController<String>.broadcast();

abstract class Store {
  void add(void Function() listener);
}

class SyncService {
  final List<void Function()> _listeners = <void Function()>[];
  late final Store _store;

  void onSynced(void Function() listener) => _listeners.add(listener);
  void register(void Function(Object) listener) {
    _listeners.add(() => listener(0));
  }
  void runNow(void Function() f) => f();
  void clear() => _listeners.clear();
  void onSaved(void Function() listener) => _store.add(listener);
}

final SyncService syncService = SyncService();
''',
};

const List<(String, String)> _cases = <(String, String)>[
  // ---- remarks ----
  (
    'a global stream listened to, never cancelled',
    '''
${_h}class _AState extends State<A> {
  void initState() {
    super.initState();
    appMessages.stream.listen((String m) { //<
      if (!mounted) return;
      print(context);
    });
  }
}
''',
  ),
  (
    'a service of the project that keeps the function',
    '''
${_h}class _AState extends State<A> {
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncService.onSynced(() => print(context)); //<
  }
}
''',
  ),
  (
    'a method of the class given by name, and a periodic Timer kept',
    '''
${_h}class _AState extends State<A> {
  Timer? _tick;
  void initState() {
    super.initState();
    appMessages.stream.listen(_show); //<
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => print(context)); //<
    Timer(const Duration(seconds: 1), () => print(context));
  }
  void _show(String m) => print(context);
}
''',
  ),
  (
    'a listener added to the controller of the widget, never removed',
    '''
${_h}class A extends StatefulWidget {
  final ScrollController controller = ScrollController();
}
class _AState extends State<A> {
  void initState() {
    super.initState();
    widget.controller.addListener(() => print(context)); //<
  }
}
''',
  ),
  // ---- no remark ----
  (
    'released in dispose()',
    '''
${_h}class A extends StatefulWidget {
  final ScrollController controller = ScrollController();
}
class _AState extends State<A> {
  late StreamSubscription<String> _sub;
  late Timer _timer;
  void initState() {
    super.initState();
    _sub = appMessages.stream.listen((String m) => print(context));
    _timer = Timer(const Duration(seconds: 1), () => print(context));
    widget.controller.addListener(_onScroll);
  }
  void _onScroll() => print(context);
  void dispose() {
    _sub.cancel();
    _timer.cancel();
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }
}
''',
  ),
  (
    'an object that the class creates',
    '''
${_h}class _AState extends State<A> {
  final ScrollController _scroll = ScrollController();
  void initState() {
    super.initState();
    _scroll.addListener(() => print(context));
    final StreamController<int> local = StreamController<int>();
    local.stream.listen((int i) => print(context));
  }
}
''',
  ),
  (
    'no context, its own context, a future, a list, a call at once',
    '''
${_h}class _AState extends State<A> {
  List<String> items = <String>[];
  Future<int>? load;
  void initState() {
    super.initState();
    syncService.onSynced(() => print('synced'));
    syncService.register((Object context) => print(context));
    load?.then((int v) => print(context));
    items.map((String i) => print(context));
    syncService.runNow(() => print(context));
  }
}
''',
  ),
  (
    'a constructor, and an object that dispose() calls',
    '''
${_h}class _AState extends State<A> {
  void initState() {
    super.initState();
    syncService.onSynced(() => print(context));
    ListView.builder(itemBuilder: (BuildContext c, int i) => Text('\$context'));
  }
  void dispose() {
    syncService.clear();
    super.dispose();
  }
}
''',
  ),
  (
    'an enum, and a value made from a type that cannot be read',
    '''
${_h}enum Side { white, black }
class _AState extends State<A> {
  void initState() {
    super.initState();
    Side.values.map((Side s) => print(context));
  }
  Object show(source) {
    final Object rows = source.rows.map((Object r) => print(context)).toList();
    return source.when(data: (Object d) => print(context));
  }
}
''',
  ),
  // ---- left to the model ----
  (
    'a method of Flutter, and a type that cannot be read',
    '''
${_h}class _AState extends State<A> {
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => print(context)); //?
  }
  void attach(source) {
    source.listen((Object e) => print(context)); //?
  }
}
''',
  ),
  (
    'a service that gives the function to an interface',
    '''
${_h}class _AState extends State<A> {
  void initState() {
    super.initState();
    syncService.onSaved(() => print(context)); //?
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
    return longLivedClosures(
      files: parseDiff(diff),
      deleted: parseDeletedFiles(diff),
      sources: files,
      types: fixtures.index(<String, String>{...files, ..._project}),
    );
  }

  group('MEM3 on a new file', () {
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

  test('MEM3 leaves what was there before the pull request', () {
    const String source = '''
import 'package:flutter/material.dart';
import 'services.dart';
class _AState extends State<A> {
  void initState() {
    super.initState();
    syncService.onSynced(() => print(context));
    print('started');
  }
}''';
    const String diff = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -5,4 +5,5 @@
     super.initState();
     syncService.onSynced(() => print(context));
+    print('started');
   }
 }''';
    expect(check(diff, source).findings, isEmpty);
  });
}
