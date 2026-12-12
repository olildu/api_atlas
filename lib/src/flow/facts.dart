import '../clients/clients.dart';
import 'template.dart';

/// A call to a client API or to a workspace function that might wrap one.
class CallSite {
  CallSite({
    required this.callee,
    required this.calleeName,
    required this.caller,
    required this.callerName,
    required this.args,
    required this.sources,
    required this.file,
    required this.line,
    required this.column,
    this.client,
  });

  final String callee;
  final String calleeName;

  /// Id of the enclosing method or function. Null in field initializers,
  /// which can't be wrappers.
  final String? caller;
  final String? callerName;

  /// Argument templates keyed by parameter id.
  final Map<String, Template> args;

  /// Argument source text keyed by parameter id, for unresolved operations.
  final Map<String, String> sources;

  /// Absolute path.
  final String file;
  final int line;
  final int column;

  /// Set when [callee] is a client API.
  final ClientCall? client;

  /// Parameter ids of the client API, set alongside [client].
  String? urlParamId;
  String? methodParamId;
}

/// What one resolved file contributes to the solver.
class FileFacts {
  final calls = <CallSite>[];

  /// Single-expression functions and getters that build a value, keyed by id.
  final builders = <String, Template>{};

  /// Initializers of top-level variables and fields, keyed by id.
  final variables = <String, Template>{};

  /// Workspace files declaring something this file refers to.
  final references = <String>{};
}
