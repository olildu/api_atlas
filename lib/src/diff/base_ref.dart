import 'dart:io';

import 'package:path/path.dart' as p;

import '../cache/saved_scan.dart';
import '../cache/scan_cache.dart';
import '../inventory/inventory.dart';
import '../scan.dart';
import '../workspace/loader.dart';
import '../workspace/sdk.dart';
import '../workspace/workspace.dart';

/// Scans the project at [path] as it was at git [ref].
///
/// The ref is checked out in a temporary worktree. Its packages are resolved
/// with the current checkout's `package_config.json` files, copied in, so
/// nothing runs `pub get`; a dependency that changed between the two refs is
/// analyzed at its current version.
///
/// With a [cache], the scan of a commit is saved, keyed by the commit, the
/// copied package configs, [includePackages] and the SDK, and read back
/// without a checkout.
///
/// [includePackages] is passed to [loadWorkspace]: give the same list as for
/// the scan this one is compared with, so both cover the same packages.
Future<Inventory> scanAtRef(
  String path,
  String ref, {
  void Function(String status)? onProgress,
  ScanCache? cache,
  List<String> includePackages = const [],
}) async {
  final root = p.normalize(p.absolute(path));
  final gitRoot = Directory((await _git(root, ['rev-parse', '--show-toplevel'])).trim()).resolveSymbolicLinksSync();
  final commit = (await _git(root, ['rev-parse', '--verify', '--quiet', '$ref^{commit}'], what: 'resolve $ref')).trim();
  final configs = await _packageConfigs(gitRoot);
  final key = cache == null ? null : await _savedKey(cache, root, gitRoot, commit, configs, includePackages);
  final name = key == null ? null : 'ref-${digest(key)}';
  if (name != null) {
    final json = cache!.read(name);
    if (json != null && json['key'] == key) {
      try {
        final saved = Inventory.fromJson(json['inventory'] as Map<String, Object?>);
        return Inventory(root: root, operations: saved.operations, stats: saved.stats);
      } catch (_) {
        // A damaged entry: scanned again and written over.
      }
    }
  }
  final inventory = await _scanCommit(root, gitRoot, commit, ref, configs, onProgress, includePackages);
  if (name != null) cache!.write(name, {'key': key, 'inventory': inventory.toJson()});
  return inventory;
}

Future<Inventory> _scanCommit(
  String root,
  String gitRoot,
  String commit,
  String ref,
  List<String> configs,
  void Function(String status)? onProgress,
  List<String> includePackages,
) async {
  final temp = await Directory.systemTemp.createTemp('api_atlas_');
  final tree = p.join(temp.path, 'tree');
  try {
    await _git(gitRoot, ['worktree', 'add', '--detach', '--quiet', tree, commit], what: 'check out $ref');
    for (final config in configs) {
      final target = File(p.join(tree, config));
      await target.parent.create(recursive: true);
      await File(p.join(gitRoot, config)).copy(target.path);
    }
    // git reports the real path; on macOS the temp folder alone is a symlink.
    final relative = p.relative(Directory(root).resolveSymbolicLinksSync(), from: gitRoot);
    final baseRoot = p.normalize(p.join(tree, relative));
    if (!File(p.join(baseRoot, 'pubspec.yaml')).existsSync()) {
      return Inventory(root: root, operations: const [], stats: _noStats);
    }
    final workspace = await loadWorkspace(baseRoot, includePackages: includePackages);
    final inventory = await scan(workspace, onProgress: onProgress);
    return Inventory(root: root, operations: inventory.operations, stats: inventory.stats);
  } finally {
    await Process.run(
      'git',
      ['worktree', 'remove', '--force', tree],
      workingDirectory: gitRoot,
      environment: _gitEnvironment(),
      includeParentEnvironment: false,
    );
    await temp.delete(recursive: true);
  }
}

const _noStats = ScanStats(files: 0, filesResolved: 0, rounds: 0, wrappers: 0, elapsed: Duration.zero);

/// Every `.dart_tool/package_config.json` (and `package_graph.json`) in the
/// checkout, relative to [gitRoot]. They are copied to the same place in the
/// worktree; path dependencies are stored relative to the file, so they
/// point into the worktree.
Future<List<String>> _packageConfigs(String gitRoot) async {
  final found = await _git(gitRoot, ['ls-files', '--cached', '--others', '--exclude-standard', '*pubspec.yaml']);
  final packageDirs = {
    for (final line in found.split('\n'))
      if (line.trim().isNotEmpty) p.dirname(line.trim()),
  };
  return [
    for (final dir in packageDirs)
      for (final name in ['package_config.json', 'package_graph.json'])
        if (File(p.join(gitRoot, dir, '.dart_tool', name)).existsSync()) p.join(dir, '.dart_tool', name),
  ]..sort();
}

/// What the scan of [commit] depends on besides the commit itself: the
/// package configs copied in and the SDK. Null when the current checkout
/// can't be loaded to find the SDK; the scan is then not saved.
Future<String?> _savedKey(
  ScanCache cache,
  String root,
  String gitRoot,
  String commit,
  List<String> configs,
  List<String> includePackages,
) async {
  final String sdk;
  try {
    sdk = findSdk(await loadWorkspace(root, includePackages: includePackages));
  } on WorkspaceException {
    return null;
  }
  return [
    'api_atlas ${cache.version} format $cacheFormat',
    'commit $commit ${p.relative(Directory(root).resolveSymbolicLinksSync(), from: gitRoot)}',
    sdkLine(sdk),
    if (includePackages.isNotEmpty) 'include ${([...includePackages]..sort()).join(',')}',
    for (final config in configs) 'file $config ${settingsHash(p.join(gitRoot, config))}',
  ].join('\n');
}

Future<String> _git(String dir, List<String> args, {String? what}) async {
  final ProcessResult result;
  try {
    result = await Process.run(
      'git',
      args,
      workingDirectory: dir,
      environment: _gitEnvironment(),
      includeParentEnvironment: false,
    );
  } on ProcessException {
    throw WorkspaceException('git is not installed or not on PATH. `api_atlas diff` needs it.');
  }
  if (result.exitCode != 0) {
    final reason = '${result.stderr}'.trim();
    throw WorkspaceException(switch (what) {
      null => '$dir is not inside a git repository. `api_atlas diff` compares two git refs.',
      final action =>
        'Could not $action${reason.isEmpty ? '' : ': $reason'}. Fetch the ref first if it is a remote branch.',
    });
  }
  return '${result.stdout}';
}

/// The environment without the variables git sets for hooks. In a pre-commit
/// hook `GIT_INDEX_FILE` names the index of the commit being made, and
/// `git worktree add` would check the base out into it.
Map<String, String> _gitEnvironment() => {
  for (final MapEntry(:key, :value) in Platform.environment.entries)
    if (!_hookVariables.contains(key)) key: value,
};

const _hookVariables = {'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE'};
