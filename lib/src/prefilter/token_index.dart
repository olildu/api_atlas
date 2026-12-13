import 'dart:io';

import '../clients/graphql_codegen.dart';

/// Identifiers per file, from a plain text scan. Deciding what to resolve this
/// way costs a fraction of resolving everything.
class TokenIndex {
  TokenIndex(Iterable<String> files) {
    for (final file in files) {
      final source = File(file).readAsStringSync();
      _tokens[file] = {for (final m in _identifier.allMatches(source)) m[0]!};
      if (_seedImports.any(source.contains)) _seeds.add(file);
    }
  }

  static final _identifier = RegExp(r'[A-Za-z_$][A-Za-z0-9_$]*');

  static const _seedImports = [
    'package:http/',
    'package:dio/',
    'package:retrofit/',
    'package:chopper/',
    'package:supabase/',
    'package:supabase_flutter/',
    'package:cloud_firestore/',
    'package:cloud_functions/',
    'package:graphql/',
    'package:graphql_flutter/',
    'package:ferry/',
    'package:ferry_flutter/',
  ];

  static const _seedTypes = {
    'Client',
    'BaseClient',
    'HttpClient',
    'Dio',
    'BaseRequest',
    'Request',
    'StreamedRequest',
    'GraphQLClient',
  };

  /// ferry's generated request classes, such as `GGetUserReq`. A file can
  /// send one through a client whose type is only inferred, with no import
  /// or type name above to find it by.
  static final _ferryRequest = RegExp(r'^G[A-Z][A-Za-z0-9_]*Req$');

  final _tokens = <String, Set<String>>{};
  final _seeds = <String>{};

  Iterable<String> get files => _tokens.keys;

  /// Files that import an HTTP client library or name one of its types.
  Set<String> seeds() => {
    ..._seeds,
    for (final MapEntry(key: file, value: tokens) in _tokens.entries)
      if (tokens.any(
        (t) => _seedTypes.contains(t) || _ferryRequest.hasMatch(t) || t.contains(r'$') && codegenHelperName.hasMatch(t),
      ))
        file,
  };

  /// Files that mention any of [names].
  Set<String> mentioning(Set<String> names) => {
    for (final MapEntry(key: file, value: tokens) in _tokens.entries)
      if (tokens.any(names.contains)) file,
  };
}
