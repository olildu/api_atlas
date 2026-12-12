import 'dart:io';

import 'package:args/command_runner.dart';

import '../check/contract.dart';
import '../check/openapi.dart';
import '../check/report.dart';
import 'console.dart';
import 'docs.dart';
import 'runner.dart';

enum _Format { text, json, markdown }

class CheckCommand extends Command<int> implements Documented {
  CheckCommand(this.console, this.scanner) {
    argParser
      ..addOption('openapi', valueHelp: 'file', help: 'OpenAPI 3 or Swagger 2 spec, in YAML or JSON.')
      ..addMultiOption(
        'host',
        valueHelp: 'host',
        help: "Host the spec describes. Calls to other hosts are skipped. Defaults to the spec's servers.",
      )
      ..addFlag('json', negatable: false, help: 'Print JSON (versioned schema).')
      ..addFlag('md', negatable: false, help: 'Print a Markdown report.')
      ..addOption('output', abbr: 'o', valueHelp: 'file', help: 'Write to a file instead of stdout.');
  }

  final Console console;
  final Scanner scanner;

  @override
  String get name => 'check';

  @override
  String get description => "Compare the backend calls in a project with the backend's OpenAPI spec.";

  @override
  String get invocation => '${runner!.executableName} $name [path] --openapi <file>';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'Check calls against an OpenAPI spec',
    plain:
        "Compares the app's calls with an OpenAPI 3 or Swagger 2 spec and reports calls the spec doesn't have, "
        "calls using a method it doesn't allow, and spec operations the app never calls.",
    why:
        'Use it in CI when the backend publishes a spec, to catch a call to an endpoint that was renamed, '
        'removed or never existed before the app ships.',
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
      1: "At least one call is not in the spec, or uses a method the spec doesn't allow on that path.",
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
      DocGuide('Which calls are checked', [
        "By default only calls to the hosts named in the spec's `servers` are checked; calls to other hosts "
            'are counted and skipped. Pass `--host` (more than once if needed) when the spec names no servers '
            'or the wrong ones. Calls whose base URL is not known are always checked.',
        "Calls whose method or path couldn't be worked out are listed under `Couldn't check` and never fail "
            'the run.',
      ]),
    ],
  );

  @override
  void printUsage() => console.out.writeln(usage);

  @override
  Future<int> run() async {
    final results = argResults!;
    final format = switch ((results.flag('json'), results.flag('md'))) {
      (true, true) => usageException('Use only one of --json and --md.'),
      (true, false) => _Format.json,
      (false, true) => _Format.markdown,
      (false, false) => _Format.text,
    };
    final path = switch (results.rest) {
      [] => '.',
      [final path] => path,
      _ => usageException('Give at most one path.'),
    };
    final specPath = results.option('openapi') ?? usageException('Give the spec with --openapi <file>.');
    final hosts = {
      for (final host in results.multiOption('host')) parseHost(host) ?? usageException('Not a host name: $host'),
    };
    final output = results.option('output');

    final OpenApiSpec spec;
    try {
      spec = await OpenApiSpec.load(specPath);
    } on SpecException catch (e) {
      console.err.writeln(e.message);
      return 66;
    }

    if (console.errIsTerminal) console.err.writeln('Scanning $path ...');
    final inventory = await scanner(path);
    final report = checkContract(inventory, spec, hosts: hosts.isEmpty ? null : hosts);
    final text = switch (format) {
      _Format.text => renderCheckText(report, color: output == null && console.color),
      _Format.json => renderCheckJson(report, spec: specPath),
      _Format.markdown => renderCheckMarkdown(report),
    };

    if (output == null) {
      console.out.write(text);
    } else {
      await File(output).writeAsString(text);
    }
    if (console.errIsTerminal && (output != null || format != _Format.text)) {
      console.err.writeln(checkSummaryLine(report));
    }
    return report.hasProblems ? 1 : 0;
  }
}
