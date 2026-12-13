import 'dart:convert';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../inventory/operation.dart';
import '../out/github.dart';
import 'contract.dart';
import 'openapi.dart';

/// Version of the JSON written by `api_atlas check --json`. Bump it on any
/// change that could break a reader.
const checkSchemaVersion = 1;

/// One line such as `58 of 60 app calls match the spec · 3 couldn't be checked`.
String checkSummaryLine(ContractReport report) => [
  '${report.matched.length} of ${report.checked} ${report.checked == 1 ? 'app call matches' : 'app calls match'} the spec',
  if (report.unchecked.isNotEmpty) "${report.unchecked.length} couldn't be checked",
  if (report.external.isNotEmpty) '${report.external.length} to other hosts',
].join(' · ');

/// Plain text for terminals. With [color], section markers are coloured.
String renderCheckText(ContractReport report, {bool color = false, int width = 100}) {
  String mark(String symbol, String code) => color ? '$code$symbol$_reset' : symbol;

  final pathWidth = [
    ...report.notInSpec.map((o) => o.path.length),
    ...report.methodMismatches.map((m) => m.operation.path.length),
  ].fold(0, max);
  String call(String method, String path) => '  ${method.padRight(6)} ${path.padRight(pathWidth)}   ';

  final buffer = StringBuffer();
  if (report.notInSpec.isNotEmpty) {
    buffer.writeln('${mark('✗', _red)} Not in spec');
    for (final op in report.notInSpec) {
      buffer.writeln('${call(op.method, op.path)}${op.location}');
    }
  }
  if (report.methodMismatches.isNotEmpty) {
    buffer.writeln('${mark('!', _yellow)} Method mismatch');
    for (final MethodMismatch(:operation, :allowed) in report.methodMismatches) {
      buffer
        ..writeln('${call(operation.method, operation.path)}spec allows ${allowed.join(', ')}')
        ..writeln('${' ' * 9}${operation.location}');
    }
  }
  if (report.unused.isNotEmpty) {
    buffer.writeln('${mark('·', _dim)} In spec, never called (${report.unused.length})');
    _wrap(buffer, [for (final op in report.unused) op.key], width);
  }
  if (report.unchecked.isNotEmpty) {
    buffer.writeln("${mark('?', _dim)} Couldn't check (${report.unchecked.length})");
    for (final op in report.unchecked) {
      buffer.writeln('  ${op.method.padRight(6)} ${op.location}  ${_flat(op.expression ?? op.path)}');
    }
  }
  buffer.writeln(checkSummaryLine(report));
  return buffer.toString();
}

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

/// Markdown for PR comments.
String renderCheckMarkdown(ContractReport report) {
  final buffer = StringBuffer()
    ..writeln('# API contract check: ${p.basename(report.root)}')
    ..writeln()
    ..writeln(checkSummaryLine(report));

  void table(String title, List<String> header, Iterable<List<String>> rows) {
    if (rows.isEmpty) return;
    buffer
      ..writeln()
      ..writeln('## $title')
      ..writeln()
      ..writeln('| ${header.join(' | ')} |')
      ..writeln('| ${header.map((_) => '---').join(' | ')} |');
    for (final row in rows) {
      buffer.writeln('| ${row.map((c) => c.replaceAll('|', r'\|')).join(' | ')} |');
    }
  }

  table(
    'Not in spec',
    ['Method', 'Path', 'Where'],
    [
      for (final op in report.notInSpec) [op.method, _code(op.path), _code('${op.location}')],
    ],
  );
  table(
    'Method mismatch',
    ['Method', 'Path', 'Spec allows', 'Where'],
    [
      for (final MethodMismatch(:operation, :allowed) in report.methodMismatches)
        [operation.method, _code(operation.path), allowed.join(', '), _code('${operation.location}')],
    ],
  );
  table(
    'In spec, never called',
    ['Method', 'Path'],
    [
      for (final op in report.unused) [op.method, _code(op.path)],
    ],
  );
  table(
    "Couldn't check",
    ['Method', 'Where', 'Expression'],
    [
      for (final op in report.unchecked) [op.method, _code('${op.location}'), _code(op.expression ?? op.path)],
    ],
  );
  return buffer.toString();
}

/// GitHub annotations: an error at each call that fails the check, then
/// one notice listing the spec operations nobody calls, which have no place
/// in the code to point at. [prefix] is from [githubPrefix].
String renderCheckGithub(ContractReport report, {String prefix = ''}) {
  const title = 'api_atlas check';
  final out = StringBuffer();
  for (final op in report.notInSpec) {
    out.writeln(
      annotationAt(
        AnnotationLevel.error,
        '${op.method} ${op.path} is not in the spec.',
        op.location,
        title: title,
        prefix: prefix,
      ),
    );
  }
  for (final MethodMismatch(:operation, :allowed) in report.methodMismatches) {
    out.writeln(
      annotationAt(
        AnnotationLevel.error,
        '${operation.method} ${operation.path}: the spec allows ${allowed.join(', ')} on this path.',
        operation.location,
        title: title,
        prefix: prefix,
      ),
    );
  }
  if (report.unused.isNotEmpty) {
    out.writeln(
      annotation(
        AnnotationLevel.notice,
        'In the spec, never called (${report.unused.length}): ${report.unused.map((op) => op.key).join(', ')}',
        title: title,
      ),
    );
  }
  return out.toString();
}

String renderCheckJson(ContractReport report, {required String spec}) =>
    '${const JsonEncoder.withIndent('  ').convert(checkJson(report, spec: spec))}\n';

Map<String, Object?> checkJson(ContractReport report, {required String spec}) {
  List<Object?> operations(List<Operation> ops) => [for (final op in ops) op.toJson()];
  return {
    'schema': checkSchemaVersion,
    'root': report.root,
    'spec': spec,
    'checked': report.checked,
    'matched': report.matched.length,
    'notInSpec': operations(report.notInSpec),
    'methodMismatch': [
      for (final m in report.methodMismatches) {'operation': m.operation.toJson(), 'allowed': m.allowed},
    ],
    'unused': [for (final SpecOperation op in report.unused) op.toJson()],
    'unchecked': operations(report.unchecked),
    'external': operations(report.external),
  };
}

String _flat(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

String _code(String text) {
  if (text.isEmpty) return '';
  final flat = _flat(text);
  final longestRun = RegExp('`+').allMatches(flat).fold(0, (n, m) => max(n, m.group(0)!.length));
  final fence = '`' * (longestRun + 1);
  final pad = flat.startsWith('`') || flat.endsWith('`') ? ' ' : '';
  return '$fence$pad$flat$pad$fence';
}

const _red = '\x1B[31m';
const _yellow = '\x1B[33m';
const _dim = '\x1B[2m';
const _reset = '\x1B[0m';
