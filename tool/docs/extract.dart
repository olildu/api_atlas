import 'package:api_atlas/src/cli/docs.dart';
import 'package:args/args.dart';
import 'package:args/command_runner.dart';

/// The CLI as the docs see it, read from a live [CommandRunner].
class DocReference {
  const DocReference({
    required this.executable,
    required this.description,
    required this.globalOptions,
    required this.commands,
  });

  final String executable;
  final String description;
  final List<DocOption> globalOptions;
  final List<DocCommand> commands;
}

class DocCommand {
  const DocCommand({
    required this.name,
    required this.className,
    required this.description,
    required this.usage,
    required this.options,
    this.docs,
  });

  final String name;

  /// The class that declares the command, so a failing check can say where to write.
  final String className;
  final String description;
  final String usage;
  final List<DocOption> options;

  /// Null when the command doesn't implement [Documented].
  final CommandDocs? docs;

  /// The id used for anchors.
  String get id => 'cmd-$name';
}

class DocOption {
  const DocOption({
    required this.name,
    required this.isFlag,
    required this.isMultiple,
    this.abbr,
    this.help,
    this.valueHelp,
    this.defaultValue,
    this.allowed = const [],
  });

  final String name;
  final bool isFlag;
  final bool isMultiple;
  final String? abbr;
  final String? help;
  final String? valueHelp;
  final String? defaultValue;
  final List<String> allowed;

  /// `-o, --output <file>`.
  String get signature => [if (abbr != null) '-$abbr, ', '--$name', if (!isFlag) ' <${valueHelp ?? 'value'}>'].join();
}

DocReference extractReference(CommandRunner<Object?> runner) => DocReference(
  executable: runner.executableName,
  description: runner.description,
  globalOptions: extractOptions(runner.argParser),
  commands: [
    for (final MapEntry(key: name, value: command) in runner.commands.entries)
      // Aliases map to the same command under another key.
      if (name == command.name && !command.hidden && name != 'help') _command(command),
  ],
);

DocCommand _command(Command<Object?> command) => DocCommand(
  name: command.name,
  className: command.runtimeType.toString(),
  description: command.description,
  usage: command.invocation,
  options: extractOptions(command.argParser),
  docs: switch (command) {
    Documented(:final docs) => docs,
    _ => null,
  },
);

List<DocOption> extractOptions(ArgParser parser) => [
  for (final option in parser.options.values)
    if (!option.hide && option.name != 'help')
      DocOption(
        name: option.name,
        isFlag: option.isFlag,
        isMultiple: option.isMultiple,
        abbr: option.abbr,
        help: option.help,
        valueHelp: option.valueHelp,
        defaultValue: _default(option.defaultsTo),
        allowed: option.allowed ?? const [],
      ),
];

/// A flag that defaults to off, or an empty list, has no default worth showing.
String? _default(Object? value) => switch (value) {
  null || false => null,
  Iterable<Object?>(isEmpty: true) => null,
  final Iterable<Object?> values => values.join(', '),
  _ => '$value'.isEmpty ? null : '$value',
};
