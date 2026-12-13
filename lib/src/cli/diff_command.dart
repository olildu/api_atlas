import 'dart:io';

import 'package:args/command_runner.dart';

import '../diff/diff.dart';
import '../diff/render.dart';
import '../inventory/inventory.dart';
import '../out/style.dart';
import 'console.dart';
import 'docs.dart';
import 'runner.dart';

/// Builds the inventory for the workspace at a path, as of a git ref.
typedef RefScanner = Future<Inventory> Function(String path, String ref);

class DiffCommand extends Command<int> implements Documented {
  DiffCommand(this.console, this.scanner, this.refScanner) {
    argParser
      ..addFlag('json', negatable: false, help: 'Print JSON.')
      ..addFlag('md', negatable: false, help: 'Print Markdown for a pull-request comment; nothing when unchanged.')
      ..addOption('output', abbr: 'o', valueHelp: 'file', help: 'Write to a file instead of stdout.')
      ..addFlag('fail-on-change', negatable: false, help: 'Exit with 1 when any backend call changed.');
  }

  final Console console;
  final Scanner scanner;
  final RefScanner refScanner;

  @override
  String get name => 'diff';

  @override
  String get description => 'Show the backend calls added, changed or removed since a git ref.';

  @override
  String get invocation => '${runner!.executableName} $name <base-ref> [path]';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'See what changed since a git ref',
    plain:
        'Scans the project as it was at a git ref and as it is now, and prints the backend calls added, '
        'changed and removed in between.',
    why:
        'Use it on pull requests: a renamed path or a new endpoint is easy to miss in a code review, and '
        'this puts it in one short list. The GitHub Action runs it for you and posts the result as a comment.',
    example: 'api_atlas diff HEAD',
    exampleOutput: '''
Added
  POST https://api.example.com/v1/orders/{id}/cancel  lib/orders_api.dart:22

Changed
  GET https://api.example.com/v1/orders/{id} -> GET https://api.example.com/v2/orders/{id}  lib/orders_api.dart:18

1 added · 1 changed''',
    exitCodes: {
      0: 'The diff finished. Without `--fail-on-change` this is the exit code whether or not calls changed.',
      1: 'With `--fail-on-change`: at least one call was added, changed or removed.',
      66: 'git is missing, the path is not in a git repository, or the ref could not be resolved.',
    },
    guides: [
      DocGuide('How calls are compared', [
        'Calls are matched by method and path, not by line, so moving code around is not a change. A call '
            'removed and another added in the same function count as one changed call, as in the example '
            'above, where an uncommitted edit moved one path from `/v1` to `/v2` and added a cancel call. '
            'A base URL that changes from one known host to another is also a change.',
        '`--md` prints a table for a pull request comment, and nothing at all when no call changed, so an '
            'empty file means there is nothing to post.',
        'The `--json` output is described by the JSON Schema in '
            '[`doc/schemas/diff.schema.json`](https://github.com/olildu/api_atlas/blob/main/doc/schemas/diff.schema.json).',
      ]),
      DocGuide('How the base is scanned', [
        'The ref is checked out into a temporary git worktree, which is removed afterwards; your working '
            'tree is never touched. The current side is the files on disk, uncommitted changes included. The '
            "worktree reuses the current checkout's `.dart_tool/package_config.json`, so nothing runs pub "
            'get: a dependency that changed between the two refs is analyzed at its current version.',
        'Remote branches have to be fetched first. In a shallow CI clone, fetch the base branch '
            '(`git fetch origin main`) before diffing against `origin/main`. If the project did not exist at '
            'the ref, every call shows as added.',
        'The scan of each commit is saved with the other cached scans (see `list`), keyed by the commit, the '
            'package configs copied in and the SDK. Diffing against the same tag or commit again skips the '
            'checkout and the scan. A branch that moved points at a new commit, so it is scanned again.',
      ]),
    ],
  );

  @override
  void printUsage() => console.out.writeln(usage);

  @override
  Future<int> run() async {
    final results = argResults!;
    if (results.flag('json') && results.flag('md')) usageException('Use only one of --json and --md.');
    final (ref, path) = switch (results.rest) {
      [final ref] => (ref, '.'),
      [final ref, final path] => (ref, path),
      [] => usageException('Give the git ref to compare with, for example origin/main.'),
      _ => usageException('Give a git ref and at most one path.'),
    };

    final base = await refScanner(path, ref);
    final head = await scanner(path);
    final diff = InventoryDiff.between(base, head);

    final text = results.flag('json')
        ? renderDiffJson(diff)
        : results.flag('md')
        ? renderDiffMarkdown(diff)
        : renderDiffText(diff, style: Style(color: results.option('output') == null && console.color));
    final output = results.option('output');
    if (output == null) {
      console.out.write(text);
    } else {
      await File(output).writeAsString(text);
    }
    return results.flag('fail-on-change') && !diff.isEmpty ? 1 : 0;
  }
}
