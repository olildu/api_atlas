import 'dart:io';

/// Where the CLI writes, and what it knows about those streams.
class Console {
  const Console({
    required this.out,
    required this.err,
    this.outIsTerminal = false,
    this.errIsTerminal = false,
    this.noColor = false,
  });

  factory Console.io() => Console(
    out: stdout,
    err: stderr,
    outIsTerminal: stdout.hasTerminal,
    errIsTerminal: stderr.hasTerminal,
    noColor: Platform.environment['NO_COLOR']?.isNotEmpty ?? false,
  );

  final StringSink out;
  final StringSink err;
  final bool outIsTerminal;
  final bool errIsTerminal;

  /// Whether `NO_COLOR` is set.
  final bool noColor;

  bool get color => outIsTerminal && !noColor;
}
