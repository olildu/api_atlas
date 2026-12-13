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
const cacheFormat = 4;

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
      _key = '${scanKey(cache, workspace, sdk: sdk)}\ndepth $callerDepth',
      _files = sourceStamps(watchedRoots(workspace));

  final ScanCache cache;
  final Workspace _workspace;
  final String _key;
  final Map<String, FileStamp> _files;

  String get _name => 'scan-${digest(_key)}';

  /// Content hash of each source file, once [load] missed.
  Map<String, String?> get hashes => {for (final MapEntry(:key, :value) in _files.entries) key: value.hash};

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
            wrappers: inventory.wrappers,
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

/// The `lib/` folders a scan reads: the workspace's own, and those of path
/// dependencies it doesn't scan, such as a package in a sibling repository.
/// Packages from the pub cache and the SDK only change with the package
/// config, which is part of the key.
List<String> watchedRoots(Workspace workspace) {
  final roots = [...workspace.analysisRoots];
  for (final file in settingsFiles(workspace)) {
    if (!file.endsWith('package_config.json')) continue;
    final Object? json;
    try {
      json = jsonDecode(File(file).readAsStringSync());
    } on FileSystemException {
      continue;
    } on FormatException {
      continue;
    }
    if (json is! Map<String, Object?> || json['packages'] is! List) continue;
    for (final entry in (json['packages'] as List).whereType<Map<String, Object?>>()) {
      final rootUri = entry['rootUri'];
      // pub writes path dependencies relative to the config, everything
      // else as an absolute URI.
      if (rootUri is! String || Uri.parse(rootUri).hasScheme) continue;
      final packageUri = entry['packageUri'] is String ? entry['packageUri'] as String : 'lib/';
      final lib = p.normalize(
        p.fromUri(
          Directory(p.dirname(file)).uri.resolve(rootUri.endsWith('/') ? rootUri : '$rootUri/').resolve(packageUri),
        ),
      );
      if (!roots.any((root) => root == lib || p.isWithin(root, lib))) roots.add(lib);
    }
  }
  return roots;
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

String digest(String text) => md5.convert(utf8.encode(text)).toString();

/// Everything besides the source files that a scan depends on, as text.
String scanKey(ScanCache cache, Workspace workspace, {required String sdk}) {
  final lines = [
    'api_atlas ${cache.version} format $cacheFormat',
    'root ${workspace.root}',
    for (final pkg in workspace.packages) 'package ${pkg.name} ${pkg.root} ${pkg.packagesFile ?? ''}',
    sdkLine(sdk),
    for (final file in settingsFiles(workspace)) 'file $file ${settingsHash(file)}',
  ];
  return lines.join('\n');
}

String sdkLine(String sdk) => 'sdk $sdk ${_read(p.join(sdk, 'version'))?.trim()}';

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

/// The content hash of a settings file, or `missing`.
String settingsHash(String file) {
  final text = _read(file);
  if (text == null) return 'missing';
  // `pub get` rewrites the package config's timestamp even when nothing
  // else changed.
  if (file.endsWith('package_config.json')) {
    try {
      final json = jsonDecode(text);
      if (json is Map<String, Object?>) return digest(jsonEncode({...json}..remove('generated')));
    } on FormatException {
      // Hashed as it is below.
    }
  }
  return digest(text);
}

String? _read(String file) {
  try {
    return File(file).readAsStringSync();
  } on FileSystemException {
    return null;
  }
}
