import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/version.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

/// Lines whose expected location is this close to a found operation still
/// count as the same call site (a call split over several lines).
const _lineSlack = 2;

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('record', valueHelp: 'results.json', help: 'Add this run to a results file.')
    ..addOption('run', allowed: ['cold', 'warm'], help: 'Which timing --record fills in.');
  final ArgResults options;
  try {
    options = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exit(64);
  }
  final args = options.rest;
  final record = options.option('record');
  final run = options.option('run');
  if (args.length != 2 || (record == null) != (run == null)) {
    stderr.writeln(
      'usage: dart run benchmark/recall.dart <app path> <expected file> [--record <results.json> --run cold|warm]\n'
      '${parser.usage}',
    );
    exit(64);
  }
  if (run == 'cold' && !_cacheIsEmpty()) {
    stderr.writeln('A cold run needs API_ATLAS_CACHE set to an empty folder.');
    exit(64);
  }
  final expected = _parseExpected(File(args[1]).readAsLinesSync());

  final stopwatch = Stopwatch()..start();
  final inventory = await scan(await loadWorkspace(args[0]));
  stopwatch.stop();

  final result = _match(expected, inventory.operations);
  final found = inventory.operations.length;
  final matchedFound = found - result.extras.length;

  print(args[0]);
  print('expected   ${expected.length}');
  print('found      $found');
  print('recall     ${_percent(result.matched, expected.length)}  (${result.matched}/${expected.length})');
  print('precision  ${_percent(matchedFound, found)}  ($matchedFound/$found)');
  print('unresolved ${inventory.unresolved.length}');
  print('time       ${(stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
  print('peak RSS   ${ProcessInfo.maxRss ~/ (1024 * 1024)} MB');

  if (result.misses.isNotEmpty) {
    print('\nMisses (expected, not found):');
    for (final miss in result.misses) {
      print('  $miss');
    }
  }
  if (result.extras.isNotEmpty) {
    print('\nExtras (found, not expected):');
    for (final extra in result.extras) {
      final detail = extra.expression == null ? '' : '  from `${extra.expression}`';
      print('  ${_describe(extra)}  ${extra.confidence.name}$detail');
    }
  }
  final misplaced = _misplaced(result);
  if (misplaced.isNotEmpty) {
    print('\nFound at another line (counted as a miss and an extra above):');
    for (final (want, op) in misplaced) {
      print('  $want  ->  ${op.location}');
    }
  }

  if (record != null) {
    _record(
      File(record),
      app: p.basenameWithoutExtension(args[1]),
      appPath: args[0],
      run: run!,
      fields: {
        'files': inventory.stats.files,
        'expected': expected.length,
        'found': found,
        'matched': result.matched,
        'unresolved': inventory.unresolved.length,
        'misplaced': misplaced.length,
        'misses': [for (final miss in result.misses) miss.source],
        'extras': [for (final extra in result.extras) _describe(extra)],
      },
      seconds: stopwatch.elapsedMilliseconds / 1000,
    );
  }
}

/// Misses that an extra matches on method and path alone: the call was
/// found, but reported at another place. A `?` path matches anything, so
/// those are left out.
List<(_Expected, Operation)> _misplaced(_Result result) {
  final extras = result.extras.toList();
  return [
    for (final miss in result.misses.where((miss) => !miss.unknownPath))
      if (extras.indexWhere((op) => _sameCall(miss, op)) case final index when index != -1)
        (miss, extras.removeAt(index)),
  ];
}

String _describe(Operation op) => '${op.method} ${_fullPath(op)}  ${op.location}';

/// True when `API_ATLAS_CACHE` names a folder with no analyzer summaries yet.
bool _cacheIsEmpty() {
  final cache = Platform.environment['API_ATLAS_CACHE'];
  if (cache == null) return false;
  final analyzer = Directory(p.join(cache, 'analyzer'));
  return !analyzer.existsSync() || analyzer.listSync().isEmpty;
}

/// Writes this run into the results file, replacing the app's previous
/// entry. A cold and a warm run of the same commit share one entry.
void _record(
  File file, {
  required String app,
  required String appPath,
  required String run,
  required Map<String, Object?> fields,
  required double seconds,
}) {
  final results = file.existsSync()
      ? jsonDecode(file.readAsStringSync()) as Map<String, Object?>
      : <String, Object?>{'apps': <Object?>[]};
  final apps = (results['apps'] as List).cast<Map<String, Object?>>();
  final commit = _git(appPath, ['rev-parse', '--short=7', 'HEAD']);
  final previous = apps.where((entry) => entry['app'] == app).firstOrNull;
  final entry = <String, Object?>{
    'app': app,
    'repository': _git(appPath, ['remote', 'get-url', 'origin']).replaceFirst(RegExp(r'\.git$'), ''),
    'commit': commit,
    'path': _git(appPath, ['rev-parse', '--show-prefix']).replaceFirst(RegExp(r'/$'), ''),
    ...fields,
    // Timings from another commit no longer apply.
    if (previous != null && previous['commit'] == commit) ...{
      for (final key in ['coldSeconds', 'warmSeconds', 'coldPeakRssMb', 'warmPeakRssMb'])
        if (previous.containsKey(key)) key: previous[key],
    },
    '${run}Seconds': double.parse(seconds.toStringAsFixed(1)),
    '${run}PeakRssMb': ProcessInfo.maxRss ~/ (1024 * 1024),
  };
  final index = apps.indexWhere((entry) => entry['app'] == app);
  if (index == -1) {
    apps.add(entry);
  } else {
    apps[index] = entry;
  }
  apps.sort((a, b) => (a['app'] as String).compareTo(b['app'] as String));
  final updated = {'version': packageVersion, 'dart': Platform.version.split(' ').first, 'apps': apps};
  file.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(updated)}\n');
}

String _git(String path, List<String> args) {
  final result = Process.runSync('git', ['-C', path, ...args]);
  if (result.exitCode != 0) throw StateError('git ${args.join(' ')} failed in $path: ${result.stderr}');
  return (result.stdout as String).trim();
}

class _Expected {
  _Expected(this.method, this.path, this.file, this.line, this.source);

  final String method;

  /// Normalized template, or `?` for a URL that can't be known statically.
  final String path;

  final String? file;
  final int? line;
  final String source;

  bool get unknownPath => path == '?';

  @override
  String toString() => source;
}

final _comment = RegExp(r'\s#.*$');

List<_Expected> _parseExpected(List<String> lines) {
  final expected = <_Expected>[];
  for (final (index, raw) in lines.indexed) {
    final line = raw.trimLeft().startsWith('#') ? '' : raw.replaceFirst(_comment, '').trim();
    if (line.isEmpty) continue;
    final fields = line.split(RegExp(r'\s+'));
    if (fields.length < 2 || fields.length > 3) {
      throw FormatException('Expected "METHOD PATH [FILE:LINE]" on line ${index + 1}: $raw');
    }
    String? file;
    int? lineNumber;
    if (fields.length == 3) {
      final colon = fields[2].lastIndexOf(':');
      file = fields[2].substring(0, colon);
      lineNumber = int.parse(fields[2].substring(colon + 1));
    }
    expected.add(_Expected(fields[0].toUpperCase(), _normalize(fields[1]), file, lineNumber, line));
  }
  return expected;
}

/// Drops parameter names and query strings, so `/users/{id}?x=1` and
/// `/users/{userId}` compare equal.
String _normalize(String path) {
  if (path == '?') return path;
  final query = path.indexOf('?');
  final bare = query == -1 ? path : path.substring(0, query);
  return bare.replaceAll(RegExp(r'\{[^}]*\}'), '{}');
}

String _fullPath(Operation op) {
  final base = op.baseUrl;
  if (base == null || base.isEmpty) return op.path;
  final trimmed = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
  return op.path.startsWith('/') ? '$trimmed${op.path}' : '$trimmed/${op.path}';
}

/// The forms an expected path may take for [op]: the bare path, and the
/// host-qualified one used for external hosts.
Set<String> _keys(Operation op) => {_normalize(op.path), if (op.baseUrl != null) _normalize(_fullPath(op))};

bool _sameCall(_Expected want, Operation op) {
  if (want.method != '?' && want.method != op.method) return false;
  return want.unknownPath || _keys(op).contains(want.path);
}

typedef _Result = ({int matched, List<_Expected> misses, List<Operation> extras});

/// Pairs expected entries with found operations. Entries with a location take
/// one operation at that place each, exact line first, then within
/// [_lineSlack]. Entries without one take every operation with the same key.
_Result _match(List<_Expected> expected, List<Operation> operations) {
  final unmatched = operations.toList();
  final pending = expected.where((e) => e.file != null).toList();
  var matched = 0;

  for (final slack in [0, _lineSlack]) {
    for (final want in pending.toList()) {
      final index = unmatched.indexWhere(
        (op) => op.location.path == want.file && (op.location.line - want.line!).abs() <= slack && _sameCall(want, op),
      );
      if (index == -1) continue;
      unmatched.removeAt(index);
      pending.remove(want);
      matched++;
    }
  }

  final misses = [...pending];
  for (final want in expected.where((e) => e.file == null)) {
    final before = unmatched.length;
    unmatched.removeWhere((op) => _sameCall(want, op));
    if (unmatched.length < before) {
      matched++;
    } else {
      misses.add(want);
    }
  }

  return (matched: matched, misses: misses, extras: unmatched);
}

String _percent(int part, int whole) => whole == 0 ? '-' : '${(100 * part / whole).toStringAsFixed(1)}%';
