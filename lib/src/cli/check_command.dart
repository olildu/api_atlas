import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import 'package:path/path.dart' as p;

import '../check/contract.dart';
import '../check/graphql_contract.dart';
import '../check/graphql_report.dart';
import '../check/graphql_schema.dart';
import '../check/openapi.dart';
import '../check/report.dart';
import '../out/github.dart';
import 'console.dart';
import 'docs.dart';
import 'runner.dart';

class CheckCommand extends Command<int> implements Documented {
  CheckCommand(this.console, this.scanner) {
    argParser
      ..addOption('openapi', valueHelp: 'file', help: 'OpenAPI 3 or Swagger 2 spec, in YAML or JSON.')
      ..addOption(
        'graphql-schema',
        valueHelp: 'file',
        help: 'GraphQL schema, as SDL or an introspection result in JSON.',
      )
      ..addMultiOption(
        'host',
        valueHelp: 'host',
        help: "Host the spec describes. Calls to other hosts are skipped. Defaults to the spec's servers.",
      )
      ..addOption(
        'format',
        valueHelp: 'format',
        allowed: [for (final f in OutputFormat.values) f.name],
        help: 'Output format. github prints one GitHub Actions annotation per call that fails the check.',
      )
      ..addFlag('json', negatable: false, help: 'Print JSON (versioned schema). Same as --format json.')
      ..addFlag('md', negatable: false, help: 'Print a Markdown report. Same as --format md.')
      ..addOption('output', abbr: 'o', valueHelp: 'file', help: 'Write to a file instead of stdout.');
  }

  final Console console;
  final Scanner scanner;

  @override
  String get name => 'check';

  @override
  String get description => "Compare the backend calls in a project with the backend's OpenAPI spec or GraphQL schema.";

  @override
  String get invocation => '${runner!.executableName} $name [path] (--openapi <file> | --graphql-schema <file>)';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'Check calls against an OpenAPI spec or GraphQL schema',
    plain:
        "Compares the app's calls with an OpenAPI 3 or Swagger 2 spec and reports calls the spec doesn't have, "
        "calls using a method it doesn't allow, and spec operations the app never calls. With a GraphQL schema, "
        'it checks every field each GraphQL operation selects.',
    why:
        'Use it in CI when the backend publishes a spec or schema, to catch a call to an endpoint or field that '
        'was renamed, removed or never existed before the app ships.',
    example: 'api_atlas check --openapi openapi.yaml',
    exampleOutput: '''
! Method mismatch
  POST   /v1/orders   spec allows GET
         lib/orders_api.dart:20
· In spec, never called (2)
  GET /v1/customers/{id}   GET /v1/orders
1 of 2 app calls match the spec''',
    exitCodes: {
      0:
          'Every call that could be checked is in the spec. Spec operations the app never calls are reported '
          'but do not fail the check.',
      1:
          "At least one call is not in the spec, or uses a method the spec doesn't allow on that path, or a GraphQL "
          "operation selects a field the schema doesn't have.",
      66: 'The spec could not be read or parsed, or the project could not be loaded.',
    },
    guides: [
      DocGuide('How calls are matched', [
        'Paths are compared segment by segment. A placeholder on either side matches any segment, so the '
            "app's `/v1/orders/{id}` matches the spec's `/v1/orders/{orderId}`, and placeholders inside a "
            'segment work too (`/files/{name}.pdf`). A trailing slash is ignored. When several spec paths '
            'match, the closest one wins: `/users/me` prefers `/users/me` over `/users/{id}`.',
        "Base paths from the spec's `servers` (or Swagger 2's `basePath`) are optional in the app's path: with "
            'a server at `https://api.example.com/v2`, the spec path `/orders` matches app calls to both '
            '`/v2/orders` and `/orders`.',
        'The example above uses the `example/` app and a three-path spec: the app posts to `/v1/orders`, '
            'which the spec only allows with GET.',
      ]),
      DocGuide('GraphQL schemas', [
        '`--graphql-schema` takes the schema as SDL (`schema.graphql`) or as the JSON result of an introspection '
            'query. Each GraphQL operation is walked field by field through the schema, following fragments '
            'and `... on Type`; a field the schema lacks fails the check, as does a mutation or subscription '
            "when the schema has no such root. Fields of unions aren't checked, except `__typename`.",
        'A document with a gap only known at runtime may not parse; then only its top-level fields are '
            "checked, and it's listed apart. Root fields no operation selects are listed but never fail the "
            'run. `--openapi` and `--graphql-schema` can be given together.',
        'A failure reads like `users.emial: User has no emial`, with the operation and where it is called.',
      ]),
      DocGuide('Which calls are checked', [
        "By default only calls to the hosts named in the spec's `servers` are checked; calls to other hosts "
            'are counted and skipped. Pass `--host` (more than once if needed) when the spec names no servers '
            'or the wrong ones. Calls whose base URL is not known are always checked.',
        "Calls whose method or path couldn't be worked out are listed under `Couldn't check` and never fail "
            'the run. Supabase, Firestore and Cloud Functions calls are not in an OpenAPI spec and are skipped.',
        'The `--json` output, with the GraphQL results under `graphql`, is described by the JSON Schema in '
            '[`doc/schemas/check.schema.json`](https://github.com/olildu/api_atlas/blob/main/doc/schemas/check.schema.json).',
      ]),
      DocGuide('GitHub annotations', [
        '`--format github` prints an `::error` annotation at each call that fails the check, such as '
            '`::error file=lib/orders_api.dart,line=20,col=5,title=api_atlas check::POST /v1/orders: the spec '
            'allows GET on this path.` Spec operations and GraphQL root fields nothing uses have no line to point '
            'at, so each list goes in one `::notice` at the end.',
        'Paths are relative to the git checkout holding the project, so `api_atlas check app --openapi '
            'openapi.yaml --format github` points at `app/lib/...`. `--json` and `--md` are short for '
            '`--format json` and `--format md`.',
      ]),
    ],
  );

  @override
  void printUsage() => console.out.writeln(usage);

  @override
  Future<int> run() async {
    final results = argResults!;
    final format = outputFormat(results, usageException);
    final path = switch (results.rest) {
      [] => '.',
      [final path] => path,
      _ => usageException('Give at most one path.'),
    };
    final specPath = results.option('openapi');
    final schemaPath = results.option('graphql-schema');
    if (specPath == null && schemaPath == null) {
      usageException('Give the spec with --openapi <file>, the GraphQL schema with --graphql-schema <file>, or both.');
    }
    final hosts = {
      for (final host in results.multiOption('host')) parseHost(host) ?? usageException('Not a host name: $host'),
    };
    final output = results.option('output');

    final OpenApiSpec? spec;
    final GraphqlSchema? schema;
    try {
      spec = specPath == null ? null : await OpenApiSpec.load(specPath);
      schema = schemaPath == null ? null : await GraphqlSchema.load(schemaPath);
    } on SpecException catch (e) {
      console.err.writeln(e.message);
      return 66;
    }

    final inventory = await scanner(path);
    final report = spec == null ? null : checkContract(inventory, spec, hosts: hosts.isEmpty ? null : hosts);
    final graphql = schema == null ? null : checkGraphql(inventory, schema);
    final color = output == null && console.color;
    final text = switch (format) {
      OutputFormat.github => [
        if (report != null) renderCheckGithub(report, prefix: githubPrefix(inventory.root)),
        if (graphql != null) renderGraphqlGithub(graphql, prefix: githubPrefix(inventory.root)),
      ].join(),
      OutputFormat.text => [
        if (report != null) renderCheckText(report, color: color),
        if (graphql != null) renderGraphqlText(graphql, color: color),
      ].join('\n'),
      OutputFormat.json =>
        '${const JsonEncoder.withIndent('  ').convert({
          if (report != null) ...checkJson(report, spec: specPath!) else ...{'schema': checkSchemaVersion, 'root': inventory.root},
          if (graphql != null) 'graphql': graphqlJson(graphql, schema: schemaPath!),
        })}\n',
      OutputFormat.md => [
        if (report != null) renderCheckMarkdown(report) else '# API contract check: ${p.basename(inventory.root)}\n',
        if (graphql != null) renderGraphqlMarkdown(graphql),
      ].join('\n'),
    };

    if (output == null) {
      console.out.write(text);
    } else {
      await File(output).writeAsString(text);
    }
    if (console.errIsTerminal && (output != null || format != OutputFormat.text)) {
      if (report != null) console.err.writeln(checkSummaryLine(report));
      if (graphql != null) console.err.writeln(graphqlSummaryLine(graphql));
    }
    return (report?.hasProblems ?? false) || (graphql?.hasProblems ?? false) ? 1 : 0;
  }
}
