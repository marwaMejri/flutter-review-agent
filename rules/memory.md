# Memory rules

The memory guide separates two problems: a **leak** (memory keeps growing
until the app crashes) and **bloat** (the app uses more memory than it needs).
These rules target leaks.

## B2. A resource created in `build()`

- **Check:** the `build(BuildContext ...)` of a widget or a `State`, and the
  methods of the same class that it calls while it builds.
- **Flag when:** while it builds, `build()` creates an object to release:
  - its class has a `dispose()` method, such as a `TextEditingController`,
    `ScrollController`, `AnimationController`, `FocusNode`, `OverlayEntry`, or
    the `TapGestureRecognizer` of a `TextSpan`;
  - it is a `Sink` with `close()`, such as a `StreamController`;
  - it is a `Timer`;
  - or `build()` starts a subscription with `stream.listen(...)`.
  It also counts in a `builder` (`builder:`, `itemBuilder:`) and in
  `items.map(...)`: they run during the build.
- **Do not flag when:**
  - the object is created once: in `initState`, in a field initializer, or
    with `??=` (MEM1 checks that it is disposed);
  - it is created in a callback that runs later, such as `onPressed` or
    `onChanged`, also in a builder inside that callback;
  - a function gives it to its caller, which owns it: `create: (_) =>
    Model()` of `provider`, `useMemoized(() => ...)`;
  - it is `const`: it is created once, when the program compiles;
  - `build()` releases it itself;
  - the `listen` is not `Stream.listen`, such as `ref.listen(provider, ...)`
    of Riverpod;
  - the `build()` has no `BuildContext`, such as the `build()` of a Riverpod
    `Notifier`;
  - it was already created in the same method before the pull request.
- **Decide:**
  1. Is the object created each time `build()` runs: not in a callback such
     as `onPressed`, not once with `??=` or in `initState`, not returned by a
     function to its caller? If no, do not flag. If yes, go to step 2.
  2. Does its class have a `dispose()` method, or is it a `Sink` with
     `close()`, a `Timer`, or a `stream.listen(...)`? If no, do not flag. If
     yes, go to step 3.
  3. Is it given to an object that keeps it and releases it (such as a route
     given to `Navigator.push`), or released in `build()`? If yes, do not
     flag. If no, flag.
- **How the agent checks it:** with the Dart analyzer. The model gets
  the rule only for what the code cannot decide, and its remarks are kept on
  those lines only.
  - What runs during the build: the code of `build()`, of its builders, of
    the functions given to `map`, `where`, `forEach` and the like, and of
    the methods of the class that it calls. A function given to an
    argument named `on...` runs later, and is skipped with all it holds.
  - The type: the agent reads the code of the class, then of its parents,
    as for MEM1 (project, Flutter SDK, Dart SDK, packages of pub.dev at the
    version of the `pubspec.lock`). Nothing is listed by hand.
  - Not decided, and sent to the model:
    - a type that cannot be read, unless the object is where Flutter takes
      a widget (`child:`, `children:`, a `<Widget>[...]`), and a widget has
      no `dispose()`; or unless it is returned, set with `??=` or released;
    - an object given to a method (not to a constructor), which may keep
      it, such as `Navigator.push(context, route)`;
    - an object set in a field with `=`;
    - an object created in a function that may not run during the build (a
      local function, `Future.delayed(..., () => ...)`);
    - a `listen` on a stream whose type the code does not read
      (`widget.stream.listen(...)`).
  - Only the methods that the pull request changes, or now calls from
    `build()`, are read: the others make the same objects as before it.
  - The remark goes on the line that creates the object or, when the diff
    does not show it, on the call that leads to it from `build()`.
- **Bad:**

  ```dart
  @override
  Widget build(BuildContext context) {
    final TextEditingController controller = TextEditingController();
    return TextField(controller: controller);
  }
  ```

- **Good:**

  ```dart
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(controller: _controller);
  ```

- **Why:** `build()` can run many times. A new controller each time loses the
  user's input and is never disposed.
- **Source:** [StatefulWidget, Performance considerations](https://api.flutter.dev/flutter/widgets/StatefulWidget-class.html#performance-considerations) (resources allocated in `initState` and disposed of in `dispose`), [State.dispose](https://api.flutter.dev/flutter/widgets/State/dispose.html) ("Subclasses should override this method to release any resources retained by this object"), [TextEditingController](https://api.flutter.dev/flutter/widgets/TextEditingController-class.html) ("Remember to dispose of the TextEditingController when it is no longer needed") and [TextSpan.recognizer](https://api.flutter.dev/flutter/painting/TextSpan/recognizer.html) ("The code that owns the GestureRecognizer object must call GestureRecognizer.dispose")
- **Level:** issue
- **Remark line:** in `build()`, or in a method that a `build()` calls
- **Checked by:** the code of the agent

## MEM1. An object with `dispose()` that is never disposed

- **Check:** fields of a `State` (or of any class that owns them) whose type
  has a `dispose()` method.
- **Flag when:**
  - the object is created by this class, and the class has no `dispose()`
    call for it: no `dispose()` override, or an override that forgets this
    field, or a class that disposes its other objects and forgets this one;
  - the class is a `StatelessWidget`: it has no `dispose()`, and the object
    is created again each time the widget is;
  - a `Timer.periodic` is started and never cancelled in `dispose()`: its
    callback keeps the `State` alive.
- **Do not flag when:**
  - the object is created in `build()`: that is B2;
  - the object was passed in from outside: its owner disposes it;
  - it is a `StreamSubscription` or a `Sink`: they have no `dispose()`. The
    lints `cancel_subscriptions` and `close_sinks` cover them when they are
    turned on (they are not in the recommended lint sets);
  - a library creates and disposes it, for example `useAnimationController`
    from `flutter_hooks`, or `ChangeNotifierProvider(create: ...)` from
    `provider`;
  - the object is built on an object that the class disposes, such as a
    `CurvedAnimation` on its `AnimationController`: "Disposing the parent
    animation (typically the AnimationController) will also clean up this
    object" (CurvedAnimation);
  - it is a `static` field or a top-level variable: it lives as long as the
    app;
  - the object was already left undisposed before the pull request, in any
    file: the pull request did not make it (code moved to another file, a
    field renamed).
- **Decide:**
  1. Does a class create, in a field or in `initState`, an object that has a
     `dispose()` method, or start a `Timer.periodic`? An object created in
     `build()` answers no: that is B2. If yes, go to step 2. If no, do not
     flag.
  2. Was the object passed from outside (a constructor parameter,
     `widget.controller`), or created by a library that disposes it
     (`useAnimationController`, `ChangeNotifierProvider(create: ...)`)? Or is it
     a `StreamSubscription` or a `Sink`? If yes, do not flag. If no, go to step
     3.
  3. Look at the full file for a line that disposes this object (such as
     `_controller.dispose();`) or cancels this timer. If there is none, flag,
     also when the class has no `dispose()` method at all. If there is one, do
     not flag.
- **How the agent checks it:** with the Dart analyzer. The model gets
  the rule only for an object whose type the code cannot read, and its
  remarks are kept on the line of that object only.
  - The objects: a field that the class creates (`final _c =
    TextEditingController();`), a field that a method other than `build()`
    assigns, and a `Timer.periodic` that is not kept. An object given from
    outside (`widget.controller`, a parameter) or made by a function (a hook
    such as `useAnimationController()`) is not created by the class.
  - The type: the agent reads the code of the class, then of its parents
    (`extends`, `with`, `implements`), from the imports of the file: in the
    project, in the Flutter SDK, in the Dart SDK, and in the packages of
    pub.dev at the version of the `pubspec.lock`, downloaded when no cache
    holds them. A type with a `dispose()` method needs it; a
    `Timer.periodic` needs `cancel()`. Nothing is listed by hand: a new type
    of Flutter or of a package is read like the others.
  - Released: `x.dispose()`, `x?.dispose()`, `x..dispose()`, `x.dispose`
    given as a function (`ref.onDispose(x.dispose)`), and a `for` or a
    `forEach` over a list that holds `x`, in any method of the class.
  - Not decided, and sent to the model: a type that cannot be read (a git
    package, a private server, a project with no `pubspec.lock`), and an
    object given to a function in `dispose()` (`disposeAll([x])`).
  - A class with no `dispose()` that disposes none of its objects, and is
    not a `StatelessWidget`, gets no remark: its objects may live as long as
    the app.
  - The remark goes on the line that creates the object, or, when the diff
    does not show it (a `dispose()` call removed by the pull request), on a
    line of `dispose()` that it shows.
- **Bad:**

  ```dart
  class _PlayerState extends State<Player> with SingleTickerProviderStateMixin {
    late final AnimationController _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );

    @override
    Widget build(BuildContext context) => FadeTransition(
          opacity: _controller,
          child: widget.child,
        );
  }
  ```

- **Good:** add

  ```dart
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
  ```

- **Why:** an object that is not disposed keeps its listeners and resources.
  Repeated on every visit to the screen, this is a leak.
- **Source:** [DevTools, Memory view](https://docs.flutter.dev/tools/devtools/memory) ("To avoid memory leaks, invoke `dispose` when the object isn't needed anymore"), [TextEditingController](https://api.flutter.dev/flutter/widgets/TextEditingController-class.html) ("Remember to dispose of the TextEditingController when it is no longer needed"), [CurvedAnimation](https://api.flutter.dev/flutter/animation/CurvedAnimation-class.html), [StatefulWidget, Performance considerations](https://api.flutter.dev/flutter/widgets/StatefulWidget-class.html#performance-considerations), [flutter_hooks](https://pub.dev/packages/flutter_hooks) and [provider](https://pub.dev/packages/provider)
- **Level:** issue
- **Remark line:** an object that the file does not dispose
- **Not on a line of:** B2
- **Checked by:** the code of the agent

## MEM2. A `BuildContext` stored in a field

- **Check:** fields of a `State`, a controller, a service or a singleton, and
  global variables.
- **Flag when:** a field or a global variable has the type `BuildContext` or
  `BuildContext?`, or the code assigns `context` to a field, a global variable
  or a collection.
- **Do not flag when:**
  - the context is only a parameter or a local variable, used during the
    call;
  - it is kept by an object created in `build()`, and that object is never
    stored in a field.
- **Decide:**
  1. Is there a field or a global variable of type `BuildContext` or
     `BuildContext?`, or does the code assign `context` to a field, a global
     variable or a collection? A `BuildContext` parameter or local variable
     answers no. If yes, go to step 2. If no, do not flag.
  2. Is the context only kept by an object created in `build()`, an object that
     is never stored in a field? If yes, do not flag. If no, flag.
- **Bad:**

  ```dart
  class _FormState extends State<SignUpForm> {
    BuildContext? _savedContext;

    @override
    Widget build(BuildContext context) {
      _savedContext = context;
      return const SizedBox();
    }
  }
  ```

- **Good:** use the `context` getter of `State`, which is always current, and
  check `mounted` after an `await`.
- **Why:** the `State` can outlive its widget, and a stored context keeps the
  old widget tree in memory.
- **Source:** [DevTools, Memory view](https://docs.flutter.dev/tools/devtools/memory) ("The build context, owned by the widget, should never be referenced from the state's fields")
- **Level:** issue
- **Remarks:** one per field
- **Triggers:** `BuildContext?`, `BuildContext _`, `BuildContext>`, `late BuildContext`, `final BuildContext`, `static BuildContext`, `this.context`, `= context`, `add(context`

## MEM3. A long-lived closure that captures `context`

- **Check:** closures that use `context` and are given to a stream
  (`.listen(...)`), a `Timer.periodic`, a service, a singleton or a global
  object, for example through `addListener`, `onMessage` or `register`.
- **Flag when:** the closure reads `context` (for example `Theme.of(context)`)
  and is registered on such an object.
- **Do not flag when:**
  - the object is created and disposed by the same `State`: it does not
    outlive the widget;
  - the closure is released in `dispose()`: the subscription is cancelled,
    the listener removed, or `dispose()` ends what was given to the object
    (`unbind`, `close()`). A measure in Dart shows the widget freed then;
  - a one-shot `Timer`: it keeps the closure only until it runs;
  - the closure only lives as long as the widget: a callback given to a widget
    in `build()` (`onPressed:`, `onTap:`, `builder:`), or
    `WidgetsBinding.instance.addPostFrameCallback`, which runs once;
  - the problem is `context` used after an `await`: the lint
    `use_build_context_synchronously` covers that.
- **Decide:**
  1. Is a closure that reads `context` given to a stream (`.listen(...)`), a
     `Timer.periodic`, a service, a singleton or a global object (for
     example through `addListener`, `onMessage` or `register`)? Answer no for
     a callback given to a widget (`onPressed:`, `onTap:`, `builder:`), for
     `addPostFrameCallback` and for a one-shot `Timer`. If yes, go to step 2.
     If no, do not flag.
  2. Is that object created and disposed by the same `State`: created in a
     field or in `initState` of this `State`, and disposed in its `dispose()`?
     An object read with `context.read`, `context.watch` or `Provider.of`, or
     received through the constructor, is not created by this `State`. If
     yes, do not flag. If no, go to step 3.
  3. Does `dispose()` release the closure: cancel the subscription, remove
     the listener with the same function, or call that object to end it
     (`unbind`, `close()`)? If yes, do not flag. If no, flag.
- **How the agent checks it:** with the Dart analyzer. The model gets
  the rule only for what the code cannot decide, and its remarks are kept on
  those lines only.
  - The function: a closure that reads `context` (not one that takes its
    own parameter named `context`), or a method of the class given by
    name, such as `listen(_show)`, that reads it.
  - Kept by: `stream.listen(f)` on a `Stream`, `Timer.periodic(d, f)` of
    `dart:async`, `x.addListener(f)` on a `Listenable`: they keep the
    function until it is cancelled or removed. A one-shot `Timer` keeps it
    only until it runs.
    For a method of the project, such as `syncService.onSynced(f)`, the
    agent reads its code: it keeps the function when it puts it in a field
    of its object (`_listeners.add(listener)`). The type of `x` is read
    from the field, the variable or the parameter, a top-level variable of
    the project, `widget` of a `State`, or a member of a type it reads
    (`appMessages.stream`).
  - No remark: the object belongs to the class or to the method (created
    by it, such as its own `ScrollController`); the class releases the
    function (`_sub.cancel()`, `_timer.cancel()`, a call on the same object
    that gives it the same function again, such as
    `removeListener(_onScroll)`, or a call on that object in `dispose()`,
    such as `unbind(token)`); a `Future`, a collection, a stream that
    is not listened to, a `BuildContext`: they keep no function for the life
    of the app. A measure in Dart confirms it: once the subscription is
    cancelled, the timer cancelled or the listener removed, the widget is
    freed.
  - Not decided, and sent to the model: a type that cannot be read; a
    method of Flutter or of a package (`addPostFrameCallback` keeps the
    function only until it calls it, which its code does not show); a
    method of the project whose code gives the function to another one that
    the code cannot follow, such as an abstract method. A call whose value
    is used, such as `rows.map((r) => ...).toList()` or `async.when(...)` in
    a widget, makes a value with the function and does not keep it: it is
    not sent.
- **Bad:**

  ```dart
  notifications.onMessage(() => showBanner(Theme.of(context)));
  ```

- **Good:**

  ```dart
  final ThemeData theme = Theme.of(context);
  notifications.onMessage(() => showBanner(theme));
  ```

- **Why:** a closure keeps everything it captures alive. If it outlives the
  widget, it keeps the context, and the widget tree behind it, in memory.
- **Source:** [DevTools, Memory view](https://docs.flutter.dev/tools/devtools/memory) ("if the closure doesn't outlive the widget, it's ok to pass the context to the closure")
- **Level:** issue
- **Not on a line of:** MEM1, B2
- **Checked by:** the code of the agent
