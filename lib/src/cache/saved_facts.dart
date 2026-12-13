import '../flow/facts.dart';
import '../workspace/workspace.dart';
import 'saved_scan.dart';
import 'scan_cache.dart';

/// What each resolved file of one workspace contributed to its last scan,
/// saved in a [ScanCache] so a scan after an edit only resolves the files
/// whose facts may have changed.
///
/// A file's facts depend on its own content and on the API of every library
/// its library imports, directly or not. Each file's facts are saved with a
/// key built from both (see `_factsKey` in scan.dart), which costs reading
/// that whole import graph. When every file that changed since the last scan
/// kept its own API, as when only bodies were edited, no other file's key
/// can have changed, so the rest are taken without computing keys. The
/// whole set is dropped when the tool, the SDK or the workspace settings
/// change.
class SavedFacts {
  /// [hashes] holds the content hash of every source file now.
  SavedFacts(
    this.cache,
    Workspace workspace, {
    required String sdk,
    required Map<String, String?> hashes,
    required this.apiSignatureOf,
  }) : _hashes = hashes,
       _key = [
         scanKey(cache, workspace, sdk: sdk),
         for (final MapEntry(key: path, value: hash) in hashes.entries)
           if (path.endsWith('.graphql')) 'graphql $path $hash',
       ].join('\n');

  final ScanCache cache;
  final Map<String, String?> _hashes;

  /// A file's own API signature, or null when the analyzer doesn't know it.
  final String? Function(String file) apiSignatureOf;
  final String _key;
  late final String _name = 'facts-${digest(_key)}';

  late final Map<String, Object?> _saved = _load();
  final _next = <String, Map<String, Object?>>{};
  var _dirty = false;

  /// How many files' facts came from the cache.
  int found = 0;

  Map<String, Object?> _load() {
    final json = cache.read(_name, compressed: true);
    if (json == null || json['key'] != _key) return const {};
    return json;
  }

  Map<String, Object?> get _files => switch (_saved['files']) {
    final Map<String, Object?> files => files,
    _ => const {},
  };

  /// Content hash and own API signature of each source file at the last
  /// scan.
  Map<String, Object?> get _sources => switch (_saved['sources']) {
    final Map<String, Object?> sources => sources,
    _ => const {},
  };

  /// Files whose content changed since the last scan, when each kept its
  /// API and no file was added or removed. Null otherwise: then every file
  /// needs its full key.
  late final Set<String>? _bodyEdits = () {
    final sources = _sources;
    if (sources.length != _hashes.length) return null;
    final edited = <String>{};
    for (final MapEntry(key: path, value: hash) in _hashes.entries) {
      final before = sources[path];
      if (before is! List || before.length != 2 || hash == null) return null;
      if (before[0] == hash) continue;
      final api = apiSignatureOf(path);
      if (api == null || api != before[1]) return null;
      edited.add(path);
    }
    return edited;
  }();

  /// The facts of [file] when nothing they depend on can have changed,
  /// known without a key. Null when [file] needs one.
  FileFacts? unchanged(String file) {
    final edits = _bodyEdits;
    if (edits == null || edits.contains(file) || !_hashes.containsKey(file)) return null;
    return _read(file, null);
  }

  /// The facts saved for [file] under [key], or null.
  FileFacts? get(String file, String key) => _read(file, key);

  FileFacts? _read(String file, String? key) {
    final entry = _files[file];
    if (entry is! Map<String, Object?> || (key != null && entry['key'] != key)) return null;
    try {
      final facts = FileFacts.fromJson(entry['facts'] as Map<String, Object?>);
      _next[file] = entry;
      found++;
      return facts;
    } catch (_) {
      // A damaged entry: the file is resolved again.
      return null;
    }
  }

  void put(String file, String key, FileFacts facts) {
    _next[file] = {'key': key, 'facts': facts.toJson()};
    _dirty = true;
  }

  /// Writes the facts of every file [unchanged] or [get] found or [put] was
  /// given since this was created. Skipped when that is what was read.
  void save() {
    final edits = _bodyEdits;
    if (!_dirty && edits != null && edits.isEmpty && _next.length == _files.length) return;
    final sources = _sources;
    cache.write(_name, {
      'key': _key,
      'sources': {
        for (final MapEntry(key: path, value: hash) in _hashes.entries)
          path: switch (sources[path]) {
            [final before, final api] when before == hash => [hash, api],
            _ => [hash, apiSignatureOf(path)],
          },
      },
      'files': _next,
    }, compressed: true);
  }
}
