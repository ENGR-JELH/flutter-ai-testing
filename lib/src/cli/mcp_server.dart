// Pure Dart (no Flutter): the flutter_ai_testing MCP server.
//
// Lets any MCP client (Claude Code, Codex, Cursor, Copilot, ...) start a
// Flutter app on a device and drive it. It runs one marionette_mcp per device
// (from this package's own dependencies) and passes its tools through, each
// with an optional `device`, plus its own tools. App logs go to a file and are
// never returned: debug output can contain personal data.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'conf.dart';
import 'keys.dart';
import 'launcher.dart';
import 'security.dart';
import 'test_cases.dart';

const serverVersion = '0.5.0';

const instructions = '''
Tools to test a Flutter app on Android and iOS the way a person does.

1. list_devices, then start_app(device). It builds, installs, grants OS
   permissions and connects; the first build can take minutes. If it returns
   "starting", call app_status until it is running.
2. Drive the app with tap / enter_text / scroll_to / swipe / press_back_button,
   targeting controls by test key (see the app's docs/test-keys.md). Read the
   screen with get_interactive_elements.
3. Each action's reply ends with "after: {...}", the where_am_i answer once the
   screen has settled and loading has finished (up to 15 s): page stack,
   *_screen keys on screen (bottom page first), open dialogs, loading, signed
   in. Check it before the next step. If loading is still true, call
   where_am_i again until it is false.

Rules:
- Reach pages the normal way, by tapping. The app's uiOnly... tools skip the
  user path: use them only when asked to check one page's layout, and say so.
- Never type real people's data. Use the test account the user gives you for
  that run, and don't write it to any file.
- Don't take screenshots of pages that show personal data unless asked.
- On Android, Back on the first page closes the app: prefer the page's own
  back buttons.
- OS dialogs (permissions, keyboard) are not visible to these tools.
- The app's own guide is docs/AUTOMATION-TESTING.md (page map, test cases).

Test cases (Markdown files in the app's test_cases/):
- list_test_cases, then get_test_case(id) for its preconditions, steps and
  expected results. Follow the steps in order.
- After each case call save_test_result(id, result, steps, notes): result is
  pass, fail, blocked (could not finish, e.g. a missing key or a native
  dialog) or skipped. Give one entry per step. It updates the HTML report
  (test_results/latest.html); test_report returns its path and totals.
- Notes describe what happened in plain words: page keys, messages, what
  differed from Expected. Never names, emails, phone numbers, addresses or
  account details.
- Screenshots for the report: save_screenshot(id, label) saves the screen
  now and attaches it to that case's next save_test_result; or pass
  screenshot: true to save_test_result to save the final screen. Use them for
  UI and layout checks, a failure, or when the case or user asks. Images are
  saved, not shown to you, unless you pass show: true.

Full test ("test everything", "full test"):
- full_test_plan starts a new run, runs the static security scan and returns
  every case in phases (signed out, signed in, cases that change data,
  walkthroughs). Ask the user once for everything the plan needs (test
  account, district), then run the phases in order, saving each case.
- After the signed-in phase, while still signed in: check_storage, then open
  each sensitive page the normal way and call check_screen_protection there.
- Finish with test_report.

Security checks (any time): security_scan (code and config, no device),
check_storage (what the installed app keeps on the device), and
check_screen_protection (the page on screen). Findings name the rule and the
place, never the secret or stored value; they go into the report.
''';

/// Marionette tools not passed through: the server manages connections, and
/// logs can contain personal data.
const hiddenTools = {'connect', 'disconnect', 'get_logs'};

/// Passed-through tools that change the screen: their reply also carries the
/// where_am_i answer once the screen settles.
const actionTools = {
  'tap', 'secondary_tap', 'double_tap', 'long_press', 'swipe', 'pinch_zoom', 'press_back_button', //
  'scroll_to', 'enter_text', 'press_key', 'hot_restart', 'hot_reload', 'call_custom_extension',
};

class ToolError implements Exception {
  ToolError(this.message);
  final String message;
  @override
  String toString() => message;
}

Duration _envSeconds(String name, int fallback) =>
    Duration(milliseconds: ((double.tryParse(Platform.environment[name] ?? '') ?? fallback) * 1000).round());

final callTimeout = _envSeconds('AI_TESTING_CALL_TIMEOUT', 45);
final loadingWait = _envSeconds('AI_TESTING_LOADING_WAIT', 15);

void _log(String message) => stderr.writeln('[flutter_ai_testing] $message');

/// One marionette_mcp process, connected to one app.
class Marionette {
  Marionette._(this._process) {
    _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            try {
              final msg = jsonDecode(line) as Map<String, Object?>;
              final pending = _pending.remove(msg['id']);
              pending?.complete(msg);
            } catch (_) {}
          },
          onDone: () {
            for (final p in _pending.values) {
              p.completeError(ToolError('marionette_mcp stopped'));
            }
            _pending.clear();
          },
        );
    _process.stderr.drain<void>();
  }

  final Process _process;
  final _pending = <int, Completer<Map<String, Object?>>>{};
  var _id = 0;
  String? uri;
  String? namespace;

  static Future<Marionette> start() async {
    final command = await _marionetteCommand();
    final process = await Process.start(command.first, command.skip(1).toList());
    final m = Marionette._(process);
    await m.request('initialize', {
      'protocolVersion': '2024-11-05',
      'capabilities': {},
      'clientInfo': {'name': 'flutter_ai_testing', 'version': serverVersion},
    });
    m._process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'}));
    return m;
  }

  /// marionette_mcp from this package's dependencies, run by the same Dart as
  /// this server, so its version always matches marionette_flutter in the app.
  /// Falls back to a globally activated marionette_mcp.
  static Future<List<String>> _marionetteCommand() async {
    final lib = await Isolate.resolvePackageUri(Uri.parse('package:marionette_mcp/'));
    final config = await Isolate.packageConfig;
    if (lib != null && config != null) {
      final bin = File.fromUri(lib.resolve('../bin/marionette_mcp.dart'));
      if (bin.existsSync()) {
        return [Platform.resolvedExecutable, '--packages=${config.toFilePath()}', bin.path];
      }
    }
    final global = which('marionette_mcp') ?? '$homeDir/.pub-cache/bin/marionette_mcp';
    if (File(global).existsSync()) return [global];
    throw ToolError('marionette_mcp not found: add flutter_ai_testing to dev_dependencies and run pub get');
  }

  Future<Map<String, Object?>> request(String method, Map<String, Object?> params, {Duration? timeout}) async {
    final id = ++_id;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    _process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params}));
    final reply = await completer.future.timeout(
      timeout ?? callTimeout,
      onTimeout: () {
        _pending.remove(id);
        throw ToolError(
          'no answer from the app within ${(timeout ?? callTimeout).inSeconds}s: it may be in the background, '
          'behind another app, or stopped at a breakpoint. Bring it to the front and retry.',
        );
      },
    );
    final error = reply['error'];
    if (error is Map) throw ToolError('${error['message'] ?? 'marionette error'}');
    return (reply['result'] as Map).cast<String, Object?>();
  }

  Future<Map<String, Object?>> call(String name, Map<String, Object?> args) =>
      request('tools/call', {'name': name, 'arguments': args});

  Future<void> connect(String address) async {
    final result = await call('connect', {'uri': address});
    if (result['isError'] == true) throw ToolError(textOf(result).isEmpty ? 'could not connect' : textOf(result));
    uri = address;
    namespace = null;
  }

  /// Stops marionette_mcp. It may wait on SIGTERM for a graceful shutdown,
  /// so it is killed outright if it is still running after two seconds.
  void close() {
    unawaited(_process.stdin.close().catchError((_) {}));
    _process.kill();
    unawaited(
      _process.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          _process.kill(ProcessSignal.sigkill);
          return -1;
        },
      ),
    );
  }
}

String textOf(Map<String, Object?> result) => [
  for (final c in (result['content'] as List? ?? const []))
    if (c is Map && c['type'] == 'text') '${c['text']}',
].join();

/// An app started (or attached) on one device.
class Session {
  Session(this.device, this.conf);

  final String device;
  final AiTestingConf conf;
  RunningApp? app;
  Marionette? marionette;

  String get state {
    if (app != null && app!.exited) return 'exited (${app!.exitCode})';
    if (marionette?.uri != null) return 'running';
    return app != null ? 'starting' : 'attached';
  }

  Future<bool> tryConnect() async {
    if (marionette?.uri != null) return true;
    final file = conf.uriFile(device);
    if (!file.existsSync()) return false;
    final address = file.readAsStringSync().trim();
    if (address.isEmpty) return false;
    marionette ??= await Marionette.start();
    await marionette!.connect(address);
    return true;
  }

  Future<void> stop() async {
    marionette?.close();
    marionette = null;
    await app?.stop();
  }

  Map<String, Object?> summary() => {
    'device': device,
    'app': conf.appDir.path,
    'state': state,
    'problem': knownProblem(conf.logFile(device)),
  };
}

class McpServer {
  final sessions = <String, Session>{};
  List<Map<String, Object?>>? _passthrough;

  Directory appDirArg(Map<String, Object?> args) {
    final raw = args['app_dir'] as String? ?? Platform.environment['AI_TESTING_APP_DIR'] ?? Directory.current.path;
    final dir = findAppDir(raw.replaceFirst(RegExp(r'^~'), homeDir));
    if (dir == null) throw ToolError('no Flutter app (pubspec.yaml) at or above $raw');
    return dir;
  }

  Session sessionFor(Map<String, Object?> args) {
    final device = args['device'] as String?;
    if (device != null && device.isNotEmpty) {
      return sessions[device] ?? (throw ToolError('no app on $device: call start_app or attach first'));
    }
    final live = sessions.values.where((s) => const {'running', 'attached', 'starting'}.contains(s.state)).toList();
    if (live.length == 1) return live.single;
    if (live.isEmpty) throw ToolError('no app running: call start_app (or attach) first');
    throw ToolError('several apps running, pass device: ${live.map((s) => s.device).toList()}');
  }

  Future<Marionette> connected(Session session) async {
    if (!await session.tryConnect()) {
      throw ToolError('app on ${session.device} is ${session.state}, not connected yet: call app_status');
    }
    return session.marionette!;
  }

  // ------------------------------------------------------------ own tools

  Future<String> listDevices(Map<String, Object?> args) async {
    final dir = findAppDir() ?? Directory.current;
    final command = Launcher(AiTestingConf.load(dir)).flutterCommand();
    final r = await Process.run(runInShell: needsShell(command.first), command.first, [
      ...command.skip(1),
      'devices',
      '--machine',
    ], workingDirectory: dir.path);
    final out = '${r.stdout}';
    final start = out.indexOf('[');
    if (start < 0) throw ToolError('flutter devices failed');
    final devices = (jsonDecode(out.substring(start)) as List).cast<Map>();
    final rows = [
      for (final d in devices)
        if ('${d['targetPlatform']}'.startsWith('android') || '${d['targetPlatform']}'.startsWith('ios'))
          {'id': d['id'], 'name': d['name'], 'platform': d['targetPlatform'], 'emulator': d['emulator']},
    ];
    return const JsonEncoder.withIndent(' ').convert(rows);
  }

  Future<String> startApp(Map<String, Object?> args) async {
    final device = args['device'] as String? ?? '';
    if (device.isEmpty) throw ToolError('pass device (see list_devices)');
    final conf = AiTestingConf.load(appDirArg(args));
    if (!conf.exists) {
      throw ToolError('${conf.appDir.path} has no ai-testing.conf: run `dart run flutter_ai_testing:init` there');
    }
    final wait = Duration(seconds: (args['wait_seconds'] as num?)?.toInt() ?? 300);
    final old = sessions[device];
    if (old != null && const {'running', 'starting'}.contains(old.state)) {
      if (old.conf.appDir.path == conf.appDir.path) return _waitFor(old, wait);
      await old.stop();
    }
    final session = Session(device, conf);
    final extra = switch (args['flutter_args']) {
      final List<Object?> l => l.map((e) => '$e').toList(),
      final String s => s.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList(),
      _ => const <String>[],
    };
    try {
      session.app = await Launcher(conf).start(device, extraArgs: extra);
    } on LaunchError catch (e) {
      throw ToolError(e.message);
    }
    sessions[device] = session;
    _log('starting ${conf.appDir.path} on $device (log: ${conf.logFile(device).path})');
    return _waitFor(session, wait);
  }

  Future<String> _waitFor(Session session, Duration wait) async {
    final deadline = DateTime.now().add(wait);
    while (true) {
      if (await session.tryConnect()) return jsonEncode(session.summary());
      if (session.app?.exited ?? false) throw ToolError(jsonEncode(session.summary()));
      if (DateTime.now().isAfter(deadline)) {
        return jsonEncode({...session.summary(), 'note': 'still starting: call app_status later'});
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Future<String> attach(Map<String, Object?> args) async {
    final device = args['device'] as String? ?? '';
    if (device.isEmpty) throw ToolError('pass device');
    final session = Session(device, AiTestingConf.load(appDirArg(args)));
    if (!await session.tryConnect()) {
      throw ToolError(
        'no saved address ${session.conf.uriFile(device).path}: start the app with start_app or the run command',
      );
    }
    sessions[device] = session;
    return jsonEncode(session.summary());
  }

  Future<String> appStatus(Map<String, Object?> args) async {
    for (final s in sessions.values) {
      if (s.state == 'starting') {
        try {
          await s.tryConnect();
        } on ToolError catch (_) {}
      }
    }
    if (sessions.isEmpty) return 'no apps started';
    return const JsonEncoder.withIndent(' ').convert([for (final s in sessions.values) s.summary()]);
  }

  Future<String> stopApp(Map<String, Object?> args) async {
    final session = sessionFor(args);
    await session.stop();
    sessions.remove(session.device);
    return 'stopped the app on ${session.device}';
  }

  Future<String> whereAmI(Map<String, Object?> args) async {
    final m = await connected(sessionFor(args));
    if (m.namespace == null) {
      final listing = textOf(await m.call('list_custom_extensions', {}));
      final match = RegExp(r'([\w-]+)\.whereAmI').firstMatch(listing);
      if (match == null) {
        throw ToolError('the app registers no <ns>.whereAmI tool: does its entrypoint call runWithAiTesting?');
      }
      m.namespace = match.group(1);
    }
    final body = textOf(await m.call('call_custom_extension', {'extension': '${m.namespace}.whereAmI', 'args': {}}));
    final start = body.indexOf('{');
    if (start < 0) throw ToolError(body.isEmpty ? 'whereAmI failed' : body);
    final answer = (jsonDecode(body.substring(start)) as Map).cast<String, Object?>()
      ..remove('type')
      ..remove('method')
      ..remove('status');
    return jsonEncode(answer);
  }

  Future<String> checkKeysTool(Map<String, Object?> args) async {
    final result = checkKeys(AiTestingConf.load(appDirArg(args)));
    if (!result.ok) throw ToolError(result.lines.join('\n'));
    return result.lines.join('\n');
  }

  Future<String> keyIndexTool(Map<String, Object?> args) async {
    final r = writeKeyIndex(AiTestingConf.load(appDirArg(args)));
    return 'wrote ${r.path} (${r.keys} keys, ${r.pages} pages)';
  }

  /// The open test run per app folder: results from one server session go
  /// into one report until start_new_run is set.
  final _runs = <String, TestRun>{};

  Future<String> listTestCases(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    final area = '${args['area'] ?? ''}'.trim().toLowerCase();
    final cases = loadCases(conf).where((c) => area.isEmpty || c.area.toLowerCase() == area).toList();
    if (cases.isEmpty) {
      throw ToolError(
        'no test cases${area.isEmpty ? '' : ' in area $area'} in ${conf.get('TEST_CASES_DIR', 'test_cases')}/',
      );
    }
    final last = TestRun.load(conf);
    final lastById = {for (final r in last?.current ?? const <TestResult>[]) r.id: r.result};
    return const JsonEncoder.withIndent(' ').convert([
      for (final c in cases) {...c.summary(), if (lastById[c.id] != null) 'lastResult': lastById[c.id]},
    ]);
  }

  Future<String> getTestCase(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    try {
      final c = findCase(conf, '${args['id'] ?? ''}');
      return const JsonEncoder.withIndent(' ').convert({...c.toJson(), 'stepList': c.stepList});
    } on CaseError catch (e) {
      throw ToolError(e.message);
    }
  }

  /// The run results go to: the one in use, else the newest saved run when it
  /// is less than 12 hours old (so a restarted server keeps adding to it),
  /// else a new one.
  TestRun _runFor(AiTestingConf conf, {bool fresh = false}) {
    final key = conf.appDir.path;
    if (fresh) return _runs[key] = TestRun.start(conf);
    return _runs[key] ??= () {
      final last = TestRun.load(conf);
      final started = last == null
          ? null
          : DateTime.tryParse(
              last.id
                  .replaceFirst('_', 'T')
                  .replaceAllMapped(RegExp(r'T(\d\d)-(\d\d)-(\d\d)'), (m) => 'T${m[1]}:${m[2]}:${m[3]}'),
            );
      final recent = started != null && DateTime.now().difference(started) < const Duration(hours: 12);
      return recent ? last! : TestRun.start(conf);
    }();
  }

  /// Takes a screenshot of the running app and saves it in the run's
  /// screenshots folder for case [c]. Returns the saved shots and the images.
  Future<(List<Screenshot>, List<Map<String, Object?>>)> _capture(
    AiTestingConf conf,
    TestRun run,
    TestCase c,
    Map<String, Object?> args,
  ) async {
    if (conf.get('SCREENSHOTS', 'on').toLowerCase() == 'off') {
      throw ToolError('screenshots are turned off for this app (SCREENSHOTS=off in ai-testing.conf)');
    }
    final session = sessionFor(args);
    final blocked = conf
        .get('SCREENSHOT_BLOCK_SCREENS', '')
        .split(',')
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty)
        .toSet();
    if (blocked.isNotEmpty) {
      final visible = ((jsonDecode(await whereAmI({'device': session.device})) as Map)['visibleScreens'] as List? ?? [])
          .map((k) => '$k')
          .toSet();
      final hit = visible.intersection(blocked);
      if (hit.isNotEmpty) {
        throw ToolError('no screenshot: ${hit.join(', ')} is on screen and listed in SCREENSHOT_BLOCK_SCREENS');
      }
    }
    final result = await (await connected(session)).call('take_screenshots', {'inline': true});
    final images = [
      for (final item in (result['content'] as List? ?? const []))
        if (item is Map && item['type'] == 'image' && item['data'] is String) item.cast<String, Object?>(),
    ];
    if (result['isError'] == true || images.isEmpty) throw ToolError('the app returned no screenshot');
    final label = '${args['label'] ?? ''}'.trim();
    final shots = [
      for (var i = 0; i < images.length; i++)
        run.addScreenshot(
          c.id,
          base64Decode(images[i]['data'] as String),
          label: images.length > 1 && label.isNotEmpty ? '$label (view ${i + 1})' : label,
        ),
    ];
    return (shots, images);
  }

  Future<Object> saveScreenshot(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    final run = _runFor(conf);
    final TestCase c;
    try {
      c = findCase(conf, '${args['id'] ?? ''}');
    } on CaseError catch (e) {
      throw ToolError(e.message);
    }
    final (shots, images) = await _capture(conf, run, c, args);
    final paths = shots.map((s) => run.relative(File('${TestRun.dirOf(conf).path}/${s.path}'))).join(', ');
    final text =
        'saved ${shots.length} screenshot(s) for ${c.id}: $paths. '
        'They are added to the report with the next save_test_result for ${c.id}.';
    return {
      'content': [
        {'type': 'text', 'text': text},
        if (args['show'] == true) ...images,
      ],
    };
  }

  Future<String> saveTestResult(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    final key = conf.appDir.path;
    final run = _runFor(conf, fresh: args['start_new_run'] == true);
    try {
      final c = findCase(conf, '${args['id'] ?? ''}');
      if (args['screenshot'] == true) {
        await _capture(conf, run, c, {...args, 'label': args['screenshot_label'] ?? 'Final screen'});
      }
      final live = sessions.values.where((s) => s.conf.appDir.path == key).map((s) => s.device).toList();
      run.add(
        resultFromArgs(c, args, device: live.length == 1 ? live.single : '', screenshots: run.takeScreenshots(c.id)),
      );
    } on CaseError catch (e) {
      throw ToolError(e.message);
    }
    return 'saved. ${run.summaryLine()}. Report: ${run.relative(run.htmlFile)} (also ${run.relative(run.latestFile)})';
  }

  Map<String, Object?> _findingsReply(TestRun run, List<Finding> findings) => {
    'counts': severityCounts(findings),
    'findings': [for (final f in findings) f.toJson()],
    'report': run.relative(run.latestFile),
  };

  Future<String> securityScan(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    final run = _runFor(conf);
    final findings = scanSource(conf);
    run.addSecurity('security_scan', findings);
    return const JsonEncoder.withIndent(' ').convert(_findingsReply(run, findings));
  }

  /// The device to check and whether it is an iOS simulator.
  Future<(String, bool, Launcher)> _deviceFor(AiTestingConf conf, Map<String, Object?> args) async {
    final named = '${args['device'] ?? ''}'.trim();
    final device = named.isNotEmpty ? named : sessionFor(args).device;
    final launcher = Launcher(conf);
    final kind = await launcher.platformOf(device);
    if (kind == DeviceKind.physical) throw ToolError('$device: only Android devices and iOS simulators can be checked');
    return (device, kind == DeviceKind.iosSimulator, launcher);
  }

  Future<String> checkStorageTool(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    final (device, ios, launcher) = await _deviceFor(conf, args);
    final List<Finding> findings;
    try {
      findings = await checkStorage(conf, device: device, ios: ios, adb: launcher.adb);
    } on StateError catch (e) {
      throw ToolError(e.message);
    }
    final run = _runFor(conf);
    run.addSecurity('storage', findings);
    return const JsonEncoder.withIndent(' ').convert(_findingsReply(run, findings));
  }

  Future<String> checkScreenProtectionTool(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    final (device, ios, launcher) = await _deviceFor(conf, args);
    final where = jsonDecode(await whereAmI({'device': device})) as Map;
    final visible = [for (final k in (where['visibleScreens'] as List? ?? const [])) '$k'];
    final findings = await checkScreenProtection(
      conf,
      device: device,
      ios: ios,
      adb: launcher.adb,
      visibleScreens: visible,
    );
    final page = visible.isEmpty ? '${where['location'] ?? ''}' : visible.last;
    final scoped = [
      for (final f in findings)
        Finding(check: f.check, rule: f.rule, severity: f.severity, title: f.title, file: page, detail: f.detail),
    ];
    final run = _runFor(conf);
    run.addSecurity('screen_protection', scoped, scope: page);
    return const JsonEncoder.withIndent(' ').convert(_findingsReply(run, scoped));
  }

  Future<String> fullTestPlan(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    final area = '${args['area'] ?? ''}'.trim().toLowerCase();
    final cases = loadCases(conf).where((c) => area.isEmpty || c.area.toLowerCase() == area).toList();
    if (cases.isEmpty) throw ToolError('no test cases in ${conf.get('TEST_CASES_DIR', 'test_cases')}/');
    final run = _runFor(conf, fresh: true);
    final scan = scanSource(conf);
    run.addSecurity('security_scan', scan);
    final text = cases.map((c) => '${c.preconditions}\n${c.steps}').join('\n').toLowerCase();
    final secure = conf.get('SECURE_SCREENS').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    return const JsonEncoder.withIndent(' ').convert({
      'run': run.id,
      'cases': cases.length,
      'needs': {
        'testAccount': RegExp(r'test account|test_email|signed in').hasMatch(text),
        'testDistrict': text.contains('test_district'),
      },
      'securityScan': severityCounts(scan),
      'phases': [
        ...planCases(cases),
        {
          'phase': 'device_security',
          'how':
              'While signed in: check_storage once, then open each sensitive page the normal way and call '
              'check_screen_protection on it.',
          'pages': secure.isEmpty ? 'pages with account or personal details (SECURE_SCREENS is not set)' : secure,
        },
        {'phase': 'finish', 'how': 'test_report, then stop_app. Reply with the totals, failures and high findings.'},
      ],
      'rules':
          'Save every case with save_test_result as you go. Ask for the account once, at the start. Reach pages by '
          'tapping except in uiOnly cases. Retry a failed step once only if it looks environmental.',
    });
  }

  Future<String> testReport(Map<String, Object?> args) async {
    final conf = AiTestingConf.load(appDirArg(args));
    final id = args['run'] as String?;
    final run = id == null ? (_runs[conf.appDir.path] ?? TestRun.load(conf)) : TestRun.load(conf, id);
    if (run == null) throw ToolError('no test results yet: run a case and call save_test_result');
    run.save();
    return jsonEncode({
      'run': run.id,
      'summary': run.summaryLine(),
      'report': run.htmlFile.path,
      'latest': run.latestFile.path,
    });
  }

  late final Map<String, (Future<Object> Function(Map<String, Object?>), String, Map<String, Object?>)> ownTools = {
    'list_devices': (listDevices, 'Android and iOS devices, emulators and simulators that can run the app.', {}),
    'start_app': (
      startApp,
      "Build, install and launch the app's Marionette entrypoint on a device, grant OS permissions and connect. "
          'Waits up to wait_seconds (default 300); the first build can take minutes. Starting again on the same '
          'device and app just waits for it.',
      {
        'app_dir': {'type': 'string', 'description': "Flutter app folder (default: the server's working directory)"},
        'device': {'type': 'string', 'description': 'Device id from list_devices'},
        'wait_seconds': {'type': 'integer', 'description': 'How long to wait for the app (default 300)'},
        'flutter_args': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': 'Extra flutter run arguments',
        },
      },
    ),
    'attach': (
      attach,
      'Connect to an app already started with `dart run flutter_ai_testing:run` (reads its saved address).',
      {
        'app_dir': {'type': 'string'},
        'device': {'type': 'string'},
      },
    ),
    'app_status': (
      appStatus,
      'State of each started app: starting, running, exited, and a known problem if any. Never returns log text.',
      {},
    ),
    'stop_app': (
      stopApp,
      'Stop the app on a device.',
      {
        'device': {'type': 'string'},
      },
    ),
    'where_am_i': (
      whereAmI,
      'Read-only. Page stack by name, *_screen keys on screen (bottom page first), open dialogs by type, loading, '
          'signed in, and app facts. Call it after every step.',
      {
        'device': {'type': 'string'},
      },
    ),
    'check_keys': (
      checkKeysTool,
      "Check the app's test keys (fails on keys that look like contact data).",
      {
        'app_dir': {'type': 'string'},
      },
    ),
    'list_test_cases': (
      listTestCases,
      "The app's test cases (test_cases/*.md): id, title, area, and the last result if any.",
      {
        'app_dir': {'type': 'string'},
        'area': {'type': 'string', 'description': 'Only cases from test_cases/<area>.md'},
      },
    ),
    'get_test_case': (
      getTestCase,
      'One test case: preconditions, numbered steps and expected results.',
      {
        'app_dir': {'type': 'string'},
        'id': {'type': 'string', 'description': 'Case id, e.g. TC-LOGIN-001'},
      },
    ),
    'save_test_result': (
      saveTestResult,
      'Record the result of a case you ran and update the HTML report (test_results/latest.html). '
          'Running a case again replaces its row. No personal data in notes.',
      {
        'app_dir': {'type': 'string'},
        'id': {'type': 'string', 'description': 'Case id'},
        'result': {
          'type': 'string',
          'enum': TestResult.results,
          'description': 'pass, fail, blocked (could not finish) or skipped',
        },
        'steps': {
          'type': 'array',
          'description': 'One entry per step, in order',
          'items': {
            'type': 'object',
            'properties': {
              'step': {'type': 'string', 'description': 'Short step text'},
              'result': {'type': 'string', 'enum': TestResult.results},
              'note': {'type': 'string', 'description': 'What happened (page keys, messages)'},
            },
            'required': ['result'],
          },
        },
        'notes': {'type': 'string', 'description': 'Summary: what differed from Expected, follow-ups'},
        'device': {'type': 'string', 'description': 'Device (default: the running one)'},
        'start_new_run': {'type': 'boolean', 'description': 'Start a new report instead of adding to this one'},
        'screenshot': {'type': 'boolean', 'description': 'Also save a screenshot of the screen now, for the report'},
        'screenshot_label': {'type': 'string', 'description': 'Caption for that screenshot (default "Final screen")'},
      },
    ),
    'save_screenshot': (
      saveScreenshot,
      "Save a screenshot of the app now for a test case. It appears in that case's row of the HTML report after "
          'the next save_test_result for the case. The image is saved, not returned, unless show is true.',
      {
        'app_dir': {'type': 'string'},
        'id': {'type': 'string', 'description': 'Case id'},
        'label': {'type': 'string', 'description': 'Caption, e.g. "Step 2: login page"'},
        'device': {'type': 'string', 'description': 'Device (default: the running one)'},
        'show': {'type': 'boolean', 'description': 'Also return the image to you (costs tokens)'},
      },
    ),
    'test_report': (
      testReport,
      'Write the HTML report for the current (or a given) run and return its path and totals.',
      {
        'app_dir': {'type': 'string'},
        'run': {'type': 'string', 'description': 'Run id (default: the current or newest run)'},
      },
    ),
    'full_test_plan': (
      fullTestPlan,
      'Start a full test: a new run, the static security scan, and every test case ordered in phases by the state '
          'it starts in, plus the device security checks. Use it when asked to "test everything" or "run a full test".',
      {
        'app_dir': {'type': 'string'},
        'area': {'type': 'string', 'description': 'Only this area (file name without .md)'},
      },
    ),
    'security_scan': (
      securityScan,
      "Scan the app's code (lib/), Android manifest and network config, and iOS Info.plist for hard-coded secrets, "
          'http URLs, logged tokens, debuggable or backup flags, exported components and ATS exceptions. No device '
          'needed. Findings go into the report; secrets themselves are never returned.',
      {
        'app_dir': {'type': 'string'},
      },
    ),
    'check_storage': (
      checkStorageTool,
      'Check what the installed debug build stores on the device (SharedPreferences / NSUserDefaults, local '
          'databases) for tokens or secrets in plain text. Returns key names and findings only, never values. '
          'Run it while signed in.',
      {
        'app_dir': {'type': 'string'},
        'device': {'type': 'string', 'description': 'Device (default: the running one)'},
      },
    ),
    'check_screen_protection': (
      checkScreenProtectionTool,
      'Check whether the page on screen blocks screenshots and the recent-apps preview (Android FLAG_SECURE). '
          'Pages in SECURE_SCREENS must be protected. On iOS it returns what to check by hand.',
      {
        'app_dir': {'type': 'string'},
        'device': {'type': 'string', 'description': 'Device (default: the running one)'},
      },
    ),
    'key_index': (
      keyIndexTool,
      "Regenerate the app's test-key index (docs/test-keys.md by default).",
      {
        'app_dir': {'type': 'string'},
      },
    ),
  };

  /// Marionette's own tools, read once from a throwaway marionette_mcp.
  Future<List<Map<String, Object?>>> passthroughTools() async {
    if (_passthrough != null) return _passthrough!;
    try {
      final probe = await Marionette.start();
      final tools = ((await probe.request('tools/list', {}))['tools'] as List).cast<Map>();
      probe.close();
      _passthrough = [
        for (final t in tools)
          if (!hiddenTools.contains(t['name']))
            {
              'name': t['name'],
              'description': t['description'] ?? '',
              'inputSchema': {
                ...?(t['inputSchema'] as Map?)?.cast<String, Object?>(),
                'type': 'object',
                'properties': {
                  ...?((t['inputSchema'] as Map?)?['properties'] as Map?)?.cast<String, Object?>(),
                  'device': {'type': 'string', 'description': 'Device id; optional when one app is running'},
                },
              },
            },
      ];
    } on Object catch (e) {
      _log('marionette tools unavailable: $e');
      return const [];
    }
    return _passthrough!;
  }

  Future<List<Map<String, Object?>>> listTools() async => [
    for (final e in ownTools.entries)
      {
        'name': e.key,
        'description': e.value.$2,
        'inputSchema': {'type': 'object', 'properties': e.value.$3},
      },
    ...await passthroughTools(),
  ];

  Future<Map<String, Object?>> callTool(String name, Map<String, Object?> args) async {
    final own = ownTools[name];
    if (own != null) {
      final out = await own.$1(args);
      if (out is Map<String, Object?>) return out;
      return {
        'content': [
          {'type': 'text', 'text': '$out'},
        ],
      };
    }
    if (hiddenTools.contains(name)) throw ToolError('$name is managed by this server: use start_app / attach');
    if (!(await passthroughTools()).any((t) => t['name'] == name)) throw ToolError('unknown tool $name');
    final session = sessionFor(args);
    final forwarded = Map<String, Object?>.of(args)..remove('device');
    var result = await (await connected(session)).call(name, forwarded);
    if (actionTools.contains(name) && result['isError'] != true) {
      // Wait for the screen to settle (whereAmI does) and for loading to end,
      // then report where the action led, so the next step never races it.
      try {
        var after = await whereAmI({'device': session.device});
        final deadline = DateTime.now().add(loadingWait);
        while ((jsonDecode(after) as Map)['loading'] == true && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(seconds: 1));
          after = await whereAmI({'device': session.device});
        }
        result = {
          ...result,
          'content': [
            ...(result['content'] as List? ?? const []),
            {'type': 'text', 'text': 'after: $after'},
          ],
        };
      } on ToolError catch (_) {}
    }
    return result;
  }

  // ------------------------------------------------------------ MCP loop

  void _reply(Object? id, {Object? result, Map<String, Object?>? error}) {
    stdout.writeln(jsonEncode({'jsonrpc': '2.0', 'id': id, if (error != null) 'error': error else 'result': result}));
  }

  Future<void> handle(Map<String, Object?> msg) async {
    final id = msg['id'];
    final method = msg['method'];
    final params = (msg['params'] as Map?)?.cast<String, Object?>() ?? const {};
    if (id == null) return; // notification
    switch (method) {
      case 'initialize':
        _reply(
          id,
          result: {
            'protocolVersion': params['protocolVersion'] ?? '2024-11-05',
            'capabilities': {'tools': {}},
            'serverInfo': {'name': 'flutter_ai_testing', 'version': serverVersion},
            'instructions': instructions,
          },
        );
      case 'ping':
        _reply(id, result: {});
      case 'tools/list':
        _reply(id, result: {'tools': await listTools()});
      case 'tools/call':
        final name = '${params['name']}';
        try {
          _reply(id, result: await callTool(name, (params['arguments'] as Map?)?.cast<String, Object?>() ?? {}));
        } on ToolError catch (e) {
          _reply(
            id,
            result: {
              'content': [
                {'type': 'text', 'text': e.message},
              ],
              'isError': true,
            },
          );
        } on Object catch (e) {
          _log('$name failed: $e');
          _reply(
            id,
            result: {
              'content': [
                {'type': 'text', 'text': 'internal error: ${e.runtimeType}'},
              ],
              'isError': true,
            },
          );
        }
      default:
        _reply(id, error: {'code': -32601, 'message': 'method not found: $method'});
    }
  }

  /// Serves MCP over stdin/stdout until stdin closes, then stops the apps it
  /// started (attached apps keep running).
  Future<void> serve() async {
    var queue = Future<void>.value();
    await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      final Map<String, Object?> msg;
      try {
        msg = (jsonDecode(line) as Map).cast<String, Object?>();
      } catch (_) {
        continue;
      }
      // One request at a time, in order.
      queue = queue.then((_) => handle(msg));
    }
    await queue;
    for (final s in sessions.values.toList()) {
      if (s.app != null) await s.stop();
      s.marionette?.close();
    }
  }
}
