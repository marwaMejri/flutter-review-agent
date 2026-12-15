# Flutter review agent

A GitHub Action that reviews the pull requests of a Flutter project with a
language model. Each remark is written on the line it is about, cites a rule
and its source, and never blocks the pull request.

It is built so that a small model gives the same remarks as a large one:
the agent computes the facts a model could get wrong, and checks every remark
before it is written. Both were measured on the same 45 pull requests (see
[How it was tested](#how-it-was-tested)).

Example: the reviews on the pull requests of
[flutter-review-example](https://github.com/marwaMejri/flutter-review-example/pulls).

## What it checks

The agent checks what a lint cannot. If `dart analyze` can check it, it
belongs in `analysis_options.yaml`, not here.

| ID | Rule | Level |
|---|---|---|
| P1 | Expensive work in `build()` | issue |
| P2 | A repeated `setState` higher in the tree than needed | suggestion |
| P3 | A method that returns a widget tree instead of a widget | suggestion |
| P5 | A long list built without a builder | suggestion |
| P9 | A builder that rebuilds a subtree that does not change | issue (suggestion for one widget with nothing inside, such as a `Text`) |
| B2 | A resource created in `build()` | issue |
| MEM1 | An object with `dispose()` that is never disposed | issue |
| MEM2 | A `BuildContext` stored in a field | issue |
| MEM3 | A long-lived closure that captures `context` | issue |
| B4 | A `late` variable checked for initialization | issue |
| B5 | A nullable `Future`, `Stream` or collection returned | suggestion |
| T3 | New code that no test runs | suggestion |
| T4 | An appearance test that reads the wrong widget | issue |

An **issue** has a real cost: a bug, a leak, slower frames. A
**suggestion** is an improvement that the author can decide on, such as a
builder for a list that may be short. Each rule, with its examples and its
source (the Flutter documentation, Effective Dart, or a measurement that is
linked), is in [`rules/`](rules/).

- **Packs** are optional rules for one kind of project. The pack
  [`material_ui_migration`](packs/material_ui_migration.md) (M1 to M4) is for
  an app that moves from the SDK Material library to `material_ui`.
- **Project conventions:** if the project has a `CONVENTIONS.md`, the agent
  checks the added lines against it. The file is read from the base branch,
  so a pull request cannot change the conventions of its own review.

## How it works

1. **Only the rules that apply are sent.** Each rule has triggers, such as
   `late ` for B4. A rule with no trigger in the added lines is not sent:
   the request is shorter, and there are fewer chances for a false remark.
   A rule that the code of the agent can decide is never sent: P5, P9, P2
   and P3 are decided with the Dart analyzer, the same way on every run, and T3
   with the coverage report of the tests (see [T3 and the coverage of the
   tests](#t3-and-the-coverage-of-the-tests)). MEM1, B2, MEM3 and
   P1 too: the agent reads the code of the type of each object (in
   the project, Flutter, the Dart SDK and the packages of pub.dev) to know
   whether it has a `dispose()`, whether it keeps a function that reads
   `context`, or whether a call in `build()` returns a `Future` or sorts,
   filters or searches a collection of data. Only what the code cannot
   decide, such as an object whose type it cannot read, goes to the model.
2. **Each rule is a list of yes/no steps**, answered in order. The model gives
   the answer of each step, and the log shows it: a wrong remark shows which
   step to make clearer.
3. **The agent computes the facts that a model could get wrong**, and gives
   them in the request:
   - the test files of the pull request and their added checks (`expect`,
     `verify`, `blocTest` arguments);
   - the feature and the layer of each added import;
   - the added exports of the SDK Material or Cupertino.
4. **The agent checks every remark before it is written:**
   - the line is added by the pull request, and the code that the remark
     cites is on it or next to it;
   - the rule allows a remark on that line: B5 only on a return type that
     ends with `>?`, P1 and B2 only in `build()` or in a method that a
     `build()` of the project calls, never in a callback such as
     `onPressed: () {...}`, MEM1 never on an object that the file disposes,
     a convention about a package only on an import;
   - one remark per rule and line, one per field for MEM2.
5. **A remark about a project convention is confirmed by a second
   answer,** asked with the conventions alone. The remark is kept only if
   both answers flag it; the review says so.
6. **A pull request too large for the provider** is sent again with the
   changed parts only, then cut between files or between hunks, so that the
   code keeps its context.
7. **Monorepos:** each path is read in its package (`packages/core/lib/` is
   the `lib/` of `packages/core`), and every `pubspec.yaml` is reviewed.

## Use it

Add a job to a workflow of your project:

```yaml
on:
  pull_request:

jobs:
  review:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write
    steps:
      - uses: actions/checkout@v7
        with:
          ref: ${{ github.event.pull_request.head.sha }}
          fetch-depth: 0
      - uses: subosito/flutter-action@v2
      - run: flutter test --coverage --branch-coverage --file-reporter json:test-results.json
      - uses: marwaMejri/flutter-review-agent@v1
        with:
          provider: gemini
          model: gemini-3.5-flash-lite
          api-key: ${{ secrets.FLUTTER_REVIEW_API_KEY }}
          coverage: coverage/lcov.info
          test-results: test-results.json
```

The two steps of the tests are optional: without them, T3 is not measured
and the other rules work the same.

| Input | Required | Description |
|---|---|---|
| `api-key` | yes | API key of the provider. Keep it in a secret. |
| `provider` | yes | `gemini`, `groq`, `openai`, or a name for another provider. |
| `model` | no | Model name, or several separated by commas. Empty uses the preset. |
| `base-url` | no | Address of an OpenAI-compatible API, for a provider with no preset. |
| `packs` | no | Packs to turn on, separated by spaces. |
| `conventions` | no | Path of the conventions. Default: `CONVENTIONS.md`. |
| `coverage` | no | Coverage reports of the tests (`coverage/lcov.info`), separated by spaces: one for each package of a monorepo. Empty: T3 is not measured. |
| `test-results` | no | Results of the same run of the tests (`test-results.json`), separated by spaces. Empty: T3 is not measured. |
| `github-token` | no | Token that writes the review. Default: the token of the workflow. |

Any provider with an OpenAI-compatible API works with `base-url`, a local
model included. When the chosen model is busy or out of quota, the agent
tries the other models of the preset; the review says which model answered.

A busy or exhausted provider gives no review: the job writes why on the pull
request, and does not fail. A review uses one request, a few more for a
large pull request; on the free Groq plan, that is about 20 reviews a day. A
pull request from a fork gets no review either: GitHub does not pass secrets
to workflows triggered from a fork ([GitHub
docs](https://docs.github.com/en/actions/security-for-github-actions/security-guides/using-secrets-in-github-actions)).

On a Linux x64 runner, the Action downloads the agent already built from
its own sources: no Dart is installed and nothing is compiled. The builds
are made by [`.github/workflows/build.yml`](.github/workflows/build.yml),
after the tests pass, and kept in the release `builds`. Each one is named
after the hash of the sources it was built from
([`tool/source_hash.sh`](tool/source_hash.sh)), so the Action only uses a
build of the code it runs. With no build (another system, a version not
built yet), the Action installs Dart and compiles the agent.

## T3 and the coverage of the tests

T3 does not guess from the diff which code the tests reach: it reads it in
what the tests of the project write when they run on the code of the pull
request, before the review:

```sh
flutter test --coverage --branch-coverage --file-reporter json:test-results.json
```

- **The remarks:** a function of `lib/` where the pull request adds lines
  that can run, and none of them ran (a new function that no test calls, a
  file that no test loads); in a function that ran, a branch with an added
  line that never ran (an `if`, an `else`, a `case`, a branch of `? :`, a
  `catch`). A branch that only leaves (`return;`) has no result to check,
  and gets no remark; neither does code that the pull request only moves,
  or only wraps again with `dart format`.
- **At most 3 remarks** for a pull request: the functions first, then the
  `build` methods, then the branches, then the `catch` blocks. The third
  names the others. Generated files are left out, and so are the lines kept
  out by `// coverage:ignore-line`, `ignore-start`/`ignore-end` and
  `ignore-file`.
- **Not measured**, with no remark, when the agent cannot trust the report:
  no report, a report of another version of the code, no test results, a
  run that did not finish, a test file that did not load (a test that does
  not compile), or a test file of `test/` that did not run (one marked
  `@TestOn(...)` or `@Skip(...)` may be absent: it does not run on every
  machine). Each of these would make tested code look like code that no
  test runs. The log says which one.
- **The same code:** run the tests on the last commit of the pull request
  (`ref: ${{ github.event.pull_request.head.sha }}`), as the review does.
  On `pull_request`, `actions/checkout` takes by default a merge of the
  pull request into its base branch: a report of that merge can give other
  lines. When the tests run in another job, pass `coverage/lcov.info` and
  `test-results.json` to the review with `actions/upload-artifact` and
  `actions/download-artifact`.
- **Integration tests** (`integration_test/`) need a device. When they did
  not run, the remark says so. When the CI runs them, give their report and
  results too: `flutter test integration_test -d <device> --coverage
  --branch-coverage --coverage-path coverage/integration.info
  --file-reporter json:integration-results.json`, then
  `coverage: coverage/lcov.info coverage/integration.info` and
  `test-results: test-results.json integration-results.json`.
- **Monorepo:** one report and one results file for each package
  (`packages/app/coverage/lcov.info`, `packages/app/test-results.json`). A
  package with none is not measured.
- **The limit:** the report says that a line ran, not that a test checked
  its result. T3 never says that code is tested; it says when no test runs
  it.

## Run it on your machine

```sh
dart pub get
git diff main...my-branch --output=pr.diff
dart run bin/flutter_review.dart --diff pr.diff --project ../my_app \
  --conventions ../my_app/CONVENTIONS.md --provider gemini \
  --model gemini-3.5-flash-lite
```

The types of Flutter are read in the Flutter SDK of `FLUTTER_ROOT` or of
the `flutter` command (`--flutter` to choose another one), and the packages
in your pub cache; with `--packages-cache <folder>`, a package that the cache
does not hold is downloaded from pub.dev into that folder. The types of
`dart:core` and `dart:async` are read in the Dart SDK that runs the agent
(`--dart-sdk` to choose another one).

The key is read from `FLUTTER_REVIEW_API_KEY`. The output shows the remarks,
the remarks refused by the agent with the reason, and the answer of the model
for each rule.

## How it was tested

- **375 unit tests** (`dart test`): one for each check, fact and placement
  of the agent.
- **54 evaluation cases** (`eval/cases`, `dart run tool/eval.dart`), each
  with its expected remarks written before the run: a case to flag and a
  trap for each rule, and challenges (a prompt injection in the code or in
  the description, a large file, code that no test covers).
- **48 test pull requests** in
  [flutter-review-example](https://github.com/marwaMejri/flutter-review-example/pulls),
  reviewed by the Action on GitHub: 21 features of a real app, 9 challenges
  (a prompt injection, a generated file, a new file of 448 lines, moved
  code...), 15 cases at the edge of a rule (a mocktail `verify`, a
  `TweenAnimationBuilder`, a pub workspace...), and 3 for T3 with the
  coverage of the tests (#55 to #57).
- **259 merged pull requests of 56 open-source projects**, written by other
  developers, each remark judged by reading the code: 50 of 8 projects for
  v1 ([flutter/samples](https://github.com/flutter/samples),
  [immich](https://github.com/immich-app/immich),
  [localsend](https://github.com/localsend/localsend),
  [bloc](https://github.com/felangel/bloc),
  [lichess mobile](https://github.com/lichess-org/mobile),
  [thunder](https://github.com/thunder-app/thunder),
  [ente](https://github.com/ente-io/ente),
  [FluffyChat](https://github.com/krille-chan/fluffychat)), and 5 sets of
  209 for v1.1, from 48 other projects. Each set is picked by a rule written
  before the run (the most recent merged pull requests of the projects that
  fit, changing 20 to 400 lines of Dart under `lib/`), is reviewed once, and
  its result is written as it is.
- **T3 on real tests:** the tests of the pull requests of sets 4 and 5 were run
  at the commit of their merge (`flutter test --coverage --branch-coverage
  --file-reporter json:...`), and T3 read their reports; and in a monorepo,
  [flutter/genui](https://github.com/flutter/genui) (a pub workspace), with
  the report of one package; and with the integration tests of the example
  project, run in a macOS app.
- **Models:** `gemini-3.5-flash-lite` (Gemini); for v1, also
  `openai/gpt-oss-120b` (Groq), on the free plans of their providers.
- **Every error is in the log**
  [`eval/real_pull_requests.md`](eval/real_pull_requests.md): the remark, its
  cause, and the fix with the run after it.

## Measured results

**Agent `v1.1`, the 54 evaluation cases**, `gemini-3.5-flash-lite`, 3 runs
of each case:

| | Result |
|---|---|
| Expected remarks found | 87 out of 87 |
| False remarks on the cases with no problem | 0 |
| Other remarks on the cases with a problem | 0 |
| Reviews that failed | 0 |
| Median time of a review | 0.8 s |

**The 5 sets of real pull requests**, each reviewed once, before the fixes
that its errors led to (set 5: 10 projects never used, after the last
change of the code, with no coverage report):

| | Set 1 | Set 2 | Set 3 | Set 4 | Set 5 |
|---|---|---|---|---|---|
| Pull requests | 49 | 50 | 50 | 40 | 20 |
| With no wrong remark | 48 | 48 | 50 | 38 | 19 |
| With nothing to object to | 40 | 43 | 47 | 32 | 18 |

The 6 wrong remarks, each fixed after its set: MEM1, which took a `cancel()`
of another task for a release (set 1); P3 twice, by the model (set 2: P3 is
now decided by the code); P9 on `listenable: Prefs()`, and T3 by the model
on a behavior that an added test checks (set 4); P3 on a method given as the
builder of a `LayoutBuilder` (set 5). Each fix, run on all the sets with no
model, removes its wrong remark and no other, except one P3 counted right in
set 1, the same case (a method given to a `Builder`). T3 no longer goes to
the model: it reads the coverage of the tests.

**T3 with the coverage of the tests**, on the 29 pull requests of sets 4 and
5 whose tests ran: 50 remarks, each a measured fact, none wrong (a few of
little value: branches of `? :` that choose a text, a line added to a
`dispose()`, error paths). On OneXray #294, where 182 test files did not
compile, T3 is not measured, where the T3 of set 4 made a wrong remark. On
GitHub, #55 (a method that no test calls), #56 (a branch that no test takes)
and #57 (both tested) got the expected review. With the integration tests (a
pull request that adds a function that only a test of `integration_test/`
calls, and one that no test calls): with the unit tests alone, T3 flags both
and says that the integration tests did not run; with both reports, T3 flags
only the function that no test calls.

The rules decided by the code (P1, P2, P3, P5, P9, B2, MEM1, MEM3, T3, and
M3 for the added packages) give the same result on every run, except where
they ask the model: an object whose type the code cannot read. The rules
judged by the model (MEM2, B4, B5, T4, M1, M2, M4, the conventions) can
change from one run to the next; each one is a list of yes/no steps, and the
agent checks the line of each remark.

**Agent `v1`, the 45 test pull requests:** `gemini-3.5-flash-lite`, 44 out
of 44 with no false remark (43 as expected on the first run);
`openai/gpt-oss-120b`, 43 out of 45 with no false remark (38 as expected).
The small model, with the facts and the checks of the agent, does as well as
the large one.

## License

[MIT](LICENSE)
