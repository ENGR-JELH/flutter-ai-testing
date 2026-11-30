import 'dart:convert';
import 'dart:io';

import 'package:flutter_ai_testing/src/cli/conf.dart';
import 'package:flutter_ai_testing/src/cli/test_cases.dart';
import 'package:flutter_test/flutter_test.dart';

const _login = '''
# Login

Intro text that is not a case.

---

## TC-LOGIN-001: Sign in with a valid account

**Preconditions:** signed out. Test account from the tester.

**Steps**
1. Enter the email in `login_email_field`.
2. Enter the password in `login_password_field`.
3. Tap `login_sign_in_button`.

**Expected**
- `home_screen` is shown.

> The rating dialog may appear first: skip it.

---

## TC-LOGIN-002: Wrong password shows an error

**Preconditions:** signed out.

**Steps**
1. Enter a wrong password and tap `login_sign_in_button`.

**Expected**
- An error dialog opens.
''';

void main() {
  late Directory app;
  late AiTestingConf conf;

  setUp(() {
    app = Directory.systemTemp.createTempSync('ai_testing_cases');
    File('${app.path}/pubspec.yaml').writeAsStringSync('name: demo\n');
    Directory('${app.path}/test_cases').createSync();
    File('${app.path}/test_cases/login.md').writeAsStringSync(_login);
    File('${app.path}/test_cases/README.md').writeAsStringSync('## TC-README-001: not a case\n');
    conf = AiTestingConf.load(app);
  });
  tearDown(() => app.deleteSync(recursive: true));

  test('parses cases, their parts, numbered steps and notes; skips README', () {
    final cases = loadCases(conf);
    expect(cases.map((c) => c.id), ['TC-LOGIN-001', 'TC-LOGIN-002']);
    final c = cases.first;
    expect(c.title, 'Sign in with a valid account');
    expect(c.area, 'login');
    expect(c.file, 'test_cases/login.md');
    expect(c.preconditions, startsWith('signed out.'));
    expect(c.stepList, hasLength(3));
    expect(c.stepList.last, 'Tap `login_sign_in_button`.');
    expect(c.expected, '- `home_screen` is shown.');
    expect(c.notes, 'The rating dialog may appear first: skip it.');
    expect(findCase(conf, 'tc-login-002').title, 'Wrong password shows an error');
    expect(() => findCase(conf, 'TC-NOPE-1'), throwsA(isA<CaseError>()));
  });

  test('a run keeps the latest result per case and writes an escaped HTML report', () {
    final run = TestRun.start(conf, now: DateTime(2026, 11, 30, 14, 5, 9));
    expect(run.id, '2026-11-30_14-05-09');
    final c = findCase(conf, 'TC-LOGIN-001');
    run.add(resultFromArgs(c, {'result': 'fail', 'notes': 'first try'}, device: 'emulator-5554'));
    run.add(
      resultFromArgs(c, {
        'result': 'pass',
        'notes': 'ok <script>alert(1)</script>',
        'steps': [
          {'result': 'pass'},
          {'result': 'pass'},
          {'result': 'pass', 'note': 'home_screen shown'},
        ],
      }, device: 'emulator-5554'),
    );
    run.add(resultFromArgs(findCase(conf, 'TC-LOGIN-002'), {'result': 'blocked', 'notes': 'no key on the dialog'}));

    expect(run.current.map((r) => r.result), ['pass', 'blocked']);
    expect(run.summaryLine(), '2 cases: 1 pass, 0 fail, 1 blocked, 0 skipped');
    final html = run.latestFile.readAsStringSync();
    expect(run.htmlFile.existsSync(), isTrue);
    expect(html, contains('TC-LOGIN-001'));
    expect(html, contains('home_screen shown'));
    expect(html, contains('Needs attention'));
    expect(html, isNot(contains('<script>')));
    expect(html, contains('&lt;script&gt;'));

    final again = TestRun.load(conf)!;
    expect(again.id, run.id);
    expect(again.results, hasLength(3));
  });

  test('screenshots are saved per case, attached to its next result and linked from the report', () {
    final run = TestRun.start(conf, now: DateTime(2026, 11, 30, 9));
    final png = [0x89, 0x50, 0x4e, 0x47];
    final a = run.addScreenshot('TC-LOGIN-001', png, label: 'Login <page>');
    final b = run.addScreenshot('TC-LOGIN-001', png);
    expect(a.path, 'screenshots/${run.id}/pending/TC-LOGIN-001-01.png');
    expect(b.path, 'screenshots/${run.id}/pending/TC-LOGIN-001-02.png');
    expect(File('${TestRun.dirOf(conf).path}/${a.path}').readAsBytesSync(), png);

    final c = findCase(conf, 'TC-LOGIN-001');
    run.add(resultFromArgs(c, {'result': 'pass'}, screenshots: run.takeScreenshots(c.id)));
    expect(run.takeScreenshots(c.id), isEmpty);
    expect(File('${TestRun.dirOf(conf).path}/screenshots/${run.id}/passed/TC-LOGIN-001-01.png').existsSync(), isTrue);
    final html = run.latestFile.readAsStringSync();
    expect(html, contains('src="screenshots/${run.id}/passed/TC-LOGIN-001-01.png"'));
    expect(html, contains('Login &lt;page&gt;'));
    expect(TestRun.load(conf)!.results.single.screenshots, hasLength(2));
  });

  test('rejects an unknown result', () {
    expect(() => resultFromArgs(findCase(conf, 'TC-LOGIN-001'), {'result': 'maybe'}), throwsA(isA<CaseError>()));
  });

  test('MCP server lists, reads and records cases', () async {
    final root = Platform.environment['FLUTTER_ROOT'];
    final dart = root == null ? 'dart' : '$root/bin/dart';
    final p = await Process.start(dart, ['run', 'bin/mcp.dart']);
    final requests = [
      {'id': 1, 'method': 'initialize', 'params': {}},
      {
        'id': 2,
        'method': 'tools/call',
        'params': {
          'name': 'list_test_cases',
          'arguments': {'app_dir': app.path},
        },
      },
      {
        'id': 3,
        'method': 'tools/call',
        'params': {
          'name': 'get_test_case',
          'arguments': {'app_dir': app.path, 'id': 'TC-LOGIN-001'},
        },
      },
      {
        'id': 4,
        'method': 'tools/call',
        'params': {
          'name': 'save_test_result',
          'arguments': {'app_dir': app.path, 'id': 'TC-LOGIN-001', 'result': 'pass'},
        },
      },
      {
        'id': 5,
        'method': 'tools/call',
        'params': {
          'name': 'test_report',
          'arguments': {'app_dir': app.path},
        },
      },
    ];
    for (final r in requests) {
      p.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...r}));
    }
    await p.stdin.close();
    final lines = await p.stdout.transform(utf8.decoder).transform(const LineSplitter()).toList();
    await p.exitCode;
    final replies = [for (final l in lines) jsonDecode(l) as Map<String, Object?>];
    String text(int i) =>
        ((replies.firstWhere((r) => r['id'] == i + 1)['result'] as Map)['content'] as List).first['text'] as String;
    expect(text(1), contains('TC-LOGIN-002'));
    expect(text(2), contains('login_sign_in_button'));
    expect(text(3), contains('1 pass'));
    expect(text(4), contains('latest.html'));
    expect(File('${app.path}/test_results/latest.html').existsSync(), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
