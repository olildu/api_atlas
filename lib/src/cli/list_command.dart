import 'dart:io';

import 'package:args/command_runner.dart';

import '../inventory/inventory.dart';
import '../out/hosts.dart';
import '../out/json.dart';
import '../out/markdown.dart';
import '../out/summary.dart';
import '../out/table.dart';
import 'console.dart';
import 'docs.dart';
import 'runner.dart';

enum _Format { table, json, markdown, hosts }

class ListCommand extends Command<int> implements Documented {
  ListCommand(this.console, this.scanner) {
    argParser
      ..addFlag('json', negatable: false, help: 'Print JSON (versioned schema).')
      ..addFlag('md', negatable: false, help: 'Print a Markdown report.')
      ..addFlag('hosts', negatable: false, help: 'Print one line per host the app calls, with counts.')
      ..addOption('output', abbr: 'o', valueHelp: 'file', help: 'Write to a file instead of stdout.');
  }

  final Console console;
  final Scanner scanner;

  @override
  String get name => 'list';

  @override
  String get description => 'List the backend calls in a Dart or Flutter project.';

  @override
  String get invocation => '${runner!.executableName} $name [path]';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'List every backend call',
    plain:
        'Reads a Dart or Flutter project and prints each HTTP call it can make: method, URL, '
        'the line that sends it and the wrapper it goes through.',
    why:
        'Use it to see what an app talks to: before changing or retiring a backend endpoint, in a security '
        'review, or when you join a codebase and want a map of its API. It needs no setup: API client '
        'wrappers and URL helpers are found by following the code.',
    example: 'api_atlas list',
    exampleOutput: '''
POST  https://api.example.com/v1/orders       lib/orders_api.dart:20  ApiClient.post
GET   https://api.example.com/v1/orders/{id}  lib/orders_api.dart:18  ApiClient.get

2 operations · 0 unresolved · 2 wrappers · 1 file (1 resolved) · 0.5 s''',
    exitCodes: {0: 'The scan finished, whatever it found.'},
    guides: [
      DocGuide('Reading the list', [
        'Each line is one endpoint: the HTTP method, the base URL and path, the `file:line` that sends it, and '
            'the first wrapper the call goes through. Path parameters become placeholders, so '
            "`'/v1/orders/\$id'` is listed as `/v1/orders/{id}`. The output above is from the `example/` app "
            'in the repository.',
        'A call whose URL is only known at runtime, such as one read from a server response, is marked with '
            '`*` after its path and counted as unresolved. It stays in the list; `--json` and `--md` include '
            'the code that builds the URL.',
        'The last line counts the endpoints, the unresolved calls, the wrappers found and the files scanned, '
            'and how long it took. When the output goes to a file or is in another format, the same line is '
            'also printed to stderr if stderr is a terminal.',
      ]),
      DocGuide('Other formats', [
        '`--json` prints every call with its client, enclosing member, full wrapper chain and a confidence '
            'level: `resolved`, `inferred` (a wrapper was assumed to pass the URL through unchanged) or '
            '`heuristic`. The top-level `schema` number changes when the format changes in a way that could '
            'break a reader.',
        '`--md` prints a Markdown table, and `--hosts` prints one line per host with its call count and '
            'methods. Calls without a known base URL are grouped as `(relative)`.',
      ]),
    ],
  );

  @override
  void printUsage() => console.out.writeln(usage);

  @override
  Future<int> run() async {
    final results = argResults!;
    final chosen = [
      if (results.flag('json')) _Format.json,
      if (results.flag('md')) _Format.markdown,
      if (results.flag('hosts')) _Format.hosts,
    ];
    if (chosen.length > 1) usageException('Use only one of --json, --md and --hosts.');
    final format = chosen.firstOrNull ?? _Format.table;
    final path = switch (results.rest) {
      [] => '.',
      [final path] => path,
      _ => usageException('Give at most one path.'),
    };
    final output = results.option('output');

    if (console.errIsTerminal) console.err.writeln('Scanning $path ...');
    final inventory = await scanner(path);
    final text = _render(inventory, format, color: output == null && console.color);

    if (output == null) {
      console.out.write(text);
    } else {
      await File(output).writeAsString(text);
    }
    if (console.errIsTerminal && (output != null || format != _Format.table)) {
      console.err.writeln(summaryLine(inventory));
    }
    return 0;
  }

  String _render(Inventory inventory, _Format format, {required bool color}) => switch (format) {
    _Format.table => renderTable(inventory, color: color),
    _Format.json => renderJson(inventory),
    _Format.markdown => renderMarkdown(inventory),
    _Format.hosts => renderHosts(inventory),
  };
}
