// `dart run flutter_ai_testing:security scan`: the static security scan of the
// app's code and platform config. Exits 1 when a high finding is left, so CI
// can run it. Findings never include the secret itself.
import 'dart:io';

import 'package:flutter_ai_testing/src/cli/conf.dart';
import 'package:flutter_ai_testing/src/cli/security.dart';

void main(List<String> args) {
  final dir = findAppDir();
  if (dir == null || args.isEmpty || args.first != 'scan') {
    stderr.writeln('usage (in a Flutter app): dart run flutter_ai_testing:security scan [--fail-on high|medium|low]');
    exit(64);
  }
  final i = args.indexOf('--fail-on');
  final failOn = i >= 0 && i + 1 < args.length ? args[i + 1] : 'high';
  final limit = Finding.severities.indexOf(failOn);
  if (limit < 0 || failOn == 'info') {
    stderr.writeln('--fail-on must be high, medium or low');
    exit(64);
  }
  final findings = scanSource(AiTestingConf.load(dir));
  for (final f in findings) {
    stdout.writeln('${f.severity.toUpperCase().padRight(6)} ${f.rule.padRight(24)} ${f.where.padRight(44)} ${f.title}');
  }
  final c = severityCounts(findings);
  stdout.writeln(
    '${findings.length} findings: ${c['high']} high, ${c['medium']} medium, ${c['low']} low, ${c['info']} info',
  );
  final failing = findings.where((f) => Finding.severities.indexOf(f.severity) <= limit).length;
  if (failing > 0) exit(1);
}
