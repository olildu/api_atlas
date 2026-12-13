import 'dart:io';

import 'package:args/command_runner.dart';

import '../export/calls.dart';
import '../export/http_file.dart';
import '../export/mock_client.dart';
import '../export/postman.dart';
import '../out/style.dart';
import 'console.dart';
import 'docs.dart';
import 'runner.dart';

class ExportCommand extends Command<int> implements Documented {
  ExportCommand(this.console, this.scanner) {
    argParser
      ..addOption(
        'format',
        valueHelp: 'format',
        allowed: ['http', 'postman', 'mock'],
        allowedHelp: {
          'http': 'A .http file for VS Code REST Client or the JetBrains HTTP Client.',
          'postman': 'A Postman Collection v2.1.',
          'mock': "A Dart file with a MockClient from package:http's testing library.",
        },
        help: 'What to write.',
      )
      ..addOption('output', abbr: 'o', valueHelp: 'file', help: 'Write to a file instead of stdout.');
  }

  final Console console;
  final Scanner scanner;

  @override
  String get name => 'export';

  @override
  String get description => 'Write the backend calls as requests to send by hand or mocks for tests.';

  @override
  String get invocation => '${runner!.executableName} $name --format <http|postman|mock> [path]';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'Export calls as requests or mocks',
    plain:
        'Writes each backend call the app makes once, as a request in a `.http` file or a Postman collection, '
        'or as a route of a `MockClient` for Dart tests.',
    why:
        'Use it to hand QA every endpoint the app calls, ready to send, or to start the mock backend of a test '
        'suite without listing the routes by hand.',
    example: 'api_atlas export --format http',
    exampleOutput: r'''
# Backend calls in example, exported by api_atlas.
# Fill in the empty variables before sending.

@apiExample = https://api.example.com
@id =

### POST /v1/orders
# lib/orders_api.dart:20
POST {{apiExample}}/v1/orders
Content-Type: application/json

{}

### GET /v1/orders/{id}
# lib/orders_api.dart:18
GET {{apiExample}}/v1/orders/{{id}}''',
    exitCodes: {0: 'The export was written, whatever it holds.'},
    guides: [
      DocGuide('What is exported', [
        'A call made from several places is exported once, with every place it is made from in a comment. '
            'Each base URL becomes a variable named after its host, filled in, as `@apiExample` in the '
            'example above. A base URL the app reads at runtime, listed as `{BASE_API_URL}`, becomes an '
            'empty `BASE_API_URL` variable, and calls with no base URL in the code share an empty `baseUrl`. '
            'Path parameters become empty variables too: `/v1/orders/{id}` is sent to `/v1/orders/{{id}}`.',
        'GraphQL operations are sent as a POST to `{{graphqlEndpoint}}` with the document the app sends as '
            'the query. In a Postman collection they use the GraphQL body mode. Calls whose method or URL is '
            'only known at runtime are not requests: they are listed at the end, or in the collection '
            'description, with the code that builds the URL. Supabase, Firestore and Cloud Functions calls go '
            'through their SDKs rather than plain HTTP, so they are listed the same way.',
        'The output above is from the `example/` app in the repository. Request bodies are an empty JSON '
            'object; api_atlas reads URLs, not payloads.',
      ]),
      DocGuide('Mocks for tests', [
        '`--format mock` writes a Dart library with a `mockBackend()` function that returns a `MockClient`. '
            'Each REST call is a route that matches the method and path, with placeholders matching any one '
            'segment, and answers `{}` with status 200 until you fill in its `TODO`. Any other request gets a '
            '404 naming it, so a test that calls something unexpected fails with a clear message.',
        'Paths under a known host are matched from the start; paths under a base URL set at runtime may '
            "follow the base's own path, as in `/api/v1/orders`. The host is not matched. GraphQL operations "
            'are not mocked. The file passes `dart format` at the default width, and needs `http` in the dev dependencies.',
      ]),
    ],
  );

  @override
  void printUsage() => console.out.writeln(usage);

  @override
  Future<int> run() async {
    final results = argResults!;
    final format = results.option('format') ?? usageException('Choose a format with --format: http, postman or mock.');
    final path = switch (results.rest) {
      [] => '.',
      [final path] => path,
      _ => usageException('Give at most one path.'),
    };
    final output = results.option('output');

    final export = Export.of(await scanner(path));
    final text = switch (format) {
      'postman' => renderPostman(export),
      'mock' => renderMockClient(export),
      _ => renderHttpFile(export),
    };

    if (output == null) {
      console.out.write(text);
    } else {
      await File(output).writeAsString(text);
      if (console.errIsTerminal) console.err.writeln('Wrote ${_counts(export, format)} to $output.');
    }
    return 0;
  }

  /// `3 requests and 2 unresolved calls as comments`.
  String _counts(Export export, String format) {
    final written = format == 'mock' ? plural(mockRouteCount(export), 'route') : plural(export.calls.length, 'request');
    if (export.left == 0) return written;
    final where = format == 'postman' ? 'in the description' : 'as comments';
    final left = [
      if (export.unresolved.isNotEmpty) plural(export.unresolved.length, 'unresolved call'),
      if (export.sdk.isNotEmpty) plural(export.sdk.length, 'SDK call'),
    ];
    return '$written and ${left.join(' and ')} $where';
  }
}
