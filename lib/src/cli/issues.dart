// Pure Dart (no Flutter): Markdown issue files for failed cases, one per case
// in `<RESULTS_DIR>/issues/<run>/<CASE-ID>.md`, ready to paste into Jira or GitHub.
import 'dart:convert';
import 'dart:io';

import 'conf.dart';
import 'test_cases.dart';

/// The first line of every issue file.
const issuePrivacyLine = 'Made-up test data only. Check screenshots for personal data before sharing.';

/// Settings from `ai-testing.conf`:
/// - `ISSUE_REPORTS=on|off` (default on)
/// - `ISSUE_ON=fail,blocked` (results that get an issue file)
/// - `ISSUE_TEMPLATE=<path>` (Markdown with `{{placeholders}}`, see [issuePlaceholders])
/// - `ISSUE_REDACT=<text>,<text>` (extra literal text to hide, e.g. the test account)
class IssueSettings {
  IssueSettings({required this.enabled, required this.on, this.template = '', this.redact = const []});

  factory IssueSettings.fromConf(AiTestingConf conf) {
    final on = {
      for (final w in conf.get('ISSUE_ON', 'fail,blocked').split(RegExp(r'[,\s]+')))
        if (TestResult.results.contains(w.trim().toLowerCase()) && w.trim().toLowerCase() != 'pass')
          w.trim().toLowerCase(),
    };
    return IssueSettings(
      enabled: conf.get('ISSUE_REPORTS', 'on').toLowerCase() != 'off',
      on: on.isEmpty ? {'fail', 'blocked'} : on,
      template: conf.get('ISSUE_TEMPLATE'),
      redact: [
        for (final w in conf.get('ISSUE_REDACT').split(','))
          if (w.trim().length >= 3) w.trim(),
      ],
    );
  }

  final bool enabled;
  final Set<String> on;
  final String template;
  final List<String> redact;

  /// Whether a result of this kind gets an issue file.
  bool applies(String result) => enabled && on.contains(result);
}

/// Placeholders a template may use, as `{{name}}`. Unknown names stay as written.
const issuePlaceholders = <String, String>{
  'privacy': 'the "Made-up test data only" line (always the first line of the file)',
  'title': 'issue title: [CASE-ID] case title: short actual result',
  'case_id': 'test case id',
  'case_title': 'test case title',
  'case_file': 'test case file, e.g. test_cases/login.md',
  'case_link': 'Markdown link to the test case file',
  'severity': 'critical, major, minor, trivial or unset',
  'result': 'fail or blocked',
  'run_id': 'run id',
  'date_time': 'when the case was run (local time)',
  'app_id': 'app id from ai-testing.conf',
  'app_version': 'version from pubspec.yaml',
  'device': 'device name, platform and OS',
  'target': 'Dart entrypoint (TARGET)',
  'environment': 'the Environment section as a bullet list',
  'preconditions': 'preconditions of the case',
  'steps': 'numbered steps to reproduce, failed step marked',
  'failed_step': 'number and text of the failed step',
  'expected': 'expected result',
  'actual': 'actual result',
  'where_am_i': 'last where_am_i answer as a JSON block',
  'notes': 'notes the agent saved',
  'screenshots': 'embedded screenshots, or why there are none',
  'report_link': 'link to the HTML report of the run',
};

/// What an issue file is made from.
class IssueInput {
  IssueInput({
    required this.run,
    required this.result,
    required this.settings,
    this.testCase,
    this.appVersion = '',
    this.device = '',
    this.whereAmI,
    this.whereNote = '',
    this.screenshotNote = '',
  });

  final TestRun run;
  final TestResult result;
  final TestCase? testCase;
  final IssueSettings settings;
  final String appVersion;

  /// Device name, platform and OS, as far as known.
  final String device;

  /// The where_am_i answer at the time of failure (JSON text), if it could be read.
  final String? whereAmI;

  /// Why [whereAmI] is missing.
  final String whereNote;

  /// Why there is no screenshot (turned off, blocked screen, capture failed).
  final String screenshotNote;
}

final _email = RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+');
final _jwt = RegExp(r'eyJ[\w-]{6,}\.[\w-]{6,}\.[\w-]*');
final _uuid = RegExp(r'\b[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}\b');
final _secretPair = RegExp(
  r'''\b(password|passwd|pwd|passcode|secret|token|api[_-]?key|otp|pin|authorization)\b(\s*[:=]\s*)("[^"]*"|'[^']*'|`[^`]*`|\S+)''',
  caseSensitive: false,
);
final _bearer = RegExp(r'\bbearer\s+\S{8,}', caseSensitive: false);
final _longToken = RegExp(r'\b[A-Za-z0-9_-]{32,}\b');
final _phone = RegExp(r'(?<![\w-])\+?\d(?:[\s().-]?\d){9,}(?![\w-])');

/// Hides what must not reach an issue file: emails, tokens, `password: value`
/// pairs, phone-like numbers, UUIDs and the literals in `ISSUE_REDACT`. The
/// report itself shows agent text as written, so this is stricter on purpose.
String redactText(String text, [List<String> literals = const []]) {
  var s = text;
  for (final l in literals) {
    s = s.replaceAll(RegExp(RegExp.escape(l), caseSensitive: false), '[redacted]');
  }
  s = s
      .replaceAll(_jwt, '[token]')
      .replaceAll(_bearer, 'bearer [token]')
      .replaceAllMapped(_secretPair, (m) => '${m[1]}${m[2]}[redacted]')
      .replaceAll(_email, '[email]')
      .replaceAll(_uuid, '[id]')
      .replaceAllMapped(_longToken, (m) => _looksRandom(m[0]!) ? '[token]' : m[0]!)
      .replaceAllMapped(_phone, (m) => RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(m[0]!) ? m[0]! : '[number]');
  return s;
}

/// Random-looking: upper and lower case letters and a digit (test keys are lower case).
bool _looksRandom(String s) =>
    RegExp('[A-Z]').hasMatch(s) && RegExp('[a-z]').hasMatch(s) && RegExp('[0-9]').hasMatch(s);

String _oneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

String _clip(String s, int max) => s.length <= max ? s : '${s.substring(0, max - 1).trimRight()}…';

/// `critical`, `major`, `minor`, `trivial`, or `unset`. The agent's value wins;
/// otherwise the case's `**Priority:**` (critical, high or major, medium or
/// minor, low or trivial).
String issueSeverity(TestResult r, TestCase? c) {
  if (r.severity.isNotEmpty) return r.severity;
  const aliases = {
    'critical': 'critical',
    'blocker': 'critical',
    'high': 'major',
    'major': 'major',
    'medium': 'minor',
    'minor': 'minor',
    'low': 'trivial',
    'trivial': 'trivial',
  };
  final p = (c?.priority ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z]'), ' ').trim().split(' ').first;
  return aliases[p] ?? 'unset';
}

/// The step that failed (1-based): the agent's `failed_step`, else the first
/// reported step that is `fail` (or `blocked`), else null.
int? failedStepNumber(TestResult r) {
  if (r.failedStep != null) return r.failedStep;
  final i = r.steps.indexWhere((s) => s.result == 'fail');
  if (i >= 0) return i + 1;
  final b = r.steps.indexWhere((s) => s.result == 'blocked');
  return b >= 0 ? b + 1 : null;
}

String _stepText(IssueInput i, int n) {
  final listed = i.testCase?.stepList ?? const <String>[];
  if (n >= 1 && n <= listed.length) return listed[n - 1];
  if (n >= 1 && n <= i.result.steps.length) return i.result.steps[n - 1].step;
  return '';
}

String _actual(IssueInput i) {
  final r = i.result;
  if (r.actual.isNotEmpty) return r.actual;
  final n = failedStepNumber(r);
  if (n != null && n <= r.steps.length && r.steps[n - 1].note.isNotEmpty) return r.steps[n - 1].note;
  if (r.notes.isNotEmpty) return r.notes;
  return r.result == 'blocked' ? 'The case could not be finished. No detail was reported.' : 'No detail was reported.';
}

/// `[TC-ID] case title: short actual result`, or the agent's `issue_title`.
String issueTitle(IssueInput i, {List<String> literals = const []}) {
  final r = i.result;
  final head = '[${r.id}]';
  if (r.issueTitle.isNotEmpty) {
    final t = redactText(r.issueTitle, literals);
    return t.startsWith(head) ? t : '$head $t';
  }
  final title = r.title.isEmpty ? (i.testCase?.title ?? '') : r.title;
  final first = _actual(i).split(RegExp(r'(?<=[.!?])\s|\n')).first;
  final short = _clip(_oneLine(redactText(first, literals)).replaceFirst(RegExp(r'[.\s]+$'), ''), 90);
  return _clip('$head ${title.isEmpty ? '' : '$title: '}$short', 200);
}

/// File name of the issue for [caseId].
String issueFileName(String caseId) => '${caseId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.md';

/// Path of the issue file for [caseId], relative to the results folder.
String issueRelativePath(TestRun run, String caseId) => 'issues/${run.id}/${issueFileName(caseId)}';

/// The Markdown for one issue. Free text is redacted (see [redactText]).
String renderIssue(IssueInput i) {
  final r = i.result;
  final lits = i.settings.redact;
  String red(String s) => redactText(s, lits);
  String block(String s) => red(s).trim();

  final resultsDepth = i.run.conf.get('RESULTS_DIR', 'test_results').split('/').where((s) => s.isNotEmpty).length;
  final toApp = '../' * (resultsDepth + 2);
  final reportLink = '../../${i.run.id}.html';
  final c = i.testCase;
  final caseFile = c?.file ?? '';
  final caseLink = caseFile.isEmpty ? r.id : '[${r.id}]($toApp$caseFile) (`$caseFile`)';
  final severity = issueSeverity(r, c);
  final title = issueTitle(i, literals: lits);
  final when = r.time.toLocal().toString().substring(0, 19);
  final device = i.device.isEmpty ? (r.device.isEmpty ? 'unknown' : r.device) : i.device;
  final appId = i.run.conf.appId;
  final version = i.appVersion;
  final failed = failedStepNumber(r);

  final env = [
    '- App: ${appId.isEmpty ? 'unknown' : '`$appId`'}${version.isEmpty ? '' : ', version $version'}',
    '- Device: $device',
    '- Entrypoint: `${i.run.conf.target}`',
    '- Run: `${i.run.id}`',
    '- Date and time: $when',
  ].join('\n');

  // Steps: the case's own steps, each marked with what the agent reported.
  final listed = c?.stepList ?? const <String>[];
  final count = listed.length > r.steps.length ? listed.length : r.steps.length;
  final steps = StringBuffer();
  for (var n = 1; n <= count; n++) {
    final text = block(_stepText(i, n).isEmpty ? '(step not described)' : _stepText(i, n));
    final reported = n <= r.steps.length ? r.steps[n - 1] : null;
    final isFailed = failed == n;
    final note = reported == null || reported.note.isEmpty ? '' : ': ${_oneLine(red(reported.note))}';
    if (isFailed) {
      steps.writeln('$n. **$text** <- ${r.result == 'blocked' ? 'BLOCKED' : 'FAILED'} HERE$note');
    } else if (reported != null && reported.result != 'pass') {
      steps.writeln('$n. $text (${reported.result})$note');
    } else {
      steps.writeln('$n. $text${reported == null ? '' : note}');
    }
  }
  final stepsText = steps.isEmpty ? 'No steps were reported.' : steps.toString().trimRight();
  final failedText = failed == null ? 'not reported' : '$failed. ${block(_stepText(i, failed))}'.trimRight();

  final expected = block(r.expectedOverride.isNotEmpty ? r.expectedOverride : (c?.expected ?? ''));
  final preconditions = block(c?.preconditions ?? '');
  final actual = block(_actual(i));
  final notes = block(r.notes);

  final where = i.whereAmI == null
      ? 'Not available${i.whereNote.isEmpty ? '' : ': ${_oneLine(i.whereNote)}'}.'
      : '```json\n${red(_pretty(i.whereAmI!))}\n```';

  String shots;
  if (r.screenshots.isEmpty) {
    shots = i.screenshotNote.isEmpty ? 'No screenshot was saved.' : 'No screenshot: ${_oneLine(i.screenshotNote)}';
  } else {
    shots = [
      for (final s in r.screenshots)
        '![${(s.label.isEmpty ? s.path.split('/').last : s.label).replaceAll(RegExp(r'[\[\]\n]'), ' ')}]'
            '(../../${s.path.split('/').map(Uri.encodeComponent).join('/')})',
    ].join('\n\n');
  }

  final values = <String, String>{
    'privacy': issuePrivacyLine,
    'title': title,
    'case_id': r.id,
    'case_title': r.title,
    'case_file': caseFile,
    'case_link': caseLink,
    'severity': severity,
    'result': r.result,
    'run_id': i.run.id,
    'date_time': when,
    'app_id': appId,
    'app_version': version,
    'device': device,
    'target': i.run.conf.target,
    'environment': env,
    'preconditions': preconditions.isEmpty ? 'None stated.' : preconditions,
    'steps': stepsText,
    'failed_step': failedText,
    'expected': expected.isEmpty ? 'Not stated in the test case.' : expected,
    'actual': actual,
    'where_am_i': where,
    'notes': notes.isEmpty ? 'None.' : notes,
    'screenshots': shots,
    'report_link': '[HTML report]($reportLink)',
  };

  final custom = _readTemplate(i.run.conf, i.settings.template);
  var out = custom ?? _defaultTemplate;
  out = out.replaceAllMapped(RegExp(r'\{\{\s*([a-z_]+)\s*\}\}'), (m) => values[m[1]] ?? m[0]!);
  if (!out.trimLeft().startsWith(issuePrivacyLine)) out = '$issuePrivacyLine\n\n${out.trimLeft()}';
  return '${out.trimRight()}\n';
}

String _pretty(String json) {
  try {
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(json));
  } catch (_) {
    return json;
  }
}

String? _readTemplate(AiTestingConf conf, String path) {
  if (path.isEmpty) return null;
  final file = File(path.startsWith('/') ? path : '${conf.appDir.path}/$path');
  return file.existsSync() ? file.readAsStringSync() : null;
}

const _defaultTemplate = '''
{{privacy}}

# {{title}}

| | |
|---|---|
| Severity | {{severity}} |
| Result | {{result}} |
| Test case | {{case_link}} |
| Report | {{report_link}} |

## Environment

{{environment}}

## Preconditions

{{preconditions}}

## Steps to reproduce

{{steps}}

## Expected result

{{expected}}

## Actual result

{{actual}}

## Last app state (where_am_i)

{{where_am_i}}

## Notes

{{notes}}

## Screenshots

{{screenshots}}
''';

/// Writes the issue file for [i] and returns its path relative to the results folder.
String writeIssue(IssueInput i) {
  final dir = i.run.issuesDir..createSync(recursive: true);
  File('${dir.path}/${issueFileName(i.result.id)}').writeAsStringSync(renderIssue(i));
  return issueRelativePath(i.run, i.result.id);
}

/// Removes the issue file of [caseId] in [run] (a later result no longer needs one).
/// Returns whether a file was removed.
bool removeIssue(TestRun run, String caseId) {
  final file = File('${run.issuesDir.path}/${issueFileName(caseId)}');
  final had = file.existsSync();
  if (had) file.deleteSync();
  if (run.issuesDir.existsSync() && run.issuesDir.listSync().isEmpty) run.issuesDir.deleteSync();
  return had;
}

/// The issue files of [run]: id, result, severity, title and the path from the app folder.
List<Map<String, Object?>> listIssueFiles(TestRun run) {
  final out = <Map<String, Object?>>[];
  for (final r in run.withIssues) {
    final file = File('${TestRun.dirOf(run.conf).path}/${r.issue}');
    if (!file.existsSync()) continue;
    final heading = file.readAsLinesSync().where((l) => l.startsWith('# ')).firstOrNull;
    out.add({
      'id': r.id,
      'result': r.result,
      'severity': r.severity.isEmpty ? 'unset' : r.severity,
      'title': heading == null ? '[${r.id}] ${r.title}' : heading.substring(2).trim(),
      'path': run.relative(file),
    });
  }
  return out;
}
