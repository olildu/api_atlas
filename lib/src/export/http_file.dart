import 'dart:convert';

import '../inventory/operation.dart';
import 'calls.dart';

/// A `.http` file for VS Code's REST Client and JetBrains' HTTP Client: the
/// variables first, then one request per call, then the calls that couldn't
/// be exported, as comments.
///
/// ```
/// @apiExample = https://api.example.com
/// @id =
///
/// ### GET /v1/orders/{id}
/// # lib/orders_api.dart:18
/// GET {{apiExample}}/v1/orders/{{id}}
/// ```
String renderHttpFile(Export export) {
  final out = StringBuffer()
    ..writeln('# Backend calls in ${export.name}, exported by api_atlas.')
    ..writeln('# Fill in the empty variables before sending.');
  if (export.variables.isNotEmpty) out.writeln();
  for (final MapEntry(key: name, :value) in export.variables.entries) {
    out.writeln(value.isEmpty ? '@$name =' : '@$name = $value');
  }

  for (final call in [...export.rest, ...export.graphql]) {
    out
      ..writeln()
      ..writeln('### ${call.title}');
    for (final site in call.sites) {
      out.writeln('# ${site.location}');
    }
    if (call.isGraphql) {
      out
        ..writeln('POST ${call.url}')
        ..writeln('Content-Type: application/json')
        ..writeln()
        ..writeln(const JsonEncoder.withIndent('  ').convert({'query': call.operation.document, 'variables': {}}));
    } else {
      out.writeln('${call.operation.method} ${call.url}');
      if (call.hasBody) {
        out
          ..writeln('Content-Type: application/json')
          ..writeln()
          ..writeln('{}');
      }
    }
  }

  if (export.unresolved.isNotEmpty) {
    // The separator keeps these lines out of the last request's body.
    out
      ..writeln()
      ..writeln('###')
      ..writeln('# Not exported: the method or URL is only known at runtime.');
    for (final op in export.unresolved) {
      out.writeln('# ${unresolvedLine(op)}');
    }
  }
  if (export.sdk.isNotEmpty) {
    out
      ..writeln()
      ..writeln('###')
      ..writeln('# Not exported: sent through a backend SDK, not as plain HTTP.');
    for (final op in export.sdk) {
      out.writeln('# ${sdkLine(op)}');
    }
  }
  return out.toString();
}

/// `GET firestore:users/{id} lib/users.dart:12`.
String sdkLine(Operation op) => '${op.method} ${op.target} ${op.location}';

/// `GET lib/feed.dart:12  next['url']`: the call and the code that builds
/// its URL, on one line.
String unresolvedLine(Operation op) {
  final source = (op.expression ?? op.path).replaceAll(RegExp(r'\s+'), ' ').trim();
  return [op.method, '${op.location}', if (source.isNotEmpty) ' $source'].join(' ');
}
