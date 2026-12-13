import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../version.dart';

/// The folder api_atlas keeps its caches in: `API_ATLAS_CACHE`, or
/// `api_atlas` in the user's cache folder.
String cacheRoot() {
  final env = Platform.environment;
  return env['API_ATLAS_CACHE'] ??
      (Platform.isWindows
          ? p.join(env['LOCALAPPDATA'] ?? Directory.systemTemp.path, 'api_atlas')
          : p.join(env['XDG_CACHE_HOME'] ?? p.join(env['HOME'] ?? Directory.systemTemp.path, '.cache'), 'api_atlas'));
}

/// Finished scans and the facts of each resolved file, kept on disk so a
/// rerun only reads what changed.
///
/// Entries are JSON files. One that can't be read or parsed counts as
/// missing and is written again. When the folder grows past [maxBytes], the
/// entries used longest ago are deleted.
class ScanCache {
  ScanCache(this.dir, {this.maxBytes = 256 * 1024 * 1024, this.version = packageVersion});

  /// The cache in [cacheRoot], or null when `API_ATLAS_NO_CACHE` is set.
  static ScanCache? standard() => disabledByEnvironment ? null : ScanCache(p.join(cacheRoot(), 'scans'));

  /// Whether `API_ATLAS_NO_CACHE` is set to anything but `0` or nothing.
  static bool get disabledByEnvironment => switch (Platform.environment['API_ATLAS_NO_CACHE']) {
    null || '' || '0' => false,
    _ => true,
  };

  final String dir;
  final int maxBytes;

  /// Part of every key: a new release never reads an older one's entries.
  final String version;

  /// The entry called [name], or null when there is none or it is damaged.
  /// A [compressed] entry is stored gzipped.
  Map<String, Object?>? read(String name, {bool compressed = false}) {
    final file = File(p.join(dir, _fileName(name, compressed)));
    try {
      final bytes = file.readAsBytesSync();
      final json = jsonDecode(utf8.decode(compressed ? gzip.decode(bytes) : bytes));
      if (json is! Map<String, Object?>) return null;
      // Marks the entry as recently used, for eviction.
      file.setLastModifiedSync(DateTime.now());
      return json;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Saves [json] as the entry called [name], replacing any older one. A
  /// cache that can't be written is skipped: the scan still succeeds.
  void write(String name, Map<String, Object?> json, {bool compressed = false}) {
    try {
      Directory(dir).createSync(recursive: true);
      // Written beside the entry, then renamed over it, so a reader never
      // sees half an entry.
      final temp = File(p.join(dir, '$name.$pid.tmp'));
      final bytes = utf8.encode(jsonEncode(json));
      temp.writeAsBytesSync(compressed ? gzip.encode(bytes) : bytes, flush: true);
      temp.renameSync(p.join(dir, _fileName(name, compressed)));
      _evict();
    } on FileSystemException {
      return;
    }
  }

  String _fileName(String name, bool compressed) => compressed ? '$name.json.gz' : '$name.json';

  void _evict() {
    final entries = [
      for (final entity in Directory(dir).listSync())
        if (entity is File) (file: entity, stat: entity.statSync()),
    ];
    var total = entries.fold(0, (sum, e) => sum + e.stat.size);
    if (total <= maxBytes) return;
    entries.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
    for (final entry in entries) {
      if (total <= maxBytes) break;
      try {
        entry.file.deleteSync();
        total -= entry.stat.size;
      } on FileSystemException {
        continue;
      }
    }
  }
}
