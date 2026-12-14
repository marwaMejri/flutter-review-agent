# Test rules

The pipeline already checks that the tests pass and that the changed lines run
during the tests (coverage). These rules check what coverage cannot see: that
a test **verifies** the change.

## T3. A new case with no test that checks it

- **Check:** code added under `lib/`, and the tests in the same pull request.
- **Flag when:** the pull request adds a behavior (a condition, a case of a
  `switch`, a loop, an action run on an event, a change of state, a new
  public method that computes something) and no test in the pull request has
  a check (an `expect` or a `verify`) on that behavior. Judge from the pull
  request only: you do not need to see the other tests of the project. One
  remark for the whole pull request.
- **Do not flag when:**
  - the change has no behavior to test: a constant, an import or an export,
    a rename, a comment, a change of padding, color or text style, a widget
    that only shows a value, a widget wrapped in another one, or wiring that
    creates, provides or disposes an object (a view model created in
    `initState` and disposed in `dispose`);
  - the pull request moves existing code without changing what it does, for
    example a part of a screen extracted into a new widget;
  - a test of the pull request has a check (an `expect` or a `verify`) that
    would fail without the new code;
  - the file is generated (`*.g.dart`, `*.freezed.dart`, localizations).
- **Decide:** the agent gives the behaviors that the pull request adds, each
  with its line, and the added checks of its tests.
  1. For each behavior that the agent gives, is there an added check of a
     test of this pull request that would fail without it? A test counts
     when its check would fail without the new code, even when it reaches
     the new code through another method: name that check. A test that only
     runs the new code, with no check on what it changes, does not count. If
     you cannot name one, the answer is no.
  2. If every behavior has such a check, do not flag. If one of them has
     none, flag once for the whole pull request, on the line of that
     behavior, never on a test file.
- **How the agent checks it:** with the Dart analyzer. The model gets the
  rule only when the pull request adds checks to its tests, on the lines of
  the behaviors only.
  - A behavior, read in the added lines under `lib/` (not the lines that are
    only re-indented): a condition (the condition of an `if` or a `while`, a
    `? :`, a `??`, a comparison, `is`, `compareTo`, `&&`, `||`, `!`, also in
    the argument of a widget, such as `visible: count > 0`, or in a sort; not
    a choice of style for an argument, between constants of the style classes
    of Flutter (`Colors`, `Icons`, `FontWeight`, `EdgeInsets`...), values of
    the theme, `null`, or numbers given to an argument of style (`elevation`,
    `fontSize`, `width`...), such as `elevation: isIOS ? 0 : 1` or `color:
    widget.color ?? Colors.grey`; a choice between the values of an `enum` of
    the app is a behavior; not a look chosen by the brightness of the theme
    alone, such as `Theme.of(context).brightness == Brightness.dark ? dark :
    light`, which a setting of the app joined to it makes a behavior); a
    `switch` or one of its cases; a `for`, `while` or `do` statement (not a
    `for` in a list of widgets, which only builds them); a function given to
    an argument named `on...`, or a statement added in one (not an empty
    function, a function that the widget is given and only passes on: a field
    of its class or a parameter, such as `onPressed: onTap` or `onTap:
    widget.onTap`, nor a function that only closes the screen with no value,
    such as `() => Navigator.of(context).pop()`: closing with a value,
    `context.pop(choice)`, gives a result, and is one); `setState`,
    `notifyListeners` or `emit`; a new public method, function or getter with
    a body that does more than give the result of one call (`=>
    _remote.fetch(id)`) or a value (`=> _items`, `=> this`, `=> true`), and
    that does not return a widget; a method that the file had before, with
    other parameters, is a changed method, not a new one; a changed
    computation (an added line with `+`, `-`, `*`, `/` that replaces a removed
    line with one).
  - Not a behavior: a new `initState`, `dispose`, `paint` or other method of
    the life of a widget (a condition or an action in it is one), the methods
    that describe data (`==`, `hashCode`, `copyWith`, `toJson`) or compare an
    old object with the new one (`shouldRepaint`, `updateShouldNotify`),
    generated files, and moved code: an added line that the pull request also
    removes, in the same file or in another one, spaces aside. Not a behavior
    either: a `copyWith` by another name (a method that gives a new object of
    its class from its parameters, `mode: mode ?? this.mode`), a method that
    only sets values (`=> _limit = value`,
    `=> state = state.copyWith(limit: value)`, `{ _view = view; _rect = rect;
    }`), a method that only gives a text made of values
    (`=> 'assets/$type.svg'`), the guard that Flutter asks
    for after an `await` (`if (!mounted) return;`, `if (context.mounted)`),
    and an entry that gives a literal, added to a `switch` that is already
    there (`'ko' => '한국어'` in a table of languages); a new `switch` is a
    decision, even of literals.
  - No behavior: no remark. Behaviors, and no test file of the pull request
    with an added check (`expect`, `verify`): no test of the pull request can
    check them, and the remark goes on one of them (a new method, an action or
    a case first, then a condition), with no model. Behaviors and added
    checks: the model judges whether the checks test the behaviors, and its
    remark is kept on the line of a behavior only.
- **Bad:** a pull request adds an `if (release.isBeta)` branch that shows a
  "Beta" badge. The tests render the screen with a stable release only: the
  new line runs in no test, or it runs but nothing checks the badge.
- **Good:** a widget test renders a beta release and checks
  `expect(find.text('Beta'), findsOneWidget)`.
- **Why:** coverage says that a line ran, not that its result was checked.
- **Source:** team rule of this project: every case needs a unit test or a
  widget test.
- **Level:** suggestion
- **Remarks:** one per pull request
- **Confirm:** when a test of the pull request has an added check
- **Checked by:** the code of the agent

## T4. An appearance test that reads the wrong widget

- **Check:** tests with an `expect` on a style property: `fontFamily`,
  `fontSize`, `fontWeight`, `color` or `decoration`. Tests that only find a
  widget to tap it or count it are not concerned.
- **Flag when:** the test finds the widget by its type or its position
  instead of by its content, for example `find.byType(RichText).first` or
  `find.byType(DefaultTextStyle)`, and reads the style there: that widget may
  not be the one that draws the text.
- **Do not flag when:** the test finds the widget from its content, for
  example `find.descendant(of: find.text('Settings'), matching:
  find.byType(RichText))`, or finds the span that contains the text. For a
  `Text` built from a string, the root `TextSpan` of its `RichText` holds the
  text and its style, so reading `text.style` there is correct.
- **Decide:**
  1. Does a test of the pull request have an `expect` on `fontFamily`,
     `fontSize`, `fontWeight`, `color` or `decoration`? If yes, go to step 2. If
     no, do not flag.
  2. Was the widget found by its type or its position, such as
     `find.byType(RichText).first` or `find.byType(DefaultTextStyle)`? If yes,
     flag. If no (it was found from its content, with `find.text(...)` or
     `find.descendant(of: find.text(...), ...)`), do not flag.
- **Bad:**

  ```dart
  final RichText text = tester.widget(find.byType(RichText).first);
  expect(text.text.style?.fontFamily, startsWith('Merriweather'));
  ```

- **Good:** find the `RichText` from the text it shows.

  ```dart
  final RichText text = tester.widget(
    find.descendant(
      of: find.text('Settings'),
      matching: find.byType(RichText),
    ),
  );
  expect(text.text.style?.fontFamily, startsWith('Merriweather'));
  ```

- **Why:** a style on a wrapper can be correct while the text inside uses
  another one. The test passes on a broken screen.
- **Source:** measured in [Your packages haven't migrated to material_ui. Can you?](https://github.com/marwaMejri/material_ui_packages_migration): [14-debug-markdown.txt](https://github.com/marwaMejri/material_ui_packages_migration/blob/main/measurements/14-debug-markdown.txt) shows a root span in Merriweather and the text spans inside it in Roboto: "why the first version of the font test passed for the wrong reason"; and [Text.build](https://api.flutter.dev/flutter/widgets/Text/build.html) (the root `TextSpan` holds `data` and the text style)
- **Level:** issue
- **Triggers:** `fontFamily`, `fontSize`, `fontWeight`, `TextStyle`, `.style`, `.color`, `decoration`
