// Security checks: a static scan of the app's code and platform config, a
// look at what the installed app stores on the device, and whether a page is
// protected from screenshots. Findings never contain a secret or a stored
// value: only the rule, where it is and what to do.
import 'dart:convert';
import 'dart:io';

import 'conf.dart';

/// One security finding.
class Finding {
  Finding({
    required this.check,
    required this.rule,
    required this.severity,
    required this.title,
    this.file = '',
    this.line = 0,
    this.detail = '',
  });

  factory Finding.fromJson(Map<String, Object?> j) => Finding(
    check: '${j['check']}',
    rule: '${j['rule']}',
    severity: '${j['severity']}',
    title: '${j['title']}',
    file: '${j['file'] ?? ''}',
    line: (j['line'] as num?)?.toInt() ?? 0,
    detail: '${j['detail'] ?? ''}',
  );

  /// Highest first.
  static const severities = ['high', 'medium', 'low', 'info'];

  /// `security_scan`, `storage` or `screen_protection`.
  final String check;
  final String rule, severity, title, file, detail;
  final int line;

  String get where => file.isEmpty ? '' : (line > 0 ? '$file:$line' : file);

  Map<String, Object?> toJson() => {
    'check': check,
    'rule': rule,
    'severity': severity,
    'title': title,
    if (file.isNotEmpty) 'file': file,
    if (line > 0) 'line': line,
    if (detail.isNotEmpty) 'detail': detail,
  };
}

/// Counts per severity, highest first.
Map<String, int> severityCounts(Iterable<Finding> findings) => {
  for (final s in Finding.severities) s: findings.where((f) => f.severity == s).length,
};

/// Files the scan never opens: secrets and signing material the agent must not
/// see, even to check them.
bool isForbiddenFile(String path) {
  final name = path.split(RegExp(r'[\\/]')).last;
  if (name.startsWith('.env') && name != '.env.example') return true;
  if (const {'google-services.json', 'GoogleService-Info.plist', 'key.properties'}.contains(name)) return true;
  return RegExp(r'\.(jks|keystore|p8|p12|pem|mobileprovision|provisionprofile)$').hasMatch(name);
}

/// `SECURITY_IGNORE` in ai-testing.conf: comma-separated `rule` or
/// `rule:path` entries for accepted risks.
bool _ignored(AiTestingConf conf, Finding f) {
  for (final entry in conf.get('SECURITY_IGNORE').split(',').map((e) => e.trim()).where((e) => e.isNotEmpty)) {
    final i = entry.indexOf(':');
    final rule = i < 0 ? entry : entry.substring(0, i);
    final path = i < 0 ? '' : entry.substring(i + 1);
    if (rule == f.rule && (path.isEmpty || f.file == path || f.file.startsWith('$path/'))) return true;
  }
  return false;
}

class _Rule {
  const _Rule(this.id, this.severity, this.title, this.pattern, this.detail);
  final String id, severity, title, detail;
  final RegExp pattern;
}

final _secretRules = [
  _Rule(
    'secret-private-key',
    'high',
    'Private key in the source',
    RegExp(r'-----BEGIN (RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----'),
    'Remove it, rotate the key, and load it from a secure place at build or run time.',
  ),
  _Rule(
    'secret-aws-key',
    'high',
    'AWS access key id',
    RegExp(r'\b(AKIA|ASIA)[0-9A-Z]{16}\b'),
    'Remove and rotate it. Apps should get short-lived credentials from a backend.',
  ),
  _Rule(
    'secret-github-token',
    'high',
    'GitHub token',
    RegExp(r'\bgh[pousr]_[A-Za-z0-9]{36,}\b'),
    'Remove and revoke it.',
  ),
  _Rule(
    'secret-slack-token',
    'high',
    'Slack token',
    RegExp(r'\bxox[abprs]-[A-Za-z0-9-]{10,}'),
    'Remove and revoke it.',
  ),
  _Rule(
    'secret-stripe-key',
    'high',
    'Stripe secret key',
    RegExp(r'\b[sr]k_live_[0-9A-Za-z]{20,}'),
    'Remove and roll it: secret keys belong on a server only.',
  ),
  _Rule(
    'secret-jwt',
    'high',
    'JSON web token in the source',
    RegExp(r'\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'),
    'A token in the app works for anyone who unpacks it. Remove it and revoke it.',
  ),
  _Rule(
    'secret-google-api-key',
    'medium',
    'Google API key',
    RegExp(r'\bAIza[0-9A-Za-z_-]{35}\b'),
    'Restrict the key to this app (package name / bundle id and SHA) and to the APIs it needs in Google Cloud.',
  ),
];

final _assignment = RegExp(
  r'''\b([A-Za-z_]*(?:api_?key|apikey|secret|client_?secret|password|passwd|access_?token|auth_?token|private_?key)[A-Za-z_]*)\s*[:=]\s*(?:const\s+)?(['"])([^'"\s$]{8,})\2''',
  caseSensitive: false,
);
final _identifier = RegExp(r'^[a-z0-9_.]+$');
final _httpUrl = RegExp(r'''['"]http://([^'"/\s:]+)''');
const _localHosts = {
  'localhost',
  '127.0.0.1',
  '10.0.2.2',
  '0.0.0.0',
  'www.w3.org',
  'schemas.android.com',
  'ns.adobe.com',
};
final _logCall = RegExp(
  r'\b(print|debugPrint|log|logger\.\w+|Logger\.\w+|\w+\.(?:log|info|warn|warning|debug|error))\s*\(',
);
final _sensitiveWord = RegExp(r'token|password|passwd|secret|authorization|bearer|cookie', caseSensitive: false);

/// Scans the app's Dart code (`SECURITY_SCAN_DIRS`, default `lib`), its
/// Android manifest and network security config, and its iOS Info.plist.
List<Finding> scanSource(AiTestingConf conf) {
  final app = conf.appDir.path;
  final findings = <Finding>[];
  String rel(File f) => f.path.substring(app.length + 1).replaceAll(r'\', '/');

  void add(Finding f) {
    if (!_ignored(conf, f)) findings.add(f);
  }

  final dirs = conf.get('SECURITY_SCAN_DIRS', 'lib').split(',').map((d) => d.trim()).where((d) => d.isNotEmpty);
  for (final d in dirs) {
    final dir = Directory('$app/$d');
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || isForbiddenFile(file.path)) continue;
      final path = rel(file);
      final generated = path.endsWith('.g.dart') || path.contains('/l10n/app_localizations');
      if (generated) continue;
      final firebaseOptions = path.endsWith('firebase_options.dart');
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final code = line.trimLeft();
        if (code.startsWith('//') || code.startsWith('///') || code.startsWith('*')) continue;
        for (final r in _secretRules) {
          if (!r.pattern.hasMatch(line)) continue;
          final public = r.id == 'secret-google-api-key' && firebaseOptions;
          add(
            Finding(
              check: 'security_scan',
              rule: r.id,
              severity: public ? 'info' : r.severity,
              title: public ? 'Firebase client API key' : r.title,
              file: path,
              line: i + 1,
              detail: public
                  ? 'Firebase client keys ship in every app by design. Make sure the key is restricted in Google Cloud and the Firebase security rules are locked down.'
                  : r.detail,
            ),
          );
        }
        for (final m in _assignment.allMatches(line)) {
          final value = m.group(3)!;
          // Key names, test keys and other identifiers, not secrets.
          if (_identifier.hasMatch(value) || value.contains('_field') || value.contains('_screen')) continue;
          if (_secretRules.any((r) => r.pattern.hasMatch(value))) continue;
          add(
            Finding(
              check: 'security_scan',
              rule: 'secret-hardcoded',
              severity: 'medium',
              title: 'Hard-coded value for `${m.group(1)}`',
              file: path,
              line: i + 1,
              detail:
                  'If this is a real secret, move it out of the app. Anything in the app can be read by unpacking it.',
            ),
          );
        }
        for (final m in _httpUrl.allMatches(line)) {
          if (_localHosts.contains(m.group(1)!.toLowerCase())) continue;
          add(
            Finding(
              check: 'security_scan',
              rule: 'insecure-http',
              severity: 'medium',
              title: 'Plain http:// URL (${m.group(1)})',
              file: path,
              line: i + 1,
              detail: 'Traffic over http can be read and changed on the network. Use https.',
            ),
          );
        }
        if (_logCall.hasMatch(line) && _sensitiveWord.hasMatch(line)) {
          add(
            Finding(
              check: 'security_scan',
              rule: 'log-sensitive',
              severity: 'low',
              title: 'Log call mentions a token, password or secret',
              file: path,
              line: i + 1,
              detail: 'Check that the value itself is never logged: logs end up on the device and in crash reports.',
            ),
          );
        }
      }
    }
  }

  _scanAndroid(conf, add, rel);
  _scanIos(conf, add, rel);
  findings.sort((a, b) => Finding.severities.indexOf(a.severity).compareTo(Finding.severities.indexOf(b.severity)));
  return findings;
}

int _lineAt(String text, int offset) => '\n'.allMatches(text.substring(0, offset)).length + 1;

void _scanAndroid(AiTestingConf conf, void Function(Finding) add, String Function(File) rel) {
  final manifest = File('${conf.appDir.path}/android/app/src/main/AndroidManifest.xml');
  if (!manifest.existsSync()) return;
  final text = manifest.readAsStringSync();
  final path = rel(manifest);
  Finding f(String rule, String severity, String title, int offset, String detail) => Finding(
    check: 'security_scan',
    rule: rule,
    severity: severity,
    title: title,
    file: path,
    line: _lineAt(text, offset),
    detail: detail,
  );

  final app = RegExp(r'<application\b[^>]*>', dotAll: true).firstMatch(text);
  if (app != null) {
    final tag = app.group(0)!;
    String? attr(String name) => RegExp('android:$name\\s*=\\s*"([^"]*)"').firstMatch(tag)?.group(1);
    if (attr('debuggable') == 'true') {
      add(
        f(
          'android-debuggable',
          'high',
          'android:debuggable="true" in the main manifest',
          app.start,
          'Release builds must not be debuggable: anyone can attach a debugger and read app data. Remove the attribute.',
        ),
      );
    }
    if (attr('usesCleartextTraffic') == 'true') {
      add(
        f(
          'android-cleartext',
          'high',
          'Cleartext (http) traffic allowed',
          app.start,
          'Remove android:usesCleartextTraffic="true", or allow only the hosts that need it in a network security config.',
        ),
      );
    }
    final backup = attr('allowBackup');
    if (backup != 'false') {
      final rules = attr('dataExtractionRules') != null || attr('fullBackupContent') != null;
      add(
        f(
          'android-allow-backup',
          rules ? 'low' : 'medium',
          backup == null ? 'android:allowBackup is not set (backups are on)' : 'android:allowBackup="true"',
          app.start,
          rules
              ? 'Backups are on with rules: check the rules exclude tokens and caches.'
              : 'App data, tokens included, can be copied by backup. Set android:allowBackup="false" or add dataExtractionRules that exclude them.',
        ),
      );
    }
    final nsc = attr('networkSecurityConfig');
    if (nsc != null && nsc.startsWith('@xml/')) {
      final file = File('${conf.appDir.path}/android/app/src/main/res/xml/${nsc.substring(5)}.xml');
      if (file.existsSync()) {
        final x = file.readAsStringSync();
        for (final m in RegExp(r'cleartextTrafficPermitted\s*=\s*"true"').allMatches(x)) {
          final before = x.substring(0, m.start);
          final inDebug = before.lastIndexOf('<debug-overrides') > before.lastIndexOf('</debug-overrides>');
          if (inDebug) continue;
          final base = before.lastIndexOf('<base-config') > before.lastIndexOf('<domain-config');
          add(
            Finding(
              check: 'security_scan',
              rule: 'android-cleartext',
              severity: base ? 'high' : 'medium',
              title: base ? 'Cleartext traffic allowed for every host' : 'Cleartext traffic allowed for some hosts',
              file: rel(file),
              line: _lineAt(x, m.start),
              detail: 'Use https for every host. Keep http only for local development, under <debug-overrides>.',
            ),
          );
        }
      }
    }
  }

  final component = RegExp(r'<(activity|activity-alias|service|receiver|provider)\b[^>]*>', dotAll: true);
  for (final m in component.allMatches(text)) {
    final tag = m.group(0)!;
    final kind = m.group(1)!;
    if (!RegExp(r'android:exported\s*=\s*"true"').hasMatch(tag)) continue;
    if (RegExp(r'android:permission\s*=').hasMatch(tag)) continue;
    final close = tag.endsWith('/>') ? m.end : text.indexOf('</$kind>', m.end);
    final body = close < 0 ? '' : text.substring(m.end, close);
    final launcher = body.contains('android.intent.action.MAIN') && body.contains('android.intent.category.LAUNCHER');
    final name = RegExp(r'android:name\s*=\s*"([^"]*)"').firstMatch(tag)?.group(1) ?? kind;
    if (launcher) {
      if (body.contains('android.intent.category.BROWSABLE')) {
        add(
          f(
            'android-deep-link',
            'info',
            'Deep links open $name',
            m.start,
            'Any app or web page can open these links: check the app validates every link and never acts on it without the user.',
          ),
        );
      }
      continue;
    }
    add(
      f(
        'android-exported',
        body.contains('android.intent.category.BROWSABLE') ? 'info' : 'medium',
        'Exported $kind $name has no permission',
        m.start,
        'Other apps can start it. Set android:exported="false" if only this app uses it, or protect it with a permission.',
      ),
    );
  }
}

void _scanIos(AiTestingConf conf, void Function(Finding) add, String Function(File) rel) {
  final plist = File('${conf.appDir.path}/ios/Runner/Info.plist');
  if (!plist.existsSync()) return;
  final text = plist.readAsStringSync();
  void check(String key, String rule, String severity, String title, String detail) {
    for (final m in RegExp('<key>$key</key>\\s*<true\\s*/>').allMatches(text)) {
      add(
        Finding(
          check: 'security_scan',
          rule: rule,
          severity: severity,
          title: title,
          file: rel(plist),
          line: _lineAt(text, m.start),
          detail: detail,
        ),
      );
    }
  }

  check(
    'NSAllowsArbitraryLoads',
    'ios-ats-disabled',
    'high',
    'App Transport Security is off (NSAllowsArbitraryLoads)',
    'The app may load anything over http. Remove it and add exceptions only for the hosts that need them.',
  );
  check(
    'NSAllowsArbitraryLoadsInWebContent',
    'ios-ats-web',
    'medium',
    'http allowed in web views (NSAllowsArbitraryLoadsInWebContent)',
    'Web views may load pages over http. Remove it unless the app must show arbitrary web pages.',
  );
  check(
    'NSExceptionAllowsInsecureHTTPLoads',
    'ios-ats-exception',
    'medium',
    'http allowed for a domain (NSExceptionAllowsInsecureHTTPLoads)',
    'Check the domain needs it, and move it to https.',
  );
}

// ------------------------------------------------------------ device storage

final _sensitiveName = RegExp(
  r'token|password|passwd|secret|credential|session|jwt|cookie|api_?key|refresh|auth',
  caseSensitive: false,
);
final _jwt = RegExp(r'^eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}$');
final _tokenLike = RegExp(r'^[A-Za-z0-9+/=_.-]{32,}$');

/// What a stored value looks like, without saying what it is: `jwt`,
/// `token-like`, `empty` or `other`.
String valueShape(String value) {
  final v = value.trim();
  if (v.isEmpty) return 'empty';
  // shared_preferences' own encoding of lists and doubles.
  if (v.startsWith('VGhpcyBpcyB0aGUgcHJlZml4')) return 'other';
  if (_jwt.hasMatch(v)) return 'jwt';
  final mixed = RegExp(r'[A-Z]').hasMatch(v) && RegExp(r'[a-z]').hasMatch(v) && RegExp(r'[0-9]').hasMatch(v);
  final hex = RegExp(r'^[0-9a-fA-F]{32,}$').hasMatch(v);
  if (_tokenLike.hasMatch(v) && (mixed || hex)) return 'token-like';
  return 'other';
}

/// Classifies stored key/value pairs. Only key names reach the findings.
List<Finding> classifyStored(String file, Map<String, String> entries) {
  final findings = <Finding>[];
  final idLike = <String>[];
  if (file.contains('FlutterSecureStorage')) {
    findings.add(
      Finding(
        check: 'storage',
        rule: 'storage-encrypted',
        severity: 'info',
        title: '${entries.length} value(s) in flutter_secure_storage',
        file: file,
        detail: 'Encrypted with the Android Keystore: the expected place for tokens.',
      ),
    );
    return findings;
  }
  for (final e in entries.entries) {
    final name = e.key.replaceFirst(RegExp(r'^flutter\.'), '');
    final shape = valueShape(e.value);
    if (shape == 'empty') continue;
    final sensitive = _sensitiveName.hasMatch(name);
    if (shape == 'jwt' || (sensitive && shape == 'token-like')) {
      findings.add(
        Finding(
          check: 'storage',
          rule: 'storage-plain-token',
          severity: 'high',
          title: 'Token stored in plain text: `$name`',
          file: file,
          detail:
              'Anyone with the device backup or a rooted phone can read it. Keep tokens in the Keychain / Keystore (flutter_secure_storage).',
        ),
      );
    } else if (sensitive && !RegExp(r'^(true|false|[0-9.]+)$').hasMatch(e.value.trim())) {
      findings.add(
        Finding(
          check: 'storage',
          rule: 'storage-sensitive-name',
          severity: 'medium',
          title: 'Sensitive-looking key in plain storage: `$name`',
          file: file,
          detail: 'The value was not shown. Check it holds no secret; if it does, move it to secure storage.',
        ),
      );
    } else if (shape == 'token-like') {
      idLike.add(name);
    }
  }
  if (idLike.isNotEmpty) {
    findings.add(
      Finding(
        check: 'storage',
        rule: 'storage-token-like',
        severity: 'info',
        title: '${idLike.length} value(s) look like ids or hashes',
        file: file,
        detail:
            'Keys: ${idLike.take(12).map((k) => '`$k`').join(', ')}${idLike.length > 12 ? ', ...' : ''}. Values not shown. Fine for ids, hashes and caches; check none is a credential.',
      ),
    );
  }
  return findings;
}

/// `<string name="k">v</string>` entries of a SharedPreferences XML file.
Map<String, String> parsePrefsXml(String xml) {
  String unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#10;', '\n')
      .replaceAll('&amp;', '&');
  return {
    for (final m in RegExp(r'<string name="([^"]*)">(.*?)</string>', dotAll: true).allMatches(xml))
      unescape(m.group(1)!): unescape(m.group(2)!),
  };
}

/// Reads what the installed debug build stores on an Android device or iOS
/// simulator, and classifies it. Values never leave this function.
Future<List<Finding>> checkStorage(
  AiTestingConf conf, {
  required String device,
  required bool ios,
  required String adb,
}) async {
  final id = conf.get(ios ? 'IOS_BUNDLE_ID' : 'APP_ID', conf.appId);
  if (id.isEmpty) throw StateError('APP_ID is not set in ai-testing.conf');
  final findings = <Finding>[];
  if (ios) {
    final r = await Process.run('xcrun', ['simctl', 'get_app_container', device, id, 'data']);
    final dir = '${r.stdout}'.trim();
    if (r.exitCode != 0 || dir.isEmpty) throw StateError('the app $id is not installed on simulator $device');
    final prefs = File('$dir/Library/Preferences/$id.plist');
    if (prefs.existsSync()) {
      final j = await Process.run('plutil', ['-convert', 'json', '-o', '-', prefs.path]);
      if (j.exitCode == 0) {
        final map = (jsonDecode('${j.stdout}') as Map).map((k, v) => MapEntry('$k', v is String ? v : ''));
        findings.addAll(classifyStored('Library/Preferences/$id.plist', map));
      }
    }
    findings.addAll(
      _databases([
        for (final sub in ['Documents', 'Library/Application Support'])
          if (Directory('$dir/$sub').existsSync())
            for (final f in Directory('$dir/$sub').listSync(recursive: true).whereType<File>())
              f.path.substring(dir.length + 1),
      ]),
    );
    findings.add(
      Finding(
        check: 'storage',
        rule: 'storage-keychain',
        severity: 'info',
        title: 'Keychain not inspected',
        detail: 'Values in the iOS Keychain (flutter_secure_storage) are encrypted and not listed here.',
      ),
    );
  } else {
    Future<ProcessResult> runAs(List<String> args) => Process.run(adb, ['-s', device, 'shell', 'run-as', id, ...args]);
    final list = await runAs(['find', '.', '-type', 'f']);
    if (list.exitCode != 0) {
      throw StateError('run-as $id failed: the app must be installed as a debug build on $device');
    }
    final files = LineSplitter.split(
      '${list.stdout}',
    ).map((l) => l.trim().replaceFirst(RegExp(r'^\./'), '')).where((l) => l.isNotEmpty).toList();
    for (final f in files.where((f) => f.startsWith('shared_prefs/') && f.endsWith('.xml'))) {
      final r = await runAs(['cat', f]);
      if (r.exitCode == 0) findings.addAll(classifyStored(f, parsePrefsXml('${r.stdout}')));
    }
    findings.addAll(_databases(files));
  }
  if (!findings.any((f) => f.severity != 'info')) {
    findings.insert(
      0,
      Finding(
        check: 'storage',
        rule: 'storage-ok',
        severity: 'info',
        title: 'No tokens or secrets found in plain storage',
      ),
    );
  }
  findings.sort((a, b) => Finding.severities.indexOf(a.severity).compareTo(Finding.severities.indexOf(b.severity)));
  return findings;
}

List<Finding> _databases(List<String> files) => [
  for (final f in files.where((f) => RegExp(r'\.(db|sqlite|sqlite3|hive|realm)$').hasMatch(f)))
    Finding(
      check: 'storage',
      rule: 'storage-database',
      severity: 'info',
      title: 'Local database ${f.split('/').last}',
      file: f,
      detail: 'Not opened. Check it holds no tokens, and that personal data in it is needed offline.',
    ),
];

// ------------------------------------------------------- screen protection

/// Whether the app's focused window on Android has FLAG_SECURE (blocks
/// screenshots, screen recording and the preview in recent apps), from
/// `dumpsys window`. Null when the app's window isn't found.
bool? windowIsSecure(String dumpsys, String appId) {
  final blocks = dumpsys.split(RegExp(r'\n\s*Window #\d+'));
  for (final b in blocks) {
    if (!b.contains('$appId/')) continue;
    final attrs = RegExp(r'fl=([^\n]*)').firstMatch(b)?.group(1) ?? '';
    return RegExp(r'\bSECURE\b').hasMatch(attrs);
  }
  return null;
}

/// Checks the page on screen. [visibleScreens] are its `*_screen` keys; pages
/// listed in `SECURE_SCREENS` must be protected.
Future<List<Finding>> checkScreenProtection(
  AiTestingConf conf, {
  required String device,
  required bool ios,
  required String adb,
  required List<String> visibleScreens,
}) async {
  final page = visibleScreens.isEmpty ? 'this page' : visibleScreens.last;
  if (ios) {
    return [
      Finding(
        check: 'screen_protection',
        rule: 'screen-ios-manual',
        severity: 'info',
        title: 'Not checkable on iOS ($page)',
        detail:
            'iOS has no screenshot flag. Check by hand that sensitive pages are hidden in the app switcher (a blur or cover when the app goes to the background).',
      ),
    ];
  }
  final r = await Process.run(adb, ['-s', device, 'shell', 'dumpsys', 'window', 'windows']);
  final secure = windowIsSecure('${r.stdout}', conf.appId);
  final expected = conf.get('SECURE_SCREENS').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();
  final mustBe = visibleScreens.where(expected.contains).toList();
  if (secure == null) {
    return [
      Finding(
        check: 'screen_protection',
        rule: 'screen-unknown',
        severity: 'info',
        title: "The app's window was not found",
        detail: 'Bring the app to the front and check again.',
      ),
    ];
  }
  if (secure) {
    return [
      Finding(
        check: 'screen_protection',
        rule: 'screen-protected',
        severity: 'info',
        title: '$page is protected (FLAG_SECURE)',
        detail: 'Screenshots, recording and the recent-apps preview are blocked.',
      ),
    ];
  }
  return [
    Finding(
      check: 'screen_protection',
      rule: mustBe.isEmpty ? 'screen-not-protected' : 'screen-should-be-protected',
      severity: mustBe.isEmpty ? 'info' : 'medium',
      title: mustBe.isEmpty
          ? '$page is not protected'
          : '${mustBe.join(', ')} is not protected but is in SECURE_SCREENS',
      detail: mustBe.isEmpty
          ? 'Fine for pages without sensitive data. List pages that must be protected in SECURE_SCREENS.'
          : 'Set FLAG_SECURE while this page is open (for example with a secure-screen plugin), so screenshots and the recent-apps preview hide it.',
    ),
  ];
}
