import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../inventory/inventory.dart';
import '../out/hosts.dart';
import '../out/json.dart';
import '../out/markdown.dart';
import '../out/listing.dart';
import '../out/style.dart';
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
      ..addMultiOption(
        'file',
        valueHelp: 'path',
        splitCommas: false,
        help:
            'Only the calls reported in this file and the wrappers declared in it. Relative to the project '
            'root, or absolute. Can be given more than once.',
      )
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
example  2 calls to 1 backend

https://api.example.com  2
  POST  /v1/orders       orders_api.dart:20  via ApiClient.post
  GET   /v1/orders/{id}  orders_api.dart:18  via ApiClient.get

Scanned 1 file in 0.5 s.''',
    exitCodes: {0: 'The scan finished, whatever it found.'},
    guides: [
      DocGuide('Reading the list', [
        'On a terminal, calls are grouped under the backend they go to, busiest first: a base URL, '
            '`GraphQL`, `Supabase`, `Firestore` or `Cloud Functions` for calls through those SDKs, or `Base URL set '
            'at runtime` when the code only builds the path. Each row is one '
            'endpoint: the method, the path, where it is sent from and the first wrapper it goes through. The '
            'same call made from several places is one row with `+N` after its location. Path parameters '
            "become placeholders, so `'/v1/orders/\$id'` is listed as `/v1/orders/{id}`. The output above is "
            'from the `example/` app in the repository.',
        'A call whose URL is only known at runtime, such as one read from a server response, is marked with '
            '`?` and listed last in its group. `--json` and `--md` include the code that builds the URL.',
        'When stdout is not a terminal, as in a pipe or with `-o`, the list is flat instead: one line per call '
            'site with the full URL and location, ending with a count of calls, unresolved calls and files. '
            'That form stays the same between versions, so scripts can rely on it; `--json` is better still.',
      ]),
      DocGuide('Other formats', [
        '`--json` prints every call with its client, enclosing member, full wrapper chain and a confidence '
            'level: `resolved`, `inferred` (a wrapper was assumed to pass the URL through unchanged) or '
            '`heuristic`. The top-level `schema` number changes when the format changes in a way that could '
            'break a reader. The format is described by the JSON Schema in '
            '[`doc/schemas/list.schema.json`](https://github.com/olildu/api_atlas/blob/main/doc/schemas/list.schema.json); every other '
            '`--json` output embeds operations in the same shape, from '
            '[`doc/schemas/operation.schema.json`](https://github.com/olildu/api_atlas/blob/main/doc/schemas/operation.schema.json).',
        'It also lists, under `wrappers`, each wrapper the calls go through: its name as in `via`, where it is '
            'declared (the line and column of its name, or of the class name for a constructor) and how many of '
            'the listed calls go through it. Request object constructors and the factories that build them count '
            'as wrappers when they appear in `via`.',
        '`--file lib/orders_api.dart` keeps only the calls reported in that file and the wrappers declared in it, '
            'in every format. It can be given more than once. The whole project is still scanned, since calls '
            'into a file come from other files, so with a saved scan it costs no more than a full list. An editor '
            'can use `list --json --file` to annotate the file that is open.',
        '`--md` prints a Markdown table, and `--hosts` prints one line per host with its call count and '
            'methods. Calls without a known base URL are grouped as `(relative)`, and calls through a backend '
            'SDK as `(supabase)`, `(firestore)` or `(functions)`.',
      ]),
      DocGuide('Reruns', [
        'Each scan is saved in `~/.cache/api_atlas` (`API_ATLAS_CACHE` to move it), beside the analyzer\'s '
            'own cache. Every command that scans uses it. When nothing changed, a rerun reads the saved scan '
            'instead of the code, in well under a second even on an app of two thousand files. Nothing changed '
            'means: every Dart and GraphQL file under the scanned `lib/` folders and those of path dependencies '
            'has the same size and modification time (a file that was only touched is compared by content), '
            'and so do `api_atlas.yaml`, each package\'s pubspec, lock file, package config and analysis '
            'options, the SDK and the api_atlas version.',
        'After an edit, only the files whose findings could have changed are analyzed again; the rest are read '
            'back from what the last scan saved about each file. A file is reused while its own content and the '
            'API of every library it imports, directly or not, stay the same. Editing a method body analyzes '
            'that one file again. Renaming a method, changing a constant or a class\'s supertype analyzes every '
            'file that imports it, even through other files, which on a large app can be most of it.',
        '`--no-cache`, or `API_ATLAS_NO_CACHE=1`, scans from scratch and saves nothing. Saved scans take at '
            'most 256 MB; the ones used longest ago are deleted first. A damaged entry is ignored and written '
            'again.',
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

    final files = results.multiOption('file');
    final scanned = await scanner(path);
    final inventory = files.isEmpty
        ? scanned
        : scanned.inFiles({for (final file in files) _projectPath(file, scanned.root)});
    final text = output == null && format == _Format.table && console.outIsTerminal
        ? renderListing(
            inventory,
            style: Style(color: console.color, width: console.width),
          )
        : _render(inventory, format, color: output == null && console.color);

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

  /// [file] as operations give their location: relative to [root], with
  /// forward slashes.
  String _projectPath(String file, String root) =>
      p.posix.joinAll(p.split(p.relative(p.normalize(p.join(root, file)), from: root)));

  String _render(Inventory inventory, _Format format, {required bool color}) => switch (format) {
    _Format.table => renderTable(inventory, color: color),
    _Format.json => renderJson(inventory),
    _Format.markdown => renderMarkdown(inventory),
    _Format.hosts => renderHosts(inventory, style: Style(color: color)),
  };
}
