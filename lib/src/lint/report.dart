import 'dart:convert';

import '../out/github.dart';
import '../out/style.dart';
import 'lint.dart';

/// Version of the JSON written by `api_atlas lint --json`.
const lintSchemaVersion = 1;

/// `1 error · 2 warnings`, or `No findings`.
String lintSummaryLine(List<Finding> findings) {
  if (findings.isEmpty) return 'No findings';
  return [
    for (final severity in Severity.values)
      if (findings.where((f) => f.severity == severity).length case final n when n > 0)
        plural(n, severity.name, severity == Severity.info ? 'info' : null),
  ].join(' · ');
}

/// Findings grouped by severity, each with its location, what was found and
/// how to fix it.
///
/// ```
/// Errors
///   insecure-http  api/client.dart:12
///     http://api.example.com is plain HTTP: anyone on the network can read and change its 4 calls.
///     Fix: Use https://, and serve the backend over TLS if it is not already.
/// ```
String renderLintText(List<Finding> findings, {Style style = Style.plain}) {
  final out = StringBuffer();
  for (final severity in Severity.values) {
    final group = findings.where((f) => f.severity == severity).toList();
    if (group.isEmpty) continue;
    final heading = switch (severity) {
      Severity.error => style.red('Errors'),
      Severity.warning => style.yellow('Warnings'),
      Severity.info => style.cyan('Info'),
    };
    out.writeln('${style.bold(heading)}  ${style.dim('${group.length}')}');
    for (final finding in group) {
      final more = finding.also.isEmpty ? '' : ' +${finding.also.length}';
      out
        ..writeln('  ${style.bold(finding.rule)}  ${style.dim('${shortLocation(finding.location)}$more')}')
        ..writeAll(wrap(finding.message, style.width, indent: '    '), '\n')
        ..writeln()
        ..writeAll(wrap('Fix: ${finding.fix}', style.width, indent: '    ').map(style.dim), '\n')
        ..writeln();
    }
    out.writeln();
  }
  out.writeln(lintSummaryLine(findings));
  return out.toString();
}

String renderLintJson(String root, List<Finding> findings) =>
    '${const JsonEncoder.withIndent('  ').convert({
      'schema': lintSchemaVersion,
      'root': root,
      'findings': [for (final f in findings) f.toJson()],
    })}\n';

/// Markdown for a pull request comment: one table row per finding, most
/// severe first.
String renderLintMarkdown(List<Finding> findings) {
  final buffer = StringBuffer()
    ..writeln('### Lint findings')
    ..writeln()
    ..writeln(lintSummaryLine(findings));
  if (findings.isEmpty) return buffer.toString();
  buffer
    ..writeln()
    ..writeln('| Severity | Rule | Where | Finding |')
    ..writeln('| --- | --- | --- | --- |');
  for (final f in findings) {
    final more = f.also.isEmpty ? '' : ' +${f.also.length}';
    final cells = [f.severity.name, '`${f.rule}`', '`${f.location}`$more', '${f.message}<br>Fix: ${f.fix}'];
    buffer.writeln('| ${cells.map((c) => c.replaceAll('|', r'\|')).join(' | ')} |');
  }
  return buffer.toString();
}

/// One GitHub annotation per finding, at its first location. [prefix] is
/// the scanned root's folder in the repository, from [githubPrefix].
String renderLintGithub(List<Finding> findings, {String prefix = ''}) {
  final out = StringBuffer();
  for (final f in findings) {
    final level = switch (f.severity) {
      Severity.error => AnnotationLevel.error,
      Severity.warning => AnnotationLevel.warning,
      Severity.info => AnnotationLevel.notice,
    };
    final also = f.also.isEmpty ? '' : '\nAlso at ${f.also.join(', ')}.';
    out.writeln(
      annotationAt(level, '${f.message}\nFix: ${f.fix}$also', f.location, title: 'api_atlas ${f.rule}', prefix: prefix),
    );
  }
  return out.toString();
}
