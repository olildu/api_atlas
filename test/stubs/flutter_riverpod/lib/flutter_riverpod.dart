abstract class ProviderListenable<T> {}

class Provider<T> implements ProviderListenable<T> {
  Provider(this.create);

  final T Function(Ref ref) create;
}

abstract class Ref {
  T read<T>(ProviderListenable<T> provider);

  T watch<T>(ProviderListenable<T> provider);
}

abstract class WidgetRef {
  T read<T>(ProviderListenable<T> provider);

  T watch<T>(ProviderListenable<T> provider);
}
