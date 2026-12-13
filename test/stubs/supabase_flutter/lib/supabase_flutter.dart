class Supabase {
  Supabase._();

  static final instance = Supabase._();

  static Future<Supabase> initialize({required String url, required String anonKey}) async => instance;

  final client = SupabaseClient();
}

class SupabaseClient {
  SupabaseQueryBuilder from(String table) => SupabaseQueryBuilder();

  PostgrestFilterBuilder rpc(String fn, {Map<String, dynamic>? params}) => PostgrestFilterBuilder();

  final functions = FunctionsClient();
}

class SupabaseQueryBuilder {
  PostgrestFilterBuilder select([String columns = '*']) => PostgrestFilterBuilder();

  PostgrestFilterBuilder insert(Object values) => PostgrestFilterBuilder();

  PostgrestFilterBuilder upsert(Object values) => PostgrestFilterBuilder();

  PostgrestFilterBuilder update(Map<String, dynamic> values) => PostgrestFilterBuilder();

  PostgrestFilterBuilder delete() => PostgrestFilterBuilder();

  Stream<List<Map<String, dynamic>>> stream({required List<String> primaryKey}) => const Stream.empty();
}

class PostgrestFilterBuilder {
  PostgrestFilterBuilder eq(String column, Object value) => this;

  PostgrestFilterBuilder select([String columns = '*']) => this;

  PostgrestFilterBuilder single() => this;
}

class FunctionsClient {
  Future<Object?> invoke(String functionName, {Object? body}) async => null;
}
