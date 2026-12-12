// ignore_for_file: unused_field

part of 'feed_api.dart';

class _FeedApi implements FeedApi {
  _FeedApi(this._dio, {this.baseUrl});

  final Dio _dio;

  String? baseUrl;

  @override
  Future<List<String>> items(String feedId, int page) => throw UnimplementedError();

  @override
  Future<String> health(String probe) => throw UnimplementedError();

  @override
  Future<void> updateItem(String feedId, Map<String, dynamic> item) => throw UnimplementedError();

  @override
  Future<void> rename(String feedId, String name) => throw UnimplementedError();
}
