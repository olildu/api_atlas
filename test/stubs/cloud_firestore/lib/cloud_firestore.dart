class FirebaseFirestore {
  FirebaseFirestore._();

  static final instance = FirebaseFirestore._();

  CollectionReference<Map<String, dynamic>> collection(String collectionPath) => CollectionReference();

  DocumentReference<Map<String, dynamic>> doc(String documentPath) => DocumentReference();

  Query<Map<String, dynamic>> collectionGroup(String collectionPath) => Query();
}

class Query<T> {
  Query<T> where(Object field, {Object? isEqualTo}) => this;

  Query<T> orderBy(Object field, {bool descending = false}) => this;

  Query<T> limit(int limit) => this;

  Future<Object?> get() async => null;

  Stream<Object?> snapshots() => const Stream.empty();
}

class CollectionReference<T> extends Query<T> {
  DocumentReference<T> doc([String? path]) => DocumentReference();

  Future<DocumentReference<T>> add(T data) async => DocumentReference();
}

class DocumentReference<T> {
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) => CollectionReference();

  Future<Object?> get() async => null;

  Future<void> set(T data) async {}

  Future<void> update(Map<Object, Object?> data) async {}

  Future<void> delete() async {}

  Stream<Object?> snapshots() => const Stream.empty();
}
