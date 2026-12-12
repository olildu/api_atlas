import '../inventory/inventory.dart';

/// One line such as `136 operations · 9 unresolved · 32 wrappers · 536 files (210 resolved) · 16.2 s`.
String summaryLine(Inventory inventory) {
  final stats = inventory.stats;
  final seconds = (stats.elapsed.inMilliseconds / 1000).toStringAsFixed(1);
  return [
    _count(inventory.operations.length, 'operation'),
    '${inventory.unresolved.length} unresolved',
    _count(stats.wrappers, 'wrapper'),
    '${_count(stats.files, 'file')} (${stats.filesResolved} resolved)',
    '$seconds s',
  ].join(' · ');
}

String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';
