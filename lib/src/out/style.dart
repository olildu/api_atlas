import '../inventory/operation.dart';

/// How output for a person at a terminal looks: colours when the terminal
/// takes them, and lines kept within its width. Output for files and pipes
/// uses the plain renderers instead.
class Style {
  const Style({this.color = false, this.width = 100});

  /// Colourless and 100 columns wide, for tests and files.
  static const plain = Style();

  final bool color;

  /// Columns available. Lines are cut to fit.
  final int width;

  String bold(String s) => _paint(s, '1');
  String dim(String s) => _paint(s, '2');
  String red(String s) => _paint(s, '31');
  String green(String s) => _paint(s, '32');
  String yellow(String s) => _paint(s, '33');
  String blue(String s) => _paint(s, '34');
  String magenta(String s) => _paint(s, '35');
  String cyan(String s) => _paint(s, '36');

  /// HTTP methods and GraphQL operation types, each in its own colour.
  String method(String m) => switch (m.trim()) {
    'GET' || 'HEAD' => green(m),
    'POST' || 'PUT' || 'PATCH' => yellow(m),
    'DELETE' => red(m),
    'QUERY' => cyan(m),
    'MUTATION' => magenta(m),
    'SUBSCRIPTION' => blue(m),
    _ => m,
  };

  String _paint(String s, String code) => color && s.isNotEmpty ? '\x1B[${code}m$s\x1B[0m' : s;
}

/// [s] cut to [max] characters, ending in `…` when cut.
String fit(String s, int max) {
  if (max <= 0) return '';
  if (s.length <= max) return s;
  return max == 1 ? '…' : '${s.substring(0, max - 1)}…';
}

/// [s] padded or cut to exactly [width] characters.
String cell(String s, int width) => fit(s, width).padRight(width);

/// A location short enough to read at a glance: `lib/` is dropped, a
/// `package:` file keeps its package name, and a long path keeps its first
/// folder and its file name: `features/…/order_remote_service.dart:93`.
String shortLocation(SourceLocation location, {int max = 48}) {
  var path = location.path;
  if (path.startsWith('package:')) {
    path = path.substring('package:'.length);
  } else if (path.startsWith('lib/')) {
    path = path.substring('lib/'.length);
  }
  final line = ':${location.line}';
  if (path.length + line.length <= max) return '$path$line';
  final segments = path.split('/');
  if (segments.length > 2) {
    final short = '${segments.first}/…/${segments.last}';
    if (short.length + line.length <= max) return '$short$line';
    return '${fit(segments.last, max - line.length)}$line';
  }
  return '${fit(path, max - line.length)}$line';
}

/// [text] broken into lines of at most [width] columns, each starting with
/// [indent]. Words longer than a line are kept whole.
List<String> wrap(String text, int width, {String indent = ''}) {
  final lines = <String>[];
  var line = StringBuffer(indent);
  for (final word in text.split(' ')) {
    if (line.length > indent.length && line.length + 1 + word.length > width) {
      lines.add(line.toString());
      line = StringBuffer(indent);
    }
    if (line.length > indent.length) line.write(' ');
    line.write(word);
  }
  lines.add(line.toString());
  return lines;
}

/// `1,948` rather than `1948`.
String thousands(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

/// `3 calls`, `1 call`.
String plural(int n, String noun, [String? many]) => '${thousands(n)} ${n == 1 ? noun : many ?? '${noun}s'}';
