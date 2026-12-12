import 'dart:async';
import 'dart:convert';

import '../version.dart';

/// A tool an agent can call: its name, what it does, the JSON schema of its
/// arguments, and the function that answers it with text.
class McpTool {
  const McpTool({required this.name, required this.description, required this.inputSchema, required this.call});

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
  final Future<String> Function(Map<String, Object?> arguments) call;
}

/// An argument that is missing or of the wrong type. Reported to the agent
/// as a tool error, not a protocol error, so it can correct the call.
class ToolArgumentException implements Exception {
  ToolArgumentException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A Model Context Protocol server over newline-delimited JSON-RPC, as MCP
/// clients run it on stdin and stdout. Only tools are offered.
class McpServer {
  McpServer(this.tools);

  final List<McpTool> tools;

  static const protocolVersion = '2025-06-18';

  /// Answers each request from [input] on [output] until [input] closes.
  Future<void> serve(Stream<String> input, StringSink output) async {
    await for (final line in input) {
      if (line.trim().isEmpty) continue;
      final reply = await handle(line);
      if (reply != null) output.writeln(reply);
    }
  }

  /// The reply to one message, or null for a notification.
  Future<String?> handle(String line) async {
    final Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      return _error(null, -32700, 'Parse error');
    }
    if (message is! Map<String, Object?> || message['method'] is! String) {
      return _error(message is Map ? message['id'] : null, -32600, 'Invalid request');
    }
    final id = message['id'];
    final method = message['method'] as String;
    final params = switch (message['params']) {
      final Map<String, Object?> map => map,
      _ => const <String, Object?>{},
    };
    // Notifications have no id and get no reply.
    if (id == null) return null;

    return switch (method) {
      'initialize' => _result(id, {
        'protocolVersion': protocolVersion,
        'capabilities': {'tools': <String, Object?>{}},
        'serverInfo': {'name': 'api_atlas', 'version': packageVersion},
        'instructions':
            'Answers questions about the backend calls a Flutter or Dart app makes, from its source. '
            'Pass the project folder as `path`; the first call scans it, later calls reuse the scan '
            'until a Dart file changes.',
      }),
      'ping' => _result(id, <String, Object?>{}),
      'tools/list' => _result(id, {
        'tools': [
          for (final tool in tools)
            {'name': tool.name, 'description': tool.description, 'inputSchema': tool.inputSchema},
        ],
      }),
      'tools/call' => await _call(id, params),
      _ => _error(id, -32601, 'Method not found: $method'),
    };
  }

  Future<String> _call(Object id, Map<String, Object?> params) async {
    final name = params['name'];
    final tool = tools.where((t) => t.name == name).firstOrNull;
    if (tool == null) return _error(id, -32602, 'Unknown tool: $name');
    final arguments = params['arguments'] is Map<String, Object?>
        ? params['arguments'] as Map<String, Object?>
        : const <String, Object?>{};
    try {
      return _result(id, _content(await tool.call(arguments)));
    } on ToolArgumentException catch (e) {
      return _result(id, _content(e.message, isError: true));
    } on Exception catch (e) {
      return _result(id, _content('$e', isError: true));
    }
  }

  Map<String, Object?> _content(String text, {bool isError = false}) => {
    'content': [
      {'type': 'text', 'text': text},
    ],
    if (isError) 'isError': true,
  };

  String _result(Object id, Map<String, Object?> result) => jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result});

  String _error(Object? id, int code, String message) => jsonEncode({
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  });
}

/// Reads a required string argument.
String requireString(Map<String, Object?> arguments, String name) => switch (arguments[name]) {
  final String value when value.isNotEmpty => value,
  _ => throw ToolArgumentException('`$name` is required and must be a non-empty string.'),
};

/// Reads an optional string argument.
String? optionalString(Map<String, Object?> arguments, String name) => switch (arguments[name]) {
  null => null,
  final String value => value,
  _ => throw ToolArgumentException('`$name` must be a string.'),
};
