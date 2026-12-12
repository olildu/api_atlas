import 'dart:convert';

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
