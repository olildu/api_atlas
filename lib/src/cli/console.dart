import 'dart:io';

import 'package:args/args.dart';

/// Where the CLI writes, and what it knows about those streams.
class Console {
  Console({
    required this.out,
    required this.err,
    this.outIsTerminal = false,
    this.errIsTerminal = false,
    this.noColor = false,
  }) : status = StatusLine(err, enabled: errIsTerminal);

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

  /// Columns of the terminal stdout writes to, or 100 when it isn't one.
  int get width {
    if (!outIsTerminal) return 100;
    try {
      return stdout.terminalColumns.clamp(60, 200);
    } on StdoutException {
      return 100;
    }
  }

  /// A progress line on stderr, shown only when stderr is a terminal.
  final StatusLine status;
}

/// One line on a terminal that is rewritten as work progresses and cleared
/// when it is done, so it never mixes with the output.
class StatusLine {
  StatusLine(this._sink, {required this.enabled});

  final StringSink _sink;
  final bool enabled;
  final _clock = Stopwatch();
  var _shown = false;
  var _frame = 0;

  static const _frames = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏'];

  /// Shows [text], at most a dozen times a second.
  void update(String text) {
    if (!enabled) return;
    if (_shown && _clock.isRunning && _clock.elapsedMilliseconds < 80) return;
    _clock
      ..reset()
      ..start();
    _frame = (_frame + 1) % _frames.length;
    _sink.write('\r\x1B[2K\x1B[2m${_frames[_frame]} $text\x1B[0m');
    _shown = true;
  }

  void clear() {
    if (!_shown) return;
    _sink.write('\r\x1B[2K');
    _shown = false;
  }
}

/// Output formats of `lint` and `check`.
enum OutputFormat { text, json, md, github }

/// `--format`, or `json` or `md` for the `--json` and `--md` flags that
/// came before it; `text` when none is given.
OutputFormat outputFormat(ArgResults results, Never Function(String) usageException) {
  final chosen = {
    if (results.flag('json')) OutputFormat.json,
    if (results.flag('md')) OutputFormat.md,
    if (results.option('format') case final name?) OutputFormat.values.byName(name),
  };
  if (chosen.length > 1) usageException('Use only one of --format, --json and --md.');
  return chosen.firstOrNull ?? OutputFormat.text;
}
