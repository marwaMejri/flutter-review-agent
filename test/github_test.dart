import 'dart:convert';
import 'dart:io';

import 'package:flutter_review/flutter_review.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

final Map<String, Object?> result = <String, Object?>{
  'provider': 'groq',
  'model': 'openai/gpt-oss-120b',
  'measured': true,
  'seconds': 4.2,
  'rules': <String>['P1', 'T3'],
  'findings': <Map<String, Object>>[
    <String, Object>{
      'rule': 'P1',
      'file': 'lib/a.dart',
      'line': 12,
      'message': 'Sort once, outside build().',
      'evidence': 'sorted',
      'title': 'Expensive work in `build()`',
      'level': 'issue',
      'source': '[Performance best practices](https://docs.flutter.dev/perf/best-practices)',
    },
  ],
};

/// The libraries that [path] loads, by following its imports and exports in
/// this package: `package:analyzer/...` for a library of another package.
Set<String> _loaded(String path, [Set<String>? seen]) {
  seen ??= <String>{};
  if (!seen.add(path) || !File(path).existsSync()) {
    return seen;
  }
  final String folder = File(path).parent.path;
  for (final Match m in RegExp(
    r"^(?:import|export)\s+'([^']+)'",
    multiLine: true,
  ).allMatches(File(path).readAsStringSync())) {
    final String uri = m.group(1)!;
    if (uri.startsWith('package:flutter_review/')) {
      _loaded('lib/${uri.substring('package:flutter_review/'.length)}', seen);
    } else if (uri.contains(':')) {
      seen.add(uri);
    } else {
      _loaded('$folder/$uri', seen);
    }
  }
  return seen;
}

void main() {
  test('writes the review without loading the Dart analyzer', () {
    // The last step of the Action starts Dart again: with the analyzer, it
    // took 9 s to start.
    final Set<String> loaded = _loaded('bin/github_review.dart');
    expect(loaded, contains('lib/src/github.dart'));
    expect(
      loaded.where((String l) => l.startsWith('package:analyzer')),
      isEmpty,
    );
  });

  test('quotes the convention of a CONVENTION remark', () {
    final String text = remarkText(<String, Object?>{
      'rule': 'CONVENTION',
      'title': 'Project convention',
      'message': 'Use context.push.',
      'convention': 'Screens never use Navigator.push.',
    });

    expect(text, contains('Convention: Screens never use Navigator.push.'));
  });

  test('says when the model was not measured', () {
    final Map<String, Object> measured = reviewRequest(result, commitId: 'a');
    final Map<String, Object> notMeasured = reviewRequest(<String, Object?>{
      ...result,
      'measured': false,
    }, commitId: 'a');

    expect(measured['body'], isNot(contains('not measured')));
    expect(notMeasured['body'], contains('This model was not measured'));
  });

  test('says when the pull request was reviewed in parts', () {
    final Map<String, Object> request = reviewRequest(<String, Object?>{
      ...result,
      'note': 'It was reviewed in 2 parts.',
    }, commitId: 'abc');

    expect(request['body'], contains('It was reviewed in 2 parts.'));
  });

  test('puts each remark on its line, with its rule and source', () {
    final Map<String, Object> request = reviewRequest(result, commitId: 'abc');

    expect(request['commit_id'], 'abc');
    expect(request['event'], 'COMMENT');
    final Map<String, Object> comment =
        (request['comments']! as List<Map<String, Object>>).single;
    expect(comment['path'], 'lib/a.dart');
    expect(comment['line'], 12);
    expect(comment['side'], 'RIGHT');
    expect(
      comment['body'],
      contains('**[P1] Expensive work in `build()`** (issue)'),
    );
    expect(comment['body'], contains('Sort once, outside build().'));
    expect(comment['body'], contains('Source: [Performance best practices]'));
    expect(request['body'], contains('`openai/gpt-oss-120b` (groq) in 4 s'));
    expect(request['body'], contains('Rules checked: P1, T3.'));
    expect(request['body'], contains('1 remark,'));
  });

  test('names each rule once, with the part of the code of the agent', () {
    String summary(List<String> rules, List<String> codeRules) =>
        reviewRequest(<String, Object?>{
              ...result,
              'rules': rules,
              'codeRules': codeRules,
            }, commitId: 'abc')['body']!
            as String;

    expect(
      summary(<String>['P3'], <String>['B2']),
      contains('Rules checked: P3, B2 (B2 by the code of the agent).'),
    );
    // T3 has lines that the code could not decide: the model got them.
    expect(
      summary(<String>['T3', 'CONVENTION'], <String>['B2', 'T3']),
      contains(
        'Rules checked: T3, CONVENTION, B2 (B2 by the code of the agent; '
        'T3 by the code of the agent, then the model on the lines that the '
        'code left to it).',
      ),
    );
    expect(summary(<String>[], <String>['B2']), contains('Rules checked: B2.'));
  });

  test('says when no rule applies', () {
    final Map<String, Object> request = reviewRequest(<String, Object?>{
      'provider': 'groq',
      'model': '',
      'rules': <String>[],
      'findings': <Object>[],
    }, commitId: 'abc');

    expect(request['body'], contains('no rule applies to this change'));
    expect(request['comments'], isEmpty);
  });

  test('says that the pull request is not blocked when the review fails', () {
    expect(
      unavailableText('quota used up'),
      allOf(contains('quota used up'), contains('not blocked')),
    );
  });

  test('posts the review to the pull request', () async {
    late http.Request sent;
    final GitHubReviewer reviewer = GitHubReviewer(
      repository: 'owner/app',
      token: 'token',
      httpClient: MockClient((http.Request request) async {
        sent = request;
        return http.Response('{}', 200);
      }),
    );

    await reviewer.postReview(7, reviewRequest(result, commitId: 'abc'));

    expect(
      sent.url.toString(),
      'https://api.github.com/repos/owner/app/pulls/7/reviews',
    );
    expect(sent.headers['Authorization'], 'Bearer token');
  });

  test('keeps the remarks in the text when GitHub refuses the lines', () async {
    final List<Map<String, Object?>> bodies = <Map<String, Object?>>[];
    final GitHubReviewer reviewer = GitHubReviewer(
      repository: 'owner/app',
      token: 'token',
      httpClient: MockClient((http.Request request) async {
        bodies.add(jsonDecode(request.body) as Map<String, Object?>);
        return bodies.length == 1
            ? http.Response('{"message": "Validation Failed"}', 422)
            : http.Response('{}', 200);
      }),
    );

    await reviewer.postReview(7, reviewRequest(result, commitId: 'abc'));

    expect(bodies, hasLength(2));
    expect(bodies.last['comments'], isEmpty);
    expect(bodies.last['body'], contains('`lib/a.dart:12`'));
    expect(bodies.last['body'], contains('Sort once, outside build().'));
  });

  group('a remark already written on the pull request', () {
    final Map<String, Object?> two = <String, Object?>{
      ...result,
      'findings': <Map<String, Object>>[
        ...(result['findings']! as List<Map<String, Object>>),
        <String, Object>{
          'rule': 'T3',
          'file': 'lib/a.dart',
          'line': 20,
          'message': '`f`, added by this pull request, never ran in the tests.',
          'title': 'New code that no test runs',
          'level': 'suggestion',
        },
      ],
    };

    test('is not written again on the same line', () {
      final Map<String, Object> request = reviewRequest(
        two,
        commitId: 'abc',
        written: <String>{remarkKey('lib/a.dart', 12, 'P1')},
      );

      final List<Map<String, Object>> comments =
          (request['comments']! as List<Object?>).cast<Map<String, Object>>();
      expect(comments.single['line'], 20);
      expect(
        request['body'],
        contains(
          '1 remark, on the lines below. 1 remark already written on this '
          'pull request still applies, and is not written again.',
        ),
      );
    });

    test('of another rule, or on another line, is written', () {
      final Map<String, Object> request = reviewRequest(
        two,
        commitId: 'abc',
        written: <String>{
          remarkKey('lib/a.dart', 12, 'T3'),
          remarkKey('lib/a.dart', 13, 'P1'),
          remarkKey('lib/b.dart', 12, 'P1'),
        },
      );

      expect(request['comments'], hasLength(2));
      expect(request['body'], contains('2 remarks, on the lines below.'));
    });

    test('says that nothing is new when every remark is written', () {
      final Map<String, Object> request = reviewRequest(
        two,
        commitId: 'abc',
        written: <String>{
          remarkKey('lib/a.dart', 12, 'P1'),
          remarkKey('lib/a.dart', 20, 'T3'),
        },
      );

      expect(request['comments'], isEmpty);
      expect(
        request['body'],
        contains(
          'No new remark: 2 remarks already written on this pull request '
          'still apply.',
        ),
      );
    });
  });

  test('reads the remarks of the agent still on the diff', () async {
    final List<Uri> asked = <Uri>[];
    Map<String, Object?> comment(
      String body, {
      int? line = 12,
      String side = 'RIGHT',
      int? replyTo,
    }) => <String, Object?>{
      'path': 'lib/a.dart',
      'line': line,
      'side': side,
      'in_reply_to_id': replyTo,
      'body': body,
    };
    final GitHubReviewer reviewer = GitHubReviewer(
      repository: 'owner/app',
      token: 'token',
      httpClient: MockClient((http.Request request) async {
        asked.add(request.url);
        final int page = int.parse(request.url.queryParameters['page']!);
        return http.Response(
          jsonEncode(<Map<String, Object?>>[
            if (page == 1) ...<Map<String, Object?>>[
              comment('**[P1] Expensive work in `build()`** (issue)\n\nSort.'),
              // Outdated: its line changed.
              comment('**[B2] A resource created in `build()`**', line: null),
              // A reply, a comment of a person, a line of the old version.
              comment('**[MEM1] quoted**', replyTo: 1),
              comment('Why is this a problem?'),
              comment('**[P9] t**', side: 'LEFT'),
              for (int i = 0; i < 95; i++) comment('Thanks!'),
            ] else
              comment('**[T3] New code that no test runs**', line: 20),
          ]),
          200,
        );
      }),
    );

    final Set<String> written = await reviewer.writtenRemarks(7);

    expect(written, <String>{
      remarkKey('lib/a.dart', 12, 'P1'),
      remarkKey('lib/a.dart', 20, 'T3'),
    });
    expect(asked, hasLength(2));
    expect(
      asked.first.toString(),
      'https://api.github.com/repos/owner/app/pulls/7/comments'
      '?per_page=100&page=1',
    );
  });

  test('posts a comment on the pull request', () async {
    late http.Request sent;
    final GitHubReviewer reviewer = GitHubReviewer(
      repository: 'owner/app',
      token: 'token',
      httpClient: MockClient((http.Request request) async {
        sent = request;
        return http.Response('{}', 201);
      }),
    );

    await reviewer.postComment(7, 'text');

    expect(
      sent.url.toString(),
      'https://api.github.com/repos/owner/app/issues/7/comments',
    );
    expect(jsonDecode(sent.body), <String, String>{'body': 'text'});
  });

  test('explains a request that GitHub refuses', () {
    final GitHubReviewer reviewer = GitHubReviewer(
      repository: 'owner/app',
      token: 'token',
      httpClient: MockClient(
        (http.Request request) async => http.Response('Forbidden', 403),
      ),
    );

    expect(reviewer.postComment(7, 'text'), throwsA(isA<GitHubException>()));
  });
}
