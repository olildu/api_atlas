/// Clients that reach a backend through its SDK, by the name shown for
/// them. Their calls name a table, document or function instead of a URL.
const sdkClients = {'supabase': 'Supabase', 'firestore': 'Firestore', 'functions': 'Cloud Functions'};

/// How much of an operation was worked out from the code.
enum Confidence {
  /// Every part of the method and path came from constants or parameters
  /// that the analyzer resolved.
  resolved,

  /// The path was built from known values, but a wrapper or helper was
  /// assumed to pass it through unchanged.
  inferred,

  /// Some of the path or the method could not be followed. [Operation.expression]
  /// holds the source that builds it.
  heuristic,
}

class SourceLocation {
  const SourceLocation(this.path, this.line, this.column);

  /// Path relative to the workspace root, with forward slashes, or a
  /// `package:` URI for a file of a package from the pub cache.
  final String path;
  final int line;
  final int column;

  factory SourceLocation.fromJson(Map<String, Object?> json) =>
      SourceLocation(json['path'] as String, json['line'] as int, json['column'] as int);

  Map<String, Object?> toJson() => {'path': path, 'line': line, 'column': column};

  @override
  String toString() => '$path:$line';
}

/// One place in the code that sends a request to a backend.
class Operation {
  const Operation({
    required this.method,
    required this.path,
    required this.client,
    required this.location,
    required this.confidence,
    this.baseUrl,
    this.enclosing,
    this.via = const [],
    this.expression,
    this.fields = const [],
    this.document,
    this.query = const [],
  });

  /// Upper-case HTTP method, or `?` when it couldn't be determined. For
  /// GraphQL, the operation type: `QUERY`, `MUTATION` or `SUBSCRIPTION`. For
  /// an SDK call, what it does: `SELECT`, `INSERT`, `UPDATE`, `DELETE`,
  /// `UPSERT`, `RPC` and `INVOKE` for Supabase, `GET`, `SET`, `UPDATE`,
  /// `DELETE` and `ADD` for Firestore, `CALL` for Cloud Functions, and
  /// `LISTEN` for a stream of changes.
  final String method;

  /// Path template such as `/users/{id}/posts`. Parameters the tool couldn't
  /// evaluate appear as `{name}`. Empty when nothing about the path is known.
  /// For GraphQL, the operation name, or its top-level fields joined with
  /// commas when it is anonymous. For an SDK call, the Supabase table or
  /// function, the Firestore path such as `users/{id}`, or the callable
  /// function's name.
  final String path;

  final String? baseUrl;

  /// The library that finally sends the request: `http`, `dio`, `dart:io`,
  /// `chopper`, `graphql`, or one of [sdkClients].
  final String client;

  final SourceLocation location;

  /// `Class.method` (or a top-level function name) containing the call.
  final String? enclosing;

  /// Wrappers the call goes through, starting with the one called here.
  final List<String> via;

  final Confidence confidence;

  /// Source of the URL argument, kept when [confidence] is heuristic.
  final String? expression;

  /// GraphQL only: the fields the operation selects at the top level.
  final List<String> fields;

  /// GraphQL only: the document, without comments and with whitespace
  /// collapsed. Values only known at runtime are left as blanks.
  final String? document;

  /// Names of the query parameters the URL is known to carry, such as
  /// `page` in `/orders?page=2`.
  final List<String> query;

  bool get isGraphql => client == 'graphql';

  /// Sent through a backend SDK rather than as an HTTP request the app
  /// builds itself.
  bool get isSdk => sdkClients.containsKey(client);

  /// What the call reaches, for display: base URL and path, for GraphQL the
  /// operation alone, since every operation shares the endpoint, and for an
  /// SDK call the client and path, as in `firestore:users/{id}`.
  String get target => switch (this) {
    _ when isGraphql => path,
    _ when isSdk => '$client:$path',
    _ => '${baseUrl ?? ''}$path',
  };

  String get key => '$method $path';

  factory Operation.fromJson(Map<String, Object?> json) => Operation(
    method: json['method'] as String,
    path: json['path'] as String,
    baseUrl: json['baseUrl'] as String?,
    client: json['client'] as String,
    location: SourceLocation.fromJson(json['location'] as Map<String, Object?>),
    enclosing: json['enclosing'] as String?,
    via: [...(json['via'] as List? ?? const []).cast<String>()],
    confidence: Confidence.values.byName(json['confidence'] as String),
    expression: json['expression'] as String?,
    fields: [...(json['fields'] as List? ?? const []).cast<String>()],
    document: json['document'] as String?,
    query: [...(json['query'] as List? ?? const []).cast<String>()],
  );

  Map<String, Object?> toJson() => {
    'method': method,
    'path': path,
    if (baseUrl != null) 'baseUrl': baseUrl,
    'client': client,
    'location': location.toJson(),
    if (enclosing != null) 'enclosing': enclosing,
    if (via.isNotEmpty) 'via': via,
    'confidence': confidence.name,
    if (expression != null) 'expression': expression,
    if (fields.isNotEmpty) 'fields': fields,
    if (document != null) 'document': document,
    if (query.isNotEmpty) 'query': query,
  };

  @override
  String toString() => '$key  $location';
}
