// A request object kept inside another object and sent from a retry
// closure, with the method an enum value read as `.name`.
import 'package:dio/dio.dart';

enum RequestType { get, post, put, delete }

class ApiRequest {
  const ApiRequest({required this.type, required this.path, this.body});

  final RequestType type;
  final String path;
  final Object? body;
}

class PreparedRequest {
  const PreparedRequest(this.request, this.dio);

  final ApiRequest request;
  final Dio dio;
}

Future<T> retry<T>(Future<T> Function() send) => send();

Future<Response<dynamic>> sendPrepared(PreparedRequest prepared) => retry(
      () => prepared.dio.request(
        prepared.request.path,
        data: prepared.request.body,
        options: Options(method: prepared.request.type.name),
      ),
    );

class ApiClient {
  ApiClient(this._dio);

  final Dio _dio;

  Future<Response<dynamic>> send(ApiRequest request) =>
      sendPrepared(PreparedRequest(request, _dio));
}

class OrdersApi {
  OrdersApi(this._client);

  final ApiClient _client;

  Future<Response<dynamic>> _call(
      {required String path, required RequestType type, Object? body}) {
    return _client.send(ApiRequest(type: type, path: path, body: body));
  }

  Future<Response<dynamic>> order(String id) =>
      _call(path: '/orders/$id', type: RequestType.get);

  Future<Response<dynamic>> cancel(String id) {
    final path = '/orders/$id/${id.isEmpty ? 'cancel' : 'refund'}';
    return _call(path: path, type: RequestType.post, body: {'id': id});
  }

  Future<Response<dynamic>> users(String region) => _call(
        path: _usersUrl.replaceFirst('{region}', region),
        type: RequestType.get,
      );
}

const _usersUrl = 'https://{region}.example.com/users';

class OrdersScreen {
  OrdersScreen(this._api);

  final OrdersApi _api;

  Future<void> load() async {
    await _api.order('1');
    await _api.users('eu');
  }
}
