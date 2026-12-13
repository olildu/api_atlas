import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
// A disk-backed summary store is only reachable through the implementation
// classes. Pinned with the analyzer major version.
// ignore: implementation_imports
import 'package:analyzer/src/dart/analysis/analysis_context_collection.dart';
// ignore: implementation_imports
import 'package:analyzer/src/dart/analysis/file_byte_store.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import 'cache/saved_scan.dart';
import 'cache/scan_cache.dart';
import 'flow/call_graph.dart';
import 'flow/extractor.dart';
import 'flow/facts.dart';
import 'flow/solver.dart';
import 'flow/template.dart';
import 'inventory/inventory.dart';
import 'inventory/operation.dart';
import 'prefilter/token_index.dart';
import 'workspace/sdk.dart';
import 'workspace/workspace.dart';

/// Finds every backend call in [workspace].
///
/// Files are resolved in rounds: first those that touch an HTTP client, then
/// those that call a newly found wrapper or declare something a URL refers to.
///
/// With [callerDepth], files that call the members sending requests are
/// resolved too, up to that many calls away, and the result carries a
/// [CallGraph]. They only add to the graph, never to the operations.
///
/// With a [cache], a scan of the same files with the same settings is read
/// back from it instead.
Future<Inventory> scan(
  Workspace workspace, {
  void Function(String status)? onProgress,
  int callerDepth = 0,
  ScanCache? cache,
}) async {
  final stopwatch = Stopwatch()..start();
  final sdk = findSdk(workspace);
  String relative(String file) => _displayPath(file, workspace);
  final saved = cache == null ? null : SavedScan(cache, workspace, sdk: sdk, callerDepth: callerDepth);
  if (saved?.load(relative: relative) case final inventory?) {
    final stats = inventory.stats;
    return Inventory(
      root: inventory.root,
      operations: inventory.operations,
      stats: ScanStats(
        files: stats.files,
        filesResolved: stats.filesResolved,
        rounds: stats.rounds,
        wrappers: stats.wrappers,
        elapsed: stopwatch.elapsed,
      ),
      calls: inventory.calls,
    );
  }

  final byteStore = EvictingFileByteStore(_cacheDir(), 512 * 1024 * 1024);
  // Packages from the pub cache have no package config of their own, so
  // they get a collection that resolves them with the app's.
  final collections = [
    if (workspace.ownRoots.isNotEmpty)
      AnalysisContextCollectionImpl(includedPaths: workspace.ownRoots, sdkPath: sdk, byteStore: byteStore),
    for (final MapEntry(key: packagesFile, value: roots) in workspace.borrowedRoots.entries)
      AnalysisContextCollectionImpl(
        includedPaths: roots,
        packageConfigFile: packagesFile,
        sdkPath: sdk,
        byteStore: byteStore,
      ),
  ];
  final contexts = <String, AnalysisContext>{};
  final files = <String>[];
  for (final collection in collections) {
    for (final context in collection.contexts) {
      for (final file in _analyzedFiles(context, workspace)) {
        contexts[file] = context;
        files.add(file);
      }
    }
  }
  final index = TokenIndex(files);
  final isWorkspace = _workspaceMatcher(workspace);
  final solver = Solver();
  final graph = callerDepth > 0 ? CallGraph(relative: relative) : null;

  final resolved = <String>{};
  var pending = index.seeds();
  var rounds = 0;
  while (pending.isNotEmpty) {
    rounds++;
    final referenced = <String>{};
    var done = 0;
    for (final file in pending) {
      onProgress?.call(
        'Reading ${p.basename(workspace.root)}: ${resolved.length + ++done} of ${index.files.length} files',
      );
      final result = await contexts[file]!.currentSession.getResolvedUnit(file);
      if (result is! ResolvedUnitResult) continue;
      final facts = extractFacts(result, isWorkspace: isWorkspace);
      solver.add(facts);
      graph?.add(facts);
      referenced.addAll(facts.references);
    }
    resolved.addAll(pending);
    solver.solve();
    if (Platform.environment['API_ATLAS_DEBUG'] != null) {
      stderr.writeln('round $rounds: ${pending.length} files, ${solver.wrappers.length} wrappers');
    }
    final names = {
      for (final id in {...solver.wrappers.keys, ...solver.missing}) shortName(id),
    };
    pending = {...referenced.where(index.files.contains), ...index.mentioning(names)}.difference(resolved);
  }

  final operations = solver
      .operations(relative: relative)
      .where((o) => !_excludedHost(o, workspace.config.excludeHosts))
      .toList();

  if (graph != null) {
    // Each round reaches one call further up: resolve the files that name a
    // member reached so far, or a Bloc whose widgets may send it events.
    final starts = {for (final operation in operations) ?graph.site(operation.location)?.caller};
    final looked = <String>{};
    for (var round = 0; round < callerDepth; round++) {
      final reached = graph.reachable(starts, depth: callerDepth);
      final names = {
        for (final member in reached) ...[
          shortName(member),
          if (graph.classOf(member) case ClassFacts(kind: ClassKind.bloc, :final name)) name,
        ],
      }.difference(looked);
      looked.addAll(names);
      final more = index.mentioning(names).difference(resolved);
      if (more.isEmpty) break;
      var done = 0;
      for (final file in more) {
        onProgress?.call('Following callers: ${++done} of ${more.length} files');
        final result = await contexts[file]!.currentSession.getResolvedUnit(file);
        if (result is ResolvedUnitResult) graph.add(extractFacts(result, isWorkspace: isWorkspace));
      }
      resolved.addAll(more);
    }
  }
  for (final collection in collections) {
    await collection.dispose();
  }

  final inventory = Inventory(
    root: workspace.root,
    operations: operations,
    stats: ScanStats(
      files: index.files.length,
      filesResolved: resolved.length,
      rounds: rounds,
      wrappers: solver.wrappers.length,
      elapsed: stopwatch.elapsed,
    ),
    calls: graph,
  );
  saved?.save(inventory);
  return inventory;
}

/// A file of the scanned project, relative to its root. A file of a package
/// from the pub cache is shown by its `package:` URI instead, which doesn't
/// change with the cache folder or the git revision.
String _displayPath(String file, Workspace workspace) {
  for (final pkg in workspace.packages) {
    if (pkg.packagesFile != null && p.isWithin(pkg.libDir, file)) {
      return 'package:${pkg.name}/${p.posix.joinAll(p.split(p.relative(file, from: pkg.libDir)))}';
    }
  }
  return p.relative(file, from: workspace.root);
}

/// Linked library summaries, shared by every project on the machine. Keeping
/// them on disk instead of in memory is most of what keeps a scan small, and
/// makes the second scan of a project much faster.
String _cacheDir() {
  final dir = Directory(p.join(cacheRoot(), 'analyzer'))..createSync(recursive: true);
  return dir.path;
}

/// Dart files the project's own analysis options don't exclude, minus
/// `exclude_paths` from api_atlas.yaml.
List<String> _analyzedFiles(AnalysisContext context, Workspace workspace) {
  final excluded = [for (final pattern in workspace.config.excludePaths) Glob(pattern, context: p.posix)];
  bool isExcluded(String file) {
    final relative = p.posix.joinAll(p.split(p.relative(file, from: workspace.root)));
    return excluded.any((glob) => glob.matches(relative));
  }

  return [
    for (final file in context.contextRoot.analyzedFiles())
      if (file.endsWith('.dart') && !file.endsWith('.freezed.dart') && !isExcluded(file) && !_isRetrofitOutput(file))
        file,
  ];
}

/// Retrofit's generated clients only repeat what the annotated interface
/// already says, through `fetch` calls we can't follow.
bool _isRetrofitOutput(String file) =>
    file.endsWith('.g.dart') && File(file).readAsStringSync().contains('RetrofitGenerator');

bool Function(Element) _workspaceMatcher(Workspace workspace) {
  final names = {for (final pkg in workspace.packages) pkg.name};
  final cache = <Uri, bool>{};
  return (element) {
    final uri = element.library?.uri;
    if (uri == null) return false;
    return cache.putIfAbsent(
      uri,
      () => switch (uri.scheme) {
        'package' => names.contains(uri.pathSegments.first),
        'file' => workspace.analysisRoots.any((root) => p.isWithin(root, uri.toFilePath())),
        _ => false,
      },
    );
  };
}

bool _excludedHost(Operation operation, List<String> hosts) {
  final base = operation.baseUrl;
  if (base == null || hosts.isEmpty) return false;
  final host = Uri.tryParse(base)?.host;
  return host != null && hosts.contains(host);
}
