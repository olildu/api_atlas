import 'dart:convert';

import 'html.dart';

/// One app's row in `benchmark/results.json`, as `benchmark/recall.dart`
/// writes it.
class BenchmarkApp {
  BenchmarkApp(Map<String, Object?> json)
    : app = json['app'] as String,
      repository = json['repository'] as String,
      commit = json['commit'] as String,
      path = json['path'] as String,
      files = json['files'] as int,
      expected = json['expected'] as int,
      found = json['found'] as int,
      matched = json['matched'] as int,
      misplaced = json['misplaced'] as int,
      unresolved = json['unresolved'] as int,
      misses = (json['misses'] as List).cast<String>(),
      extras = (json['extras'] as List).cast<String>(),
      coldSeconds = (json['coldSeconds'] as num?)?.toDouble(),
      warmSeconds = (json['warmSeconds'] as num?)?.toDouble();

  final String app;
  final String repository;
  final String commit;

  /// The app's folder inside the repository, empty at the root.
  final String path;

  final int files;
  final int expected;
  final int found;
  final int matched;

  /// Misses whose call was found, but reported at another line.
  final int misplaced;

  final int unresolved;
  final List<String> misses;
  final List<String> extras;
  final double? coldSeconds;
  final double? warmSeconds;

  /// `owner/name`, and the folder when the app isn't at the root.
  String get name {
    final repo = Uri.parse(repository).pathSegments.where((s) => s.isNotEmpty).join('/');
    return path.isEmpty ? repo : '$repo/$path';
  }

  String get url => '$repository/tree/$commit${path.isEmpty ? '' : '/$path'}';
}

typedef BenchmarkResults = ({String version, String dart, List<BenchmarkApp> apps});

BenchmarkResults parseBenchmark(String json) {
  final map = jsonDecode(json) as Map<String, Object?>;
  return (
    version: map['version'] as String,
    dart: map['dart'] as String,
    apps: [for (final app in map['apps'] as List) BenchmarkApp(app as Map<String, Object?>)],
  );
}

/// Apps whose expected file no longer has the number of entries the
/// recorded run was scored against: the labels changed after the run.
List<String> benchmarkProblems(BenchmarkResults results, Map<String, String?> expectedFiles) {
  final problems = <String>[];
  for (final app in results.apps) {
    final text = expectedFiles[app.app];
    if (text == null) {
      problems.add('benchmark/results.json lists ${app.app}, which has no benchmark/expected/${app.app}.txt.');
    } else if (countExpected(text) != app.expected) {
      problems.add(
        'benchmark/expected/${app.app}.txt has ${countExpected(text)} entries but benchmark/results.json '
        'was recorded with ${app.expected}. Rerun the benchmark for ${app.app}.',
      );
    }
  }
  return problems;
}

/// Entries in an expected file, by the rules `benchmark/recall.dart` reads
/// it with: one per line, `#` starts a comment.
int countExpected(String text) => text
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('#') && line.replaceFirst(RegExp(r'\s#.*$'), '').trim().isNotEmpty)
    .length;

/// The results table and each app's misses and extras.
String benchmarkSection(BenchmarkResults results) {
  final apps = [...results.apps]..sort((a, b) => b.files.compareTo(a.files));
  final totalExpected = apps.fold(0, (sum, app) => sum + app.expected);
  final totalMatched = apps.fold(0, (sum, app) => sum + app.matched);
  final out = StringBuffer()
    ..writeln(
      '<p>Measured with api_atlas ${escape(results.version)} on Dart ${escape(results.dart)}: '
      '$totalMatched of $totalExpected labelled calls found across ${apps.length} apps.</p>',
    )
    ..writeln(
      table(
        ['App', 'Dart files', 'Calls', 'Found', 'Recall', 'Precision', 'Unresolved', 'First run', 'Cached'],
        [
          for (final app in apps)
            [
              '<a href="${escape(app.url)}">${escape(app.name)}</a> <code>${escape(app.commit)}</code>',
              '${app.files}',
              '${app.expected}',
              '${app.found}',
              _percent(app.matched, app.expected),
              _percent(app.found - app.extras.length, app.found),
              '${app.unresolved}',
              _seconds(app.coldSeconds),
              _seconds(app.warmSeconds),
            ],
        ],
      ),
    );
  for (final app in apps) {
    if (app.misses.isEmpty && app.extras.isEmpty) continue;
    out.writeln('<h4>${escape(app.name)}</h4>');
    if (app.misplaced > 0) {
      out.writeln(
        '<p>${app.misplaced} of the misses were found, but reported at another line; '
        'they count as a miss and an extra each.</p>',
      );
    }
    out.writeln(
      codeBlock(
        [
          if (app.misses.isNotEmpty) ...['Missed:', for (final miss in app.misses) '  $miss'],
          if (app.extras.isNotEmpty) ...['Extra:', for (final extra in app.extras) '  $extra'],
        ].join('\n'),
        label: '${app.name} misses and extras',
      ),
    );
  }
  return out.toString().trimRight();
}

String _percent(int part, int whole) => whole == 0 ? '-' : '${(100 * part / whole).toStringAsFixed(1)}%';

String _seconds(double? seconds) => seconds == null ? '-' : '${seconds.toStringAsFixed(1)} s';
