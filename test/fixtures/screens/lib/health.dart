import 'api_client.dart';

Future<String> ping(ApiClient api) => api.get('/v1/health');
