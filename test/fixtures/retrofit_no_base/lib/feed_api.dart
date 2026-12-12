import 'package:dio/dio.dart';
import 'package:retrofit/retrofit.dart';

part 'feed_api.g.dart';

@RestApi()
abstract class FeedApi {
  factory FeedApi(Dio dio, {String? baseUrl}) = _FeedApi;

  @GET('/feeds/{feedId}/items')
  Future<List<String>> items(@Path() String feedId, @Query('page') int page);

  @GET('https://status.example.com/health')
  Future<String> health(@Header('X-Probe') String probe);

  @PUT('/feeds/{feedId}/items/{itemId}')
  Future<void> updateItem(@Path() String feedId, @Body() Map<String, dynamic> item);

  @Method('PATCH', '/feeds/{feedId}')
  Future<void> rename(@Path() String feedId, @Field('name') String name);
}
