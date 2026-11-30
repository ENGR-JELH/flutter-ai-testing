// `dart run flutter_ai_testing:mcp`: the MCP server, over stdin/stdout.
// Register it once per project in .mcp.json (init does it for you).
import 'dart:io';

import 'package:flutter_ai_testing/src/cli/mcp_server.dart';

Future<void> main() async {
  await McpServer().serve();
  // Give the marionette_mcp children their kill timeout, then leave even if
  // something still holds the event loop: the client has closed stdin.
  await Future<void>.delayed(const Duration(seconds: 3));
  exit(0);
}
