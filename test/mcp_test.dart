import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/mcp/projects.dart';
import 'package:api_atlas/src/mcp/server.dart';
import 'package:api_atlas/src/mcp/tools.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Map<String, Object?> _decode(String? reply) => jsonDecode(reply!) as Map<String, Object?>;

String _request(int id, String method, [Map<String, Object?>? params]) =>
    jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': ?params});

void main() {
  group('McpServer', () {
    final server = McpServer([
      McpTool(
        name: 'echo',
        description: 'Echoes `text`.',
        inputSchema: const {'type': 'object'},
        call: (args) async => requireString(args, 'text'),
      ),
    ]);

    test('initializes with tools only', () async {
      final reply = _decode(await server.handle(_request(1, 'initialize', {'protocolVersion': '2025-06-18'})));
      final result = reply['result'] as Map<String, Object?>;
      expect(result['protocolVersion'], McpServer.protocolVersion);
      expect(result['capabilities'], {'tools': <String, Object?>{}});
      expect((result['serverInfo'] as Map)['name'], 'api_atlas');
    });

    test('ignores notifications', () async {
      expect(await server.handle(jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'})), isNull);
    });

    test('lists and calls tools', () async {
      final list = _decode(await server.handle(_request(2, 'tools/list')));
      expect(((list['result'] as Map)['tools'] as List).single, containsPair('name', 'echo'));

      final call = _decode(
        await server.handle(
          _request(3, 'tools/call', {
            'name': 'echo',
            'arguments': {'text': 'hi'},
          }),
        ),
      );
      expect(call['result'], {
        'content': [
          {'type': 'text', 'text': 'hi'},
        ],
      });
    });

    test('reports bad arguments as a tool error the agent can fix', () async {
      final call = _decode(await server.handle(_request(4, 'tools/call', {'name': 'echo', 'arguments': {}})));
      final result = call['result'] as Map<String, Object?>;
      expect(result['isError'], isTrue);
      expect(jsonEncode(result['content']), contains('`text` is required'));
    });

    test('answers unknown methods and malformed input with JSON-RPC errors', () async {
      expect((_decode(await server.handle(_request(5, 'resources/list')))['error'] as Map)['code'], -32601);
      expect((_decode(await server.handle('{not json'))['error'] as Map)['code'], -32700);
    });
  });

  group('atlas tools', () {
    final fixture = p.join('test', 'fixtures', 'http_direct');
    late Directory project;
    var scans = 0;

    setUpAll(() async {
      // A copy, so touching a file doesn't change the shared fixture.
      project = Directory.systemTemp.createTempSync('atlas_mcp');
      await Process.run('cp', ['-R', '$fixture/.', project.path]);
      if (!File(p.join(project.path, '.dart_tool', 'package_config.json')).existsSync()) {
        await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: project.path);
      }
    });
    tearDownAll(() => project.deleteSync(recursive: true));

    McpTool tool(List<McpTool> tools, String name) => tools.firstWhere((t) => t.name == name);

    test('reuse one scan until a Dart file changes', () async {
      final projects = ProjectCache(
        scanner: (workspace, {callerDepth = 0}) {
          scans++;
          return scan(workspace, callerDepth: callerDepth);
        },
      );
      final tools = atlasTools(projects);
      final listed = await tool(tools, 'list_calls').call({'path': project.path});
      expect(listed, contains('lib/'));
      await tool(tools, 'hosts').call({'path': project.path});
      expect(scans, 1);

      final file = Directory(p.join(project.path, 'lib'))
          .listSync()
          .whereType<File>()
          .firstWhere((f) => f.path.endsWith('.dart'));
      file.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 5)));
      await tool(tools, 'list_calls').call({'path': project.path});
      expect(scans, 2);
    });

    test('filter list_calls and explain one location', () async {
      final tools = atlasTools(ProjectCache());
      final all = await tool(tools, 'list_calls').call({'path': project.path});
      final first = all.split('\n').first;
      final location = first.split('  ').firstWhere((c) => c.contains('.dart:'));
      final details = await tool(tools, 'call_details').call({'path': project.path, 'location': location});
      expect(jsonDecode(details), isA<List<Object?>>());
      expect(
        await tool(tools, 'list_calls').call({'path': project.path, 'filter': 'no-such-thing'}),
        'No calls match.',
      );
    });
  });
}
