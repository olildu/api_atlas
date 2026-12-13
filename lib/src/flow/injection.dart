import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import 'ids.dart';

/// Clients handed out by a dependency injection container and looked up by
/// type: GetIt's `locator<GraphQLClient>()` and Provider's
/// `context.read<GraphQLClient>()`.
///
/// A registration and a lookup meet under the same id, which the solver
/// reads like a variable whose values are every registration of that type.
enum Injector {
  getIt('get_it'),
  provider('provider');

  const Injector(this.name);

  final String name;

  static Injector? of(Element element) {
    final library = element.library?.uri.toString() ?? '';
    if (library.startsWith('package:get_it/')) return getIt;
    if (library.startsWith('package:provider/')) return provider;
    return null;
  }
}

/// The id a value of [type] registered in [container] is kept under. GetIt's
/// named instances are kept apart from the unnamed one.
String? injectionId(Injector container, DartType? type, {String? name}) {
  if (type is! InterfaceType) return null;
  return 'di:${container.name}:${name == null ? '' : '$name@'}${idOf(type.element)}';
}

bool isGetItId(String id) => id.startsWith('di:get_it:');

/// GetIt's `registerSingleton`, `registerLazySingleton`, `registerFactory`
/// and their variants.
bool isGetItRegistration(ExecutableElement method) =>
    Injector.of(method) == Injector.getIt && (method.name ?? '').startsWith('register');

/// Names a file registering something with GetIt mentions.
const registrationNames = {
  'registerSingleton',
  'registerLazySingleton',
  'registerFactory',
  'registerSingletonAsync',
  'registerLazySingletonAsync',
  'registerFactoryAsync',
  'registerFactoryParam',
  'registerCachedFactory',
};

/// GetIt's `call` and `get`, Provider's `read`, `watch` and `Provider.of`.
bool isLookup(ExecutableElement method) => switch (Injector.of(method)) {
  Injector.getIt => method.name == 'call' || method.name == 'get',
  Injector.provider => const {'read', 'watch', 'of'}.contains(method.name),
  null => false,
};

/// Riverpod's `ref.read(provider)` and `ref.watch(provider)`, which give the
/// value the provider builds.
bool isRiverpodRead(ExecutableElement method) =>
    _isRiverpod(method) && (method.name == 'read' || method.name == 'watch');

/// A Riverpod provider created from a function, as in `Provider((ref) => ...)`.
bool isRiverpodProvider(InterfaceElement type) => _isRiverpod(type) && (type.name ?? '').endsWith('Provider');

bool _isRiverpod(Element element) {
  final library = element.library?.uri.toString() ?? '';
  return library.startsWith('package:riverpod/') ||
      library.startsWith('package:flutter_riverpod/') ||
      library.startsWith('package:hooks_riverpod/');
}

/// Types whose variables keep every value assigned to them: a client set up
/// in one place and used in another.
bool isClientType(DartType? type) {
  if (type is! InterfaceType) return false;
  final library = type.element.library.uri.toString();
  return switch (type.element.name) {
    'GraphQLClient' => library.startsWith('package:graphql/'),
    'Dio' => library.startsWith('package:dio/'),
    _ => type.allSupertypes.any(
      (t) => t.element.name == 'Link' && t.element.library.uri.toString().startsWith('package:gql_link/'),
    ),
  };
}
