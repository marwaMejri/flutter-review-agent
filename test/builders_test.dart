import 'package:flutter_review/flutter_review.dart';
import 'package:test/test.dart';

void main() {
  test('finds the lines of a function given to a callback', () {
    // localsend #3591: the logs are joined when the button is tapped.
    const String code = r'''
IconButton(
  onPressed: logs.isEmpty
      ? null
      : () async {
          await Clipboard.setData(
            ClipboardData(text: logs.map((log) => log.text).join('\n')),
          );
        },
  icon: const Icon(Icons.copy),
),
Text(logs.map((log) => log.text).join(', ')),
TextField(onChanged: viewModel.search),
''';
    final Set<int> lines = callbackLines(code);

    expect(lines, containsAll(<int>[2, 6, 8]));
    expect(lines, isNot(contains(11)));
    expect(lines, isNot(contains(12)));
  });

  group('the lines with a condition or an action in a widget', () {
    test('are inside a widget or a State class only', () {
      const String code = r'''
String label(int count) => count == 1 ? 'one' : 'many';

class Counter extends StatefulWidget {
  const Counter({super.key});

  @override
  State<Counter> createState() => _CounterState();
}

class _CounterState extends State<Counter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        if (_count > 0) Text('$_count'),
        TextButton(
          onPressed: () => setState(() => _count++),
          child: Text(widget.title ?? 'Add'),
        ),
      ],
    );
  }
}
''';
      expect(widgetConditionLines(code), <int>{17, 19, 20});
    });

    test('leave out the comments, the strings and the nullable types', () {
      const String code = r'''
class Hint extends StatelessWidget {
  const Hint({this.text, super.key});

  // if (text == null) it shows nothing
  final String? text;

  @override
  Widget build(BuildContext context, [Widget? child]) =>
      Text('Is it new ? Yes');
}
''';
      expect(widgetConditionLines(code), isEmpty);
    });
  });
}
