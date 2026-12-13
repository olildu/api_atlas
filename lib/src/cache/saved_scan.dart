import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../flow/call_graph.dart';
import '../inventory/inventory.dart';
import '../workspace/config.dart';
import '../workspace/workspace.dart';
import 'scan_cache.dart';

/// Bumped when what is saved changes shape, so older entries are ignored.
const _format = 1;

/// A finished scan of one workspace, saved in a [ScanCache].
///
/// It holds while the tool, the SDK, the settings and package files are the
/// same, and every Dart or GraphQL file under the scanned `lib/` folders has
/// the size and modification time it had. A file with a new modification
/// time but the same size is compared by content, so `touch` alone doesn't
/// throw the scan away.
class SavedScan {
  SavedScan(this.cache, Workspace workspace, {required String sdk, required int callerDepth})
    : _workspace = workspace,
      _key = _keyOf(cache, workspace, sdk: sdk, callerDepth: callerDepth),
      _files = sourceStamps(workspace.analysisRoots);

  final ScanCache cache;
  final Workspace _workspace;
  final String _key;
  final Map<String, FileStamp> _files;

  String get _name => 'scan-${_digest(_key)}';

  /// The saved scan, or null when there is none or something changed since.
  /// Its stats keep the time the scan took when it was saved.
  Inventory? load({required String Function(String file) relative}) {
    final json = cache.read(_name);
    if (json != null && json['key'] == _key) {
      try {
        final saved = (json['files'] as Map<String, Object?>).map(
          (path, stamp) => MapEntry(path, FileStamp.fromJson(stamp as List)),
        );
        final touched = _sameFiles(saved);
        if (touched != null) {
          final inventory = Inventory.fromJson(json['inventory'] as Map<String, Object?>);
          final calls = json['calls'] as Map<String, Object?>?;
          if (touched) {
            // New modification times, same content: remember them so the next
            // run doesn't read those files again.
            cache.write(_name, {...json, 'files': _filesJson()});
          }
          return Inventory(
            root: _workspace.root,
            operations: inventory.operations,
            stats: inventory.stats,
            calls: calls == null ? null : CallGraph.fromJson(calls, relative: relative),
          );
        }
      } catch (_) {
        // A damaged entry, of any kind: scanned again and written over.
      }
    }
    // Hashed now, before the scan reads them, so a file edited during the
    // scan doesn't look unchanged next time.
    for (final MapEntry(key: path, value: stamp) in _files.entries) {
      stamp.hash ??= hashFile(path);
    }
    return null;
  }

  void save(Inventory inventory) {
    cache.write(_name, {
      'key': _key,
      'files': _filesJson(),
      'inventory': inventory.toJson(),
      'calls': ?inventory.calls?.toJson(),
    });
  }

  /// Null when a file was added, removed or changed. Otherwise whether any
  /// file only had its modification time changed.
  bool? _sameFiles(Map<String, FileStamp> saved) {
    if (saved.length != _files.length) return null;
    var touched = false;
    for (final MapEntry(key: path, value: now) in _files.entries) {
      final before = saved[path];
      if (before == null || before.size != now.size) return null;
      if (before.modified != now.modified) {
        now.hash ??= hashFile(path);
        if (now.hash != before.hash) return null;
        touched = true;
      } else {
        now.hash ??= before.hash;
      }
    }
    return touched;
  }

  Map<String, Object?> _filesJson() => {
    for (final MapEntry(key: path, value: stamp) in _files.entries) path: stamp.toJson(),
  };
}

class FileStamp {
  FileStamp(this.size, this.modified, [this.hash]);

  factory FileStamp.fromJson(List<Object?> json) =>
      FileStamp(json[0] as int, json[1] as int, json.length > 2 ? json[2] as String? : null);

  final int size;

  /// Microseconds since the epoch.
  final int modified;

  /// MD5 of the content, computed when first needed.
  String? hash;

  List<Object?> toJson() => [size, modified, hash];
}

/// The Dart and GraphQL files under [roots], which are all a scan reads.
/// GraphQL files count because ferry's generated requests are read back to
/// the `.graphql` documents beside them.
Map<String, FileStamp> sourceStamps(Iterable<String> roots) {
  final stamps = <String, FileStamp>{};
  for (final root in roots) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !(entity.path.endsWith('.dart') || entity.path.endsWith('.graphql'))) continue;
      final stat = entity.statSync();
      stamps[entity.path] = FileStamp(stat.size, stat.modified.microsecondsSinceEpoch);
    }
  }
  return stamps;
}

String? hashFile(String path) {
  try {
    return md5.convert(File(path).readAsBytesSync()).toString();
  } on FileSystemException {
    return null;
  }
}

String _digest(String text) => md5.convert(utf8.encode(text)).toString();

/// Everything besides the source files that a scan depends on, as text.
String _keyOf(ScanCache cache, Workspace workspace, {required String sdk, required int callerDepth}) {
  final lines = [
    'api_atlas ${cache.version} format $_format',
    'depth $callerDepth',
    'root ${workspace.root}',
    for (final pkg in workspace.packages) 'package ${pkg.name} ${pkg.root} ${pkg.packagesFile ?? ''}',
    'sdk $sdk ${_read(p.join(sdk, 'version'))?.trim()}',
    for (final file in settingsFiles(workspace)) 'file $file ${_settingsHash(file)}',
  ];
  return lines.join('\n');
}

/// Files outside `lib/` that can change what a scan finds: api_atlas.yaml,
/// and each package's pubspec, lock file, package config and analysis
/// options.
List<String> settingsFiles(Workspace workspace) {
  final files = <String>{p.join(workspace.root, AtlasConfig.fileName)};
  for (final dir in {workspace.root, for (final pkg in workspace.packages) pkg.root}) {
    files.add(p.join(dir, 'pubspec.yaml'));
    files.add(p.join(dir, 'pubspec.lock'));
    if (_nearest(dir, p.join('.dart_tool', 'package_config.json')) case final config?) files.add(config);
    if (_nearest(dir, 'analysis_options.yaml') case final options?) files.add(options);
  }
  for (final pkg in workspace.packages) {
    if (pkg.packagesFile case final config?) files.add(config);
  }
  return files.toList()..sort();
}

/// [name] in [dir] or the closest folder above it that has one.
String? _nearest(String dir, String name) {
  for (var current = dir; ; current = p.dirname(current)) {
    final file = p.join(current, name);
    if (File(file).existsSync()) return file;
    if (p.dirname(current) == current) return null;
  }
}

String _settingsHash(String file) {
  final text = _read(file);
  if (text == null) return 'missing';
  // `pub get` rewrites the package config's timestamp even when nothing
  // else changed.
  if (file.endsWith('package_config.json')) {
    try {
      final json = jsonDecode(text);
      if (json is Map<String, Object?>) return _digest(jsonEncode({...json}..remove('generated')));
    } on FormatException {
      // Hashed as it is below.
    }
  }
  return _digest(text);
}

String? _read(String file) {
  try {
    return File(file).readAsStringSync();
  } on FileSystemException {
    return null;
  }
}
