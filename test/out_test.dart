import 'dart:convert';

import 'package:api_atlas/src/inventory/inventory.dart';
import 'package:api_atlas/src/inventory/operation.dart';
import 'package:api_atlas/src/out/json.dart';
import 'package:api_atlas/src/out/markdown.dart';
import 'package:api_atlas/src/out/table.dart';
import 'package:test/test.dart';

void main() {
  final inventory = Inventory(
    root: '/work/my_app',
    operations: const [
      Operation(
        method: 'GET',
        path: '/users/{id}',
        baseUrl: 'https://api.example.com',
        client: 'dio',
        location: SourceLocation('lib/api/users.dart', 12, 5),
        enclosing: 'UserRepo.fetch',
        via: ['ApiClient.get', 'HttpBase.send'],
        confidence: Confidence.resolved,
      ),
      Operation(
        method: 'POST',
        path: '/search|all',
        client: 'http',
        location: SourceLocation('lib/search.dart', 7, 3),
        confidence: Confidence.inferred,
      ),
      Operation(
        method: '?',
        path: '/upload',
        client: 'dart:io',
        location: SourceLocation('lib/io/upload_service.dart', 140, 9),
        via: ['Uploader.send'],
        confidence: Confidence.resolved,
      ),
      Operation(
        method: 'DELETE',
        path: '',
        client: 'http',
        location: SourceLocation('lib/misc.dart', 3, 1),
        confidence: Confidence.heuristic,
        expression: r"base + (flag ? '/a' : '/b|c')",
      ),
    ],
    stats: const ScanStats(
      files: 536,
      filesResolved: 210,
      rounds: 3,
      wrappers: 32,
      elapsed: Duration(milliseconds: 16240),
    ),
  );

  group('json', () {
    test('round-trips through Inventory.fromJson', () {
      final text = renderJson(inventory);
      expect(text, endsWith('}\n'));
      expect(text, contains('\n  "schema": 1,'));

      final decoded = Inventory.fromJson(jsonDecode(text) as Map<String, Object?>);
      expect(renderJson(decoded), text);
      expect(decoded.operations.first.via, ['ApiClient.get', 'HttpBase.send']);
    });
  });

  group('table', () {
    test('aligns columns without colour, with the base URL in front of the path', () {
      expect(renderTable(inventory), '''
GET     https://api.example.com/users/{id}  lib/api/users.dart:12           ApiClient.get
POST    /search|all                         lib/search.dart:7
?       /upload                             lib/io/upload_service.dart:140  Uploader.send
DELETE  (unresolved) *                      lib/misc.dart:3

4 operations · 1 unresolved · 32 wrappers · 536 files (210 resolved) · 16.2 s
''');
    });

    test('colours methods only when asked', () {
      expect(renderTable(inventory), isNot(contains('\x1B[')));
      final coloured = renderTable(inventory, color: true);
      expect(coloured, startsWith('\x1B[32mGET   \x1B[0m  https://api.example.com/users/{id}  lib/'));
      expect(coloured, contains('\x1B[33mPOST  \x1B[0m'));
      expect(
        coloured,
        contains('\x1B[31mDELETE\x1B[0m  \x1B[2m(unresolved) *                    \x1B[0m  lib/misc.dart:3\n'),
      );
      expect(coloured, contains('\n?       /upload'));
    });

    test('prints only the summary when there is nothing', () {
      final empty = Inventory(root: '/x', operations: const [], stats: inventory.stats);
      expect(renderTable(empty), '0 operations · 0 unresolved · 32 wrappers · 536 files (210 resolved) · 16.2 s\n');
    });
  });

  group('markdown', () {
    final markdown = renderMarkdown(inventory);

    test('has a heading, summary and table', () {
      expect(markdown, startsWith('# API calls in my_app\n\n4 operations · 1 unresolved'));
      expect(markdown, contains('| GET | `/users/{id}` | `lib/api/users.dart:12` | `ApiClient.get` |'));
      expect(markdown, contains('| ? | `/upload` | `lib/io/upload_service.dart:140` | `Uploader.send` |'));
    });

    test('escapes pipes in cells', () {
      expect(markdown, contains(r'| POST | `/search\|all` | `lib/search.dart:7` |  |'));
      expect(markdown, contains(r"`base + (flag ? '/a' : '/b\|c')`"));
    });

    test('lists unresolved operations apart', () {
      final [main, unresolved] = markdown.split('## Could not resolve');
      expect(main, isNot(contains('lib/misc.dart')));
      expect(unresolved, contains('| DELETE | `lib/misc.dart:3` |'));
    });
  });
}
