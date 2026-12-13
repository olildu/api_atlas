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

/// A wrapper some listed operation goes through, and where it is declared.
class WrapperDeclaration {
  const WrapperDeclaration({required this.name, required this.location, required this.operations});

  /// As it appears in [Operation.via]: `Class.member`, a constructor such as
  /// `Order` or `Order.fromJson`, or a top-level function's name.
  final String name;

  /// Where the name is written; the class name for a constructor.
  final SourceLocation location;

  /// How many listed operations go through it.
  final int operations;

  factory WrapperDeclaration.fromJson(Map<String, Object?> json) => WrapperDeclaration(
    name: json['name'] as String,
    location: SourceLocation.fromJson(json['location'] as Map<String, Object?>),
    operations: json['operations'] as int,
  );

  Map<String, Object?> toJson() => {'name': name, 'location': location.toJson(), 'operations': operations};
}

class Inventory {
  const Inventory({
    required this.root,
    required this.operations,
    required this.stats,
    this.wrappers = const [],
    this.calls,
  });

  /// Absolute path of the scanned workspace.
  final String root;

  /// Sorted by path, then method, then location.
  final List<Operation> operations;

  final ScanStats stats;

  /// Wrappers the [operations] go through, sorted by location. A wrapper
  /// whose declaration wasn't read is left out.
  final List<WrapperDeclaration> wrappers;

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
      wrappers: [
        for (final w in json['wrappers'] as List? ?? const []) WrapperDeclaration.fromJson(w as Map<String, Object?>),
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'schema': schemaVersion,
    'root': root,
    'stats': stats.toJson(),
    'operations': [for (final o in operations) o.toJson()],
    'wrappers': [for (final w in wrappers) w.toJson()],
  };

  /// Only the operations reported in [files] and the wrappers declared in
  /// them, given as [SourceLocation.path]s. Stats stay those of the whole
  /// scan.
  Inventory inFiles(Set<String> files) => Inventory(
    root: root,
    operations: [
      for (final o in operations)
        if (files.contains(o.location.path)) o,
    ],
    stats: stats,
    wrappers: [
      for (final w in wrappers)
        if (files.contains(w.location.path)) w,
    ],
    calls: calls,
  );
}
