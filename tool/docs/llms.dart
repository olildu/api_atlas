import 'extract.dart';

const siteUrl = 'https://olildu.github.io/api_atlas/';
const repoUrl = 'https://github.com/olildu/api_atlas';

/// `llms.txt` in the llmstxt.org layout, from the same extraction as the docs.
String renderLlms(DocReference reference) {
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
