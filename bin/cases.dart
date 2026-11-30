// `dart run flutter_ai_testing:cases list|show <id>|report [run]`: the app's
// test cases (test_cases/*.md) and the HTML report of their results.
import 'dart:io';

import 'package:flutter_ai_testing/src/cli/conf.dart';
import 'package:flutter_ai_testing/src/cli/test_cases.dart';

void main(List<String> args) {
  final dir = findAppDir();
  if (dir == null || args.isEmpty || !const {'list', 'show', 'report'}.contains(args.first)) {
    stderr.writeln(
      'usage (in a Flutter app): dart run flutter_ai_testing:cases list [area] | show <id> | report [run]',
    );
    exit(64);
  }
  final conf = AiTestingConf.load(dir);
  try {
    switch (args.first) {
      case 'list':
        final area = args.length > 1 ? args[1].toLowerCase() : '';
        final cases = loadCases(conf).where((c) => area.isEmpty || c.area.toLowerCase() == area).toList();
        for (final c in cases) {
          stdout.writeln('${c.id.padRight(18)} ${c.area.padRight(12)} ${c.title}');
        }
        stdout.writeln('${cases.length} cases');
      case 'show':
        if (args.length < 2) throw CaseError('show needs a case id');
        final c = findCase(conf, args[1]);
        stdout
          ..writeln('${c.id}: ${c.title}  (${c.file})')
          ..writeln('\nPreconditions: ${c.preconditions}')
          ..writeln('\nSteps\n${c.steps}')
          ..writeln('\nExpected\n${c.expected}');
        if (c.notes.isNotEmpty) stdout.writeln('\nNotes: ${c.notes}');
      case 'report':
        final run = TestRun.load(conf, args.length > 1 ? args[1] : null);
        if (run == null) throw CaseError('no test results yet in ${conf.get('RESULTS_DIR', 'test_results')}/');
        run.save();
        stdout.writeln('${run.summaryLine()}\nreport: ${run.relative(run.htmlFile)}');
    }
  } on CaseError catch (e) {
    stderr.writeln(e.message);
    exit(1);
  }
}
