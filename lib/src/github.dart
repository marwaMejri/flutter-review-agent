import 'dart:convert';

import 'package:http/http.dart' as http;

/// Thrown when GitHub refuses a request.
class GitHubException implements Exception {
  GitHubException(this.message);

  final String message;

  @override
  String toString() => 'GitHubException: $message';
}

/// The key of a remark of [rule] on [line] of the file at [path], to find
/// it among the remarks already written on a pull request (see
/// [GitHubReviewer.writtenRemarks]).
String remarkKey(String path, int line, String rule) => '$path:$line:$rule';

/// The rule of a comment written by [remarkText]: `T3` for
/// `**[T3] New code that no test runs** (suggestion)`.
final RegExp _remarkRule = RegExp(r'^\*\*\[([^\]\s]+)\] ');

/// The text of the review for the result of the agent, as written by
/// `flutter_review --json`.
///
/// Every remark becomes a comment on its line, with its rule, its level and
/// its source, so the author can check it. A remark whose [remarkKey] is in
/// [written], already written on the pull request on the same line, is not
/// written again: each push to the pull request is reviewed again, and the
/// same remarks would pile up on the lines that did not change.
Map<String, Object> reviewRequest(
  Map<String, Object?> result, {
  required String commitId,
  Set<String> written = const <String>{},
}) {
  final List<Map<String, Object?>> findings = <Map<String, Object?>>[
    for (final Object? item
        in result['findings'] as List<Object?>? ?? <Object?>[])
      item! as Map<String, Object?>,
  ];
  final List<Map<String, Object?>> fresh = <Map<String, Object?>>[
    for (final Map<String, Object?> finding in findings)
      if (!written.contains(
        remarkKey(
          finding['file']! as String,
          finding['line']! as int,
          finding['rule']! as String,
        ),
      ))
        finding,
  ];
  return <String, Object>{
    'commit_id': commitId,
    'event': 'COMMENT',
    'body': reviewSummary(
      result,
      alreadyWritten: findings.length - fresh.length,
    ),
    'comments': <Map<String, Object>>[
      for (final Map<String, Object?> finding in fresh)
        <String, Object>{
          'path': finding['file']! as String,
          'line': finding['line']! as int,
          // RIGHT is the new version of the file: the agent only reports lines
          // that the pull request adds.
          'side': 'RIGHT',
          'body': remarkText(finding),
        },
    ],
  };
}

/// Which of the [rules] sent to the model the code of the agent also
/// checked: ` (B2 by the code of the agent; T3 by the code of the agent,
/// then the model on the lines that the code left to it)`. A rule of
/// [codeRules] that is also in [rules] had lines that the code could not
/// decide.
String _byCode(List<Object?> rules, List<Object?> codeRules) {
  final List<Object?> onlyCode = <Object?>[
    for (final Object? rule in codeRules)
      if (!rules.contains(rule)) rule,
  ];
  final List<Object?> both = <Object?>[
    for (final Object? rule in codeRules)
      if (rules.contains(rule)) rule,
  ];
  final List<String> parts = <String>[
    if (onlyCode.isNotEmpty) '${onlyCode.join(', ')} by the code of the agent',
    if (both.isNotEmpty)
      '${both.join(', ')} by the code of the agent, then the model on the '
          'lines that the code left to it',
  ];
  return parts.isEmpty ? '' : ' (${parts.join('; ')})';
}

/// The first lines of the review: the model and what was checked.
/// [alreadyWritten] of the remarks of [result] are already on the pull
/// request, and are not written again.
String reviewSummary(Map<String, Object?> result, {int alreadyWritten = 0}) {
  final List<Object?> findings =
      result['findings'] as List<Object?>? ?? <Object?>[];
  final List<Object?> rules = result['rules'] as List<Object?>? ?? <Object?>[];
  final List<Object?> codeRules =
      result['codeRules'] as List<Object?>? ?? <Object?>[];
  final StringBuffer text = StringBuffer('**Flutter review**');
  if (rules.isEmpty && codeRules.isEmpty) {
    text.write(': no rule applies to this change, so no model was called.');
    return text.toString();
  }
  final String model = result['model'] as String? ?? '';
  final String provider = result['provider'] as String? ?? '';
  final Object? seconds = result['seconds'];
  text
    ..write(
      rules.isEmpty
          ? ' by the code of the agent, with no model'
          : ' by `$model` ($provider)',
    )
    ..write(seconds is num ? ' in ${seconds.toStringAsFixed(0)} s' : '')
    ..writeln('.')
    ..writeln()
    ..writeln(
      'Rules checked: ${<Object?>{...rules, ...codeRules}.join(', ')}'
      '${rules.isEmpty ? '' : _byCode(rules, codeRules)}.',
    )
    ..write(_remarks(findings.length - alreadyWritten, alreadyWritten));
  if (result['note'] case final String note) {
    text
      ..writeln()
      ..writeln()
      ..write(note);
  }
  if (result['measured'] == false && rules.isNotEmpty) {
    text
      ..writeln()
      ..writeln()
      ..write(
        'This model was not measured by the evaluation of the agent yet.',
      );
  }
  text
    ..writeln()
    ..writeln()
    ..write(
      'The remarks never block the pull request. Each one cites the rule and '
      'its source.',
    );
  return text.toString();
}

/// How many remarks the review writes, and how many it does not write again.
String _remarks(int fresh, int already) {
  String count(int n) => '$n remark${n == 1 ? '' : 's'}';
  final String still =
      '${count(already)} already written on this pull request still '
      '${already == 1 ? 'applies' : 'apply'}';
  if (fresh == 0) {
    return already == 0 ? 'No remark.' : 'No new remark: $still.';
  }
  return '${count(fresh)}, on the lines below.'
      '${already == 0 ? '' : ' $still, and ${already == 1 ? 'is' : 'are'} '
                'not written again.'}';
}

/// One remark, as a comment on its line.
String remarkText(Map<String, Object?> finding) {
  final String rule = finding['rule']! as String;
  final String title = finding['title'] as String? ?? '';
  final String? level = finding['level'] as String?;
  final String? source = finding['source'] as String?;
  final String? convention = finding['convention'] as String?;
  return <String>[
    '**[$rule] $title**${level == null ? '' : ' ($level)'}',
    finding['message']! as String,
    if (convention != null && convention.isNotEmpty) 'Convention: $convention',
    if (source != null) 'Source: $source',
  ].join('\n\n');
}

/// The comment written when the agent could not review the pull request.
String unavailableText(String reason) =>
    '**Flutter review unavailable**: $reason\n\n'
    'The pull request is not blocked. Push again to try another review.';

/// Writes the review on a pull request with the GitHub REST API.
class GitHubReviewer {
  GitHubReviewer({
    required this.repository,
    required this.token,
    this.apiUrl = 'https://api.github.com',
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  /// `owner/name`, as in `GITHUB_REPOSITORY`.
  final String repository;
  final String token;

  /// As in `GITHUB_API_URL`, which differs on GitHub Enterprise Server.
  final String apiUrl;

  final http.Client _http;

  Map<String, String> get _headers => <String, String>{
    'Authorization': 'Bearer $token',
    'Accept': 'application/vnd.github+json',
    'Content-Type': 'application/json',
  };

  /// Posts [request] as a review of pull request [number].
  ///
  /// When GitHub refuses the comments on lines (HTTP 422, for example a line
  /// that it does not see in the diff), the review is posted again with the
  /// remarks in its text, so they are never lost.
  Future<void> postReview(int number, Map<String, Object> request) async {
    final Uri uri = Uri.parse(
      '$apiUrl/repos/$repository/pulls/$number/reviews',
    );
    http.Response response = await _http.post(
      uri,
      headers: _headers,
      body: jsonEncode(request),
    );
    final List<Map<String, Object?>> comments =
        (request['comments']! as List<Object?>).cast<Map<String, Object?>>();
    if (response.statusCode == 422 && comments.isNotEmpty) {
      response = await _http.post(
        uri,
        headers: _headers,
        body: jsonEncode(<String, Object>{
          ...request,
          'comments': <Object>[],
          'body': <String>[
            request['body']! as String,
            for (final Map<String, Object?> item in comments)
              '`${item['path']}:${item['line']}`\n\n${item['body']}',
          ].join('\n\n---\n\n'),
        }),
      );
    }
    _check(response, 'post the review');
  }

  /// The remarks of the agent already written on pull request [number] and
  /// still on its diff, as [remarkKey]s.
  ///
  /// A comment that GitHub marks as outdated, because its line changed, has
  /// no line and does not count: the remark is written again on the new
  /// code. Replies and comments of people do not count either.
  Future<Set<String>> writtenRemarks(int number) async {
    final Set<String> keys = <String>{};
    // 100 comments a page, the most that GitHub gives; 30 pages at most.
    for (int page = 1; page <= 30; page++) {
      final http.Response response = await _http.get(
        Uri.parse(
          '$apiUrl/repos/$repository/pulls/$number/comments'
          '?per_page=100&page=$page',
        ),
        headers: _headers,
      );
      _check(response, 'read the comments of the pull request');
      final Object? comments = jsonDecode(response.body);
      if (comments is! List<Object?>) {
        break;
      }
      for (final Object? comment in comments) {
        if (comment
            case <String, Object?>{
              'path': final String path,
              'line': final int line,
              'body': final String body,
            }
            when comment['side'] != 'LEFT' &&
                comment['in_reply_to_id'] == null) {
          if (_remarkRule.firstMatch(body)?.group(1) case final String rule) {
            keys.add(remarkKey(path, line, rule));
          }
        }
      }
      if (comments.length < 100) {
        break;
      }
    }
    return keys;
  }

  /// Posts [text] as a comment on pull request [number].
  Future<void> postComment(int number, String text) async {
    final http.Response response = await _http.post(
      Uri.parse('$apiUrl/repos/$repository/issues/$number/comments'),
      headers: _headers,
      body: jsonEncode(<String, String>{'body': text}),
    );
    _check(response, 'post the comment');
  }

  void _check(http.Response response, String action) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw GitHubException(
        'Cannot $action: HTTP ${response.statusCode} ${response.body}',
      );
    }
  }

  void close() => _http.close();
}
