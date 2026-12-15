# Performance rules

## P1. Expensive work in `build()`

- **Check:** the `build(BuildContext ...)` of a widget or a `State`, its
  builders, and the methods and getters of the class and the functions of
  the file that it calls while it builds.
- **Flag when:**
  - `build()` starts asynchronous work: it calls a method or a function that
    returns a `Future`, or gives a call to `future:`, such as
    `FutureBuilder(future: api.fetchReleases())`.
    The work starts again on every rebuild, whatever it does: the
    documentation asks for a `Future` obtained earlier, for example in
    `initState`;
  - for each element of a collection of data (in an `itemBuilder`, a `.map`,
    a `for`), the code sorts, filters, searches or accumulates another
    collection of data, or reads the `length` of an `Iterable` that is not a
    `List` or a `Set` (such as `RegExp(...).allMatches(text).length`): the
    work grows with the size of both;
  - once per build, the code sorts, filters, searches or accumulates a
    collection of data, or reads the `length` of such an `Iterable`: a
    `suggestion`, as it matters only when the collection can be long.
  A collection of data comes from the app: a parameter, a field of the
  widget, the state, the result of a call.
- **Do not flag when:**
  - the collection is written in the code: a list written in the code, the
    `values` of an enum, or a collection made from them with `where`,
    `map` or `toList()`. Its size is the one that the code gives it;
  - `future:` reads a `Future` stored in a field, such as `future: _unread`,
    set in `initState`, with `??=`, or only when what it needs changes;
  - the code works on one value, with no loop: formatting one date,
    `items[index]`, `contains`, `join`, a comparison;
  - the result is computed outside `build()` (in `initState`,
    `didUpdateWidget` or a field), and `build()` only reads it;
  - the code only builds the widget tree, for example a `for` loop or a `.map`
    that creates the child widgets (rule P5);
  - the work runs later, in a callback such as `onPressed`, or in the body of
    an `async` function.
- **Decide:**
  1. Does code in `build()`, or in what it calls while it builds, call a
     method or a function that returns a `Future`, such as `future: load()`?
     A `Future` read from a field, or set with `??=`, or set again only when
     what it needs changes, answers no. If yes, flag. If no, go to step 2.
  2. Does it sort, filter, search or accumulate a collection, or loop over
     one to compute a value (a sum, a count)? A `for` or a `.map` that only
     creates one widget for each item answers no. If no, do not flag. If
     yes, go to step 3.
  3. Is the collection written in the code (a list written in the code, the
     `values` of an enum, or a collection made from them)? If yes, do not
     flag. If no, go to step 4.
  4. Does this work run for each element of a collection of data: in an
     `itemBuilder`, in the function given to a `.map`, or in a `for` over
     data? If yes, flag. If no, do not flag: once per build, the code of the
     agent gives the suggestion itself.
- **How the agent checks it:** with the Dart analyzer. The model gets the
  rule only for what the code cannot decide, and its remarks are kept on
  those lines only.
  - What runs during the build: as for B2, the code of `build()`, of its
    builders and of the functions given to `map`, `where` and the like;
    also the getters of the class and the functions of the file that it
    calls. A function given to an argument named `on...`, and the body of
    an `async` function or of a generator, run later and are skipped.
  - For each element: the code of an `itemBuilder` or a `separatorBuilder`,
    of a function given to a method of a collection of data, of the body
    of a `for` over a collection of data, and of what they call.
  - A `Future`: the declared return type of the method or the function,
    read in its code (project, Flutter SDK, Dart SDK, packages).
  - Sort, filter, search, accumulate: a method of an `Iterable` or a `Map`
    that takes a function that tests an element (`where`, `any`,
    `firstWhere`, `removeWhere`...), compares two elements (`sort`) or
    combines a value with an element (`fold`, `reduce`), read in the code
    of the SDK. Nothing is listed by hand.
  - The `length` that goes through the elements: the `length` of
    `Iterable` itself, not of an `EfficientLengthIterable` of the SDK (a
    `List`, a `Set`, a `Queue`), of a class that declares its own (such as
    `IList`), or of the `keys`, `values` or `entries` of a `Map`.
  - Written in the code: the code follows a variable, a field, a getter, a
    top-level variable or a function to what it is set to, each time; an
    element added in a loop, or to a field, makes it data.
  - A `Future` given to `future:`: a call given to an argument of a
    widget whose field of that name is a `Future`, such as `future:` of
    `FutureBuilder`, is a `Future` even when the code cannot read the
    return type of the call.
  - Not decided, and sent to the model: a `Future` set in a field with `=`,
    which may be set only when what it needs changes.
  - No remark for what the code cannot read: a collection whose type it
    cannot read, an extension (`sortedBy`), a `for` statement, work in a
    function that may not run during the build (`addPostFrameCallback`).
    The model was measured on these lines, and was wrong more often than
    right.
  - Only the code that the pull request changes, or now calls from
    `build()`, is read: the rest does the same work as before it.
  - The remark goes on the line of the work or, when the diff does not show
    it, on the call that leads to it from `build()`.
- **Bad:**

  ```dart
  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: widget.releases.length,
      itemBuilder: (BuildContext context, int index) {
        final Release release = widget.releases[index];
        // Searches all the read ids, for each release.
        final bool read = widget.readIds.any((String id) => id == release.id);
        return ReleaseTile(release: release, read: read);
      },
    );
  }
  ```

- **Good:** compute once, when the data changes.

  ```dart
  late Set<String> _readIds = widget.readIds.toSet();

  @override
  void didUpdateWidget(covariant ReleasesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.readIds != widget.readIds) {
      _readIds = widget.readIds.toSet();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: widget.releases.length,
      itemBuilder: (BuildContext context, int index) {
        final Release release = widget.releases[index];
        return ReleaseTile(
          release: release,
          read: _readIds.contains(release.id),
        );
      },
    );
  }
  ```

- **Why:** `build()` can run every time an ancestor rebuilds, and on every
  frame of an animation. Repeated work there costs time on every frame, and
  work for each element grows with the data.
- **Source:** [Performance best practices, Control build() cost](https://docs.flutter.dev/perf/best-practices#control-build-cost) ("Avoid repetitive and costly work in build() methods") and [FutureBuilder](https://api.flutter.dev/flutter/widgets/FutureBuilder-class.html) (obtain the future in `initState`, not in `build()`)
- **Level:** issue
- **Remark line:** in `build()`, or in a method that a `build()` calls
- **Checked by:** the code of the agent

## P2. A repeated `setState` higher in the tree than needed

- **Check:** a `setState` that runs again and again: in a function given to
  `Timer.periodic`, to `addListener` (an animation, a scroll, any
  `Listenable`), to `listen` (a stream) or to a `Ticker`, or in a method of
  the `State` that they are given or call. The `State` returns a screen
  from `build()`: a `Scaffold`, a `CupertinoPageScaffold`, a `Column`, a
  `ListView` or a `CustomScrollView` with several parts.
- **Flag when:** what the `setState` changes is read by one part of the
  screen only (one widget and its children), and the other parts do not
  read it. For example a clock, a progress or the position of an animation
  shown in one place.
- **Do not flag when:**
  - the `setState` runs on an event of the user, such as a tap: the screen
    rebuilds once, and the cost does not show. Measured on 521 merged pull
    requests: such remarks were 196 in 24 pull requests (a checkbox, an
    error message, a setting), and none showed a cost;
  - what changes chooses what `build()` returns, or what the `body:` of the
    `Scaffold` shows, for example `if (_loading) return const Spinner();`
    or `body: _loading ? const Spinner() : const Content()`: the whole
    screen changes;
  - `build()` returns only widgets that read what changes, or that wrap one
    that does (a `Padding`, a `Center`): there is nothing to move out. This
    is the fix the rule asks for, such as a clock in its own widget;
  - two parts or more of the screen read what changes;
  - the parts that do not read what changes are `const`: Flutter does not
    build them again ("Use `const` widgets where possible", in
    [StatefulWidget, Performance considerations](https://api.flutter.dev/flutter/widgets/StatefulWidget-class.html#performance-considerations)).
- **How the agent checks it:** with the Dart analyzer, and no model.
  - What changes: the fields assigned, incremented or changed by a call
    (`_items.add(x)`) in the function of the `setState`; for
    `setState(() {})`, in the statements before it; and the field that a
    listener listens to (`_controller` in `_controller.addListener(...)`).
  - What reads it: the code of `build()`, the variables of `build()`
    computed from it, and the methods and getters of the `State` that read
    it. The body of a function given to an argument named `on...` runs
    later and does not count; what chooses that function
    (`onTap: _open ? close : null`) does.
  - The screen: the agent starts from what `build()` returns, goes down the
    widgets with one part (a `Padding`, a `Scaffold` with a `body:` only,
    the function of a `builder:`), and takes the first `Scaffold`,
    `CupertinoPageScaffold`, `Column`, `ListView` or `CustomScrollView` with
    several parts: its widget arguments (`appBar:`, `body:`...) and the
    elements of its `children:` or `slivers:`. When `build()` has several
    returns, the one that reads what changes is the screen; the others are
    for other values (`if (viewModel.isLoading) return ...`).
  - Not decided, no remark, and the log says why: a widget that the code
    cannot read, another widget with several parts (a `Row`, a `Stack`, an
    `AlertDialog`), several returns that read what changes, a `setState`
    whose changes the code cannot read.
  - The remark goes on the line of the `setState`, and names the part that
    reads what changes.
- **Bad:** a whole screen rebuilds every second for a clock.

  ```dart
  class _DashboardState extends State<Dashboard> {
    DateTime _now = DateTime.now();
    late final Timer _timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() => _now = DateTime.now()),
    );

    @override
    Widget build(BuildContext context) {
      return Column(
        children: <Widget>[
          Text('$_now'),
          const StatsPanel(),
          const ActivityFeed(),
        ],
      );
    }
  }
  ```

- **Good:** move the changing state into its own widget.

  ```dart
  class Dashboard extends StatelessWidget {
    const Dashboard({super.key});

    @override
    Widget build(BuildContext context) {
      return const Column(
        children: <Widget>[Clock(), StatsPanel(), ActivityFeed()],
      );
    }
  }
  ```

- **Why:** `setState` rebuilds every descendant of the `State`. When it runs
  every second or on every frame of an animation, the parts that do not
  change are built again each time. Keeping the state low keeps each
  rebuild small.
- **Source:** [StatefulWidget, Performance considerations](https://api.flutter.dev/flutter/widgets/StatefulWidget-class.html#performance-considerations) ("Push the state to the leaves": a ticking clock in a widget of its own, rather than rebuilding the entire page each time the clock ticks) and [Performance best practices, Control build() cost](https://docs.flutter.dev/perf/best-practices#control-build-cost) (localize the `setState` call to the part of the subtree that changes)
- **Level:** suggestion
- **Checked by:** the code of the agent

## P3. A method that returns a widget tree instead of a widget

- **Check:** methods in a widget or `State` class that return a `Widget`, such
  as `Widget _buildHeader()`.
- **Flag when:** the method returns a widget that contains other widgets (it
  has a `child` or `children`), or the method is called from two places or
  more. This applies even when the method needs values from `build()` (the
  `context`, the theme, the item of a loop): they can be passed to the
  constructor of the new widget.
- **Do not flag when:**
  - the method returns one widget with no child widget, such as
    `Text(title)`, an `Icon` or `const SizedBox()`;
  - it is `build()` itself, or a method that overrides a framework method
    (marked `@override`);
  - it is a function written directly as the argument of a builder, such as
    `itemBuilder: (context, index) => ...`, or a method given as one, such as
    `LayoutBuilder(builder: _buildList)`. A method called from inside that
    function is not a callback: apply the rule to it.
- **Decide:**
  1. Is it a method that returns a `Widget`? Answer no for `build()`, for a
     method marked `@override`, and for a function written directly as the
     argument of a builder (`itemBuilder: (context, index) => ...`) or a method
     given as one (`builder: _buildList`). A method
     called from inside that function answers yes. If yes, go to step 2. If no,
     do not flag.
  2. Does the returned widget have a `child:` or `children:` argument, or is the
     method called from two places or more? If yes, flag, even when the method
     uses values from `build()`: they can be passed to the constructor of a new
     widget. If no (one `Text`, `Icon` or `SizedBox`, called once), do not flag.
- **How the agent checks it:** with the Dart analyzer, and no model.
  - A widget class: a class with a `build(BuildContext ...)` method that
    returns a `Widget` (a `StatelessWidget`, a `State`, a `ConsumerWidget`).
    The functions out of a class and the tests are not checked.
  - The method: added by the pull request (its name is on an added line),
    with a declared return type that ends with `Widget` (`Widget`,
    `Widget?`, `PreferredSizeWidget`), not `build()`, not marked
    `@override`, and not given as a function anywhere in its class
    (`builder: _buildList`).
  - A tree: one widget that it returns (each branch of a `? :`, a `switch`
    or a `??`) holds another widget in an argument that holds widgets
    (`child`, `children`, `slivers`, `body`, `title`, `leading`, `icon`,
    `label`...), or has a function given to an argument named `...builder`.
    A widget given by a variable or a method call is not read as a tree.
  - Called from two places or more: the name of the method appears twice or
    more in its class, as a call or a tear-off.
  - The remark goes on the name of the method.
- **Bad:**

  ```dart
  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(children: <Widget>[const Icon(Icons.info), Text(title)]),
    );
  }
  ```

- **Good:**

  ```dart
  class Header extends StatelessWidget {
    const Header({super.key, required this.title});

    final String title;

    @override
    Widget build(BuildContext context) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: <Widget>[const Icon(Icons.info), Text(title)]),
      );
    }
  }
  ```

- **Why:** the tree returned by a helper method is rebuilt every time its
  parent rebuilds. A separate widget lets Flutter update only the parts that
  changed, and a `const` widget lets Flutter skip most of the rebuild work.
  This is a structure suggestion: the gain depends on how often the parent
  rebuilds.
- **Source:** [Performance best practices](https://docs.flutter.dev/perf/best-practices#control-build-cost), [StatefulWidget, Performance considerations](https://api.flutter.dev/flutter/widgets/StatefulWidget-class.html#performance-considerations) and the video [Widgets vs helper methods](https://www.youtube.com/watch?v=IOyq-eTRhvo) (official Flutter channel)
- **Level:** suggestion
- **Remark line:** a method that returns a `Widget`
- **Checked by:** the code of the agent

## P5. A long list built without a builder

- **Check:** `ListView(children: ...)`, `GridView(children: ...)`,
  `GridView.count(children: ...)`, `GridView.extent(children: ...)`,
  `SliverGrid.count(children: ...)`, `SliverGrid.extent(children: ...)`,
  `PageView(children: ...)`, `ReorderableListView(children: ...)`,
  `SliverList.list(children: ...)`, `SliverGrid.list(children: ...)`,
  `SliverFixedExtentList.list(children: ...)`,
  `SliverVariedExtentList.list(children: ...)`,
  `SliverChildListDelegate(...)`, or a `Column`, a `Row` or a `ListBody`
  inside a `SingleChildScrollView` or a `SliverToBoxAdapter`, whose
  children come from data.
- **Flag when:** the children are built from a collection whose size is
  known only when the app runs: a field, a parameter, an API result, a
  database or a provider. For example `items.map(...)`, or a `for` loop over
  such a collection. A `final` list computed from data (with a loop, `map`,
  `where` or `split`) is data too, even at the top level of a file.
- **Do not flag when:**
  - the children are written one by one in the code, with no loop and no
    `.map`;
  - the collection is a literal whose items are written one by one in the
    code (`const [...]`), or the values of an enum;
  - the same list was already there before the pull request, and the pull
    request only changes an item of it, or its collection.
- **How the agent checks it:** with the Dart analyzer, and no model.
  - The list widgets: `ListView`, `GridView`, `GridView.count`,
    `GridView.extent`, `SliverGrid.count`, `SliverGrid.extent`, `PageView`,
    `ReorderableListView`, `SliverList.list`, `SliverGrid.list`,
    `SliverFixedExtentList.list` and `SliverVariedExtentList.list` with
    `children:`, and `SliverChildListDelegate`; and a `Column`, a `Row` or a
    `ListBody` whose nearest scroll view is a `SingleChildScrollView`, or a
    `SliverToBoxAdapter` of a scroll view, that scrolls in its direction
    (a `ListView` "is vastly more efficient than a SingleChildScrollView
    containing a ListBody or Column with many children",
    [SingleChildScrollView](https://api.flutter.dev/flutter/widgets/SingleChildScrollView-class.html);
    a `SliverList` is "more efficient because they instantiate only those
    children that are actually visible through the scroll view's viewport",
    [SliverToBoxAdapter](https://api.flutter.dev/flutter/widgets/SliverToBoxAdapter-class.html)).
  - Their children are made by a `for`, a `.map`, an `.expand` or a
    `List.generate` over a collection, written in the list, in a variable
    of the function, or in a method of the class that returns them.
  - The collection is data: a field, a parameter, a getter, the result of
    a method of an object (`ref.watch(...)`, `snapshot.data`), or a list
    computed with a `for`, a `map`, a `where` or a `split`. It is not data
    when its size is in the code: a list written item by item, the
    `values` of an enum, `List.generate(3, ...)`, `take(10)`. A collection
    declared in another file is read in the files that the file imports;
    when it cannot be read, such as a static member or a function of a
    package, the list is not decided: no remark, and the log says why.
  - The pull request makes the list: the same list was not there before
    it. A list that was there, even with an item or its collection changed,
    gets no remark; a `Column` that the pull request puts in a
    `SingleChildScrollView` does.
  - No remark on a list with `shrinkWrap: true`: in a `Column` or in
    another scroll view, it lays out all its children, and a builder does
    not change that; the fix there is slivers, not a builder. No remark on
    `Wrap`, `Table` or `TabBarView`: they have no builder. No remark in the
    tests.
  - The remark goes on the list widget, and proposes its builder, such as
    `ListView.builder`, `GridView.builder`, `PageView.builder`,
    `ReorderableListView.builder`, `SliverList.builder`, a
    `SliverChildBuilderDelegate`, or a `ListView.builder` in place of the
    `SingleChildScrollView` (a `SliverList.builder` in place of the
    `SliverToBoxAdapter`).
- **Bad:**

  ```dart
  ListView(
    children: <Widget>[
      for (final Release release in releases) ReleaseTile(release: release),
    ],
  )
  ```

- **Good:**

  ```dart
  ListView.builder(
    itemCount: releases.length,
    itemBuilder: (BuildContext context, int index) =>
        ReleaseTile(release: releases[index]),
  )
  ```

- **Why:** with a concrete list of children, Flutter does work for every
  child, even the ones off screen. A builder only builds the visible items.
  The code rarely shows how long the collection will be, so this is a
  suggestion: it matters when most children are off screen.
- **Source:** [Performance best practices, Be lazy!](https://docs.flutter.dev/perf/best-practices#be-lazy), [Pitfalls](https://docs.flutter.dev/perf/best-practices#pitfalls) ("if most of the children are not visible on screen"), [ListView](https://api.flutter.dev/flutter/widgets/ListView-class.html) (the default constructor "is appropriate for list views with a small number of children"), [GridView](https://api.flutter.dev/flutter/widgets/GridView-class.html) (the `children` of `GridView`, `GridView.count` and `GridView.extent` are a `SliverChildListDelegate`; for many children, use `GridView.builder`), [PageView](https://api.flutter.dev/flutter/widgets/PageView/PageView.html) and [ReorderableListView](https://api.flutter.dev/flutter/material/ReorderableListView/ReorderableListView.html) (the same words as `ListView`), [SliverChildListDelegate](https://api.flutter.dev/flutter/widgets/SliverChildListDelegate-class.html) (the delegate of `SliverList.list` and `SliverGrid.list`)
- **Level:** suggestion
- **Checked by:** the code of the agent

## P9. A builder that rebuilds a subtree that does not change

- **Check:** the `builder` function of an `AnimatedBuilder`, a
  `ListenableBuilder`, a `ValueListenableBuilder` or a
  `TweenAnimationBuilder`.
- **Flag when:** the `builder` contains a subtree that does not depend on the
  animation, the listenable or the `value` parameter, and that subtree is not
  `const`. It should be built once and passed through the `child` parameter.
  Look at each subtree on its own: in a `Row` that holds a `Transform` using
  the animation and a `Padding` with `Text(widget.version)`, the `Padding`
  does not depend on the animation, even if the `Row` must stay in the
  `builder`. This applies even when the subtree is small (a `Text`, a
  `Padding`). Reading the `context` parameter of the `builder` (for example
  `Theme.of(context)`), or a variable of `build()` set before the `builder`
  (for example `theme` from `final ThemeData theme = Theme.of(context);`),
  does not count as depending on the value.
- **Do not flag when:**
  - every subtree in the `builder` depends on the animation, the listenable
    or the value;
  - the subtrees that do not depend on them are `const`: Flutter reuses the
    same instance and skips rebuilding them;
  - the widget is given to the `child:` argument of the `AnimatedBuilder`,
    `ListenableBuilder`, `ValueListenableBuilder` or `TweenAnimationBuilder`
    itself: it is outside the `builder`, and built once. This is the fix the
    rule asks for;
  - the pull request does not write the line of the widget, for example
    when it only re-indents it.
- **How the agent checks it:** with the Dart analyzer, and no model. What
  changes when the `builder` runs again: the object given to `animation:`,
  `listenable:` or `valueListenable:` (the whole expression, such as
  `widget.controller`, or the expression of a variable given there), the
  value and the child parameters of the `builder`, and the variables of the
  `builder` computed from them, and the variables that the code can change
  while the builder lives (a field assigned outside `setState(...)` and the
  methods followed by a build, a variable assigned in a callback). A widget
  reads them when its code does, or when it calls a method of its class, or
  a function of its file, that does; a function given to the widget, such as
  `onPressed: () { ... }`, runs later and does not count.
  The agent starts from the widget that the `builder` returns and goes down
  through `child:`, the elements of `children:`, and the two branches of a
  condition; the first widget there that is not `const` and reads nothing
  that changes gets the remark. A widget that calls a method that is not in
  its file is not decided: it gets no remark, and the log says why. A widget
  in another argument, such as `title:`, is not checked: without the types,
  `padding: EdgeInsets.all(8)` looks like a widget too. The tests are not
  checked: a test builds its widgets a few times. A builder gets one remark,
  on its first such widget, with the lines of the others: it has one
  `child`. When the `child` is already used, or for several widgets, the
  remark gives the two ways of the documentation to build a widget once: a
  variable written before the builder ("cache the widget that represents
  that subtree and re-use it"), or a widget class with a `const`
  constructor ("Use `const` widgets where possible"), both in
  [StatefulWidget, Performance considerations](https://api.flutter.dev/flutter/widgets/StatefulWidget-class.html#performance-considerations).
  A method that returns the widget does not build it once: it runs each
  time the builder calls it (see P3). The remark is a suggestion when each widget has no widget inside
  it, such as a `Text` or an `Icon`: no `child:` or `children:` anywhere
  inside it, and no function that can build widgets. The cost of a build
  is in the nodes that it creates ("Minimize the number of nodes
  transitively created by the build method", in
  [StatefulWidget, Performance considerations](https://api.flutter.dev/flutter/widgets/StatefulWidget-class.html#performance-considerations)),
  and a pre-built `child` "can improve performance significantly in some
  cases" ([AnimatedBuilder, Performance optimizations](https://api.flutter.dev/flutter/widgets/AnimatedBuilder-class.html#performance-optimizations)).
  A subtree, such as `DecoratedBox` > `Padding` > `Text`, is an issue.
- **Bad:**

  ```dart
  AnimatedBuilder(
    animation: _controller,
    builder: (BuildContext context, Widget? child) {
      return Transform.rotate(
        angle: _controller.value * 2 * math.pi,
        child: Logo(color: widget.color),
      );
    },
  )
  ```

- **Good:**

  ```dart
  AnimatedBuilder(
    animation: _controller,
    child: Logo(color: widget.color),
    builder: (BuildContext context, Widget? child) {
      return Transform.rotate(
        angle: _controller.value * 2 * math.pi,
        child: child,
      );
    },
  )
  ```

- **Why:** the `builder` runs on every tick of the animation, or on every
  change of the value. A subtree passed as `child` is built once.
- **Source:** [Performance best practices, Control build() cost](https://docs.flutter.dev/perf/best-practices#control-build-cost) (the rebuild stops at "the same instance of the child widget"), [StatefulWidget, Performance considerations](https://api.flutter.dev/flutter/widgets/StatefulWidget-class.html#performance-considerations) ("If a subtree does not change, cache the widget that represents that subtree"), [Pitfalls](https://docs.flutter.dev/perf/best-practices#pitfalls), [AnimatedBuilder, Performance optimizations](https://api.flutter.dev/flutter/widgets/AnimatedBuilder-class.html#performance-optimizations), [ValueListenableBuilder](https://api.flutter.dev/flutter/widgets/ValueListenableBuilder-class.html), [ListenableBuilder.child](https://api.flutter.dev/flutter/widgets/ListenableBuilder/child.html) and [TweenAnimationBuilder.child](https://api.flutter.dev/flutter/widgets/TweenAnimationBuilder/child.html) ("it's more efficient to build that subtree once instead of rebuilding it on every animation tick")
- **Level:** issue
- **Checked by:** the code of the agent
