import 'dart:math';

import '../out/github.dart';
import 'graphql_contract.dart';

/// One line such as `40 of 42 GraphQL operations match the schema · 2 partly checked`.
String graphqlSummaryLine(GraphqlReport report) => [
  '${report.valid.length} of ${report.checked} GraphQL '
      '${report.checked == 1 ? 'operation matches' : 'operations match'} the schema',
  if (report.partlyChecked.isNotEmpty) '${report.partlyChecked.length} partly checked',
  if (report.unchecked.isNotEmpty) "${report.unchecked.length} couldn't be checked",
].join(' · ');

String renderGraphqlText(GraphqlReport report, {bool color = false, int width = 100}) {
  String mark(String symbol, String code) => color ? '$code$symbol$_reset' : symbol;
  final nameWidth = [
    ...report.unknownFields.map((f) => f.operation.path.length),
    ...report.unservedOperations.map((o) => o.path.length),
  ].fold(0, max);
  String op(String type, String name) => '  ${type.padRight(12)} ${name.padRight(nameWidth)}   ';

  final buffer = StringBuffer();
  if (report.unknownFields.isNotEmpty) {
    buffer.writeln('${mark('✗', _red)} Not in schema');
    for (final f in report.unknownFields) {
      buffer
        ..writeln('${op(f.operation.method, f.operation.path)}${f.path}: ${f.type} has no ${f.field}')
        ..writeln('${' ' * 15}${f.operation.location}');
    }
  }
  if (report.unservedOperations.isNotEmpty) {
    buffer.writeln('${mark('✗', _red)} Operation type not served');
    for (final o in report.unservedOperations) {
      buffer.writeln('${op(o.method, o.path)}schema has no ${o.method.toLowerCase()} root   ${o.location}');
    }
  }
  if (report.unused.isNotEmpty) {
    buffer.writeln('${mark('·', _dim)} In schema, never selected (${report.unused.length})');
    _wrap(buffer, report.unused, width);
  }
  if (report.partlyChecked.isNotEmpty) {
    buffer.writeln('${mark('?', _dim)} Only top-level fields checked (${report.partlyChecked.length})');
    for (final o in report.partlyChecked) {
      buffer.writeln('${op(o.method, o.path)}${o.location}');
    }
  }
  if (report.unchecked.isNotEmpty) {
    buffer.writeln("${mark('?', _dim)} Couldn't check (${report.unchecked.length})");
    for (final o in report.unchecked) {
      buffer.writeln('  ${o.method.padRight(12)} ${o.location}  ${_flat(o.expression ?? o.path)}');
    }
  }
  buffer.writeln(graphqlSummaryLine(report));
  return buffer.toString();
}

String renderGraphqlMarkdown(GraphqlReport report) {
  final buffer = StringBuffer()
    ..writeln('## GraphQL')
    ..writeln()
    ..writeln(graphqlSummaryLine(report));

  void table(String title, List<String> header, Iterable<List<String>> rows) {
    if (rows.isEmpty) return;
    buffer
      ..writeln()
      ..writeln('### $title')
      ..writeln()
      ..writeln('| ${header.join(' | ')} |')
      ..writeln('| ${header.map((_) => '---').join(' | ')} |');
    for (final row in rows) {
      buffer.writeln('| ${row.map((c) => c.replaceAll('|', r'\|')).join(' | ')} |');
    }
  }

  table(
    'Not in schema',
    ['Operation', 'Field', 'Where'],
    [
      for (final f in report.unknownFields)
        [
          '${f.operation.method} `${f.operation.path}`',
          '`${f.path}` (${f.type} has no `${f.field}`)',
          '`${f.operation.location}`',
        ],
    ],
  );
  table(
    'Operation type not served',
    ['Operation', 'Where'],
    [
      for (final o in report.unservedOperations) ['${o.method} `${o.path}`', '`${o.location}`'],
    ],
  );
  table(
    'In schema, never selected',
    ['Field'],
    [
      for (final field in report.unused) ['`$field`'],
    ],
  );
  table(
    'Only top-level fields checked',
    ['Operation', 'Where'],
    [
      for (final o in report.partlyChecked) ['${o.method} `${o.path}`', '`${o.location}`'],
    ],
  );
  table(
    "Couldn't check",
    ['Type', 'Where', 'Expression'],
    [
      for (final o in report.unchecked) [o.method, '`${o.location}`', '`${_flat(o.expression ?? o.path)}`'],
    ],
  );
  return buffer.toString();
}

/// GitHub annotations: an error at each operation that fails the check,
/// then one notice listing the root fields nothing selects. [prefix] is from
/// [githubPrefix].
String renderGraphqlGithub(GraphqlReport report, {String prefix = ''}) {
  const title = 'api_atlas check';
  final out = StringBuffer();
  for (final f in report.unknownFields) {
    out.writeln(
      annotationAt(
        AnnotationLevel.error,
        '${f.operation.method} ${f.operation.path} selects ${f.path}: ${f.type} has no ${f.field}.',
        f.operation.location,
        title: title,
        prefix: prefix,
      ),
    );
  }
  for (final o in report.unservedOperations) {
    out.writeln(
      annotationAt(
        AnnotationLevel.error,
        '${o.method} ${o.path}: the schema has no ${o.method.toLowerCase()} root.',
        o.location,
        title: title,
        prefix: prefix,
      ),
    );
  }
  if (report.unused.isNotEmpty) {
    out.writeln(
      annotation(
        AnnotationLevel.notice,
        'In the schema, never selected (${report.unused.length}): ${report.unused.join(', ')}',
        title: title,
      ),
    );
  }
  return out.toString();
}

Map<String, Object?> graphqlJson(GraphqlReport report, {required String schema}) => {
  'schemaFile': schema,
  'checked': report.checked,
  'matched': report.valid.length,
  'unknownFields': [
    for (final f in report.unknownFields)
      {'operation': f.operation.toJson(), 'path': f.path, 'type': f.type, 'field': f.field},
  ],
  'unserved': [for (final o in report.unservedOperations) o.toJson()],
  'unused': report.unused,
  'partlyChecked': [for (final o in report.partlyChecked) o.toJson()],
  'unchecked': [for (final o in report.unchecked) o.toJson()],
};

void _wrap(StringBuffer buffer, List<String> items, int width) {
  var line = StringBuffer('  ');
  for (final item in items) {
    if (line.length > 2 && line.length + 3 + item.length > width) {
      buffer.writeln(line);
      line = StringBuffer('  ');
    }
    if (line.length > 2) line.write('   ');
    line.write(item);
  }
  buffer.writeln(line);
}

String _flat(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

const _red = '\x1B[31m';
const _dim = '\x1B[2m';
const _reset = '\x1B[0m';
