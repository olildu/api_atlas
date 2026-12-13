import 'dart:io';

import 'package:path/path.dart' as p;

import '../cache/scan_cache.dart';
import '../inventory/inventory.dart';
import '../scan.dart';
import '../workspace/loader.dart';
import '../workspace/workspace.dart';

/// Scanned projects kept in memory, so an agent asking several questions in
/// a row pays for one scan. A project is scanned again when a Dart file in it
/// was added, removed or changed since.
///
/// With a [disk] cache, the first scan of a project, and each one after a
/// change, reads what it can from the scans saved on disk.
class ProjectCache {
  ProjectCache({this.scanner, this.disk});

  /// Replaces [scan], for tests.
  final Future<Inventory> Function(Workspace workspace, {int callerDepth})? scanner;
  final ScanCache? disk;
  final _projects = <String, _Project>{};

  /// The scan of the project at [path]. With a [callerDepth], the scan also
  /// holds the call graph that many calls above each request; a scan with a
  /// deeper graph answers shallower questions too.
  Future<Inventory> inventory(String path, {int callerDepth = 0}) async {
    final workspace = await loadWorkspace(path);
    final fingerprint = _fingerprint(workspace);
    final cached = _projects[workspace.root];
    if (cached != null && cached.fingerprint == fingerprint && cached.callerDepth >= callerDepth) {
      return cached.inventory;
    }
    final inventory =
        await (scanner?.call(workspace, callerDepth: callerDepth) ??
            scan(workspace, callerDepth: callerDepth, cache: disk));
    _projects[workspace.root] = _Project(inventory, fingerprint, callerDepth);
    return inventory;
  }

  Future<Workspace> workspace(String path) => loadWorkspace(path);

  /// Forgets [path], or every project.
  void clear([String? path]) => path == null ? _projects.clear() : _projects.remove(p.normalize(p.absolute(path)));
}

class _Project {
  _Project(this.inventory, this.fingerprint, this.callerDepth);

  final Inventory inventory;
  final String fingerprint;
  final int callerDepth;
}

/// File count and newest modification time of the Dart files scanned. Cheap
/// next to a scan: a couple of thousand stat calls.
String _fingerprint(Workspace workspace) {
  var count = 0;
  var newest = 0;
  for (final root in workspace.analysisRoots) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      count++;
      final modified = entity.statSync().modified.millisecondsSinceEpoch;
      if (modified > newest) newest = modified;
    }
  }
  return '$count:$newest';
}
