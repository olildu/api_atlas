import '../clients/graphql_document.dart';
import '../inventory/inventory.dart';
import '../inventory/operation.dart';

/// What changed in the backend calls between two inventories.
///
/// Calls are compared by endpoint (method and path), not by line, so moving
/// code around changes nothing. A base URL that changes from one known host to
/// another is a change; one that is only known on one side is not. A call
/// removed and another added in the same function count as one changed call.
/// A GraphQL operation whose document changed, say to select another field,
/// is a changed call too.
class InventoryDiff {
  const InventoryDiff({required this.added, required this.removed, required this.changed});

  final List<Operation> added;
  final List<Operation> removed;

  /// Pairs of (before, after).
  final List<(Operation, Operation)> changed;

  bool get isEmpty => added.isEmpty && removed.isEmpty && changed.isEmpty;

  factory InventoryDiff.between(Inventory base, Inventory head) {
    final before = _byEndpoint(base.operations);
    final after = _byEndpoint(head.operations);
    final removed = [
      for (final MapEntry(:key, :value) in before.entries)
        if (!after.containsKey(key)) value,
    ];
    final added = [
      for (final MapEntry(:key, :value) in after.entries)
        if (!before.containsKey(key)) value,
    ];

    final changed = <(Operation, Operation)>[
      for (final MapEntry(:key, value: old) in before.entries)
        if (after[key] case final now? when _baseChanged(old, now) || _documentChanged(old, now)) (old, now),
    ];
    for (final old in [...removed]) {
      final candidates = added.where((o) => o.enclosing != null && o.enclosing == old.enclosing).toList();
      final sameFunction = removed.where((o) => o.enclosing == old.enclosing).length;
      if (candidates.length == 1 && sameFunction == 1) {
        changed.add((old, candidates.single));
        removed.remove(old);
        added.remove(candidates.single);
      }
    }
    return InventoryDiff(added: added, removed: removed, changed: changed);
  }

  Map<String, Object?> toJson() => {
    'schema': schemaVersion,
    'added': [for (final o in added) o.toJson()],
    'removed': [for (final o in removed) o.toJson()],
    'changed': [
      for (final (before, after) in changed) {'before': before.toJson(), 'after': after.toJson()},
    ],
  };
}

bool _baseChanged(Operation old, Operation now) =>
    old.baseUrl != null && now.baseUrl != null && old.baseUrl != now.baseUrl;

bool _documentChanged(Operation old, Operation now) =>
    old.document != null && now.document != null && old.document != now.document;

/// What changed between two versions of a GraphQL operation's document, as
/// field paths: `+me.email`, `-me.name`. Null when either side doesn't parse
/// or only something other than the fields changed, such as arguments.
String? describeDocumentChange(Operation before, Operation after) {
  final old = before.document == null ? null : fieldPaths(before.document!);
  final now = after.document == null ? null : fieldPaths(after.document!);
  if (old == null || now == null) return null;
  final changes = [
    for (final path in _outermost(now.difference(old))) '+$path',
    for (final path in _outermost(old.difference(now))) '-$path',
  ];
  return changes.isEmpty ? null : changes.join(' ');
}

/// [paths] without those inside another of them: a new `me.owner` with its
/// `me.owner.id` is just `me.owner`.
List<String> _outermost(Set<String> paths) => [
  for (final path in paths.toList()..sort())
    if (!paths.any((other) => path.startsWith('$other.'))) path,
];

/// One operation per endpoint, keeping the first call site in source order.
Map<String, Operation> _byEndpoint(List<Operation> operations) {
  final byKey = <String, Operation>{};
  for (final operation in operations) {
    byKey.putIfAbsent(endpointKey(operation), () => operation);
  }
  return byKey;
}

String endpointKey(Operation o) => '${o.method} ${o.path}';
