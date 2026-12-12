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

  /// Path relative to the workspace root, with forward slashes.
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
  });

  /// Upper-case HTTP method, or `?` when it couldn't be determined.
  final String method;

  /// Path template such as `/users/{id}/posts`. Parameters the tool couldn't
  /// evaluate appear as `{name}`. Empty when nothing about the path is known.
  final String path;

  final String? baseUrl;

  /// The library that finally sends the request: `http`, `dio` or `dart:io`.
  final String client;

  final SourceLocation location;

  /// `Class.method` (or a top-level function name) containing the call.
  final String? enclosing;

  /// Wrappers the call goes through, starting with the one called here.
  final List<String> via;

  final Confidence confidence;

  /// Source of the URL argument, kept when [confidence] is heuristic.
  final String? expression;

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
  };

  @override
  String toString() => '$key  $location';
}
