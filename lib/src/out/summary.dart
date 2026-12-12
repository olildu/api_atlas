import '../inventory/inventory.dart';
import 'style.dart';

/// One line such as `136 calls · 9 unresolved · 536 files in 16.2 s`.
String summaryLine(Inventory inventory) {
  final stats = inventory.stats;
  final seconds = (stats.elapsed.inMilliseconds / 1000).toStringAsFixed(1);
  return [
    plural(inventory.operations.length, 'call'),
    if (inventory.unresolved.isNotEmpty) '${thousands(inventory.unresolved.length)} unresolved',
    '${plural(stats.files, 'file')} in $seconds s',
  ].join(' · ');
}
