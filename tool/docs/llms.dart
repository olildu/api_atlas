import 'agent_examples.dart';
import 'extract.dart';

const siteUrl = 'https://olildu.github.io/api_atlas/';
const repoUrl = 'https://github.com/olildu/api_atlas';

/// Lines of each example's output that `llms.txt` shows.
const _excerptLines = 12;

/// `llms.txt` in the llmstxt.org layout, from the same extraction as the docs.
///
/// [exampleOutputs] are the outputs of [agentExamples], in order; an excerpt
/// of each is shown under its question.
String renderLlms(DocReference reference, {List<String> exampleOutputs = const []}) {
  final out = StringBuffer()
    ..writeln('# ${reference.executable}')
    ..writeln()
    ..writeln('> ${reference.description}')
    ..writeln()
    ..writeln(
      'Install with `dart pub global activate ${reference.executable}`. The project must already be resolved '
      '(`flutter pub get` or `dart pub get`); the tool never runs pub, builds the app or makes network calls.',
    )
    ..writeln()
    ..writeln(
      'Reach for it in a Flutter or Dart project before changing an API client or repository, before removing '
      'or renaming an endpoint or GraphQL field, when reviewing a pull request that touches networking code, '
      'and to answer "what does this app call" or "where is X called". `api_atlas mcp` serves the same answers '
      'to agents over MCP.',
    )
    ..writeln();
  if (exampleOutputs.isNotEmpty) {
    out
      ..writeln('Worked examples, run on the example app and test fixtures in the repository:')
      ..writeln();
    for (final (i, example) in agentExamples.indexed) {
      final lines = exampleOutputs[i].split('\n');
      out
        ..writeln('**${example.question}** `${exampleCommand(example)}` in `${example.project}/`:')
        ..writeln()
        ..writeln('```')
        ..writeln([...lines.take(_excerptLines), if (lines.length > _excerptLines) '...'].join('\n'))
        ..writeln('```')
        ..writeln()
        ..writeln(example.lookAt)
        ..writeln();
    }
  }
  out
    ..writeln('## Commands')
    ..writeln();
  for (final command in reference.commands) {
    final summary = command.docs?.plain ?? command.description;
    out.writeln('- [${reference.executable} ${command.name}](${siteUrl}docs/#${command.id}): $summary');
  }
  out
    ..writeln()
    ..writeln('## Docs')
    ..writeln()
    ..writeln('- [Documentation](${siteUrl}docs/): install, commands, configuration, GitHub Action and CI usage.')
    ..writeln(
      '- [Agent examples](${siteUrl}agent-examples.md): questions an agent gets about an app, the command for '
      'each, and its full output.',
    )
    ..writeln(
      '- [CI and git hooks]($repoUrl/blob/main/doc/ci.md): recipes for GitHub Actions, GitLab CI, Codemagic and '
      'Bitrise, and pre-commit and lefthook hooks.',
    )
    ..writeln(
      '- [Agent skill]($repoUrl/blob/main/skills/api_atlas/SKILL.md): when to use api_atlas, which command answers '
      'which question, and how to read the JSON.',
    )
    ..writeln()
    ..writeln('## Optional')
    ..writeln()
    ..writeln(
      '- [Command reference]($repoUrl/blob/main/doc/commands.md): every command and option with examples and '
      'exit codes, generated from the CLI.',
    )
    ..writeln('- [Changelog]($repoUrl/blob/main/CHANGELOG.md)');
  return out.toString();
}
