import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/src/cli/docs.dart';
import 'package:api_atlas/src/cli/runner.dart';
import 'package:api_atlas/src/version.dart';
import 'package:args/command_runner.dart';
import 'package:test/test.dart';

import '../tool/docs/agent_examples.dart';
import '../tool/docs/benchmark.dart';
import '../tool/docs/check.dart';
import '../tool/docs/extract.dart';
import '../tool/docs/guides.dart';
import '../tool/docs/html.dart';
import '../tool/docs/llms.dart';
import '../tool/docs/markdown.dart';

class _BlankCommand extends Command<int> implements Documented {
  _BlankCommand() {
    argParser.addOption('level', abbr: 'l', allowed: ['low', 'high'], defaultsTo: 'low', help: 'How much.');
  }

  @override
  String get name => 'blank';

  @override
  String get description => 'A command with a field left empty.';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'Blank',
    plain: 'Does nothing.',
    why: ' ',
    example: 'tool blank',
    exampleOutput: 'nothing',
  );
}

class _UndocumentedCommand extends Command<int> {
  @override
  String get name => 'bare';

  @override
  String get description => 'No CommandDocs at all.';
}

void main() {
  final reference = extractReference(AtlasRunner());
  final committed = File('doc/commands.md').readAsStringSync();

  test('extracts the commands and their options', () {
    expect(reference.commands.map((c) => c.name), [
      'list',
      'check',
      'diff',
      'usage',
      'screens',
      'lint',
      'privacy',
      'export',
      'mcp',
    ]);
    List<String> options(String command) => [
      for (final option in reference.commands.firstWhere((c) => c.name == command).options) option.name,
    ];
    expect(options('list'), ['json', 'md', 'hosts', 'file', 'output']);
    expect(options('check'), ['openapi', 'graphql-schema', 'host', 'format', 'json', 'md', 'output']);
    expect(options('diff'), ['json', 'md', 'output', 'fail-on-change']);
    expect(options('usage'), ['graphql-schema', 'unused', 'refs', 'json']);
    expect(options('privacy'), ['json', 'md', 'output']);
    expect(options('export'), ['format', 'output']);
    expect(options('screens'), ['json', 'output']);
    expect(options('lint'), ['format', 'json', 'md', 'output', 'fail-on']);
    expect(reference.globalOptions.map((o) => o.name), ['version', 'verbose', 'no-cache']);

    final check = reference.commands.firstWhere((c) => c.name == 'check');
    expect(check.usage, 'api_atlas check [path] (--openapi <file> | --graphql-schema <file>)');
    final host = check.options.firstWhere((o) => o.name == 'host');
    expect(host.isMultiple, isTrue);
    expect(check.options.firstWhere((o) => o.name == 'output').signature, '-o, --output <file>');

    final usage = reference.commands.firstWhere((c) => c.name == 'usage');
    expect(usage.usage, 'api_atlas usage (<target> | --unused --graphql-schema <file>) [path]');
    expect(usage.options.firstWhere((o) => o.name == 'refs').isMultiple, isTrue);

    final export = reference.commands.firstWhere((c) => c.name == 'export');
    expect(export.usage, 'api_atlas export --format <http|postman|mock> [path]');
    expect(export.options.first.allowed, ['http', 'postman', 'mock']);

    final failOn = reference.commands
        .firstWhere((c) => c.name == 'lint')
        .options
        .firstWhere((o) => o.name == 'fail-on');
    expect(failOn.allowed, ['error', 'warning', 'info']);
    expect(failOn.defaultValue, 'error');
  });

  test('reads defaults and allowed values from the parser', () {
    final runner = CommandRunner<int>('tool', 'A test tool.')..addCommand(_BlankCommand());
    final option = extractReference(runner).commands.single.options.single;
    expect(option.defaultValue, 'low');
    expect(option.allowed, ['low', 'high']);
    expect(describeOption(option), 'How much. One of: `low`, `high`. Default: `low`.');
  });

  test('passes on the current tree', () {
    expect(
      docsProblems(reference, committedMarkdown: committed, generatedMarkdown: renderCommandsMarkdown(reference)),
      isEmpty,
    );
  });

  test('names the command and field that is blank', () {
    final runner = CommandRunner<int>('tool', 'A test tool.')
      ..addCommand(_BlankCommand())
      ..addCommand(_UndocumentedCommand());
    final problems = readerGaps(extractReference(runner));
    expect(problems, [
      'tool blank: missing why in the CommandDocs of _BlankCommand.',
      'tool bare: no docs. Implement Documented in _UndocumentedCommand.',
    ]);
  });

  test('says doc/commands.md is stale when it differs', () {
    final problems = docsProblems(
      reference,
      committedMarkdown: '$committed\nedited by hand\n',
      generatedMarkdown: renderCommandsMarkdown(reference),
    );
    expect(problems, [contains('doc/commands.md is stale')]);
    expect(problems.single, contains('dart run tool/docs.dart'));
  });

  test('finds the commands in a guide', () {
    const guide = r'''
Install with `dart pub global activate api_atlas`, then run `api_atlas lint --fail-on warning app`.

```yaml
- key: api_atlas-cache
- run: api_atlas diff "origin/$BASE" --fail-on-change  # fails on a change
```
''';
    expect(guideCommands(guide), [
      ['diff', r'origin/$BASE', '--fail-on-change'],
      ['lint', '--fail-on', 'warning', 'app'],
    ]);
  });

  test('says which commands in a guide the CLI rejects', () {
    const guide = '`api_atlas lint --fail-on loud`, `api_atlas lint --colour`, `api_atlas lnt`, `api_atlas list`';
    expect(guideProblems('doc/x.md', guide, AtlasRunner()), [
      startsWith('doc/x.md: `api_atlas lint --fail-on loud`: '),
      startsWith('doc/x.md: `api_atlas lint --colour`: '),
      'doc/x.md: `api_atlas lnt`: no such command.',
    ]);
    expect(guideProblems('doc/x.md', null, AtlasRunner()), ['doc/x.md is missing.']);
  });

  test('the commands in the hand-written guides run', () {
    for (final guide in handWrittenGuides) {
      expect(guideCommands(File(guide).readAsStringSync()), isNotEmpty);
      expect(guideProblems(guide, File(guide).readAsStringSync(), AtlasRunner()), isEmpty);
    }
  });

  test('llms.txt lists each command', () {
    final llms = renderLlms(reference);
    expect(llms, startsWith('# api_atlas\n\n> '));
    for (final command in reference.commands) {
      expect(llms, contains('[api_atlas ${command.name}]('));
    }
    expect(llms, contains('## Optional'));
    expect(llms, contains('[Agent skill]('));
  });

  test('llms.txt shows an excerpt of each agent example', () {
    final outputs = [
      for (final (i, _) in agentExamples.indexed) List.generate(20, (line) => 'out $i.$line').join('\n'),
    ];
    final llms = renderLlms(reference, exampleOutputs: outputs);
    for (final (i, example) in agentExamples.indexed) {
      expect(llms, contains('**${example.question}** `${exampleCommand(example)}`'));
      expect(llms, contains('out $i.11\n...\n```'));
      expect(llms, isNot(contains('out $i.12')));
    }
    expect(llms.indexOf('Worked examples'), lessThan(llms.indexOf('## Commands')));
  });

  test('the agent examples match doc/agent-examples.md', () async {
    await resolveExampleProjects('.');
    final outputs = [for (final example in agentExamples) await runAgentExample('.', example)];
    final generated = renderAgentExamples(outputs);
    expect(examplesProblems(File(agentExamplesMarkdown).readAsStringSync(), generated: generated), isEmpty);
    expect(examplesProblems('$generated\nedited by hand\n', generated: generated), [contains('is stale')]);
    expect(examplesProblems(null, generated: generated), [contains('is missing')]);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the page has a section and a nav link for each command and fills every slot', () {
    final template = File('tool/docs/page.html').readAsStringSync();
    final page = renderDocsPage(
      template: template,
      reference: reference,
      readme: File('README.md').readAsStringSync(),
      actionYaml: File('action.yml').readAsStringSync(),
      benchmarkResults: File('benchmark/results.json').readAsStringSync(),
      version: '0.0.0',
    );
    for (final command in reference.commands) {
      expect(page, contains('<section class="doc-section command" id="${command.id}"'));
      expect(page, contains('<a href="#${command.id}">'));
    }
    expect(page, contains('<code>fail-on-change</code>'));
    expect(page, contains('uses: olildu/api_atlas@v0'));
    expect(page, contains('<section class="doc-section" id="benchmark"'));
    expect(page, contains('<a href="#benchmark">'));
    // Only the template's own slots: an example may show `{{id}}`.
    for (final slot in RegExp(r'\{\{[a-z-]+\}\}').allMatches(template)) {
      expect(page, isNot(contains(slot[0])));
    }
  });

  group('benchmark', () {
    const results = '''
{
  "version": "0.0.0",
  "dart": "3.0.0",
  "apps": [
    {
      "app": "shop",
      "repository": "https://github.com/example/shop",
      "commit": "abc1234",
      "path": "app",
      "files": 12,
      "expected": 2,
      "found": 2,
      "matched": 1,
      "misplaced": 1,
      "unresolved": 0,
      "misses": ["GET /orders  lib/api.dart:9"],
      "extras": ["GET /orders  lib/client.dart:3"],
      "coldSeconds": 2.5,
      "warmSeconds": 0.5
    }
  ]
}''';

    test('renders a row per app and its misses', () {
      final html = benchmarkSection(parseBenchmark(results));
      expect(html, contains('<a href="https://github.com/example/shop/tree/abc1234/app">example/shop/app</a>'));
      expect(html, contains('<td>50.0%</td><td>50.0%</td><td>0</td><td>2.5 s</td><td>0.5 s</td>'));
      expect(html, contains('1 of the misses were found, but reported at another line'));
      expect(html, contains('GET /orders  lib/api.dart:9'));
    });

    test('reports labels changed since the recorded run', () {
      final parsed = parseBenchmark(results);
      const labels = '# comment\nGET /orders  lib/api.dart:9\nPOST /orders  lib/api.dart:12  # note\n';
      expect(benchmarkProblems(parsed, {'shop': labels}), isEmpty);
      expect(benchmarkProblems(parsed, {'shop': '$labels\nDELETE /orders  lib/api.dart:20\n'}), [
        contains('has 3 entries but benchmark/results.json was recorded with 2'),
      ]);
      expect(benchmarkProblems(parsed, {'shop': null}), [contains('no benchmark/expected/shop.txt')]);
    });
  });

  test('the plugin manifests and server.json carry the package version', () {
    for (final path in ['plugin.json', '.claude-plugin/plugin.json', '.codex-plugin/plugin.json', 'server.json']) {
      final manifest = jsonDecode(File(path).readAsStringSync()) as Map;
      expect(manifest['version'], packageVersion, reason: path);
    }
  });

  test('the skill is linked where agents look for it', () {
    final skill = File('skills/api_atlas/SKILL.md').readAsStringSync();
    expect(skill, startsWith('---\nname: api_atlas\ndescription: '));
    for (final link in ['.claude/skills/api_atlas', '.agents/skills/api_atlas']) {
      expect(Link(link).targetSync(), '../../skills/api_atlas', reason: link);
      expect(File('$link/SKILL.md').readAsStringSync(), skill, reason: link);
    }
  });
}
