class FirebaseFunctions {
  FirebaseFunctions._();

  static final instance = FirebaseFunctions._();

  static FirebaseFunctions instanceFor({String? region}) => instance;

  HttpsCallable httpsCallable(String name) => HttpsCallable();
}

class HttpsCallable {
  Future<Object?> call<T>([Object? parameters]) async => null;
}
