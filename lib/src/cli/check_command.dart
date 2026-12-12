import 'dart:io';

import 'package:args/command_runner.dart';

import '../check/contract.dart';
import '../check/openapi.dart';
import '../check/report.dart';
import 'console.dart';
import 'runner.dart';

enum _Format { text, json, markdown }

class CheckCommand extends Command<int> {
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
