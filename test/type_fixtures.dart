import 'dart:io';

import 'package:flutter_review/flutter_review.dart';

/// A small Flutter SDK, Dart SDK and pub cache, written in a temporary
/// folder: the shape of the real ones, with the classes that the tests of
/// MEM1 use. The real `ChangeNotifier` is in the package `listen`, that
/// `package:flutter/foundation.dart` exports: the fixture does the same.
class TypeFixtures {
  TypeFixtures._(this.root);

  final Directory root;

  String get flutter => '${root.path}/flutter';
  String get dart => '${root.path}/dart';
  String get pubCache => '${root.path}/pub';

  static TypeFixtures create() {
    final TypeFixtures fixtures = TypeFixtures._(
      Directory.systemTemp.createTempSync('types_'),
    );
    fixtures._write(<String, String>{
      'dart/lib/libraries.json':
          '{"vm_common": {"libraries": {'
          '"core": {"uri": "core/core.dart"}, '
          '"async": {"uri": "async/async.dart"}}}}',
      'dart/lib/core/core.dart': '''
class Object {}
class Duration { const Duration({int seconds = 0}); }
abstract class Iterable<E> {}
abstract class List<E> implements Iterable<E> {
  factory List.of(Iterable<E> items) => throw 0;
}
abstract interface class Sink<T> { void add(T data); void close(); }
''',
      'dart/lib/async/async.dart':
          "part 'timer.dart';\npart 'stream.dart';\nclass Completer<T> {}\n",
      'dart/lib/async/stream.dart': '''
part of 'async.dart';
abstract class Stream<T> {
  factory Stream.periodic(Duration d) => throw 0;
  StreamSubscription<T> listen(void Function(T)? onData, {bool? cancelOnError});
}
abstract interface class StreamSubscription<T> { Future<void> cancel(); }
abstract interface class EventSink<T> implements Sink<T> {}
abstract interface class StreamSink<S> implements EventSink<S> {}
abstract interface class StreamController<T> implements StreamSink<T> {
  factory StreamController() => throw 0;
  factory StreamController.broadcast() => throw 0;
  Stream<T> get stream;
}
''',
      'dart/lib/async/timer.dart': '''
part of 'async.dart';
abstract interface class Timer {
  factory Timer(Duration d, void Function() f) => throw 0;
  factory Timer.periodic(Duration d, void Function(Timer) f) => throw 0;
  void cancel();
}
''',
      'pub/listen-1.0.1/lib/listen.dart': '''
abstract class Listenable {
  void addListener(void Function() f);
  void removeListener(void Function() f);
}
class ChangeNotifier implements Listenable {
  void addListener(void Function() f) {}
  void removeListener(void Function() f) {}
  void dispose() {}
}
class ValueNotifier<T> extends ChangeNotifier {
  ValueNotifier(this.value);
  T value;
}
''',
      'flutter/packages/flutter/pubspec.yaml':
          'name: flutter\ndependencies:\n  listen: ^1.0.1\n  meta: 1.17.0\n',
      'flutter/packages/flutter/lib/foundation.dart': "export 'package:listen/listen.dart' show ChangeNotifier, Listenable, ValueNotifier;",
      'flutter/packages/flutter/lib/material.dart':
          "export 'widgets.dart';\nexport 'src/material/tab_controller.dart';",
      'flutter/packages/flutter/lib/widgets.dart': '''
export 'foundation.dart';
export 'src/widgets/framework.dart';
export 'src/widgets/editable_text.dart';
export 'src/widgets/controllers.dart';
''',
      'flutter/packages/flutter/lib/src/widgets/framework.dart': '''
abstract class Widget {}
abstract class StatelessWidget extends Widget {}
abstract class StatefulWidget extends Widget {}
abstract class State<T> {
  void initState() {}
  void dispose() {}
}
class GlobalKey<T> { GlobalKey(); }
class Image extends StatefulWidget { Image(); }
abstract class BuildContext {}
class SizedBox extends StatelessWidget { const SizedBox(); }
class Text extends StatelessWidget { Text(String data); }
class TextField extends StatefulWidget {
  TextField({Object? controller, Object? focusNode});
}
class Column extends StatelessWidget {
  Column({List<Widget> children = const <Widget>[]});
}
class ElevatedButton extends StatelessWidget {
  ElevatedButton({Object? onPressed, Widget? child});
}
class Builder extends StatelessWidget { Builder({required Object builder}); }
class FutureBuilder<T> extends StatefulWidget {
  FutureBuilder({this.future, required Object builder});
  final Future<T>? future;
}
class ListView extends StatelessWidget {
  ListView.builder({required Object itemBuilder, int? itemCount});
}
class Navigator { static void push(Object context, Object route) {} }
class WidgetsBinding {
  static WidgetsBinding get instance => throw 0;
  void addPostFrameCallback(void Function(Duration) f) {}
}
class MaterialPageRoute { MaterialPageRoute({Object? builder}); void dispose() {} }
class TextSpan { TextSpan({String? text, Object? recognizer}); }
class RichText extends StatelessWidget { RichText({Object? text}); }
class TapGestureRecognizer {
  TapGestureRecognizer();
  void Function()? onTap;
  void dispose() {}
}
mixin SingleTickerProviderStateMixin<T> on State<T> {}
mixin TickerProviderStateMixin<T> on State<T> {}
''',
      'flutter/packages/flutter/lib/src/widgets/editable_text.dart': '''
import 'package:flutter/foundation.dart';
class TextEditingController extends ValueNotifier<String> {
  TextEditingController({String text = ''}) : super(text);
}
''',
      'flutter/packages/flutter/lib/src/widgets/controllers.dart': '''
import 'package:flutter/foundation.dart';
class FocusNode extends ChangeNotifier { FocusNode(); }
class ScrollController extends ChangeNotifier { ScrollController(); }
class PageController extends ScrollController { PageController(); }
class AnimationController extends ChangeNotifier {
  AnimationController({Object? vsync, Duration? duration});
}
class CurvedAnimation {
  CurvedAnimation({required Object parent, Object? curve});
  void dispose() {}
}
class MenuController { MenuController(); }
''',
      'flutter/packages/flutter/lib/src/material/tab_controller.dart': '''
import 'package:flutter/foundation.dart';
class TabController extends ChangeNotifier {
  TabController({int length = 0, Object? vsync});
}
''',
    });
    return fixtures;
  }

  void _write(Map<String, String> files) {
    for (final MapEntry<String, String> file in files.entries) {
      File('${root.path}/${file.key}')
        ..createSync(recursive: true)
        ..writeAsStringSync(file.value);
    }
  }

  /// The `pubspec.lock` of a project that uses Flutter and its `listen`.
  static const String lock = '''
packages:
  flutter:
    dependency: "direct main"
    description: flutter
    source: sdk
    version: "0.0.0"
  listen:
    dependency: transitive
    description:
      name: listen
      sha256: "0000"
      url: "https://pub.dev"
    source: hosted
    version: "1.0.1"
''';

  /// [dartOfThisProcess]: the Dart SDK that runs the tests, for the
  /// methods of `Iterable` and the other types of `dart:core`.
  TypeSources sources({String? downloads, bool dartOfThisProcess = false}) =>
      TypeSources(
        flutterRoot: flutter,
        dartSdk: dartOfThisProcess ? null : dart,
        pubCaches: <String>[pubCache],
        downloads: downloads,
      );

  /// The types of a project made of [files], with the lock above.
  TypeIndex index(
    Map<String, String> files, {
    String? downloads,
    bool dartOfThisProcess = false,
  }) => TypeIndex(
    read: (String path) =>
        files[path] ?? (path == 'pubspec.lock' ? lock : null),
    packages: const <String, String>{'app': ''},
    sources: sources(
      downloads: downloads,
      dartOfThisProcess: dartOfThisProcess,
    ),
  );

  void delete() => root.deleteSync(recursive: true);
}
