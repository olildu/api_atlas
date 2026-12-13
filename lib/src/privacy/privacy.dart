import 'dart:io';

import 'package:path/path.dart' as p;

import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import '../out/hosts.dart';
import '../workspace/package_config.dart';
import '../workspace/pubspec.dart';
import '../workspace/workspace.dart';
import 'vendors.dart';

/// Version of the JSON written by `api_atlas privacy --json`.
const privacySchemaVersion = 1;

/// A host the app sends requests to, or a group of calls whose host is only
/// known at runtime.
class HostUse {
  const HostUse({required this.name, required this.calls, this.vendor, this.firstParty, this.excluded = false});

  /// The host name, or what stands for it: `{baseUrl}`, `Base URL set at
  /// runtime`, `GraphQL endpoint set at runtime`, or for calls through a
  /// backend SDK, its name: `Supabase`, `Firestore`, `Cloud Functions`.
  final String name;

  /// Who runs it, from [vendorDomains]. Null for first-party hosts and hosts
  /// the table doesn't know.
  final String? vendor;

  /// Why the host counts as the app's own, or null for a third-party host.
  final String? firstParty;

  final List<Operation> calls;

  /// Named in `exclude_hosts`, so the scan left its calls out.
  final bool excluded;

  bool get isFirstParty => firstParty != null;

  List<String> get methods => ({for (final o in calls) o.method}.toList()..sort());
}

/// A data-collecting package the app ships with.
class SdkUse {
  const SdkUse(this.package, this.sdk, {this.declaredIn = const []});

  final String package;
  final KnownSdk sdk;

  /// Scanned packages that list it under `dependencies:`. Empty when it is
  /// only resolved, as a dependency of another package.
  final List<String> declaredIn;

  bool get isDirect => declaredIn.isNotEmpty;
}

class PrivacyReport {
  const PrivacyReport({required this.root, required this.hosts, required this.sdks});

  /// Absolute path of the scanned workspace.
  final String root;

  /// Busiest first.
  final List<HostUse> hosts;

  /// Direct dependencies first, then by name.
  final List<SdkUse> sdks;

  Iterable<HostUse> get thirdParty => hosts.where((h) => !h.isFirstParty);
  Iterable<HostUse> get firstParty => hosts.where((h) => h.isFirstParty);

  Map<String, Object?> toJson() {
    Map<String, Object?> host(HostUse h) => {
      'host': h.name,
      if (h.vendor != null) 'vendor': h.vendor,
      if (h.firstParty != null) 'firstParty': h.firstParty,
      if (h.excluded) 'excluded': true,
      'methods': h.methods,
      'calls': [
        for (final o in h.calls)
          {
            'method': o.method,
            'path': o.path,
            if (o.baseUrl != null) 'baseUrl': o.baseUrl,
            'location': '${o.location}',
          },
      ],
    };
    return {
      'schema': privacySchemaVersion,
      'root': root,
      'thirdParty': [for (final h in thirdParty) host(h)],
      'firstParty': [for (final h in firstParty) host(h)],
      'sdks': [
        for (final s in sdks)
          {
            'package': s.package,
            if (s.sdk.vendor != null) 'vendor': s.sdk.vendor,
            'collects': s.sdk.collects,
            'direct': s.isDirect,
            if (s.isDirect) 'declaredIn': s.declaredIn,
          },
      ],
    };
  }
}

PrivacyReport privacyReport(Inventory inventory, Workspace workspace) => PrivacyReport(
  root: inventory.root,
  hosts: classifyHosts(
    inventory.operations,
    firstPartyHosts: workspace.config.firstPartyHosts,
    excludedHosts: workspace.config.excludeHosts,
  ),
  sdks: findSdks(workspace),
);

const runtimeBase = 'Base URL set at runtime';
const runtimeGraphql = 'GraphQL endpoint set at runtime';

/// Groups [operations] by host and sorts each host into first or third
/// party. Hosts in [excludedHosts] are listed too, with no calls, since the
/// scan dropped their calls but the app still talks to them.
List<HostUse> classifyHosts(
  List<Operation> operations, {
  List<String> firstPartyHosts = const [],
  List<String> excludedHosts = const [],
}) {
  final groups = <String, List<Operation>>{};
  final runtime = <String, String>{};
  final sdkVendors = <String, String>{};
  for (final op in operations) {
    if (sdkClients[op.client] case final name?) {
      groups.putIfAbsent(name, () => []).add(op);
      sdkVendors[name] = sdkClientVendors[op.client]!;
      continue;
    }
    final (name, reason) = _host(op);
    groups.putIfAbsent(name, () => []).add(op);
    if (reason != null) runtime[name] = reason;
  }
  for (final host in excludedHosts) {
    groups.putIfAbsent(host, () => []);
  }

  final hosts = [
    for (final MapEntry(key: name, value: calls) in groups.entries)
      if (runtime[name] ?? (firstPartyHosts.any((h) => _matches(name, h)) ? 'in first_party_hosts' : null)
          case final reason?)
        HostUse(name: name, calls: calls, firstParty: reason, excluded: excludedHosts.contains(name))
      else
        HostUse(
          name: name,
          calls: calls,
          vendor: sdkVendors[name] ?? vendorOf(name),
          excluded: excludedHosts.contains(name),
        ),
  ];
  return hosts..sort((a, b) {
    final byCount = b.calls.length.compareTo(a.calls.length);
    return byCount != 0 ? byCount : a.name.compareTo(b.name);
  });
}

/// The vendor running [host], by the longest matching suffix in
/// [vendorDomains].
String? vendorOf(String host) {
  String? best;
  for (final domain in vendorDomains.keys) {
    if (_matches(host, domain) && domain.length > (best?.length ?? 0)) best = domain;
  }
  return best == null ? null : vendorDomains[best];
}

/// Whether [host] is [domain] or one of its subdomains.
bool _matches(String host, String domain) {
  final h = host.toLowerCase();
  final d = domain.toLowerCase();
  return h == d || h.endsWith('.$d');
}

/// The host [op] goes to, and why it counts as the app's own backend when
/// the code doesn't name one: no base URL at all, a base URL that is only a
/// placeholder (`{baseUrl}`), or a placeholder host (`https://{host}`).
(String, String?) _host(Operation op) {
  final base = op.baseUrl;
  if (base == null) {
    return op.isGraphql ? (runtimeGraphql, 'no endpoint in the code') : (runtimeBase, 'no host in the code');
  }
  final host = hostOf(base);
  if (host == null || _placeholderOnly.hasMatch(host)) return (host ?? base, 'base URL set at runtime');
  return (host, null);
}

final _placeholderOnly = RegExp(r'^\{[^}]*\}$');

/// Known data-collecting packages among the app's dependencies: those the
/// scanned packages list under `dependencies:`, and those resolved only
/// through another package. Dev dependencies don't ship and are skipped, and
/// so is a resolved package whose vendor a listed one already covers, like
/// `sentry` under `sentry_flutter`.
List<SdkUse> findSdks(Workspace workspace) {
  final declaredIn = <String, List<String>>{};
  final dev = <String>{};
  for (final pkg in workspace.packages) {
    final pubspec = Pubspec.tryRead(pkg.root);
    if (pubspec == null) continue;
    for (final name in pubspec.mainDependencies) {
      if (knownSdks.containsKey(name)) (declaredIn[name] ??= []).add(pkg.name);
    }
    dev.addAll(pubspec.devDependencies);
  }
  final resolved = _packageConfig(workspace.root)?.names ?? const [];
  final vendors = {for (final name in declaredIn.keys) knownSdks[name]!.vendor};
  final sdks = [
    for (final MapEntry(key: name, value: packages) in declaredIn.entries)
      SdkUse(name, knownSdks[name]!, declaredIn: packages),
    for (final name in resolved)
      if (knownSdks[name] case final sdk?
          when !declaredIn.containsKey(name) &&
              !dev.contains(name) &&
              (sdk.vendor == null || !vendors.contains(sdk.vendor)))
        SdkUse(name, sdk),
  ];
  return sdks..sort((a, b) {
    if (a.isDirect != b.isDirect) return a.isDirect ? -1 : 1;
    return a.package.compareTo(b.package);
  });
}

/// The package config that resolves [root]: its own, or its pub workspace's.
PackageConfig? _packageConfig(String root) {
  var dir = root;
  while (true) {
    if (File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) return PackageConfig.read(dir);
    final parent = p.dirname(dir);
    if (parent == dir) return null;
    dir = parent;
  }
}
