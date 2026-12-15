# Test rules

T3 reads the coverage report and the results of the tests: which added
lines and branches ran. T4 checks what coverage cannot see: that a test of
the appearance reads the right widget.

## T3. New code that no test runs

- **Check:** the functions under `lib/` where the pull request adds lines,
  with the coverage report and the results of the tests, run on the code of
  the pull request:
  `flutter test --coverage --branch-coverage --file-reporter json:test-results.json`.
- **Flag when:**
  - a function (a method, a getter, a constructor, a function out of a
    class) gets added lines that can run, and none of them ran in the tests:
    a new function that no test calls, a file that no test loads;
  - in a function that ran, a branch that holds an added line never ran:
    the branch of an `if` or its `else`, a `case`, a branch of `? :`, a
    `catch` block.
- **Do not flag when:**
  - one added line of the function ran, and each added branch ran;
  - the branch only leaves (`return;`, `break;`, `continue;`): it has no
    result to check;
  - the pull request only moves the code (an added line that it also
    removes, in the same file or in another one, spaces aside), or only
    wraps it again (a function whose code is the same before it, spaces,
    line breaks and the commas of `dart format` aside);
  - the added lines cannot run: a comment, a declaration, an import, a field
    with no value, a class with no code;
  - the file is generated (`*.g.dart`, `*.freezed.dart`, localizations), is
    a test, or the lines are kept out of the coverage by the developer
    (`// coverage:ignore-line`, `// coverage:ignore-start` and
    `// coverage:ignore-end`, `// coverage:ignore-file`);
  - the report or the results cannot be trusted (see below): T3 is then not
    measured, and the log says why.
- **Decide:**
  1. Can the report of the package be trusted? If no, do not flag: T3 is
     not measured.
  2. Does the function have an added line that can run? If no, do not flag.
  3. Did one of these lines run in the tests? If no, flag the function. If
     yes, go to step 4.
  4. Does an added line sit in a branch where no line ran, and that does not
     only leave? If yes, flag the branch. If no, do not flag.
- **How the agent checks it:** with the Dart analyzer, the coverage report
  and the test results, and no model.
  - The report (`--coverage`, or the `coverage` input of the action): the
    lcov file that `flutter test --coverage` writes, `coverage/lcov.info`.
    The results (`--test-results`, or the `test-results` input): the JSON
    that `--file-reporter json:test-results.json` writes. Each one belongs
    to the package whose `pubspec.yaml` is in the nearest folder above it:
    in a monorepo, one report and one results file for each package.
  - Not measured, for the whole pull request, when there is no report, or
    when the report holds a file that the project does not have, or gives
    as a line that runs a line past the end of its file, an empty line or a
    comment: it was written for another version of the code. Generated
    files are not looked at for this: the tests can write them again.
  - Not measured, for a package, when it has no report or no results, when
    the results do not end with the `done` event of a finished run, when a
    test file did not load (a test that does not compile), or when a test
    file under its `test/` did not run: the code that these tests run would
    look like code that no test runs. A test file marked `@TestOn(...)` or
    `@Skip(...)` may be absent: it does not run on every machine.
  - The tests under `integration_test/` need a device: when they did not
    run, the remark says so. Their report, when the CI makes one, is read
    like the others.
  - The lines that can run: the lines that the report gives for the file. A
    file that the report does not hold was loaded by no test: the lines of
    the bodies of its functions that hold code can run, and none ran.
  - A branch never ran when none of its own lines ran, or, for a branch that
    starts on the line of its condition (`if (cached != null) return
    cached;`), when the block of `--branch-coverage` that starts on that line
    never ran. A branch in a function written inside, such as a `builder`,
    counts when that function ran.
  - At most 3 remarks for a pull request: the functions first, then the
    `build` methods, then the branches, then the `catch` blocks; the largest
    first. The third names the others. The remark goes on the first added
    line that never ran.
  - The report says that a line ran, not that a test checked its result.
    T3 never says that code is tested: it says when no test runs it.
- **Bad:** a pull request adds `Prices.discount()`. No test calls it: none of
  its lines ran in the tests. Or the tests call it with `discount(50)` only:
  the branch of `if (total > 100)` never ran.
- **Good:** a test calls `discount(150)` and `discount(50)`, and checks both
  results.
- **Why:** code that no test runs can break with no test failing. The
  coverage report says it exactly, where a reading of the diff can only
  guess which code the tests reach.
- **Source:** [Flutter testing](https://docs.flutter.dev/testing/overview)
  and the options of `flutter test` (`--coverage`, `--branch-coverage`,
  `--file-reporter`); the lcov format of
  [package:coverage](https://pub.dev/packages/coverage), which also reads
  the `// coverage:ignore-...` comments; the JSON of the test results:
  [JSON reporter](https://dart.dev/go/test-docs/json_reporter.md)
- **Level:** suggestion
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
