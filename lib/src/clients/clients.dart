import 'package:analyzer/dart/element/element.dart';

import 'graphql_codegen.dart';

/// A client API that actually sends a request.
class ClientCall {
  const ClientCall({
    required this.client,
    required this.urlParam,
    this.methodParam,
    this.method,
    this.urlField,
    this.methodField,
    this.defaultMethod,
    this.document,
    this.urlFromReceiver = false,
  });

  /// `http`, `dio`, `dart:io`, `graphql`, or for calls through a backend
  /// SDK, `supabase`, `firestore` or `functions`.
  final String client;

  /// Name of the parameter that receives the URL or path. For GraphQL, the
  /// options object whose `document` is tracked instead of a URL.
  final String urlParam;

  /// Name of the parameter that receives the HTTP method, when the method
  /// isn't fixed by the API itself.
  final String? methodParam;

  /// The fixed method. For GraphQL, the operation type the API sends when
  /// the document doesn't say: `QUERY`, `MUTATION` or `SUBSCRIPTION`.
  final String? method;

  bool get isGraphql => client == 'graphql';

  /// Set when the URL is a field of an options object, as in Dio's
  /// `fetch(RequestOptions(path: ...))`.
  final String? urlField;

  /// Set when the method is a field of an options object, as in
  /// `request(path, options: Options(method: 'PUT'))`.
  final String? methodField;

  /// The method used when [methodParam] isn't passed.
  final String? defaultMethod;

  /// Set when what the call reaches is built by the receiver, as with
  /// Firestore's `collection('users').doc(id).get()` or Supabase's
  /// `from('orders').select()`.
  final bool urlFromReceiver;

  /// The GraphQL document the API always sends, as with graphql_codegen's
  /// `client.query$GetUser()`.
  final String? document;

  factory ClientCall.fromJson(Map<String, Object?> json) => ClientCall(
    client: json['client'] as String,
    urlParam: json['urlParam'] as String,
    methodParam: json['methodParam'] as String?,
    method: json['method'] as String?,
    urlField: json['urlField'] as String?,
    methodField: json['methodField'] as String?,
    defaultMethod: json['defaultMethod'] as String?,
    document: json['document'] as String?,
    urlFromReceiver: json['urlFromReceiver'] == true,
  );

  Map<String, Object?> toJson() => {
    'client': client,
    'urlParam': urlParam,
    'methodParam': ?methodParam,
    'method': ?method,
    'urlField': ?urlField,
    'methodField': ?methodField,
    'defaultMethod': ?defaultMethod,
    'document': ?document,
    if (urlFromReceiver) 'urlFromReceiver': true,
  };
}

const _verbs = {'get', 'post', 'put', 'patch', 'delete', 'head'};

/// Returns how [callee] sends a request, or null if it is not a known client API.
ClientCall? clientCallFor(ExecutableElement callee) {
  if (codegenOperation(callee) case (:final type, :final document, sends: true)) {
    return ClientCall(client: 'graphql', urlParam: 'options', urlField: 'document', method: type, document: document);
  }
  final library = callee.library.uri.toString();
  if (library.startsWith('package:http/')) return _http(callee);
  if (library.startsWith('package:dio/')) return _dio(callee);
  if (library == 'dart:io' || library == 'dart:_http') return _dartIo(callee);
  if (library.startsWith('package:graphql/')) return _graphql(callee);
  if (library.startsWith('package:graphql_flutter/')) return _graphqlFlutter(callee);
  if (library.startsWith('package:ferry/') || library.startsWith('package:ferry_flutter/')) return _ferry(callee);
  if (sdkClientOf(callee) case final sdk?) return _sdk(sdk, callee);
  if (callee is ConstructorElement && _isHttpRequest(callee.enclosingElement)) {
    return _requestConstructor(callee);
  }
  return null;
}

ClientCall? _http(ExecutableElement callee) {
  final name = callee.name ?? '';
  if (callee is ConstructorElement) return _requestConstructor(callee);
  if (_verbs.contains(name)) return ClientCall(client: 'http', urlParam: 'url', method: name.toUpperCase());
  if (name == 'read' || name == 'readBytes') return const ClientCall(client: 'http', urlParam: 'url', method: 'GET');
  return null;
}

ClientCall? _requestConstructor(ConstructorElement ctor) {
  final params = {for (final p in ctor.formalParameters) p.name};
  if (!params.contains('url') || !params.contains('method')) return null;
  return const ClientCall(client: 'http', urlParam: 'url', methodParam: 'method');
}

bool _isHttpRequest(InterfaceElement type) => type.allSupertypes.any(
  (t) => t.element.name == 'BaseRequest' && t.element.library.uri.toString().startsWith('package:http/'),
);

ClientCall? _dio(ExecutableElement callee) {
  if (!(callee.enclosingElement?.name ?? '').startsWith('Dio')) return null;
  final name = callee.name ?? '';
  if (_verbs.contains(name)) return ClientCall(client: 'dio', urlParam: 'path', method: name.toUpperCase());
  return switch (name) {
    'request' => _dioRequest('url'),
    'requestUri' => _dioRequest('uri'),
    'fetch' => const ClientCall(
      client: 'dio',
      urlParam: 'requestOptions',
      urlField: 'path',
      methodParam: 'requestOptions',
      methodField: 'method',
      defaultMethod: 'GET',
    ),
    'download' => const ClientCall(client: 'dio', urlParam: 'urlPath', method: 'GET'),
    'downloadUri' => const ClientCall(client: 'dio', urlParam: 'uri', method: 'GET'),
    _ when name.endsWith('Uri') && _verbs.contains(name.substring(0, name.length - 3)) => ClientCall(
      client: 'dio',
      urlParam: 'uri',
      method: name.substring(0, name.length - 3).toUpperCase(),
    ),
    _ => null,
  };
}

ClientCall _dioRequest(String urlParam) =>
    ClientCall(client: 'dio', urlParam: urlParam, methodParam: 'options', methodField: 'method', defaultMethod: 'GET');

ClientCall? _dartIo(ExecutableElement callee) {
  if (callee.enclosingElement?.name != 'HttpClient') return null;
  final name = callee.name ?? '';
  if (_verbs.contains(name)) return ClientCall(client: 'dart:io', urlParam: 'path', method: name.toUpperCase());
  if (name == 'open') return const ClientCall(client: 'dart:io', urlParam: 'path', methodParam: 'method');
  if (name == 'openUrl') return const ClientCall(client: 'dart:io', urlParam: 'url', methodParam: 'method');
  if (name.endsWith('Url')) {
    final verb = name.substring(0, name.length - 3);
    if (_verbs.contains(verb)) return ClientCall(client: 'dart:io', urlParam: 'url', method: verb.toUpperCase());
  }
  return null;
}

ClientCall? _graphql(ExecutableElement callee) {
  if (callee.enclosingElement?.name != 'GraphQLClient') return null;
  final type = switch (callee.name) {
    'query' || 'watchQuery' => 'QUERY',
    'mutate' || 'watchMutation' => 'MUTATION',
    'subscribe' => 'SUBSCRIPTION',
    _ => null,
  };
  if (type == null) return null;
  return ClientCall(client: 'graphql', urlParam: 'options', urlField: 'document', method: type);
}

/// The `Query`, `Mutation` and `Subscription` widgets and the `useQuery`
/// family of hooks, which take the same options as the client.
ClientCall? _graphqlFlutter(ExecutableElement callee) {
  final type = callee is ConstructorElement
      ? switch (callee.enclosingElement.name) {
          'Query' => 'QUERY',
          'Mutation' => 'MUTATION',
          'Subscription' => 'SUBSCRIPTION',
          _ => null,
        }
      : switch (callee.name) {
          'useQuery' || 'useQueryOnClient' || 'useWatchQuery' || 'useWatchQueryOnClient' => 'QUERY',
          'useMutation' || 'useMutationOnClient' || 'useWatchMutation' || 'useWatchMutationOnClient' => 'MUTATION',
          'useSubscription' || 'useSubscriptionOnClient' => 'SUBSCRIPTION',
          _ => null,
        };
  if (type == null) return null;
  return ClientCall(client: 'graphql', urlParam: 'options', urlField: 'document', method: type);
}

/// ferry's `Client.request` and ferry_flutter's `Operation` widget take a
/// generated request object, which the evaluator turns into its document.
ClientCall? _ferry(ExecutableElement callee) {
  final owner = callee.enclosingElement?.name;
  if (callee.name == 'request' && owner == 'Client') {
    return const ClientCall(client: 'graphql', urlParam: 'request', method: 'QUERY');
  }
  if (callee is ConstructorElement && owner == 'Operation') {
    return const ClientCall(client: 'graphql', urlParam: 'operationRequest', method: 'QUERY');
  }
  return null;
}

/// The backend SDK [element] belongs to: `supabase`, `firestore` or
/// `functions`.
String? sdkClientOf(Element element) {
  final library = element.library?.uri.toString() ?? '';
  if (_supabaseLibraries.any(library.startsWith)) return 'supabase';
  if (library.startsWith('package:cloud_firestore/')) return 'firestore';
  if (library.startsWith('package:cloud_functions/')) return 'functions';
  return null;
}

const _supabaseLibraries = [
  'package:supabase/',
  'package:supabase_flutter/',
  'package:postgrest/',
  'package:functions_client/',
];

/// Supabase table queries, RPCs and edge functions; Firestore reads and
/// writes; Cloud Functions calls. A stream of changes is `LISTEN`.
ClientCall? _sdk(String sdk, ExecutableElement callee) {
  final owner = callee.enclosingElement?.name;
  final name = callee.name;
  final method = switch ((sdk, owner, name)) {
    (
      'supabase',
      'SupabaseQueryBuilder' || 'PostgrestQueryBuilder',
      'select' || 'insert' || 'update' || 'delete' || 'upsert',
    ) =>
      name!.toUpperCase(),
    ('supabase', 'SupabaseQueryBuilder', 'stream') => 'LISTEN',
    ('firestore', 'DocumentReference', 'get' || 'set' || 'update' || 'delete') => name!.toUpperCase(),
    ('firestore', 'Query' || 'CollectionReference', 'get') => 'GET',
    ('firestore', 'CollectionReference', 'add') => 'ADD',
    ('firestore', _, 'snapshots') => 'LISTEN',
    ('functions', 'HttpsCallable', 'call') => 'CALL',
    _ => null,
  };
  if (method != null) return ClientCall(client: sdk, urlParam: '', method: method, urlFromReceiver: true);
  return switch ((sdk, name)) {
    ('supabase', 'rpc') => const ClientCall(client: 'supabase', urlParam: 'fn', method: 'RPC'),
    ('supabase', 'invoke') when owner == 'FunctionsClient' => const ClientCall(
      client: 'supabase',
      urlParam: 'functionName',
      method: 'INVOKE',
    ),
    _ => null,
  };
}
