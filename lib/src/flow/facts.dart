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
    this.ignored = false,
    this.inClosure = false,
    this.inLoop = false,
    this.enclosingClass,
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

  /// Set when [callee] is a client API. Its URL, method and the client's
  /// base URL are then in [args] under [urlKey], [methodKey] and [baseKey].
  final ClientCall? client;

  /// Marked with `// api_atlas: ignore` on its line or the line above. Still
  /// used to learn wrappers, never reported.
  final bool ignored;

  /// Inside a closure within [caller], so it runs when the closure does
  /// rather than when [caller] does.
  final bool inClosure;

  /// Runs once per element of a collection: inside a `for (x in xs)` loop or
  /// an iteration callback such as `forEach` or `map`.
  final bool inLoop;

  /// Id of the class a field initializer making this call belongs to. Only
  /// set when [caller] is null.
  final String? enclosingClass;
}

const urlKey = '#url';
const methodKey = '#method';
const baseKey = '#base';
const graphqlKey = '#graphql';

/// A function that sends whatever URL its caller gives it, directly or
/// through other wrappers.
class Wrapper {
  const Wrapper({
    required this.url,
    required this.method,
    required this.client,
    required this.via,
    this.endpoint,
    this.requestObject,
  });

  /// In terms of the wrapper's own parameters. For GraphQL, the document.
  final Template url;

  /// The GraphQL endpoint, when the wrapper's client names one. For a REST
  /// wrapper, a base URL its URL is joined to once known.
  final Template? endpoint;

  /// Id of the request object's constructor the call goes through, if any.
  final String? requestObject;

  final Template? method;
  final String client;

  /// Wrappers further down, nearest first.
  final List<String> via;
}

/// What one resolved file contributes to the solver.
class FileFacts {
  final calls = <CallSite>[];

  /// Single-expression functions and getters that build a value, keyed by id.
  final builders = <String, Template>{};

  /// Initializers of top-level variables and fields, keyed by id.
  final variables = <String, Template>{};

  /// Values assigned to client variables after they are declared, as in
  /// `client = GraphQLClient(...)` in a startup function, keyed by the
  /// variable's id. Each is one alternative.
  final assignments = <String, List<Template>>{};

  /// Values registered with a dependency injection container, keyed by the
  /// id lookups of that type use, and the base URLs of the Chopper clients a
  /// service is given to. Each registration is one alternative.
  final injections = <String, List<Template>>{};

  /// Wrappers known from declarations alone, such as Retrofit interface
  /// methods, keyed by the method's id. Their URLs use [Param]s of that method.
  final declaredWrappers = <String, Wrapper>{};

  /// Members declared in this file, keyed by the id of the workspace member
  /// they override. A call to the overridden member may run any of them.
  final overrides = <String, Set<String>>{};

  /// Ids of methods that re-implement a client API, such as a `BaseClient`
  /// subclass's `get`. They are reached through the client interface.
  final clientOverrides = <String>{};

  /// Workspace files declaring something this file refers to.
  final references = <String>{};

  /// Classes declared in this file, keyed by id.
  final classes = <String, ClassFacts>{};

  /// The class each method or constructor of this file belongs to, keyed by
  /// the member's id.
  final members = <String, String>{};

  /// Workspace functions and methods used as values here, such as the
  /// handler in `on<Load>(_onLoad)` or `onPressed: _save`.
  final tearOffs = <TearOff>[];

  /// Classes of this file that name a Bloc or Cubit type, keyed by the
  /// Bloc's id: `context.read<OrdersBloc>()`, `BlocBuilder<OrdersBloc, ...>`.
  final blocMentions = <String, Set<String>>{};
}

/// What a class is, as far as finding screens goes.
enum ClassKind {
  /// A Flutter widget.
  widget,

  /// A widget's `State`.
  state,

  /// A Bloc or Cubit.
  bloc,
  other,
}

class ClassFacts {
  const ClassFacts({required this.name, required this.kind, required this.file, required this.line, this.widget});

  final String name;
  final ClassKind kind;

  /// For a `State<W>`, the name of `W`.
  final String? widget;

  /// Absolute path.
  final String file;
  final int line;
}

/// A workspace function or method referred to without being called.
class TearOff {
  const TearOff({required this.caller, required this.callee});

  final String caller;
  final String callee;
}
