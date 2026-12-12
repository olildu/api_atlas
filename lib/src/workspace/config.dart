import 'package:yaml/yaml.dart';

import 'workspace.dart';

/// Settings from `api_atlas.yaml` at the workspace root. Every field is
/// optional; a missing file means the defaults.
class AtlasConfig {
  const AtlasConfig({
    this.includePackages = const [],
    this.excludeHosts = const [],
    this.excludePaths = const [],
    this.firstPartyHosts = const [],
  });

  /// Parses the contents of an `api_atlas.yaml` file. [path] only appears in
  /// error messages.
  ///
  /// Throws a [WorkspaceException] for malformed YAML, unknown keys, or values
  /// that aren't lists of strings.
  factory AtlasConfig.parse(String source, {String path = fileName}) {
    final Object? document;
    try {
      document = loadYaml(source, sourceUrl: Uri.file(path));
    } on YamlException catch (e) {
      throw WorkspaceException('Could not parse $path: ${e.message}. Fix the YAML and try again.');
    }
    if (document == null) return const AtlasConfig();
    if (document is! YamlMap) {
      throw WorkspaceException('$path must be a map of settings, for example `exclude_hosts: [...]`.');
    }
    final settings = document;

    for (final key in settings.keys) {
      if (!_keys.contains(key)) {
        final supported = _keys.map((k) => '`$k`').join(', ');
        throw WorkspaceException('Unknown key `$key` in $path. Supported keys are $supported.');
      }
    }

    List<String> stringList(String key) => _stringList(settings[key], key, path);
    return AtlasConfig(
      includePackages: stringList('include_packages'),
      excludeHosts: stringList('exclude_hosts'),
      excludePaths: stringList('exclude_paths'),
      firstPartyHosts: _hostList(settings['first_party_hosts'], 'first_party_hosts', path),
    );
  }

  static const fileName = 'api_atlas.yaml';

  static const _keys = {'include_packages', 'exclude_hosts', 'exclude_paths', 'first_party_hosts'};

  /// Git or hosted dependencies to scan along with the app, by package name.
  final List<String> includePackages;

  /// Hosts whose calls are left out of the output, e.g. `www.google-analytics.com`.
  final List<String> excludeHosts;

  /// Glob patterns, relative to the workspace root, for files to skip.
  final List<String> excludePaths;

  /// Hosts run by the app's own team, for `privacy`. Each also covers its
  /// subdomains: `example.com` takes in `api.example.com`.
  final List<String> firstPartyHosts;
}

List<String> _stringList(Object? value, String key, String path) => switch (value) {
  null => const [],
  YamlList(:final nodes) when nodes.every((n) => n.value is String) => [for (final n in nodes) n.value as String],
  _ => throw WorkspaceException('`$key` in $path must be a list of strings.'),
};

/// Host names only: `https://api.example.com/v1` is a common slip, and would
/// never match.
List<String> _hostList(Object? value, String key, String path) {
  final hosts = _stringList(value, key, path);
  for (final host in hosts) {
    if (host.isEmpty || host.contains('/') || host.contains(':') || host.contains(RegExp(r'\s'))) {
      throw WorkspaceException(
        '`$key` in $path lists `$host`. Give host names such as `api.example.com`, without a scheme, port or path.',
      );
    }
  }
  return hosts;
}
