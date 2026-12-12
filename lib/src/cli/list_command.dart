import 'dart:io';

import 'package:args/command_runner.dart';

import '../inventory/inventory.dart';
import '../out/hosts.dart';
import '../out/json.dart';
import '../out/markdown.dart';
import '../out/summary.dart';
import '../out/table.dart';
import 'console.dart';
import 'runner.dart';

enum _Format { table, json, markdown, hosts }

class ListCommand extends Command<int> {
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
