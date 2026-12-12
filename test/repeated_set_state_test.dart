import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

// Each case is a new file lib/a.dart. A line that ends with `//<` gets P2,
// and no other line.
const List<(String, String)> _cases = <(String, String)>[
  // ---- P2 ----
  (
    'a timer rebuilds the whole Scaffold for one text',
    '''
import 'dart:async';
import 'package:flutter/material.dart';
class Page extends StatefulWidget {
  const Page({super.key});
  State<Page> createState() => _PageState();
}
class _PageState extends State<Page> {
  int _seconds = 0;
  late final Timer _timer;
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _seconds++); //<
    });
  }
  void dispose() {
    _timer.cancel();
    super.dispose();
  }
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Releases')),
    body: ListView(children: <Widget>[
      Text('Checked \$_seconds s ago'),
      const ReleaseList(),
    ]),
  );
}
''',
  ),
  (
    'a listener of an animation, given as a method, with setState(() {})',
    '''
import 'package:flutter/material.dart';
class Timeline extends StatefulWidget {
  const Timeline({super.key});
  State<Timeline> createState() => _TimelineState();
}
class _TimelineState extends State<Timeline> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this)..addListener(_onTick);
  }
  void _onTick() {
    setState(() {}); //<
  }
  Widget build(BuildContext context) {
    final Widget title = Text('Timeline', style: Theme.of(context).textTheme.titleLarge);
    return Column(children: <Widget>[
      title,
      const Description(),
      Cursor(position: _controller.value),
    ]);
  }
}
''',
  ),
  (
    'a stream, a guard on another value, and a builder',
    '''
import 'dart:async';
import 'package:flutter/material.dart';
class Downloads extends StatefulWidget {
  const Downloads({required this.progress, required this.loading, super.key});
  final Stream<double> progress;
  final bool loading;
  State<Downloads> createState() => _DownloadsState();
}
class _DownloadsState extends State<Downloads> {
  double _done = 0;
  late final StreamSubscription<double> _subscription;
  void initState() {
    super.initState();
    _subscription = widget.progress.listen((double done) {
      setState(() { //<
        _done = done;
      });
    });
  }
  Widget build(BuildContext context) {
    if (widget.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) => Scaffold(
        appBar: AppBar(title: const Text('Downloads')),
        body: LinearProgressIndicator(value: _done),
      ),
    );
  }
}
''',
  ),
  // ---- no P2 ----
  (
    'a tap rebuilds the screen once',
    '''
import 'package:flutter/material.dart';
class Details extends StatefulWidget {
  const Details({super.key});
  State<Details> createState() => _DetailsState();
}
class _DetailsState extends State<Details> {
  bool _showInfo = false;
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      actions: <Widget>[
        IconButton(
          onPressed: () => setState(() => _showInfo = !_showInfo),
          icon: const Icon(Icons.info),
        ),
      ],
    ),
    body: Column(children: <Widget>[
      if (_showInfo) const Text('Info'),
      const Notes(),
    ]),
  );
}
''',
  ),
  (
    'a clock in its own widget, and a dialog',
    '''
import 'dart:async';
import 'package:flutter/material.dart';
class Clock extends StatefulWidget {
  const Clock({super.key});
  State<Clock> createState() => _ClockState();
}
class _ClockState extends State<Clock> {
  DateTime _now = DateTime.now();
  void initState() {
    super.initState();
    Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _now = DateTime.now()));
  }
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(8),
    child: Text('\$_now'),
  );
}
class Ask extends StatefulWidget {
  const Ask({super.key});
  State<Ask> createState() => _AskState();
}
class _AskState extends State<Ask> {
  int _left = 10;
  void initState() {
    super.initState();
    Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _left--));
  }
  Widget build(BuildContext context) => AlertDialog(
    title: Text('\$_left s left'),
    content: const Text('Keep the changes?'),
  );
}
''',
  ),
  (
    'what changes chooses the screen, or every part reads it',
    '''
import 'dart:async';
import 'package:flutter/material.dart';
class Sync extends StatefulWidget {
  const Sync({required this.events, super.key});
  final Stream<bool> events;
  State<Sync> createState() => _SyncState();
}
class _SyncState extends State<Sync> {
  bool _syncing = false;
  int _count = 0;
  void initState() {
    super.initState();
    widget.events.listen((bool syncing) => setState(() => _syncing = syncing));
    Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _count++));
  }
  Widget build(BuildContext context) {
    if (_syncing) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(children: <Widget>[
      Text('\$_count'),
      Badge(label: Text('\$_count')),
    ]);
  }
}
''',
  ),
  (
    'the other parts are const',
    '''
import 'dart:async';
import 'package:flutter/material.dart';
class Status extends StatefulWidget {
  const Status({super.key});
  State<Status> createState() => _StatusState();
}
class _StatusState extends State<Status> {
  int _seconds = 0;
  void initState() {
    super.initState();
    Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _seconds++));
  }
  Widget build(BuildContext context) => Column(children: <Widget>[
    const Title(),
    Text('\$_seconds s'),
    const Padding(padding: EdgeInsets.all(8), child: Releases()),
  ]);
}
''',
  ),
  (
    'a callback chosen by what changes is read while it builds',
    '''
import 'package:flutter/material.dart';
class Pill extends StatefulWidget {
  const Pill({required this.scroll, super.key});
  final ScrollController scroll;
  State<Pill> createState() => _PillState();
}
class _PillState extends State<Pill> {
  bool _expanded = true;
  void initState() {
    super.initState();
    widget.scroll.addListener(() => setState(() => _expanded = widget.scroll.offset < 10));
  }
  Widget build(BuildContext context) => TapRegion(
    onTapOutside: _expanded ? (_) => setState(() => _expanded = false) : null,
    child: Column(children: <Widget>[
      const Icon(Icons.info),
      if (_expanded) const Text('Map data'),
    ]),
  );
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

Set<int> _marked(String source) {
  final List<String> lines = source.trimRight().split('\n');
  return <int>{
    for (int i = 0; i < lines.length; i++)
      if (lines[i].trimRight().endsWith('//<')) i + 1,
  };
}

CodeDecision _check(String diff, Map<String, String> sources) =>
    repeatedSetStates(parseDiff(diff), sources);

void main() {
  for (final (String name, String source) in _cases) {
    test(name, () {
      final CodeDecision d = _check(_newFile(source), <String, String>{
        'lib/a.dart': source,
      });
      expect(d.applies, isTrue);
      expect(<int>{
        for (final Finding f in d.findings) f.line,
      }, _marked(source));
      for (final Finding f in d.findings) {
        expect(f.rule, 'P2');
      }
    });
  }

  test('the remark names the smallest part that reads what changes', () {
    final String source = _cases[0].$2;
    final int text =
        source.split('\n').indexWhere((String l) => l.contains('Checked')) + 1;
    final Finding f = _check(_newFile(source), <String, String>{
      'lib/a.dart': source,
    }).findings.single;
    expect(f.message, contains('the whole `Scaffold`'));
    expect(f.message, contains('line $text)'));
  });

  test('the remark says how the setState repeats, and what to do', () {
    final String source = _cases[1].$2;
    final Finding f = _check(_newFile(source), <String, String>{
      'lib/a.dart': source,
    }).findings.single;
    expect(f.message, contains('on each notification of `_controller`'));
    expect(f.message, contains('the whole `Column`'));
    expect(f.message, contains('`ListenableBuilder`'));
  });

  test('a setState that the pull request does not write gets no remark', () {
    final String source = _cases[0].$2.replaceAll(' //<', '');
    // The pull request only changes the title.
    final List<String> lines = source.trimRight().split('\n');
    final int title = lines.indexWhere((String l) => l.contains("'Releases'"));
    final String diff = <String>[
      'diff --git a/lib/a.dart b/lib/a.dart',
      '--- a/lib/a.dart',
      '+++ b/lib/a.dart',
      '@@ -${title + 1},1 +${title + 1},1 @@',
      "-    appBar: AppBar(title: const Text('All')),",
      '+${lines[title]}',
    ].join('\n');
    final CodeDecision d = _check(diff, <String, String>{'lib/a.dart': source});
    expect(d.applies, isFalse);
    expect(d.findings, isEmpty);
  });

  test('a test file is not checked', () {
    final String source = _cases[0].$2;
    final String diff = _newFile(source)
        .replaceAll('lib/a.dart', 'test/a_test.dart');
    expect(
      _check(diff, <String, String>{'test/a_test.dart': source}).applies,
      isFalse,
    );
  });
}
