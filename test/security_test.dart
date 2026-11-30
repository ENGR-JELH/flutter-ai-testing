import 'dart:io';

import 'package:flutter_ai_testing/src/cli/conf.dart';
import 'package:flutter_ai_testing/src/cli/security.dart';
import 'package:flutter_ai_testing/src/cli/test_cases.dart';
import 'package:flutter_test/flutter_test.dart';

// Made-up values, assembled at run time so no literal in the repo looks like a
// real credential.
final _awsKey = 'AKIA${'Q' * 16}';
final _jwt = 'eyJ${'a' * 12}.eyJ${'b' * 12}.${'c' * 12}';
final _googleKey = 'AIza${'x' * 35}';

void main() {
  late Directory app;
  late AiTestingConf conf;

  void write(String path, String text) => File('${app.path}/$path')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  setUp(() {
    app = Directory.systemTemp.createTempSync('ai_testing_security');
    write('pubspec.yaml', 'name: demo\n');
    write('ai-testing.conf', 'APP_ID=com.example.demo\nSECURITY_IGNORE=insecure-http:lib/dev.dart\n');
    write('lib/api.dart', '''
const awsKey = '$_awsKey';
const session = '$_jwt';
const apiSecret = 'Zq8Lw2Rt5Yp1Xc7V';
const passwordKey = 'login_password_field';
final url = 'http://api.example.com/v1';
final local = 'http://localhost:8080';
void f(String token) { print('token: \$token'); }
// const commented = '$_awsKey';
''');
    write('lib/dev.dart', "final dev = 'http://staging.example.com';\n");
    write('lib/firebase_options.dart', "const apiKey = '$_googleKey';\n");
    write('lib/.env', 'SECRET=$_awsKey\n');
    write('android/app/src/main/AndroidManifest.xml', '''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <application android:label="demo" android:usesCleartextTraffic="true" android:networkSecurityConfig="@xml/net">
    <activity android:name=".MainActivity" android:exported="true">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
    </activity>
    <receiver android:name=".Open" android:exported="true"/>
    <service android:name=".Guarded" android:exported="true" android:permission="com.example.P"/>
  </application>
</manifest>
''');
    write('android/app/src/main/res/xml/net.xml', '''
<network-security-config>
  <domain-config cleartextTrafficPermitted="true"><domain>old.example.com</domain></domain-config>
  <debug-overrides><trust-anchors/></debug-overrides>
</network-security-config>
''');
    write('ios/Runner/Info.plist', '''
<dict>
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict>
''');
    conf = AiTestingConf.load(app);
  });
  tearDown(() => app.deleteSync(recursive: true));

  test('the static scan finds secrets, http, logged tokens and platform flags, never quoting values', () {
    final findings = scanSource(conf);
    final rules = {for (final f in findings) '${f.rule}@${f.where}'};

    expect(rules, contains('secret-aws-key@lib/api.dart:1'));
    expect(rules, contains('secret-jwt@lib/api.dart:2'));
    expect(rules, contains('secret-hardcoded@lib/api.dart:3'));
    expect(rules, contains('insecure-http@lib/api.dart:5'));
    expect(rules, contains('log-sensitive@lib/api.dart:7'));
    expect(rules, contains('android-cleartext@android/app/src/main/AndroidManifest.xml:2'));
    expect(rules, contains('android-allow-backup@android/app/src/main/AndroidManifest.xml:2'));
    expect(rules, contains('android-cleartext@android/app/src/main/res/xml/net.xml:2'));
    expect(rules, contains('android-exported@android/app/src/main/AndroidManifest.xml:9'));
    expect(rules, contains('ios-ats-disabled@ios/Runner/Info.plist:3'));

    // Identifiers, localhost, comments, ignored files, the launcher and guarded components are not findings.
    expect(rules.where((r) => r.contains('api.dart:4')), isEmpty);
    expect(rules.where((r) => r.contains('api.dart:6') || r.contains('api.dart:8')), isEmpty);
    expect(rules.where((r) => r.contains('lib/dev.dart')), isEmpty);
    expect(rules.where((r) => r.contains('.env')), isEmpty);
    expect(findings.where((f) => f.title.contains('MainActivity') || f.title.contains('Guarded')), isEmpty);

    final firebase = findings.singleWhere((f) => f.file == 'lib/firebase_options.dart');
    expect(firebase.severity, 'info');
    expect(findings.first.severity, 'high');

    final all = findings.map((f) => f.toJson().toString()).join();
    for (final secret in [_awsKey, _jwt, _googleKey, 'Zq8Lw2Rt5Yp1Xc7V']) {
      expect(all, isNot(contains(secret)));
    }
  });

  test('stored values are classified by shape, and only key names are reported', () {
    final prefs = parsePrefsXml('''
<map>
  <string name="flutter.uatezToken">$_jwt</string>
  <string name="flutter.authSession">${'k3Y' * 12}</string>
  <string name="flutter.lastPasswordChange">2026-11-30</string>
  <string name="flutter.deviceId">${'a1b2' * 10}</string>
  <string name="flutter.theme">dark &amp; light</string>
  <string name="flutter.list">VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu${'Q' * 40}</string>
</map>''');
    expect(prefs['flutter.theme'], 'dark & light');

    final findings = classifyStored('shared_prefs/FlutterSharedPreferences.xml', prefs);
    final byKey = {
      for (final f in findings)
        if (f.title.contains('`')) f.title.split('`')[1]: f,
    };
    expect(byKey['uatezToken']!.severity, 'high');
    expect(byKey['authSession']!.severity, 'high');
    expect(byKey['lastPasswordChange']!.severity, 'medium');
    expect(findings.singleWhere((f) => f.rule == 'storage-token-like').detail, contains('`deviceId`'));
    expect(byKey.containsKey('theme'), isFalse);
    expect(byKey.containsKey('list'), isFalse);
    expect(findings.map((f) => f.toJson().toString()).join(), isNot(contains(_jwt)));

    final secure = classifyStored('shared_prefs/FlutterSecureStorage.xml', {'a': _jwt});
    expect(secure.single.rule, 'storage-encrypted');
  });

  test('FLAG_SECURE is read from dumpsys for the app window only', () {
    const dump = '''
WINDOW MANAGER WINDOWS (dumpsys window windows)
  Window #3 Window{1 u0 com.other.app/com.other.Main}:
    mAttrs={(0,0)(fillxfill) fl=LAYOUT_IN_SCREEN SECURE}
  Window #4 Window{2 u0 com.example.demo/com.example.demo.MainActivity}:
    mAttrs={(0,0)(fillxfill) sim={adjust=resize} ty=BASE_APPLICATION fmt=TRANSLUCENT
      fl=LAYOUT_IN_SCREEN LAYOUT_INSET_DECOR SPLIT_TOUCH HARDWARE_ACCELERATED DRAWS_SYSTEM_BAR_BACKGROUNDS}
''';
    expect(windowIsSecure(dump, 'com.example.demo'), isFalse);
    expect(windowIsSecure(dump.replaceFirst('SPLIT_TOUCH', 'SECURE SPLIT_TOUCH'), 'com.example.demo'), isTrue);
    expect(windowIsSecure(dump, 'com.missing'), isNull);
  });

  test('a full-test plan orders cases by the state they start in', () {
    write('test_cases/mixed.md', '''
## TC-MIX-001: Change district
**Preconditions:** signed in.
**Steps**
1. Choose TEST_DISTRICT.
**Expected**
- ok

## TC-MIX-002: Login page
**Preconditions:** signed out.
**Steps**
1. Look.
**Expected**
- ok

## TC-MIX-003: Profile
**Preconditions:** signed in with the test account.
**Steps**
1. Open profile.
**Expected**
- ok

## TC-E2E-001: Everything
**Preconditions:** signed out.
**Steps**
1. Sign in and visit all.
**Expected**
- ok
''');
    final plan = planCases(loadCases(conf));
    List<String> ids(String phase) => [
      for (final c in (plan.firstWhere((p) => p['phase'] == phase)['cases'] as List)) '${(c as Map)['id']}',
    ];
    expect(plan.map((p) => p['phase']), ['signed_out', 'signed_in', 'signed_in_changes_data', 'walkthroughs']);
    expect(ids('signed_out'), ['TC-MIX-002']);
    expect(ids('signed_in'), ['TC-MIX-003']);
    expect(ids('signed_in_changes_data'), ['TC-MIX-001']);
    expect(ids('walkthroughs'), ['TC-E2E-001']);
  });

  test('security findings are saved with the run and shown in the report', () {
    final run = TestRun.start(conf, now: DateTime(2026, 11, 30, 10));
    run.addSecurity('security_scan', scanSource(conf));
    run.addSecurity('screen_protection', [
      Finding(check: 'screen_protection', rule: 'screen-protected', severity: 'info', title: 'ok', file: 'a_screen'),
    ], scope: 'a_screen');
    final html = run.latestFile.readAsStringSync();
    expect(html, contains('Security checks'));
    expect(html, contains('Code and config scan'));
    expect(html, contains('Screen protection'));
    expect(html, contains('Needs attention'));
    expect(html, isNot(contains(_awsKey)));
    expect(TestRun.load(conf)!.security, isNotEmpty);
    expect(run.summaryLine(), contains('security:'));
  });
}
