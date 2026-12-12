import 'dart:convert';
import 'dart:math';

import '../inventory/inventory.dart';
import '../out/style.dart';
import 'usage.dart';

/// The usage found in one scan: the working tree when [ref] is null.
typedef ScanUsage = ({String? ref, Usage usage});

/// Version of the JSON written by `usage --json`.
const usageSchemaVersion = 1;

/// Uses grouped by operation, each with the places it is sent from.
///
/// ```
/// User.email  2 operations from 3 places
///
///   QUERY  me     me.email
///       user_service.dart:6   via GraphQLMixin.query
///       profile_page.dart:40
///   QUERY  users  users.email, users.friends.email
///       user_service.dart:12  via GraphQLMixin.query
/// ```
///
/// With a [style], lines are cut to its width and locations shortened, for a
/// terminal. Without one, nothing is cut. [byName] adds a note that a
/// `Type.field` target was matched on the field name alone.
String renderUsageText(UsageTarget target, List<ScanUsage> scans, {Style? style, bool byName = false}) {
  final s = style ?? Style.plain;
  final width = style?.width ?? 1 << 20;
  final out = StringBuffer();
  final found = scans.where((scan) => scan.usage.uses.isNotEmpty).length;
  final headline = scans.length == 1
      ? _count(scans.single.usage)
      : found == 0
      ? 'not used in any of ${scans.length} versions'
      : 'used in $found of ${scans.length} versions';
  out.writeln('${s.bold(fit(target.text, max(12, width - headline.length - 2)))}  ${s.dim(headline)}');

  // Each scan, then the notes, with a blank line before each.
  final blocks = <StringBuffer>[];
  for (final scan in scans) {
    final block = StringBuffer();
    final groups = <String, List<Use>>{};
    for (final use in scan.usage.uses) {
      groups.putIfAbsent('${use.operation.method} ${use.operation.target}', () => []).add(use);
    }
    if (scans.length > 1) {
      final label = scan.ref ?? 'Working tree';
      block.writeln('${s.bold(label)}  ${s.dim(groups.isEmpty ? 'not used' : _count(scan.usage))}');
    }
    final methodWidth = scan.usage.uses.fold(0, (w, u) => max(w, u.operation.method.length));
    final nameWidth = scan.usage.uses.fold(0, (w, u) => max(w, u.operation.target.length));
    final nameColumn = min(nameWidth, max(12, (width - 6 - methodWidth) ~/ 2));
    for (final uses in groups.values) {
      final op = uses.first.operation;
      final fields = {for (final use in uses) ...use.fields}.join(', ');
      final head = StringBuffer('  ')
        ..write(s.method(op.method.padRight(methodWidth)))
        ..write('  ');
      if (fields.isEmpty) {
        head.write(fit(op.target, width - 4 - methodWidth));
      } else {
        head
          ..write(cell(op.target, nameColumn))
          ..write('  ')
          ..write(s.dim(fit(fields, width - 6 - methodWidth - nameColumn)));
      }
      block.writeln(head.toString().trimRight());

      final locations = [
        for (final use in uses)
          style == null ? '${use.operation.location}' : shortLocation(use.operation.location, max: width ~/ 2),
      ];
      final locationWidth = locations.fold(0, (w, l) => max(w, l.length));
      for (var i = 0; i < uses.length; i++) {
        final via = uses[i].operation.via;
        final line = StringBuffer('      ${locations[i].padRight(locationWidth)}');
        if (via.isNotEmpty && width - line.length > 8) {
          line.write(s.dim(fit('  via ${via.join(' → ')}', width - line.length)));
        }
        block.writeln(line.toString().trimRight());
      }
    }
    blocks.add(block);
  }

  final notes = StringBuffer();
  final unread = {
    for (final scan in scans)
      for (final op in scan.usage.unread) '${op.location}',
  }.length;
  if (unread > 0) {
    final what = target is RestTarget
        ? '${plural(unread, 'call')} with a URL known only at runtime'
        : '${plural(unread, 'GraphQL operation')} not read in full';
    notes.writeln(s.dim(fit('? $what; ${unread == 1 ? 'it' : 'they'} may use ${target.text} too.', width)));
  }
  if (target case FieldTarget(:final type?, :final field) when byName) {
    notes.writeln(s.dim(fit('Matched any field named $field. Give --graphql-schema to match on $type only.', width)));
  }
  for (final block in [...blocks, notes]) {
    if (block.isNotEmpty) out.write('\n$block');
  }
  return out.toString();
}

String _count(Usage usage) {
  if (usage.uses.isEmpty) return 'not used';
  final operations = {for (final use in usage.uses) '${use.operation.method} ${use.operation.target}'}.length;
  return '${plural(operations, 'operation')} from ${plural(usage.uses.length, 'place')}';
}

String renderUsageJson(Inventory inventory, UsageTarget target, List<ScanUsage> scans) {
  Map<String, Object?> useJson(Use use) => {
    ...use.operation.toJson()
      ..remove('document')
      ..remove('fields'),
    if (use.operation.isGraphql) 'matched': use.fields,
  };
  Map<String, Object?> scanJson(ScanUsage scan) => {
    'ref': scan.ref,
    'used': scan.usage.uses.isNotEmpty,
    'uses': [for (final use in scan.usage.uses) useJson(use)],
    'unread': [for (final op in scan.usage.unread) op.location.toJson()],
  };
  return '${const JsonEncoder.withIndent('  ').convert({
    'schema': usageSchemaVersion,
    'root': inventory.root,
    'target': target.text,
    'kind': target is RestTarget ? 'rest' : 'graphql',
    'used': scans.any((scan) => scan.usage.uses.isNotEmpty),
    'scans': [for (final scan in scans) scanJson(scan)],
  })}\n';
}

/// Unused schema fields grouped by type.
///
/// ```
/// 3 fields on 2 types are never selected
///
/// Order
///   total
/// User
///   email   phone
/// ```
String renderUnusedText(UnusedFields unused, {List<String> refs = const [], Style? style}) {
  final s = style ?? Style.plain;
  final width = style?.width ?? 1 << 20;
  final out = StringBuffer();
  final by = refs.isEmpty ? '' : ' by the working tree or ${refs.join(', ')}';
  if (unused.count == 0) {
    out.writeln(s.bold('Every field in the schema is selected$by.'));
  } else {
    out
      ..writeln(
        '${s.bold('${plural(unused.count, 'field')} on ${plural(unused.byType.length, 'type')}')}'
        '${s.dim(' never selected$by')}',
      )
      ..writeln();
    for (final MapEntry(key: type, value: fields) in unused.byType.entries) {
      out.writeln(s.bold(type));
      var line = StringBuffer('  ');
      for (final field in fields) {
        if (line.length > 2 && line.length + 3 + field.length > width) {
          out.writeln(line);
          line = StringBuffer('  ');
        }
        if (line.length > 2) line.write('   ');
        line.write(field);
      }
      out.writeln(line);
    }
  }
  final unread = unused.unread.length;
  if (unread > 0) {
    out
      ..writeln()
      ..writeln(
        s.dim(
          fit(
            '? ${plural(unread, 'GraphQL operation')} not read in full; '
            'fields ${unread == 1 ? 'it selects' : 'they select'} may be listed here.',
            width,
          ),
        ),
      );
  }
  return out.toString();
}

String renderUnusedJson(
  Inventory inventory,
  UnusedFields unused, {
  required String schema,
  List<String> refs = const [],
}) =>
    '${const JsonEncoder.withIndent('  ').convert({
      'schema': usageSchemaVersion,
      'root': inventory.root,
      'graphqlSchema': schema,
      'refs': refs,
      'unused': unused.byType,
      'unread': [for (final op in unused.unread) op.location.toJson()],
    })}\n';
