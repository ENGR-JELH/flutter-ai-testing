import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ai_testing/src/cli/conf.dart';
import 'package:flutter_ai_testing/src/cli/mcp_server.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server with no device or marionette behind it.
class FakeServer extends McpServer {
  FakeServer(this.out, {super.clock}) : super(writeLine: out.add);

  final List<String> out;
  final started = <String>[];
  final gates = <String, Completer<void>>{};
  final actions = <String>[];
  final failOn = <String>{};
  var fetches = 0;
  late final Session session = Session('dev', AiTestingConf.load(Directory.systemTemp.createTempSync('mcp_fake')));

  Completer<void> gate(String name) => gates[name] = Completer<void>();

  @override
  Session sessionFor(Map<String, Object?> args) => session;

  @override
  Future<String> whereAmI(Map<String, Object?> args) async => '{"loading":false,"location":"home"}';

  @override
  Future<String> fetchDevices() async {
    fetches++;
    return '[{"id":"d$fetches"}]';
  }

  @override
  Future<Map<String, Object?>> runAction(String tool, Map<String, Object?> args) async {
    actions.add('$tool ${jsonEncode(args['key'] ?? '')}');
    final bad = failOn.contains(args['key']);
    return {
      'content': [
        {'type': 'text', 'text': bad ? 'no such key' : 'ok'},
      ],
      if (bad) 'isError': true,
    };
  }

  @override
  Future<Map<String, Object?>> callTool(String name, Map<String, Object?> args) async {
    final key = '$name${args['tag'] ?? ''}';
    started.add(key);
    final g = gates[key];
    if (g != null) await g.future;
    if (name == 'tap' || name == 'app_status') {
      return {
        'content': [
          {'type': 'text', 'text': 'done $name${args['tag'] ?? ''}'},
        ],
      };
    }
    return super.callTool(name, args);
  }

  Map<String, Object?> call(int id, String name, [Map<String, Object?> args = const {}]) => {
    'jsonrpc': '2.0',
    'id': id,
    'method': 'tools/call',
    'params': {'name': name, 'arguments': args},
  };

  Iterable<int> get replied => out.map((l) => (jsonDecode(l) as Map)['id'] as int);

  String textOfReply(int id) {
    final msg = out.map((l) => jsonDecode(l) as Map).firstWhere((m) => m['id'] == id);
    return ((msg['result'] as Map)['content'] as List).map((c) => (c as Map)['text']).join('\n');
  }
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  group('concurrency', () {
    test('a status call is answered while a UI action is still running', () async {
      final s = FakeServer([]);
      final g = s.gate('tap');
      final slow = s.dispatch(s.call(1, 'tap'));
      final fast = s.dispatch(s.call(2, 'app_status'));
      await fast;
      expect(s.replied, [2]);
      g.complete();
      await slow;
      expect(s.replied, [2, 1]);
    });

    test('initialize, ping and tools/list do not wait behind an action', () async {
      final s = FakeServer([]);
      final g = s.gate('tap');
      final slow = s.dispatch(s.call(1, 'tap'));
      await s.dispatch({'jsonrpc': '2.0', 'id': 2, 'method': 'initialize', 'params': {}});
      await s.dispatch({'jsonrpc': '2.0', 'id': 3, 'method': 'ping'});
      expect(s.replied, [2, 3]);
      g.complete();
      await slow;
    });

    test('UI actions run strictly one after another, in arrival order', () async {
      final s = FakeServer([]);
      final g1 = s.gate('tapa');
      s.gate('tapb').complete();
      final a = s.dispatch(s.call(1, 'tap', {'tag': 'a'}));
      final b = s.dispatch(s.call(2, 'tap', {'tag': 'b'}));
      await settle();
      expect(s.started, ['tapa']); // b has not started
      g1.complete();
      await Future.wait([a, b]);
      expect(s.started, ['tapa', 'tapb']);
      expect(s.replied, [1, 2]);
    });

    test('start_app / stop_app and where_am_i queue with actions', () {
      for (final name in [
        'tap',
        'enter_text',
        'start_app',
        'stop_app',
        'attach',
        'where_am_i',
        'batch',
        'hot_reload',
      ]) {
        expect(concurrentTools.contains(name), isFalse, reason: name);
      }
      for (final name in ['app_status', 'list_devices', 'list_test_cases', 'get_test_case', 'check_keys']) {
        expect(concurrentTools.contains(name), isTrue, reason: name);
      }
    });

    test('every reply is one whole JSON line', () async {
      final s = FakeServer([]);
      await Future.wait([for (var i = 1; i <= 20; i++) s.dispatch(s.call(i, i.isEven ? 'tap' : 'app_status'))]);
      expect(s.out, hasLength(20));
      for (final l in s.out) {
        expect(l, isNot(contains('\n')));
        expect(jsonDecode(l), isA<Map>());
      }
    });
  });

  group('list_devices cache', () {
    test('reuses the answer for 30 s, then looks again', () async {
      var now = DateTime(2026, 1, 1);
      final s = FakeServer([], clock: () => now);
      expect(await s.listDevices({}), contains('d1'));
      now = now.add(const Duration(seconds: 29));
      expect(await s.listDevices({}), contains('d1'));
      expect(s.fetches, 1);
      now = now.add(const Duration(seconds: 2));
      expect(await s.listDevices({}), contains('d2'));
      expect(s.fetches, 2);
    });

    test('refresh: true looks again', () async {
      final s = FakeServer([]);
      await s.listDevices({});
      expect(await s.listDevices({'refresh': true}), contains('d2'));
    });

    test('stop_app drops the cache', () async {
      final s = FakeServer([]);
      await s.listDevices({});
      await s.stopApp({});
      expect(await s.listDevices({}), contains('d2'));
    });

    test('simultaneous calls share one lookup', () async {
      final s = FakeServer([]);
      await Future.wait([
        s.listDevices({}),
        s.listDevices({}),
        s.listDevices({'refresh': true}),
      ]);
      expect(s.fetches, 1);
    });

    test('a lookup that was running when the cache was dropped does not refill it', () async {
      final s = FakeServer([]);
      final first = s.listDevices({});
      s.invalidateDevices();
      await first;
      await s.listDevices({});
      expect(s.fetches, 2);
    });

    test('the tool schema offers refresh', () async {
      final s = FakeServer([]);
      final props = (s.ownTools['list_devices']!.$3);
      expect(props['refresh'], isNotNull);
    });
  });

  group('batch', () {
    Map<String, Object?> step(String tool, [Map<String, Object?> args = const {}]) => {'tool': tool, 'args': args};

    test('runs steps in order and ends with one after', () async {
      final s = FakeServer([]);
      final r = await s.batch({
        'steps': [
          step('tap', {'key': 'email'}),
          step('enter_text', {'key': 'email', 'input': 'x'}),
          step('tap', {'key': 'go'}),
        ],
      });
      expect(s.actions, ['tap "email"', 'enter_text "email"', 'tap "go"']);
      final texts = [for (final c in (r as Map)['content'] as List) (c as Map)['text'] as String];
      expect(texts, hasLength(2));
      expect(texts.last, startsWith('after: {'));
      final body = jsonDecode(texts.first) as Map;
      expect(body['ran'], 3);
      expect((body['steps'] as List).every((e) => (e as Map)['ok'] == true), isTrue);
      expect(r['isError'], isNull);
    });

    test('stops at the first failure and still reports after', () async {
      final s = FakeServer([])..failOn.add('bad');
      final r =
          await s.batch({
                'steps': [
                  step('tap', {'key': 'a'}),
                  step('tap', {'key': 'bad'}),
                  step('tap', {'key': 'c'}),
                ],
              })
              as Map;
      expect(s.actions, ['tap "a"', 'tap "bad"']);
      expect(r['isError'], isTrue);
      final texts = [for (final c in r['content'] as List) (c as Map)['text'] as String];
      final body = jsonDecode(texts.first) as Map;
      expect(body['ran'], 2);
      expect(body['of'], 3);
      expect(body['stopped'], contains('1 later step'));
      expect(texts.last, startsWith('after: '));
    });

    test('rejects bad batches before running anything', () {
      final s = FakeServer([]);
      void bad(Object? steps, String message) {
        expect(
          () => s.validateBatch({'steps': steps}),
          throwsA(isA<ToolError>().having((e) => e.message, 'message', contains(message))),
          reason: message,
        );
      }

      bad(null, 'non-empty');
      bad(<Object>[], 'non-empty');
      bad([step('batch', {})], 'nested');
      bad([step('start_app', {})], 'not allowed');
      bad([step('stop_app')], 'not allowed');
      bad([step('hot_restart')], 'not allowed');
      bad([step('where_am_i')], 'not allowed');
      bad([step('get_interactive_elements')], 'not allowed');
      bad(['tap'], 'expected');
      bad([
        {'args': {}},
      ], 'missing tool');
      bad([
        step('tap', {'key': 'ok'}),
        {'tool': 'tap', 'args': 'nope'},
      ], 'step 2');
      bad([for (var i = 0; i <= maxBatchSteps; i++) step('tap')], 'too many');
      expect(s.actions, isEmpty);
    });

    test('a rejected batch reaches the client as an error reply and runs nothing', () async {
      final s = FakeServer([]);
      await s.dispatch(
        s.call(1, 'batch', {
          'steps': [
            step('tap', {'key': 'a'}),
            step('start_app'),
          ],
        }),
      );
      final msg = jsonDecode(s.out.single) as Map;
      expect((msg['result'] as Map)['isError'], isTrue);
      expect(s.actions, isEmpty);
    });

    test('is listed with an allowlist enum', () {
      final s = FakeServer([]);
      final schema = s.ownTools['batch']!.$3['steps'] as Map;
      final tools = ((schema['items'] as Map)['properties'] as Map)['tool'] as Map;
      expect((tools['enum'] as List).toSet(), batchTools);
      expect(batchTools, isNot(contains('batch')));
      expect(instructions, contains('batch'));
    });
  });
}
