import 'dart:io';

import 'package:api_atlas/src/cli/runner.dart';
import 'package:api_atlas/src/version.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'docs/agent_examples.dart';
import 'docs/benchmark.dart';
import 'docs/check.dart';
import 'docs/extract.dart';
import 'docs/guides.dart';
import 'docs/html.dart';
import 'docs/llms.dart';
import 'docs/markdown.dart';

const _commandsMarkdown = 'doc/commands.md';
const _benchmarkResults = 'benchmark/results.json';

Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('out', valueHelp: 'dir', defaultsTo: 'build/site', help: 'Where to write the site.')
    ..addFlag('check', negatable: false, help: 'Write nothing; exit 1 when the docs are incomplete or stale.')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Print this usage information.');
  final ArgResults options;
  try {
    options = parser.parse(args);
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n\n${parser.usage}');
    exitCode = 64;
    return;
  }
  if (options.flag('help')) {
    stdout.writeln('Builds the documentation site, doc/commands.md and $agentExamplesMarkdown.\n\n${parser.usage}');
    return;
  }

  final root = p.dirname(p.dirname(p.fromUri(Platform.script)));
  String read(String path) => File(p.join(root, path)).readAsStringSync();

  final reference = extractReference(AtlasRunner());
  final markdown = renderCommandsMarkdown(reference);
  final committed = File(p.join(root, _commandsMarkdown));

  await resolveExampleProjects(root);
  final exampleOutputs = [for (final example in agentExamples) await runAgentExample(root, example)];
  final examples = renderAgentExamples(exampleOutputs);
  final committedExamples = File(p.join(root, agentExamplesMarkdown));

  if (options.flag('check')) {
    final results = parseBenchmark(read(_benchmarkResults));
    final problems = [
      ...docsProblems(
        reference,
        committedMarkdown: committed.existsSync() ? committed.readAsStringSync() : null,
        generatedMarkdown: markdown,
      ),
      ...benchmarkProblems(results, {
        for (final app in results.apps)
          app.app: switch (File(p.join(root, 'benchmark', 'expected', '${app.app}.txt'))) {
            final file when file.existsSync() => file.readAsStringSync(),
            _ => null,
          },
      }),
      ...examplesProblems(
        committedExamples.existsSync() ? committedExamples.readAsStringSync() : null,
        generated: examples,
      ),
      for (final guide in handWrittenGuides)
        ...guideProblems(guide, switch (File(p.join(root, guide))) {
          final file when file.existsSync() => file.readAsStringSync(),
          _ => null,
        }, AtlasRunner()),
    ];
    if (problems.isEmpty) {
      stdout.writeln('Docs are up to date.');
    } else {
      stderr.writeln(problems.join('\n'));
      exitCode = 1;
    }
    return;
  }

  final gaps = readerGaps(reference);
  if (gaps.isNotEmpty) {
    stderr.writeln(gaps.join('\n'));
    exitCode = 1;
    return;
  }

  final out = p.absolute(options.option('out')!);
  _copyTree(p.join(root, 'site'), out);
  _write(
    p.join(out, 'docs', 'index.html'),
    renderDocsPage(
      template: read('tool/docs/page.html'),
      reference: reference,
      readme: read('README.md'),
      actionYaml: read('action.yml'),
      benchmarkResults: read(_benchmarkResults),
      version: packageVersion,
    ),
  );
  _write(p.join(out, 'llms.txt'), renderLlms(reference, exampleOutputs: exampleOutputs));
  _write(p.join(out, 'agent-examples.md'), examples);
  _write(committed.path, markdown);
  _write(committedExamples.path, examples);
  stdout.writeln('Wrote $out, $_commandsMarkdown and $agentExamplesMarkdown.');
}

void _copyTree(String from, String to) {
  for (final file in Directory(from).listSync(recursive: true).whereType<File>()) {
    if (p.basename(file.path) == '.DS_Store') continue;
    final target = File(p.join(to, p.relative(file.path, from: from)));
    target.parent.createSync(recursive: true);
    file.copySync(target.path);
  }
}

void _write(String path, String contents) {
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(contents);
}
