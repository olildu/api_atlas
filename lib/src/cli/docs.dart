/// Implemented by commands that carry hand-written documentation.
///
/// An interface rather than an extension getter on `Command`: extension
/// members dispatch on the static type, so a getter reached through a
/// `Command` reference would never see a subclass's docs.
abstract interface class Documented {
  CommandDocs get docs;
}

/// The prose half of a command's documentation. The other half (usage,
/// options, defaults) is read from the command's `ArgParser`, so it can't
/// drift from the CLI.
///
/// Text fields may use `backticks` for code.
class CommandDocs {
  const CommandDocs({
    required this.title,
    required this.plain,
    required this.why,
    required this.example,
    required this.exampleOutput,
    this.exitCodes = const {},
    this.guides = const [],
  });

  /// What the command is for, in a few words.
  final String title;

  /// One plain sentence on what it does.
  final String plain;

  /// When to reach for it.
  final String why;

  /// A real invocation, without the prompt.
  final String example;

  /// What [example] printed when it was last run.
  final String exampleOutput;

  /// What each exit code means for this command.
  final Map<int, String> exitCodes;

  /// Longer sections, in reading order.
  final List<DocGuide> guides;
}

class DocGuide {
  const DocGuide(this.title, this.paragraphs);

  final String title;
  final List<String> paragraphs;
}
