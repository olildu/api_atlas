import '../inventory/inventory.dart';
import '../inventory/operation.dart';

/// What changed in the backend calls between two inventories.
///
/// Calls are compared by endpoint (method and path), not by line, so moving
/// code around changes nothing. A base URL that changes from one known host to
/// another is a change; one that is only known on one side is not. A call
/// removed and another added in the same function count as one changed call.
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
        if (after[key] case final now? when old.baseUrl != null && now.baseUrl != null && old.baseUrl != now.baseUrl)
          (old, now),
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

/// One operation per endpoint, keeping the first call site in source order.
Map<String, Operation> _byEndpoint(List<Operation> operations) {
  final byKey = <String, Operation>{};
  for (final operation in operations) {
    byKey.putIfAbsent(endpointKey(operation), () => operation);
  }
  return byKey;
}

String endpointKey(Operation o) => '${o.method} ${o.path}';
