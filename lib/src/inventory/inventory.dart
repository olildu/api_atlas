import '../flow/call_graph.dart';
import 'operation.dart';

/// Version of the JSON written by `api_atlas list --json`. Bump it on any
/// change that could break a reader.
const schemaVersion = 1;

class ScanStats {
  const ScanStats({
    required this.files,
    required this.filesResolved,
    required this.rounds,
    required this.wrappers,
    required this.elapsed,
    this.filesCached = 0,
  });

  /// Dart files under the scanned packages' `lib/` folders.
  final int files;

  /// Files the analyzer had to resolve. The rest were ruled out by a text scan.
  final int filesResolved;

  final int rounds;

  /// Methods and functions found to pass a URL through to a client.
  final int wrappers;

  final Duration elapsed;

  /// Of [filesResolved], those whose findings were read from the disk cache
  /// instead. Not part of the JSON.
  final int filesCached;

  factory ScanStats.fromJson(Map<String, Object?> json) => ScanStats(
    files: json['files'] as int,
    filesResolved: json['filesResolved'] as int,
    rounds: json['rounds'] as int,
    wrappers: json['wrappers'] as int,
    elapsed: Duration(milliseconds: json['elapsedMs'] as int),
  );

  Map<String, Object?> toJson() => {
    'files': files,
    'filesResolved': filesResolved,
    'rounds': rounds,
    'wrappers': wrappers,
    'elapsedMs': elapsed.inMilliseconds,
  };
}

class Inventory {
  const Inventory({required this.root, required this.operations, required this.stats, this.calls});

  /// Absolute path of the scanned workspace.
  final String root;

  /// Sorted by path, then method, then location.
  final List<Operation> operations;

  final ScanStats stats;

  /// Who calls whom, when the scan was asked to follow callers. Not part of
  /// the JSON.
  final CallGraph? calls;

  Iterable<Operation> get unresolved => operations.where((o) => o.confidence == Confidence.heuristic);

  factory Inventory.fromJson(Map<String, Object?> json) {
    final version = json['schema'];
    if (version != schemaVersion) {
      throw FormatException('Unsupported api_atlas schema $version (expected $schemaVersion).');
    }
    return Inventory(
      root: json['root'] as String,
      operations: [for (final o in json['operations'] as List) Operation.fromJson(o as Map<String, Object?>)],
      stats: ScanStats.fromJson(json['stats'] as Map<String, Object?>),
    );
  }

  Map<String, Object?> toJson() => {
    'schema': schemaVersion,
    'root': root,
    'stats': stats.toJson(),
    'operations': [for (final o in operations) o.toJson()],
  };
}
