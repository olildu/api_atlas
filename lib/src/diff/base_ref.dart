import 'dart:io';

import 'package:path/path.dart' as p;

import '../inventory/inventory.dart';
import '../scan.dart';
import '../workspace/loader.dart';
import '../workspace/workspace.dart';

/// Scans the project at [path] as it was at git [ref].
///
/// The ref is checked out in a temporary worktree. Its packages are resolved
/// with the current checkout's `package_config.json` files, copied in, so
/// nothing runs `pub get`; a dependency that changed between the two refs is
/// analyzed at its current version.
Future<Inventory> scanAtRef(String path, String ref, {void Function(String status)? onProgress}) async {
  final root = p.normalize(p.absolute(path));
  final gitRoot = Directory((await _git(root, ['rev-parse', '--show-toplevel'])).trim()).resolveSymbolicLinksSync();
  final commit = (await _git(root, ['rev-parse', '--verify', '--quiet', '$ref^{commit}'], what: 'resolve $ref')).trim();

  final temp = await Directory.systemTemp.createTemp('api_atlas_');
  final tree = p.join(temp.path, 'tree');
  try {
    await _git(gitRoot, ['worktree', 'add', '--detach', '--quiet', tree, commit], what: 'check out $ref');
    await _copyPackageConfigs(from: gitRoot, to: tree);
    // git reports the real path; on macOS the temp folder alone is a symlink.
    final relative = p.relative(Directory(root).resolveSymbolicLinksSync(), from: gitRoot);
    final baseRoot = p.normalize(p.join(tree, relative));
    if (!File(p.join(baseRoot, 'pubspec.yaml')).existsSync()) {
      return Inventory(root: root, operations: const [], stats: _noStats);
    }
    final inventory = await scan(await loadWorkspace(baseRoot), onProgress: onProgress);
    return Inventory(root: root, operations: inventory.operations, stats: inventory.stats);
  } finally {
    await Process.run('git', ['worktree', 'remove', '--force', tree], workingDirectory: gitRoot);
    await temp.delete(recursive: true);
  }
}

const _noStats = ScanStats(files: 0, filesResolved: 0, rounds: 0, wrappers: 0, elapsed: Duration.zero);

/// Copies every `.dart_tool/package_config.json` (and `package_graph.json`)
/// in the checkout to the same place in the worktree. Path dependencies are
/// stored relative to the file, so they point into the worktree.
Future<void> _copyPackageConfigs({required String from, required String to}) async {
  final found = await _git(from, ['ls-files', '--cached', '--others', '--exclude-standard', '*pubspec.yaml']);
  final packageDirs = {
    for (final line in found.split('\n'))
      if (line.trim().isNotEmpty) p.dirname(line.trim()),
  };
  for (final dir in packageDirs) {
    for (final name in ['package_config.json', 'package_graph.json']) {
      final source = File(p.join(from, dir, '.dart_tool', name));
      if (!source.existsSync()) continue;
      final target = File(p.join(to, dir, '.dart_tool', name));
      await target.parent.create(recursive: true);
      await source.copy(target.path);
    }
  }
}

Future<String> _git(String dir, List<String> args, {String? what}) async {
  final ProcessResult result;
  try {
    result = await Process.run('git', args, workingDirectory: dir);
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
