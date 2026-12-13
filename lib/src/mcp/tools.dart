import 'dart:convert';

import '../check/contract.dart';
import '../check/graphql_contract.dart';
import '../check/graphql_report.dart';
import '../check/graphql_schema.dart';
import '../check/openapi.dart';
import '../check/report.dart';
import '../diff/base_ref.dart';
import '../diff/diff.dart';
import '../diff/render.dart';
import '../inventory/operation.dart';
import '../export/calls.dart';
import '../export/http_file.dart';
import '../export/mock_client.dart';
import '../export/postman.dart';
import '../lint/lint.dart';
import '../lint/report.dart';
import '../out/hosts.dart';
import '../out/privacy.dart';
import '../privacy/privacy.dart';
import '../screens/screens.dart';
import '../usage/render.dart';
import '../usage/usage.dart';
import 'projects.dart';
import 'server.dart';

const _path = {
  'type': 'string',
  'description': 'Folder of the Flutter or Dart project (or any folder inside it). It must be resolved with pub get.',
};

/// The tools `api_atlas mcp` offers. Each reuses the scan of its project
/// while no Dart file changes.
List<McpTool> atlasTools(ProjectCache projects) => [
  McpTool(
    name: 'list_calls',
    description:
        'List the backend calls (REST and GraphQL) the app makes: method or operation type, URL or operation '
        'name, file:line, and the wrapper it goes through. Use it instead of grepping for URLs to answer "what '
        'does this app call" or "where is /orders called", and before editing an API client or repository. '
        'Filter to narrow it down.',
    inputSchema: _schema(
      {
        'path': _path,
        'filter': {
          'type': 'string',
          'description':
              'Only calls whose method, URL or operation name contains this text (any case). Text with a `/` '
              'or `.dart` also matches file locations.',
        },
        'kind': {
          'type': 'string',
          'enum': ['rest', 'graphql', 'sdk'],
          'description': 'Only REST, only GraphQL, or only calls through a backend SDK such as Supabase or Firebase.',
        },
      },
      required: ['path'],
    ),
    call: (args) async {
      final inventory = await projects.inventory(requireString(args, 'path'));
      final filter = optionalString(args, 'filter')?.toLowerCase();
      final kind = optionalString(args, 'kind');
      final ops = [
        for (final op in inventory.operations)
          if ((kind == null || kind == _kind(op)) && (filter == null || _matches(op, filter))) op,
      ];
      if (ops.isEmpty) return 'No calls match.';
      return '${ops.map(_line).join('\n')}\n\n${ops.length} of ${inventory.operations.length} calls.';
    },
  ),
  McpTool(
    name: 'call_details',
    description:
        'Everything known about the calls sent from one place: full wrapper chain, enclosing member, '
        'confidence, the code that builds an unresolved URL, and a GraphQL document and fields. Use after '
        'list_calls when you need more than its one line, such as for a call marked (unresolved).',
    inputSchema: _schema(
      {
        'path': _path,
        'location': {'type': 'string', 'description': 'file:line as list_calls prints it, e.g. lib/api/users.dart:12.'},
      },
      required: ['path', 'location'],
    ),
    call: (args) async {
      final inventory = await projects.inventory(requireString(args, 'path'));
      final location = requireString(args, 'location');
      final ops = [
        for (final op in inventory.operations)
          if ('${op.location}' == location || '${op.location}'.endsWith('/$location')) op,
      ];
      if (ops.isEmpty) return 'No call at $location. Use list_calls to find locations.';
      return const JsonEncoder.withIndent('  ').convert([for (final op in ops) op.toJson()]);
    },
  ),
  McpTool(
    name: 'hosts',
    description:
        'Every host the app calls, busiest first, with call counts and methods. Use for a quick overview of '
        'which backends the app talks to.',
    inputSchema: _schema({'path': _path}, required: ['path']),
    call: (args) async => renderHosts(await projects.inventory(requireString(args, 'path'))),
  ),
  McpTool(
    name: 'check',
    description:
        "Check the app's calls against the backend: an OpenAPI 3 / Swagger 2 spec, a GraphQL schema (SDL or "
        'introspection JSON), or both. Reports calls and fields the backend does not serve. Use after adding '
        'or changing a call, or when the spec or schema changed.',
    inputSchema: _schema(
      {
        'path': _path,
        'openapi': {'type': 'string', 'description': 'Path to the OpenAPI or Swagger file.'},
        'graphql_schema': {'type': 'string', 'description': 'Path to the GraphQL schema file.'},
      },
      required: ['path'],
    ),
    call: (args) async {
      final specPath = optionalString(args, 'openapi');
      final schemaPath = optionalString(args, 'graphql_schema');
      if (specPath == null && schemaPath == null) {
        throw ToolArgumentException('Give `openapi`, `graphql_schema`, or both.');
      }
      final inventory = await projects.inventory(requireString(args, 'path'));
      return [
        if (specPath != null) renderCheckText(checkContract(inventory, await OpenApiSpec.load(specPath))),
        if (schemaPath != null) renderGraphqlText(checkGraphql(inventory, await GraphqlSchema.load(schemaPath))),
      ].join('\n');
    },
  ),
  McpTool(
    name: 'diff',
    description:
        'The backend calls added, changed or removed since a git ref (branch, tag or commit), including '
        'GraphQL fields added or removed. Use when reviewing a pull request or branch that touches networking '
        'code, or to describe its API changes. Scans the ref in a temporary worktree.',
    inputSchema: _schema(
      {
        'path': _path,
        'base_ref': {'type': 'string', 'description': 'What to compare with, e.g. origin/main or v1.4.0.'},
      },
      required: ['path', 'base_ref'],
    ),
    call: (args) async {
      final path = requireString(args, 'path');
      final base = await scanAtRef(path, requireString(args, 'base_ref'), cache: projects.disk);
      return renderDiffText(InventoryDiff.between(base, await projects.inventory(path)));
    },
  ),
  McpTool(
    name: 'usage',
    description:
        'Who uses an endpoint or a GraphQL field: every operation and place that calls `GET /users/{id}` or '
        'selects `User.email`. Use before removing, renaming or changing an endpoint or field, on the backend '
        'or in the app.',
    inputSchema: _schema(
      {
        'path': _path,
        'target': {
          'type': 'string',
          'description':
              'A REST call (`GET /users/{id}`, `/users/{id}`, a full URL) or a GraphQL field '
              '(`User.email`, `me.email`, `email`).',
        },
        'graphql_schema': {
          'type': 'string',
          'description': 'GraphQL schema file, to match `Type.field` exactly instead of by name.',
        },
      },
      required: ['path', 'target'],
    ),
    call: (args) async {
      final text = requireString(args, 'target');
      final target = UsageTarget.parse(text) ?? (throw ToolArgumentException('Not a REST call or field: $text'));
      final schemaPath = optionalString(args, 'graphql_schema');
      final schema = schemaPath == null ? null : await GraphqlSchema.load(schemaPath);
      final inventory = await projects.inventory(requireString(args, 'path'));
      return renderUsageText(target, [
        (ref: null, usage: findUsage(inventory, target, schema: schema)),
      ], byName: schema == null && needsSchema(target));
    },
  ),
  McpTool(
    name: 'screens',
    description:
        'Which screens (widgets) lead to which backend calls, following the code up from each call through '
        'methods, Blocs and callbacks. Use to answer "which screen sends this request" or "what does this '
        'screen load".',
    inputSchema: _schema({'path': _path}, required: ['path']),
    call: (args) async =>
        renderScreens(findScreens(await projects.inventory(requireString(args, 'path'), callerDepth: screenDepth))),
  ),
  McpTool(
    name: 'lint',
    description:
        'Network and release problems: calls in build(), calls in loops, plain http, development hosts, '
        'secrets in URLs, the same call from many places. Use when reviewing networking code or before a '
        'release.',
    inputSchema: _schema({'path': _path}, required: ['path']),
    call: (args) async =>
        renderLintText(lint(await projects.inventory(requireString(args, 'path'), callerDepth: buildDepth))),
  ),
  McpTool(
    name: 'privacy',
    description:
        'Every host the app talks to, first- or third-party with the vendor, and the data-collecting SDKs it '
        "depends on. Use when filling Google Play's Data safety form or Apple's privacy details, or "
        'auditing third-party traffic.',
    inputSchema: _schema({'path': _path}, required: ['path']),
    call: (args) async {
      final path = requireString(args, 'path');
      return renderPrivacyMarkdown(privacyReport(await projects.inventory(path), await projects.workspace(path)));
    },
  ),
  McpTool(
    name: 'export',
    description:
        'The calls as test material: a .http file (VS Code REST Client, JetBrains), a Postman collection, or '
        'a Dart MockClient for tests. Use when asked for requests to try by hand or a mock backend for '
        'tests. Returns the file contents.',
    inputSchema: _schema(
      {
        'path': _path,
        'format': {
          'type': 'string',
          'enum': ['http', 'postman', 'mock'],
        },
      },
      required: ['path', 'format'],
    ),
    call: (args) async {
      final export = Export.of(await projects.inventory(requireString(args, 'path')));
      return switch (requireString(args, 'format')) {
        'http' => renderHttpFile(export),
        'postman' => renderPostman(export),
        'mock' => renderMockClient(export),
        final other => throw ToolArgumentException('Unknown format `$other`: use http, postman or mock.'),
      };
    },
  ),
];

bool _matches(Operation op, String filter) {
  final call = '${op.method} ${op.target}'.toLowerCase();
  if (call.contains(filter)) return true;
  return (filter.contains('/') || filter.contains('.dart')) && '${op.location}'.toLowerCase().contains(filter);
}

String _kind(Operation op) => op.isGraphql ? 'graphql' : (op.isSdk ? 'sdk' : 'rest');

/// One call per line, with everything an agent needs to find it again.
String _line(Operation op) => [
  op.method,
  op.path.isEmpty ? '(URL known only at runtime)' : op.target,
  '${op.location}',
  if (op.via.isNotEmpty) 'via ${op.via.first}',
  if (op.isGraphql && op.baseUrl != null) 'at ${op.baseUrl}',
  if (op.confidence == Confidence.heuristic) '(unresolved)',
].join('  ');

Map<String, Object?> _schema(Map<String, Object?> properties, {required List<String> required}) => {
  'type': 'object',
  'properties': properties,
  'required': required,
  'additionalProperties': false,
};
