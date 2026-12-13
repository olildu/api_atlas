import 'package:args/command_runner.dart';

/// Guides written by hand. Their commands are checked against the CLI.
const handWrittenGuides = ['doc/ci.md'];

/// Every `api_atlas` command line in the fenced blocks and inline code of
/// [markdown], split into arguments.
List<List<String>> guideCommands(String markdown, {String executable = 'api_atlas'}) {
  final code = [
    for (final match in RegExp(r'^```[^\n]*\n(.*?)^```', multiLine: true, dotAll: true).allMatches(markdown))
      ...match[1]!.split('\n'),
    for (final match in RegExp(r'(?<!`)`([^`\n]+)`(?!`)').allMatches(markdown)) match[1]!,
  ];
  final command = RegExp('(?<![\\w/.-])$executable +(.+)');
  return [
    for (final line in code)
      if (command.firstMatch(line) case final match?)
        [
          for (final word in match[1]!.replaceFirst(RegExp(r' +#.*'), '').trim().split(RegExp(r' +')))
            word.replaceAll(RegExp('^["\']|["\']\$'), ''),
        ],
  ];
}

/// The commands in the guide at [path] that the CLI would reject: an unknown
/// command or option, or a value an option doesn't allow.
List<String> guideProblems(String path, String? markdown, CommandRunner<int> runner) {
  if (markdown == null) return ['$path is missing.'];
  return [
    for (final args in guideCommands(markdown, executable: runner.executableName))
      if (_rejection(runner, args) case final reason?) '$path: `${runner.executableName} ${args.join(' ')}`: $reason',
  ];
}

String? _rejection(CommandRunner<int> runner, List<String> args) {
  try {
    final results = runner.parse(args);
    if (results.command == null) return 'no such command.';
  } on UsageException catch (e) {
    return e.message;
  }
  return null;
}
