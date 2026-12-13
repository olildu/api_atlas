import 'dart:io';

import 'package:api_atlas/src/cli/console.dart';
import 'package:api_atlas/src/cli/runner.dart';
import 'package:path/path.dart' as p;

const agentExamplesMarkdown = 'doc/agent-examples.md';

/// A question an agent might have, the command that answers it, and what to
/// read in the output.
class AgentExample {
  const AgentExample({
    required this.question,
    required this.project,
    required this.args,
    required this.lookAt,
    this.edits = const {},
  });

  final String question;

  /// The project it runs on, relative to the repository root.
  final String project;

  final List<String> args;
  final String lookAt;

  /// Replacements made after committing [project] to a scratch repository,
  /// for a `diff` against that commit: file to (from, to).
  final Map<String, (String, String)> edits;
}

const agentExamples = [
  AgentExample(
    question: 'What backend calls does this app make?',
    project: 'example',
    args: ['list'],
    lookAt:
        'One call per line: method, full URL, file:line, the wrapper it goes through. Edit the call at file:line; '
        'the wrapper (`ApiClient.get`) is shared by other calls. Add `--json` to read it in code.',
  ),
  AgentExample(
    question: 'The backend wants to remove `DELETE /v1/orders/{id}`. Does the app use it?',
    project: 'example',
    args: ['usage', 'DELETE /v1/orders/{id}'],
    lookAt:
        '"not used", and exit code 1. Add `--refs v1.4,v1.5` to check the release tags too: installed apps '
        'keep calling what they shipped with.',
  ),
  AgentExample(
    question: 'Who calls `GET /v1/orders/{id}`?',
    project: 'example',
    args: ['usage', 'GET /v1/orders/{id}'],
    lookAt:
        'Every place that sends it, with its wrapper. Placeholders match any name, so `{orderId}` finds `{id}`, '
        'and a full URL such as `https://api.example.com/v1/orders/42` works too.',
  ),
  AgentExample(
    question: 'What does my branch change on the wire?',
    project: 'example',
    args: ['diff', 'HEAD'],
    edits: {
      'lib/orders_api.dart': (
        "_api.get('/v1/orders/\$id')",
        "_api.get('/v2/orders/\$id');\n\n"
            "  Future<void> cancel(int id) => _api.post('/v1/orders/\$id/cancel', null)",
      ),
    },
    lookAt:
        'Calls added, changed and removed since the ref, compared by method and path, so moved code is not a '
        'change. Here the branch moved the order lookup to /v2 and added a cancel call. Use `origin/main` as the '
        'ref for a pull request.',
  ),
  AgentExample(
    question: 'Is the GraphQL field `me.name` still selected?',
    project: 'test/fixtures/graphql_basic',
    args: ['usage', 'me.name'],
    lookAt:
        'The operations that select it. The `?` line counts documents only known at runtime, which may select '
        'it too: read them before removing the field. Pass `--graphql-schema` to match `User.name` exactly.',
  ),
  AgentExample(
    question: 'Which screen sends each call?',
    project: 'test/fixtures/screens',
    args: ['screens'],
    lookAt:
        'Calls grouped by the widget that leads to them. The last column is the path from the screen down to '
        'the call, through Blocs and methods.',
  ),
  AgentExample(
    question: 'Which calls have a URL known only at runtime?',
    project: 'test/fixtures/unresolved',
    args: ['list'],
    lookAt:
        'A `?` marks a call whose URL is built at runtime, here from a setting. It is listed, never dropped: '
        '`list --json` gives it `"confidence": "heuristic"` and the code that builds the URL as `expression`. '
        '`{baseUrl}` is a value the scan could not read; the rest of the path is still known.',
  ),
];

/// Runs [example] from [root] and returns its output, with timings removed
/// so it is the same on every run.
Future<String> runAgentExample(String root, AgentExample example) async {
  var project = p.join(root, example.project);
  Directory? scratch;
  if (example.edits.isNotEmpty) {
    scratch = await Directory.systemTemp.createTemp('api_atlas_example_');
    await _copy(Directory(project), scratch);
    project = scratch.path;
    await File(p.join(project, '.gitignore')).writeAsString('.dart_tool/\npubspec.lock\n');
    await _git(project, ['init', '--quiet']);
    await _git(project, ['add', '.']);
    await _git(project, [
      '-c',
      'user.name=docs',
      '-c',
      'user.email=docs@example.com',
      'commit',
      '--quiet',
      '-m',
      'base',
    ]);
    for (final MapEntry(key: path, value: (from, to)) in example.edits.entries) {
      final file = File(p.join(project, path));
      final source = await file.readAsString();
      if (!source.contains(from)) throw StateError('$path has no `$from`.');
      await file.writeAsString(source.replaceFirst(from, to));
    }
  }
  try {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await AtlasRunner(
      console: Console(out: out, err: err),
    ).run([...example.args, project]);
    final text = '$out'.replaceAll(RegExp(r' in \d+(\.\d+)? s\b'), '').trimRight();
    if (err.isNotEmpty) throw StateError('api_atlas ${example.args.join(' ')} in ${example.project}: $err');
    return code == 0 ? text : '$text\n\n(exit code $code)';
  } finally {
    await scratch?.delete(recursive: true);
  }
}

/// The examples as Markdown, with [outputs] in the same order.
String renderAgentExamples(List<String> outputs) {
  final out = StringBuffer()
    ..writeln('# api_atlas for agents: worked examples')
    ..writeln()
    ..writeln(
      'Questions an AI coding agent gets about a Flutter or Dart app, the command that answers each, and what '
      'to read in the output. The outputs are real runs on projects in this repository. Generated by '
      '`dart run tool/docs.dart`; do not edit by hand.',
    );
  for (final (i, example) in agentExamples.indexed) {
    out
      ..writeln()
      ..writeln('## ${example.question}')
      ..writeln()
      ..writeln('In `${example.project}/`:')
      ..writeln()
      ..writeln('```')
      ..writeln('\$ ${exampleCommand(example)}')
      ..writeln(outputs[i])
      ..writeln('```')
      ..writeln()
      ..writeln(example.lookAt);
  }
  return out.toString();
}

/// [example] as a shell command, run from its project folder.
String exampleCommand(AgentExample example) =>
    ['api_atlas', for (final arg in example.args) arg.contains(' ') ? "'$arg'" : arg].join(' ');

/// Runs `dart pub get` in each example project that isn't resolved yet.
Future<void> resolveExampleProjects(String root) async {
  for (final project in {for (final example in agentExamples) example.project}) {
    final dir = p.join(root, project);
    if (File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) continue;
    final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: dir);
    if (result.exitCode != 0) throw StateError('dart pub get failed in $project:\n${result.stderr}');
  }
}

Future<void> _git(String dir, List<String> args) async {
  final result = await Process.run('git', args, workingDirectory: dir);
  if (result.exitCode != 0) throw StateError('git ${args.join(' ')}: ${result.stderr}');
}

Future<void> _copy(Directory from, Directory to) async {
  await for (final entity in from.list(recursive: true)) {
    if (entity is! File) continue;
    final relative = p.relative(entity.path, from: from.path);
    if (p.split(relative).first == 'build') continue;
    final target = File(p.join(to.path, relative));
    await target.parent.create(recursive: true);
    await entity.copy(target.path);
  }
}
