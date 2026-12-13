// Base URLs set on Dio through a cascade, an assignment, and RequestOptions.
import 'package:dio/dio.dart';

final searchDio = Dio()..options.baseUrl = 'https://search.example.com';

class MediaClient {
  MediaClient() {
    _dio.options.baseUrl = 'https://media.example.com';
  }

  final Dio _dio = Dio();

  Future<void> thumbnail(String id) => _dio.get<void>('/thumbs/$id');
}

Future<void> search(String query) => searchDio.get<void>('/search', queryParameters: {'q': query});

Future<void> archive(Dio dio, int id) => dio.fetch<void>(
  RequestOptions(path: '/items/$id/archive', method: 'POST', baseUrl: 'https://api.example.com'),
);

// A Dio that may be injected, with a fallback that names the base URL.
class ReleasesClient {
  ReleasesClient({Dio? dio}) {
    _dio = dio ?? Dio(BaseOptions(baseUrl: 'https://api.github.com'));
  }

  late final Dio _dio;

  Future<void> releases(String repo) => _dio.get<void>('/repos/$repo/releases');
}
