import 'dart:convert';
import 'dart:io';

import 'package:flutter_ai_testing/src/cli/conf.dart';
import 'package:flutter_ai_testing/src/cli/issues.dart';
import 'package:flutter_ai_testing/src/cli/mcp_server.dart';
import 'package:flutter_ai_testing/src/cli/test_cases.dart';
import 'package:flutter_test/flutter_test.dart';

const _login = '''
# Login

## TC-LOGIN-002: Wrong password shows an error

**Priority:** High

**Preconditions:** signed out.

**Steps**
1. Enter a wrong password in `login_password_field`.
2. Tap `login_sign_in_button`.
3. Look for the error dialog.

**Expected**
- An error dialog opens.

---

## TC-LOGIN-001: Sign in

**Steps**
1. Tap `login_sign_in_button`.

**Expected**
- `home_screen` is shown.
''';

/// A server with no device behind it: screenshots, where_am_i and the device
/// list are fakes.
class IssueServer extends McpServer {
  IssueServer() : super(writeLine: (_) {});

  var grabs = 0;
  var visible = <String>['login_screen'];
  final png = base64Encode([0x89, 0x50, 0x4e, 0x47]);
  late final Session fakeSession = Session('emu-1', AiTestingConf.load(Directory.systemTemp.createTempSync('x')));

  @override
  Session sessionFor(Map<String, Object?> args) => fakeSession;

  @override
  Future<String> whereAmI(Map<String, Object?> args) async =>
      jsonEncode({'location': 'login', 'visibleScreens': visible, 'dialogs': <String>[], 'loading': false});

  @override
  Future<List<Map<String, Object?>>> grabImages(Session session) async {
    grabs++;
    return [
      {'type': 'image', 'data': png},
    ];
  }

  @override
  Future<String> fetchDevices() async =>
      '[{"id":"emu-1","name":"Pixel Test","platform":"android-arm64","emulator":true,"sdk":"Android 14 (API 34)"}]';
}

void main() {
  late Directory app;
  late IssueServer server;

  void writeConf(String extra) =>
      File('${app.path}/ai-testing.conf').writeAsStringSync('APP_ID=com.example.demo\n$extra\n');

  setUp(() {
    app = Directory.systemTemp.createTempSync('ai_testing_issues');
    File('${app.path}/pubspec.yaml').writeAsStringSync('name: demo\nversion: 1.2.3+4\n');
    Directory('${app.path}/test_cases').createSync();
    File('${app.path}/test_cases/login.md').writeAsStringSync(_login);
    writeConf('');
    server = IssueServer();
  });
  tearDown(() => app.deleteSync(recursive: true));

  Future<String> save(Map<String, Object?> args) =>
      server.saveTestResult({'app_dir': app.path, 'device': 'emu-1', ...args});

  TestRun run() => TestRun.load(AiTestingConf.load(app))!;
  File issueFile(String id, [String? runId]) => File('${app.path}/test_results/issues/${runId ?? run().id}/$id.md');

  final failArgs = {
    'id': 'TC-LOGIN-002',
    'result': 'fail',
    'steps': [
      {'result': 'pass'},
      {'result': 'pass'},
      {'result': 'fail', 'note': 'no dialog; stack: [login_screen]'},
    ],
    'actual': 'No error dialog opened after the wrong password. The page stayed on login_screen.',
    'failed_step': 3,
    'severity': 'major',
    'notes': 'Tried twice.',
  };

  test('a failed case writes an issue file with every section and relative links', () async {
    await server.listDevices({});
    final reply = await save(failArgs);
    final r = run();
    final text = issueFile('TC-LOGIN-002').readAsStringSync();

    expect(reply, contains('test_results/issues/${r.id}/TC-LOGIN-002.md'));
    expect(text.startsWith('$issuePrivacyLine\n'), isTrue);
    expect(
      text,
      contains('# [TC-LOGIN-002] Wrong password shows an error: No error dialog opened after the wrong password\n'),
    );
    expect(text, contains('| Severity | major |'));
    expect(text, contains('[TC-LOGIN-002](../../../test_cases/login.md) (`test_cases/login.md`)'));
    expect(text, contains('[HTML report](../../${r.id}.html)'));
    for (final h in [
      '## Environment',
      '## Preconditions',
      '## Steps to reproduce',
      '## Expected result',
      '## Actual result',
      '## Last app state (where_am_i)',
      '## Notes',
      '## Screenshots',
    ]) {
      expect(text, contains(h));
    }
    expect(text, contains('`com.example.demo`, version 1.2.3+4'));
    expect(text, contains('Pixel Test (android-arm64, Android 14 (API 34), emulator or simulator)'));
    expect(text, isNot(contains('emu-1')), reason: 'the device id is not repeated when its name is known');
    expect(text, contains('- Run: `${r.id}`'));
    expect(text, contains('1. Enter a wrong password in `login_password_field`.'));
    expect(text, contains('3. **Look for the error dialog.** <- FAILED HERE: no dialog; stack: [login_screen]'));
    expect(text, contains('- An error dialog opens.'));
    expect(text, contains('"visibleScreens": ['));
    expect(text, contains('Tried twice.'));
    expect(text, contains('![Failure screen](../../screenshots/${r.id}/failed/TC-LOGIN-002-01.png)'));
    expect(File('${app.path}/test_results/screenshots/${r.id}/failed/TC-LOGIN-002-01.png').existsSync(), isTrue);
    expect(server.grabs, 1);
    expect(r.current.single.issue, 'issues/${r.id}/TC-LOGIN-002.md');
  });

  test('severity falls back to the case priority, then unset; the agent title wins', () async {
    await save({'id': 'TC-LOGIN-002', 'result': 'fail', 'issue_title': 'Wrong password gives no feedback'});
    var text = issueFile('TC-LOGIN-002').readAsStringSync();
    expect(text, contains('| Severity | major |'));
    expect(text, contains('# [TC-LOGIN-002] Wrong password gives no feedback'));
    await save({'id': 'TC-LOGIN-001', 'result': 'blocked', 'notes': 'No key for the button.'});
    text = issueFile('TC-LOGIN-001').readAsStringSync();
    expect(text, contains('| Severity | unset |'));
    expect(text, contains('# [TC-LOGIN-001] Sign in: No key for the button\n'));
    expect(text, contains('| Result | blocked |'));
  });

  test('a screenshot saved earlier is used and no automatic capture happens', () async {
    await server.saveScreenshot({'app_dir': app.path, 'id': 'TC-LOGIN-002', 'label': 'Step 3: login page'});
    expect(server.grabs, 1);
    await save(failArgs);
    expect(server.grabs, 1);
    final text = issueFile('TC-LOGIN-002').readAsStringSync();
    expect(text, contains('![Step 3: login page](../../screenshots/${run().id}/failed/'));
    expect(text, isNot(contains('Failure screen')));
  });

  test('a blocked screen is not captured and the file says so', () async {
    writeConf('SCREENSHOT_BLOCK_SCREENS=login_screen');
    final reply = await save(failArgs);
    expect(server.grabs, 0);
    final text = issueFile('TC-LOGIN-002').readAsStringSync();
    expect(text, contains('No screenshot: login_screen is on screen'));
    expect(text, isNot(contains('![')));
    expect(reply, contains('No screenshot ('));
  });

  test('SCREENSHOTS=off writes the file without a capture', () async {
    writeConf('SCREENSHOTS=off');
    await save(failArgs);
    expect(server.grabs, 0);
    expect(issueFile('TC-LOGIN-002').readAsStringSync(), contains('screenshots are turned off'));
  });

  test('a later pass in the same run removes the issue file and the report link', () async {
    await save(failArgs);
    final r = run();
    expect(issueFile('TC-LOGIN-002').existsSync(), isTrue);
    expect(File('${app.path}/test_results/latest.html').readAsStringSync(), contains('issues/${r.id}/TC-LOGIN-002.md'));
    final reply = await save({'id': 'TC-LOGIN-002', 'result': 'pass'});
    expect(reply, contains('removed'));
    expect(issueFile('TC-LOGIN-002').existsSync(), isFalse);
    expect(Directory('${app.path}/test_results/issues/${r.id}').existsSync(), isFalse);
    final html = File('${app.path}/test_results/latest.html').readAsStringSync();
    expect(html, isNot(contains('TC-LOGIN-002.md')));
    expect(html, isNot(contains('class="tile issues"')));
  });

  test('failing again replaces the file; skipped and pass get none', () async {
    await save(failArgs);
    await save({...failArgs, 'actual': 'The dialog opened late.'});
    expect(issueFile('TC-LOGIN-002').readAsStringSync(), contains('The dialog opened late.'));
    expect(issueFile('TC-LOGIN-002').readAsStringSync(), isNot(contains('stayed on login_screen')));
    await save({'id': 'TC-LOGIN-001', 'result': 'skipped'});
    await save({'id': 'TC-LOGIN-001', 'result': 'pass'});
    expect(issueFile('TC-LOGIN-001').existsSync(), isFalse);
  });

  test('ISSUE_REPORTS=off writes nothing and captures nothing', () async {
    writeConf('ISSUE_REPORTS=off');
    final reply = await save(failArgs);
    expect(Directory('${app.path}/test_results/issues').existsSync(), isFalse);
    expect(server.grabs, 0);
    expect(reply, isNot(contains('Issue')));
    expect(File('${app.path}/test_results/latest.html').readAsStringSync(), isNot(contains('issues/')));
  });

  test('ISSUE_ON limits which results get a file', () async {
    writeConf('ISSUE_ON=fail');
    await save({'id': 'TC-LOGIN-001', 'result': 'blocked'});
    expect(Directory('${app.path}/test_results/issues').existsSync(), isFalse);
    await save(failArgs);
    expect(issueFile('TC-LOGIN-002').existsSync(), isTrue);
  });

  test('an ISSUE_TEMPLATE renders placeholders and keeps the privacy line first', () async {
    File('${app.path}/bug.md').writeAsStringSync(
      'h2. {{title}}\n'
      'Case {{case_id}} ({{severity}}) on {{app_id}} {{app_version}}\n'
      'Repro:\n{{steps}}\nExpected: {{expected}}\nActual: {{actual}}\n{{screenshots}}\n{{nope}}\n',
    );
    writeConf('ISSUE_TEMPLATE=bug.md');
    await save(failArgs);
    final text = issueFile('TC-LOGIN-002').readAsStringSync();
    expect(text.startsWith('$issuePrivacyLine\n\nh2. [TC-LOGIN-002]'), isTrue);
    expect(text, contains('Case TC-LOGIN-002 (major) on com.example.demo 1.2.3+4'));
    expect(text, contains('2. Tap `login_sign_in_button`.'));
    expect(text, contains('Actual: No error dialog opened'));
    expect(text, contains('![Failure screen](../../screenshots/'));
    expect(text, contains('{{nope}}'));
    expect(text, isNot(contains('{{title}}')));
  });

  test('typed values, credentials and tokens are redacted', () async {
    writeConf('ISSUE_REDACT=Sunny-Account-7');
    await save({
      ...failArgs,
      'actual':
          'Typed password: hunter22xx for jo.test@example.com using Sunny-Account-7 call 555 123 4567 token=abc123',
      'steps': [
        {'result': 'pass', 'note': 'entered "Bearer Zm9vYmFyYmF6cXV4" in the field'},
        {'result': 'fail', 'note': 'key login_password_field_error_message_visible_text kept'},
      ],
      'failed_step': 2,
    });
    final text = issueFile('TC-LOGIN-002').readAsStringSync();
    for (final secret in [
      'hunter22xx',
      'jo.test@example.com',
      'Sunny-Account-7',
      '555 123 4567',
      'abc123',
      'Zm9vYmFyYmF6cXV4',
    ]) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
    expect(text, contains('[email]'));
    expect(text, contains('login_password_field_error_message_visible_text'), reason: 'test keys are kept');
    expect(redactText('2026-12-01 10:15:30 run'), '2026-12-01 10:15:30 run');
  });

  test('list_issues lists the files of the current run', () async {
    await save(failArgs);
    await save({'id': 'TC-LOGIN-001', 'result': 'pass'});
    final out = jsonDecode(await server.listIssues({'app_dir': app.path})) as Map;
    final issues = out['issues'] as List;
    expect(issues, hasLength(1));
    expect((issues.single as Map)['id'], 'TC-LOGIN-002');
    expect((issues.single as Map)['path'], startsWith('test_results/issues/'));
    expect((issues.single as Map)['title'], startsWith('[TC-LOGIN-002]'));
    expect(out['folder'], 'test_results/issues/${out['run']}');
    expect(concurrentTools, isNot(contains('list_issues')));
  });

  test('the HTML report links the issue and shows the count with the folder link', () async {
    await save(failArgs);
    final r = run();
    final html = File('${app.path}/test_results/${r.id}.html').readAsStringSync();
    expect(html, contains('<a href="issues/${r.id}/TC-LOGIN-002.md">'));
    expect(html, contains('<div class="tile issues"><b>1</b><a href="issues/${r.id}/">issue file</a></div>'));
  });

  test('bad severity and failed_step are rejected', () async {
    await expectLater(save({'id': 'TC-LOGIN-002', 'result': 'fail', 'severity': 'huge'}), throwsA(isA<ToolError>()));
    await expectLater(save({'id': 'TC-LOGIN-002', 'result': 'fail', 'failed_step': 0}), throwsA(isA<ToolError>()));
  });

  group('screenshot folders', () {
    String shots(String sub) {
      final root = Directory('${app.path}/test_results/screenshots');
      final id = root.listSync().single.uri.pathSegments.where((p) => p.isNotEmpty).last;
      return '${root.path}/$id/$sub';
    }

    List<String> names(String sub) {
      final d = Directory(shots(sub));
      return d.existsSync() ? (d.listSync().map((f) => f.uri.pathSegments.last).toList()..sort()) : [];
    }

    test('a mid-case shot waits in pending and moves to failed with the result', () async {
      await server.saveScreenshot({'app_dir': app.path, 'id': 'TC-LOGIN-002', 'label': 'Step 3'});
      expect(names('pending'), ['TC-LOGIN-002-01.png']);
      await save(failArgs);
      expect(names('pending'), isEmpty);
      expect(names('failed'), ['TC-LOGIN-002-01.png']);
      final text = issueFile('TC-LOGIN-002').readAsStringSync();
      expect(text, contains('../../screenshots/${run().id}/failed/TC-LOGIN-002-01.png'));
      final html = File('${app.path}/test_results/${run().id}.html').readAsStringSync();
      expect(html, contains('src="screenshots/${run().id}/failed/TC-LOGIN-002-01.png"'));
      expect(html, contains('<code>failed/</code> 1'));
      expect(run().current.single.screenshots.single.path, 'screenshots/${run().id}/failed/TC-LOGIN-002-01.png');
    });

    test('pass, blocked and skipped use their own folders', () async {
      await save({'id': 'TC-LOGIN-001', 'result': 'pass', 'screenshot': true});
      await save({'id': 'TC-LOGIN-002', 'result': 'blocked', 'screenshot': true});
      expect(names('passed'), ['TC-LOGIN-001-01.png']);
      expect(names('blocked'), ['TC-LOGIN-002-01.png']);
      await server.saveScreenshot({'app_dir': app.path, 'id': 'TC-LOGIN-001'});
      await save({'id': 'TC-LOGIN-001', 'result': 'skipped'});
      expect(names('skipped'), ['TC-LOGIN-001-01.png', 'TC-LOGIN-001-02.png']);
      expect(names('passed'), isEmpty);
    });

    test('rerun fail to pass moves old shots to passed and rewrites links, no duplicates', () async {
      await save(failArgs);
      expect(names('failed'), ['TC-LOGIN-002-01.png']);
      await save({'id': 'TC-LOGIN-002', 'result': 'pass', 'screenshot': true});
      expect(names('failed'), isEmpty);
      expect(names('passed'), ['TC-LOGIN-002-01.png', 'TC-LOGIN-002-02.png']);
      expect(issueFile('TC-LOGIN-002').existsSync(), isFalse);
      final r = run();
      expect(r.current.single.screenshots.single.path, 'screenshots/${r.id}/passed/TC-LOGIN-002-02.png');
      expect(r.results.first.screenshots.single.path, 'screenshots/${r.id}/passed/TC-LOGIN-002-01.png');
    });

    test('a 0.6.0 flat run still renders, and is migrated on the next save', () async {
      await save({'id': 'TC-LOGIN-001', 'result': 'pass'});
      final r = run();
      final flat = Directory('${app.path}/test_results/screenshots/${r.id}')..createSync(recursive: true);
      File('${flat.path}/TC-LOGIN-001-01.png').writeAsBytesSync([1, 2, 3]);
      final json = jsonDecode(r.jsonFile.readAsStringSync()) as Map<String, Object?>;
      ((json['results'] as List).single as Map)['screenshots'] = [
        {'path': 'screenshots/${r.id}/TC-LOGIN-001-01.png', 'label': 'old'},
      ];
      r.jsonFile.writeAsStringSync(jsonEncode(json));
      final old = run();
      expect(renderReport(old), contains('src="screenshots/${r.id}/TC-LOGIN-001-01.png"'));

      server = IssueServer();
      await save({'id': 'TC-LOGIN-002', 'result': 'pass'});
      expect(File('${shots('')}/TC-LOGIN-001-01.png').existsSync(), isFalse);
      expect(names('passed'), ['TC-LOGIN-001-01.png']);
      expect(run().results.first.screenshots.single.path, 'screenshots/${r.id}/passed/TC-LOGIN-001-01.png');
    });

    test('missing files and escaping paths are left alone', () async {
      await save({'id': 'TC-LOGIN-001', 'result': 'pass'});
      final r = run();
      final outside = File('${app.path}/outside.png')..writeAsBytesSync([9]);
      r.results.single.screenshots = [
        Screenshot('screenshots/${r.id}/gone-01.png'),
        Screenshot('screenshots/${r.id}/../../../outside.png'),
      ];
      r.placeScreenshots(r.results.single);
      expect(r.results.single.screenshots.map((s) => s.path), [
        'screenshots/${r.id}/gone-01.png',
        'screenshots/${r.id}/../../../outside.png',
      ]);
      expect(outside.existsSync(), isTrue);
    });
  });
}
