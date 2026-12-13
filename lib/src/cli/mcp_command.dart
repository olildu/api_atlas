import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../cache/scan_cache.dart';
import '../mcp/projects.dart';
import '../mcp/server.dart';
import '../mcp/tools.dart';
import 'docs.dart';

class McpCommand extends Command<int> implements Documented {
  @override
  String get name => 'mcp';

  @override
  String get description => 'Answer questions about backend calls for AI agents, as an MCP server on stdio.';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'Serve agents over MCP',
    plain:
        'Runs a Model Context Protocol server on stdin and stdout, so an AI coding agent can ask what an app '
        'calls, where, through which wrappers, and what changed, without scanning the project on every '
        'question.',
    why:
        'Agents with a shell can run the other commands directly. Use this when the agent has no shell, or '
        'when it asks many questions in a row: the server keeps each project scanned and scans it again only '
        'when a Dart file changes. Those scans, and the first one after the server starts, read what they '
        'can from the scans saved on disk (see `list`).',
    example: 'claude mcp add api_atlas -- api_atlas mcp',
    exampleOutput: '''
# An agent calls list_calls with {"path": "example", "filter": "orders"}:
POST  https://api.example.com/v1/orders  lib/orders_api.dart:20  via ApiClient.post
GET  https://api.example.com/v1/orders/{id}  lib/orders_api.dart:18  via ApiClient.get

2 of 2 calls.''',
    exitCodes: {0: 'The client closed the connection.'},
    guides: [
      DocGuide('Adding it to a client', [
        'Claude Code: `claude mcp add api_atlas -- api_atlas mcp`. Cursor, Windsurf and others take a JSON '
            'entry such as `{"mcpServers": {"api_atlas": {"command": "api_atlas", "args": ["mcp"]}}}`.',
        'Every tool takes `path`, the project folder, so one server answers for any number of projects. The '
            'project must be resolved with `pub get`, as for the other commands.',
      ]),
      DocGuide('Tools', [
        '`list_calls` (with `filter` and `kind`), `call_details` for one `file:line`, `hosts`, `check` against '
            'an OpenAPI spec or GraphQL schema, `diff` against a git ref, `usage` for an endpoint or field, '
            '`screens`, `lint`, `privacy`, and `export` as a .http file, Postman collection or mock client.',
      ]),
    ],
  );

  @override
  Future<int> run() async {
    final projects = ProjectCache(disk: globalResults!.flag('no-cache') ? null : ScanCache.standard());
    final server = McpServer(atlasTools(projects));
    await server.serve(stdin.transform(utf8.decoder).transform(const LineSplitter()), stdout);
    return 0;
  }
}
