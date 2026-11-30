// Pure Dart (no Flutter): the app's test cases (Markdown files) and the
// results of running them (JSON per run, plus an HTML report).
import 'dart:convert';
import 'dart:io';

import 'conf.dart';
import 'security.dart';

/// One test case from `test_cases/<area>.md`.
class TestCase {
  TestCase({
    required this.id,
    this.title = '',
    this.area = '',
    this.preconditions = '',
    this.steps = '',
    this.expected = '',
    this.notes = '',
    this.file = '',
    this.priority = '',
  });

  /// [priority] is the optional `**Priority:**` line of the case.
  final String id, title, area, preconditions, steps, expected, notes, file, priority;

  /// The numbered steps, one string each.
  List<String> get stepList => [
    for (final m in RegExp(r'^\s*\d+[.)]\s+(.*)$', multiLine: true).allMatches(steps)) m.group(1)!.trim(),
  ];

  Map<String, String> summary() => {'id': id, 'title': title, 'area': area};

  Map<String, Object?> toJson() => {
    ...summary(),
    'preconditions': preconditions,
    'steps': steps,
    'expected': expected,
    if (notes.isNotEmpty) 'notes': notes,
    if (priority.isNotEmpty) 'priority': priority,
    'file': file,
  };
}

class CaseError implements Exception {
  CaseError(this.message);
  final String message;
  @override
  String toString() => message;
}

final _caseHeading = RegExp(r'^##\s+((?:TC|tc)-[A-Za-z0-9_-]+)\s*[:\-–]\s*(.*)$', multiLine: true);

/// Cases in one Markdown file: one `## TC-<AREA>-<NNN>: Title` section each,
/// with `**Preconditions:**`, `**Steps**` and `**Expected**` parts. Text
/// before the first case is ignored.
List<TestCase> parseMarkdownCases(String text, {String area = '', String file = ''}) {
  final heads = _caseHeading.allMatches(text).toList();
  return [
    for (var i = 0; i < heads.length; i++)
      _caseFrom(
        heads[i].group(1)!,
        heads[i].group(2)!.trim(),
        text.substring(heads[i].end, i + 1 < heads.length ? heads[i + 1].start : text.length),
        area,
        file,
      ),
  ];
}

TestCase _caseFrom(String id, String title, String body, String area, String file) {
  final label = RegExp(r'^\*\*([A-Za-z ]+?):?\*\*:?[ \t]*', multiLine: true);
  final parts = <String, String>{};
  final marks = label.allMatches(body).toList();
  for (var i = 0; i < marks.length; i++) {
    final end = i + 1 < marks.length ? marks[i + 1].start : body.length;
    parts[marks[i].group(1)!.toLowerCase().trim()] = body.substring(marks[i].end, end);
  }
  String clean(String? s) =>
      (s ?? '').replaceAll(RegExp(r'^\s*---\s*$', multiLine: true), '').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  var expected = clean(parts['expected']);
  // A "> note" after Expected is a note, not an expected result.
  var notes = '';
  final noteAt = RegExp(r'^>\s?', multiLine: true).firstMatch(expected);
  if (noteAt != null) {
    notes = expected.substring(noteAt.start).replaceAll(RegExp(r'^>\s?', multiLine: true), '').trim();
    expected = expected.substring(0, noteAt.start).trim();
  }
  return TestCase(
    id: id.toUpperCase(),
    title: title,
    area: area,
    preconditions: clean(parts['preconditions'] ?? parts['precondition']),
    steps: clean(parts['steps']),
    expected: expected,
    notes: notes,
    file: file,
    priority: clean(parts['priority']).split('\n').first.trim(),
  );
}

/// The app's cases: every `*.md` in TEST_CASES_DIR (default `test_cases/`)
/// except README.md.
List<TestCase> loadCases(AiTestingConf conf) {
  final dirName = conf.get('TEST_CASES_DIR', 'test_cases');
  final dir = Directory('${conf.appDir.path}/$dirName');
  if (!dir.existsSync()) return const [];
  final files =
      dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.md') && !f.path.toLowerCase().endsWith('readme.md'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final f in files)
      ...parseMarkdownCases(
        f.readAsStringSync(),
        area: f.uri.pathSegments.last.replaceAll('.md', ''),
        file: '$dirName/${f.uri.pathSegments.last}',
      ),
  ];
}

TestCase findCase(AiTestingConf conf, String id) {
  final want = id.trim().toUpperCase();
  for (final c in loadCases(conf)) {
    if (c.id == want) return c;
  }
  throw CaseError('no test case $want in ${conf.get('TEST_CASES_DIR', 'test_cases')}/');
}

/// The outcome of one step, as the agent reports it.
class StepResult {
  StepResult(this.step, this.result, [this.note = '']);

  factory StepResult.fromJson(Map<String, Object?> j) =>
      StepResult(_short('${j['step'] ?? ''}', 300), _result('${j['result'] ?? ''}'), _short('${j['note'] ?? ''}', 300));

  final String step, result, note;

  Map<String, String> toJson() => {'step': step, 'result': result, if (note.isNotEmpty) 'note': note};
}

/// A screenshot saved for a case: [path] is relative to the results folder.
class Screenshot {
  Screenshot(this.path, [this.label = '']);

  factory Screenshot.fromJson(Map<String, Object?> j) => Screenshot('${j['path']}', '${j['label'] ?? ''}');

  final String path, label;

  Map<String, String> toJson() => {'path': path, if (label.isNotEmpty) 'label': label};
}

/// The outcome of running one case.
class TestResult {
  TestResult({
    required this.id,
    required this.result,
    this.title = '',
    this.area = '',
    this.device = '',
    this.notes = '',
    this.steps = const [],
    this.screenshots = const [],
    this.actual = '',
    this.expectedOverride = '',
    this.severity = '',
    this.failedStep,
    this.issueTitle = '',
    this.issue = '',
    DateTime? time,
  }) : time = time ?? DateTime.now();

  factory TestResult.fromJson(Map<String, Object?> j) => TestResult(
    id: '${j['id']}',
    result: '${j['result']}',
    title: '${j['title'] ?? ''}',
    area: '${j['area'] ?? ''}',
    device: '${j['device'] ?? ''}',
    notes: '${j['notes'] ?? ''}',
    steps: [
      for (final s in (j['steps'] as List? ?? const []))
        if (s is Map) StepResult.fromJson(s.cast<String, Object?>()),
    ],
    screenshots: [
      for (final s in (j['screenshots'] as List? ?? const []))
        if (s is Map) Screenshot.fromJson(s.cast<String, Object?>()),
    ],
    actual: '${j['actual'] ?? ''}',
    expectedOverride: '${j['expectedOverride'] ?? ''}',
    severity: '${j['severity'] ?? ''}',
    failedStep: j['failedStep'] is int ? j['failedStep'] as int : null,
    issueTitle: '${j['issueTitle'] ?? ''}',
    issue: '${j['issue'] ?? ''}',
    time: DateTime.tryParse('${j['time']}'),
  );

  static const results = ['pass', 'fail', 'blocked', 'skipped'];
  static const severities = ['critical', 'major', 'minor', 'trivial'];

  final String id, result, title, area, device, notes;
  final List<StepResult> steps;

  /// What the agent saw instead of the expected result, for the issue file.
  final String actual, expectedOverride, severity, issueTitle;

  /// The step (1-based) that failed, as the agent reports it.
  final int? failedStep;
  final DateTime time;

  /// Set when the result is saved, so not final.
  List<Screenshot> screenshots;

  /// The issue file, relative to the results folder (`issues/<run>/<ID>.md`);
  /// empty when none was written.
  String issue;

  Map<String, Object?> toJson() => {
    'id': id,
    'result': result,
    'title': title,
    'area': area,
    'device': device,
    'notes': notes,
    'steps': [for (final s in steps) s.toJson()],
    if (screenshots.isNotEmpty) 'screenshots': [for (final s in screenshots) s.toJson()],
    if (actual.isNotEmpty) 'actual': actual,
    if (expectedOverride.isNotEmpty) 'expectedOverride': expectedOverride,
    if (severity.isNotEmpty) 'severity': severity,
    if (failedStep != null) 'failedStep': failedStep,
    if (issueTitle.isNotEmpty) 'issueTitle': issueTitle,
    if (issue.isNotEmpty) 'issue': issue,
    'time': time.toIso8601String(),
  };
}

String _short(String s, int max) => s.length <= max ? s : '${s.substring(0, max)}…';

String _result(String r) {
  final v = r.trim().toLowerCase();
  if (!TestResult.results.contains(v)) throw CaseError('result must be one of ${TestResult.results.join(', ')}');
  return v;
}

/// Builds a [TestResult] from tool arguments, checking them.
TestResult resultFromArgs(
  TestCase c,
  Map<String, Object?> args, {
  String device = '',
  List<Screenshot> screenshots = const [],
}) => TestResult(
  id: c.id,
  title: c.title,
  area: c.area,
  result: _result('${args['result'] ?? ''}'),
  device: _short('${args['device'] ?? device}', 120),
  notes: _short('${args['notes'] ?? ''}', 1000),
  steps: [
    for (final s in (args['steps'] as List? ?? const []))
      if (s is Map) StepResult.fromJson(s.cast<String, Object?>()),
  ],
  screenshots: screenshots,
  actual: _short('${args['actual'] ?? ''}'.trim(), 1000),
  expectedOverride: _short('${args['expected_override'] ?? ''}'.trim(), 1000),
  severity: _severity('${args['severity'] ?? ''}'),
  failedStep: _failedStep(args['failed_step']),
  issueTitle: _short('${args['issue_title'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim(), 200),
);

String _severity(String s) {
  final v = s.trim().toLowerCase();
  if (v.isEmpty) return '';
  if (!TestResult.severities.contains(v))
    throw CaseError('severity must be one of ${TestResult.severities.join(', ')}');
  return v;
}

int? _failedStep(Object? v) {
  if (v == null) return null;
  final n = v is num ? v.toInt() : int.tryParse('$v'.trim());
  if (n == null || n < 1) throw CaseError('failed_step must be a step number, 1 or more');
  return n;
}

/// One test run: results saved to `<RESULTS_DIR>/runs/<id>.json`, and an
/// HTML report written next to it as `<id>.html` and `latest.html`.
/// RESULTS_DIR defaults to `test_results/`.
class TestRun {
  TestRun(this.conf, this.id, [List<TestResult>? results, List<Finding>? security])
    : results = results ?? [],
      security = security ?? [];

  /// A new run named by the current time, `2026-11-30_14-05-09`.
  factory TestRun.start(AiTestingConf conf, {DateTime? now}) {
    final t = (now ?? DateTime.now()).toIso8601String().substring(0, 19).replaceAll(':', '-').replaceAll('T', '_');
    return TestRun(conf, t);
  }

  /// The run saved as [id], or the newest one when [id] is null.
  static TestRun? load(AiTestingConf conf, [String? id]) {
    final runs = Directory('${dirOf(conf).path}/runs');
    if (!runs.existsSync()) return null;
    final files = runs.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final file = id == null
        ? (files.isEmpty ? null : files.last)
        : files.where((f) => f.uri.pathSegments.last == '$id.json').firstOrNull;
    if (file == null) return null;
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    return TestRun(
      conf,
      '${json['id']}',
      [
        for (final r in (json['results'] as List? ?? const []))
          if (r is Map) TestResult.fromJson(r.cast<String, Object?>()),
      ],
      [
        for (final f in (json['security'] as List? ?? const []))
          if (f is Map) Finding.fromJson(f.cast<String, Object?>()),
      ],
    );
  }

  static Directory dirOf(AiTestingConf conf) =>
      Directory('${conf.appDir.path}/${conf.get('RESULTS_DIR', 'test_results')}');

  final AiTestingConf conf;
  final String id;
  final List<TestResult> results;

  /// Security findings. Running a check again replaces that check's findings
  /// (for screen protection: that page's).
  final List<Finding> security;

  void addSecurity(String check, List<Finding> findings, {String scope = ''}) {
    security.removeWhere((f) => f.check == check && (scope.isEmpty || f.file == scope));
    security.addAll(findings);
    save();
  }

  File get jsonFile => File('${dirOf(conf).path}/runs/$id.json');
  File get htmlFile => File('${dirOf(conf).path}/$id.html');
  File get latestFile => File('${dirOf(conf).path}/latest.html');

  /// This run's screenshots: `<RESULTS_DIR>/screenshots/<run id>/`.
  Directory get screenshotsDir => Directory('${dirOf(conf).path}/screenshots/$id');

  /// This run's issue files: `<RESULTS_DIR>/issues/<run id>/`.
  Directory get issuesDir => Directory('${dirOf(conf).path}/issues/$id');

  /// The cases of this run that have an issue file.
  List<TestResult> get withIssues => [
    for (final r in current)
      if (r.issue.isNotEmpty) r,
  ];

  /// Screenshots taken for a case that has no saved result yet.
  final Map<String, List<Screenshot>> _pending = {};

  /// The screenshots folder for a result value (`pass` is `passed`, ...).
  /// Shots taken before the result is known wait in [pendingFolder].
  static const resultFolders = {'pass': 'passed', 'fail': 'failed', 'blocked': 'blocked', 'skipped': 'skipped'};
  static const pendingFolder = 'pending';

  static final _shotName = RegExp(r'^[A-Za-z0-9_-]+\.png$');

  bool _taken(String name) {
    final root = screenshotsDir.path;
    return File('$root/$name').existsSync() ||
        File('$root/$pendingFolder/$name').existsSync() ||
        resultFolders.values.any((f) => File('$root/$f/$name').existsSync());
  }

  /// Saves one PNG for case [caseId] in `pending/` and keeps it for that
  /// case's next result. File names are unique across all of the run's folders.
  Screenshot addScreenshot(String caseId, List<int> png, {String label = ''}) {
    final dir = Directory('${screenshotsDir.path}/$pendingFolder')..createSync(recursive: true);
    final safe = caseId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    var n = 1;
    String name() => '$safe-${n.toString().padLeft(2, '0')}.png';
    while (_taken(name())) {
      n++;
    }
    File('${dir.path}/${name()}').writeAsBytesSync(png);
    final shot = Screenshot('screenshots/$id/$pendingFolder/${name()}', _short(label, 120));
    (_pending[caseId] ??= []).add(shot);
    return shot;
  }

  /// The screenshots waiting for [caseId], removed from the queue.
  List<Screenshot> takeScreenshots(String caseId) => _pending.remove(caseId) ?? const [];

  /// Moves [s] into `screenshots/<run>/[folder]/`, keeping the file name, and
  /// returns it with the new path. Only files of this run's screenshots folder
  /// (flat, `pending/` or a result folder) are touched, and a missing file
  /// leaves the path as it is.
  Screenshot _moveShot(Screenshot s, String folder) {
    final parts = s.path.split('/');
    if (parts.length < 3 || parts.length > 4 || parts[0] != 'screenshots' || parts[1] != id) return s;
    final name = parts.last;
    if (!_shotName.hasMatch(name)) return s;
    if (parts.length == 4 && parts[2] != pendingFolder && !resultFolders.values.contains(parts[2])) return s;
    final root = screenshotsDir.path;
    final from = File(parts.length == 4 ? '$root/${parts[2]}/$name' : '$root/$name');
    final to = File('$root/$folder/$name');
    final moved = Screenshot('screenshots/$id/$folder/$name', s.label);
    if (from.path == to.path) return s;
    try {
      if (to.existsSync()) return from.existsSync() ? s : moved;
      if (!from.existsSync()) return s;
      to.parent.createSync(recursive: true);
      from.renameSync(to.path);
      return moved;
    } on FileSystemException {
      return s;
    }
  }

  /// Puts the screenshots of [r] in the folder of its result, and moves the
  /// shots of earlier results of the same case there too (the latest result
  /// wins). Safe to call again.
  void placeScreenshots(TestResult r) {
    final folder = resultFolders[r.result];
    if (folder == null) return;
    r.screenshots = [for (final s in r.screenshots) _moveShot(s, folder)];
    for (final prev in results) {
      if (prev.id == r.id && !identical(prev, r)) {
        prev.screenshots = [for (final s in prev.screenshots) _moveShot(s, folder)];
      }
    }
  }

  /// Moves screenshots a 0.6.0 run saved flat (`<run>/<file>.png`) into the
  /// folders of their results, so continuing an old run converts it.
  void _migrateFlat() {
    for (final r in results) {
      final folder = resultFolders[r.result];
      if (folder == null) continue;
      r.screenshots = [for (final s in r.screenshots) s.path.split('/').length == 3 ? _moveShot(s, folder) : s];
    }
  }

  /// Screenshots per folder (`passed`, `failed`, ...) for the latest results.
  /// Shots still in the flat 0.6.0 layout are not counted.
  Map<String, int> get screenshotCounts {
    final out = {for (final f in resultFolders.values) f: 0};
    for (final r in current) {
      for (final s in r.screenshots) {
        final p = s.path.split('/');
        if (p.length == 4 && out.containsKey(p[2])) out[p[2]] = out[p[2]]! + 1;
      }
    }
    return out;
  }

  /// The latest result per case: running a case again replaces its row.
  List<TestResult> get current {
    final byId = <String, TestResult>{};
    for (final r in results) {
      byId.remove(r.id);
      byId[r.id] = r;
    }
    return byId.values.toList();
  }

  Map<String, int> get counts => {for (final k in TestResult.results) k: current.where((r) => r.result == k).length};

  String relative(FileSystemEntity f) => f.path.substring(conf.appDir.path.length + 1);

  void add(TestResult r) {
    results.add(r);
    _migrateFlat();
    placeScreenshots(r);
    save();
  }

  void save() {
    jsonFile.parent.createSync(recursive: true);
    jsonFile.writeAsStringSync(
      const JsonEncoder.withIndent(' ').convert({
        'id': id,
        'results': [for (final r in results) r.toJson()],
        if (security.isNotEmpty) 'security': [for (final f in security) f.toJson()],
      }),
    );
    final html = renderReport(this, cases: {for (final c in loadCases(conf)) c.id: c});
    htmlFile.writeAsStringSync(html);
    latestFile.writeAsStringSync(html);
  }

  String summaryLine() {
    final c = counts;
    final s = severityCounts(security);
    final sec = security.isEmpty ? '' : '; security: ${s['high']} high, ${s['medium']} medium, ${s['low']} low';
    final shots = screenshotCounts;
    final shotText = shots.values.every((n) => n == 0)
        ? ''
        : '; screenshots: ${[for (final e in shots.entries)
            if (e.value > 0) '${e.value} ${e.key}'].join(', ')}';
    return '${current.length} cases: ${c['pass']} pass, ${c['fail']} fail, ${c['blocked']} blocked, ${c['skipped']} skipped$sec$shotText';
  }
}

String _esc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

String _href(String path) => _esc(path.split('/').map(Uri.encodeComponent).join('/'));

/// Code spans and line breaks from the case text, everything else escaped.
String _md(String s) =>
    _esc(s).replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => '<code>${m.group(1)}</code>').replaceAll('\n', '<br>');

/// An HTML report with no scripts, readable in light and dark mode. Screenshots
/// are linked from `screenshots/<run>/`, next to the report; everything else is
/// inline. Everything from the run is escaped.
String renderReport(TestRun run, {Map<String, TestCase> cases = const {}, String appName = ''}) {
  final rows = run.current;
  final c = run.counts;
  final devices = {
    for (final r in rows)
      if (r.device.isNotEmpty) r.device,
  }.join(', ');
  final app = appName.isNotEmpty ? appName : run.conf.appDir.uri.pathSegments.where((s) => s.isNotEmpty).last;
  final sec = severityCounts(run.security);
  final verdict = c['fail']! > 0 || c['blocked']! > 0 || sec['high']! > 0
      ? 'fail'
      : (rows.isEmpty && run.security.isEmpty ? 'empty' : 'pass');
  final verdictText = {'fail': 'Needs attention', 'pass': 'All run cases passed', 'empty': 'No results yet'}[verdict]!;
  final when = rows.isEmpty ? run.id : rows.map((r) => r.time).reduce((a, b) => a.isBefore(b) ? a : b).toLocal();

  String badge(String r) => '<span class="badge $r">${_esc(r)}</span>';

  String shot(Screenshot s) {
    final href = _esc(s.path.split('/').map(Uri.encodeComponent).join('/'));
    final label = _esc(s.label.isEmpty ? s.path.split('/').last : s.label);
    return '<figure><a href="$href" target="_blank"><img src="$href" loading="lazy" alt="$label"></a>'
        '<figcaption>$label</figcaption></figure>';
  }

  String caseRow(TestResult r) {
    final tc = cases[r.id];
    final steps = tc?.stepList ?? const <String>[];
    final stepRows = <String>[];
    for (var i = 0; i < steps.length || i < r.steps.length; i++) {
      final reported = i < r.steps.length ? r.steps[i] : null;
      final text = i < steps.length ? steps[i] : (reported?.step ?? '');
      stepRows.add(
        '<tr><td class="n">${i + 1}</td><td>${_md(text)}</td>'
        '<td>${reported == null ? '<span class="muted">not reported</span>' : badge(reported.result)}</td>'
        '<td>${reported == null ? '' : _md(reported.note)}</td></tr>',
      );
    }
    return '''
<details class="case ${r.result}"${r.result == 'pass' ? '' : ' open'}>
<summary>${badge(r.result)}<span class="id">${_esc(r.id)}</span><span class="title">${_esc(r.title)}</span><span class="meta">${_esc(r.area)}${r.device.isEmpty ? '' : ' · ${_esc(r.device)}'}</span></summary>
<div class="body">
${r.notes.isEmpty ? '' : '<p class="notes">${_md(r.notes)}</p>'}
${tc == null || tc.preconditions.isEmpty ? '' : '<p><b>Preconditions:</b> ${_md(tc.preconditions)}</p>'}
${stepRows.isEmpty ? '' : '<table class="steps"><thead><tr><th>#</th><th>Step</th><th>Result</th><th>Note</th></tr></thead><tbody>${stepRows.join()}</tbody></table>'}
${tc == null || tc.expected.isEmpty ? '' : '<p><b>Expected:</b><br>${_md(tc.expected)}</p>'}
${r.screenshots.isEmpty ? '' : '<div class="shots">${r.screenshots.map(shot).join()}</div>'}
${r.issue.isEmpty ? '' : '<p><b>Issue:</b> <a href="${_href(r.issue)}">${_esc(r.issue)}</a>${r.severity.isEmpty ? '' : ' · severity ${_esc(r.severity)}'}</p>'}
<p class="muted">Run at ${_esc(r.time.toLocal().toString().substring(0, 19))}${tc == null ? '' : ' · ${_esc(tc.file)}'}</p>
</div>
</details>''';
  }

  String securitySection() {
    if (run.security.isEmpty) return '';
    const names = {
      'security_scan': 'Code and config scan',
      'storage': 'Device storage',
      'screen_protection': 'Screen protection',
    };
    final groups = <String, List<Finding>>{};
    for (final f in run.security) {
      (groups[f.check] ??= []).add(f);
    }
    final parts = [
      for (final g in groups.entries)
        '<h3>${_esc(names[g.key] ?? g.key)}</h3><table class="steps sec"><thead><tr><th>Severity</th><th>Finding</th><th>Where</th></tr></thead><tbody>'
            '${g.value.map((f) => '<tr><td><span class="badge sev-${_esc(f.severity)}">${_esc(f.severity)}</span></td><td><b>${_md(f.title)}</b>${f.detail.isEmpty ? '' : '<br><span class="muted">${_md(f.detail)}</span>'}</td><td>${f.where.isEmpty ? '' : '<code>${_esc(f.where)}</code>'}</td></tr>').join()}'
            '</tbody></table>',
    ];
    return '<h2>Security checks</h2><div class="muted">${sec['high']} high · ${sec['medium']} medium · ${sec['low']} low · ${sec['info']} info</div>${parts.join()}';
  }

  String shotLegend() {
    final n = run.screenshotCounts;
    if (n.values.every((v) => v == 0)) return '';
    final parts = [
      for (final e in n.entries)
        if (e.value > 0) '<code>${_esc(e.key)}/</code> ${e.value}',
    ];
    return '<p class="muted">Screenshots are in <code>screenshots/${_esc(run.id)}/</code>, one folder per result: ${parts.join(' · ')}.</p>';
  }

  final issueCount = run.withIssues.length;
  final notRun = cases.values.where((tc) => !rows.any((r) => r.id == tc.id)).toList();

  return '''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Test report ${_esc(run.id)}</title>
<style>
:root{--bg:#f7f7f8;--card:#fff;--text:#1d1d21;--muted:#6b6b76;--line:#e4e4e9;--pass:#1a7f37;--fail:#cf222e;--blocked:#9a6700;--skipped:#57606a;--code:#eff1f3}
@media (prefers-color-scheme:dark){:root{--bg:#141417;--card:#1d1d22;--text:#ececf1;--muted:#9a9aa6;--line:#2e2e35;--pass:#3fb950;--fail:#f85149;--blocked:#d29922;--skipped:#8b949e;--code:#2a2a31}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:15px/1.5 system-ui,-apple-system,Segoe UI,Roboto,sans-serif}
main{max-width:960px;margin:0 auto;padding:24px 16px 48px}h1{font-size:22px;margin:0 0 4px}.muted{color:var(--muted)}
.verdict{margin:16px 0;padding:12px 16px;border-radius:10px;background:var(--card);border:1px solid var(--line);border-left:5px solid var(--$verdict);font-weight:600}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(120px,1fr));gap:10px;margin:16px 0}
.tile{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:12px}.tile b{display:block;font-size:26px;line-height:1.2}
.tile.issues b{color:var(--fail)}.tile a{color:inherit}.tile.pass b{color:var(--pass)}.tile.fail b{color:var(--fail)}.tile.blocked b{color:var(--blocked)}.tile.skipped b{color:var(--skipped)}
.case{background:var(--card);border:1px solid var(--line);border-radius:10px;margin:10px 0;overflow:hidden}
.case>summary{cursor:pointer;padding:12px 14px;display:flex;gap:10px;align-items:baseline;flex-wrap:wrap;list-style:none}
.case>summary::-webkit-details-marker{display:none}.id{font-family:ui-monospace,Menlo,monospace;font-weight:600}.title{flex:1;min-width:180px}.meta{color:var(--muted);font-size:13px}
.body{padding:0 14px 12px;border-top:1px solid var(--line)}.notes{background:var(--code);padding:8px 10px;border-radius:8px}
.badge{display:inline-block;min-width:62px;text-align:center;padding:1px 8px;border-radius:99px;font-size:12px;font-weight:700;text-transform:uppercase;color:#fff;background:var(--skipped)}
.badge.pass{background:var(--pass)}.badge.fail{background:var(--fail)}.badge.blocked{background:var(--blocked)}
table.steps{width:100%;border-collapse:collapse;margin:10px 0;font-size:14px}table.steps th,table.steps td{border-bottom:1px solid var(--line);padding:6px 8px;text-align:left;vertical-align:top}
td.n{width:28px;color:var(--muted)}code{font-family:ui-monospace,Menlo,monospace;font-size:13px;background:var(--code);padding:0 4px;border-radius:4px;word-break:break-all}
.shots{display:flex;flex-wrap:wrap;gap:12px;margin:10px 0}.shots figure{margin:0;width:180px}
.shots img{width:100%;border:1px solid var(--line);border-radius:8px;display:block;background:var(--code)}
.shots figcaption{font-size:12px;color:var(--muted);margin-top:4px;word-break:break-word}
.badge.sev-high{background:var(--fail)}.badge.sev-medium{background:var(--blocked)}.badge.sev-low{background:#0969da}.badge.sev-info{background:var(--skipped)}
h2{font-size:18px;margin:28px 0 6px}h3{font-size:15px;margin:16px 0 4px}table.sec td:first-child{width:90px}
.notrun li{margin:2px 0}@media (max-width:560px){table.steps th:nth-child(4),table.steps td:nth-child(4){display:none}}
</style></head><body><main>
<h1>Test report: ${_esc(app)}</h1>
<div class="muted">Run ${_esc(run.id)} · started ${_esc(when.toString().substring(0, 19))}${devices.isEmpty ? '' : ' · ${_esc(devices)}'}</div>
<div class="verdict">$verdictText</div>
<div class="tiles">
<div class="tile"><b>${rows.length}</b>cases run</div>
<div class="tile pass"><b>${c['pass']}</b>passed</div>
<div class="tile fail"><b>${c['fail']}</b>failed</div>
<div class="tile blocked"><b>${c['blocked']}</b>blocked</div>
<div class="tile skipped"><b>${c['skipped']}</b>skipped</div>
${issueCount == 0 ? '' : '<div class="tile issues"><b>$issueCount</b><a href="${_href('issues/${run.id}/')}">issue ${issueCount == 1 ? 'file' : 'files'}</a></div>'}
</div>
${shotLegend()}
${rows.map(caseRow).join('\n')}
${securitySection()}
${notRun.isEmpty ? '' : '<h2>Not run (${notRun.length})</h2><ul class="notrun">${notRun.map((tc) => '<li><span class="id">${_esc(tc.id)}</span> ${_esc(tc.title)}</li>').join()}</ul>'}
<p class="muted">Generated by flutter_ai_testing. Results come from an AI agent driving the app on a device; failures need a person to confirm.</p>
</main></body></html>
''';
}

/// The order for a full test run: phases by the state each case starts in, so
/// the agent sets up each state once.
List<Map<String, Object?>> planCases(List<TestCase> cases) {
  String text(TestCase c) => '${c.preconditions}\n${c.steps}'.toLowerCase();
  bool needsAccount(TestCase c) =>
      RegExp(r'signed in|signed-in|test account|test_email|sign in').hasMatch(text(c)) &&
      !RegExp(r'^\s*(signed out|logged out|fresh install)').hasMatch(c.preconditions.toLowerCase());
  bool changesData(TestCase c) => RegExp(r'test_district|change the district|switch').hasMatch(text(c));
  bool walkthrough(TestCase c) => c.area == 'walkthrough' || c.id.contains('-E2E-');
  bool uiOnly(TestCase c) => c.area == 'ui' || text(c).contains('uionly');

  final phases = <String, List<TestCase>>{
    'signed_out': [],
    'signed_in': [],
    'signed_in_changes_data': [],
    'walkthroughs': [],
  };
  for (final c in cases) {
    if (walkthrough(c)) {
      phases['walkthroughs']!.add(c);
    } else if (!needsAccount(c)) {
      phases['signed_out']!.add(c);
    } else if (changesData(c)) {
      phases['signed_in_changes_data']!.add(c);
    } else {
      phases['signed_in']!.add(c);
    }
  }
  const why = {
    'signed_out': 'Start signed out (setupSignedOut). No account needed.',
    'signed_in': 'Sign in once through the login page, then run these.',
    'signed_in_changes_data': 'Change the account or district: run after the plain signed-in cases.',
    'walkthroughs': 'Long journeys from app start: run last.',
  };
  return [
    for (final e in phases.entries)
      if (e.value.isNotEmpty)
        {
          'phase': e.key,
          'how': why[e.key],
          'cases': [
            for (final c in e.value) {'id': c.id, 'title': c.title, if (uiOnly(c)) 'uiOnly': true},
          ],
        },
  ];
}
