import 'dart:convert';

import 'calls.dart';
import 'http_file.dart';

const _schema = 'https://schema.getpostman.com/json/collection/v2.1.0/collection.json';

/// A Postman Collection v2.1: a folder per backend and a request per call.
/// Base URLs and path parameters are collection variables; the calls that
/// couldn't be exported are named in the collection's description.
String renderPostman(Export export) {
  final folders = <String, List<Object?>>{};
  for (final call in [...export.rest, ...export.graphql]) {
    folders.putIfAbsent(_folder(call), () => []).add(_item(call));
  }
  final description = [
    'Backend calls in ${export.name}, exported by api_atlas. Fill in the empty collection variables before sending.',
    if (export.unresolved.isNotEmpty) ...[
      '',
      'Not exported: the method or URL is only known at runtime.',
      for (final op in export.unresolved) '- ${unresolvedLine(op)}',
    ],
    if (export.sdk.isNotEmpty) ...[
      '',
      'Not exported: sent through a backend SDK, not as plain HTTP.',
      for (final op in export.sdk) '- ${sdkLine(op)}',
    ],
  ].join('\n');

  final collection = {
    'info': {'name': export.name, 'description': description, 'schema': _schema},
    'item': [
      for (final MapEntry(key: name, value: items) in folders.entries) {'name': name, 'item': items},
    ],
    'variable': [
      for (final MapEntry(key: name, :value) in export.variables.entries) {'key': name, 'value': value},
    ],
  };
  return '${const JsonEncoder.withIndent('  ').convert(collection)}\n';
}

/// The folder a call goes in: its base URL, or `GraphQL`.
String _folder(ExportCall call) {
  final base = call.operation.baseUrl;
  if (call.isGraphql) return base == null ? 'GraphQL' : 'GraphQL $base';
  return base ?? 'Base URL set at runtime';
}

Map<String, Object?> _item(ExportCall call) {
  final url = call.url;
  final json = {'key': 'Content-Type', 'value': 'application/json'};
  return {
    'name': call.title,
    'request': {
      'method': call.isGraphql ? 'POST' : call.operation.method,
      'header': [if (call.hasBody) json],
      if (call.isGraphql)
        'body': {
          'mode': 'graphql',
          'graphql': {'query': call.operation.document, 'variables': '{}'},
        }
      else if (call.hasBody)
        'body': {
          'mode': 'raw',
          'raw': '{}',
          'options': {
            'raw': {'language': 'json'},
          },
        },
      'url': {
        'raw': url,
        'host': ['{{${call.base}}}'],
        'path': [
          for (final segment in url.substring('{{${call.base}}}'.length).split('/'))
            if (segment.isNotEmpty) segment,
        ],
      },
      'description': 'Called from ${call.sites.map((o) => o.location).join(', ')}.',
    },
  };
}
