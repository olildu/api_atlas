import 'package:dio/dio.dart';
import 'package:retrofit/retrofit.dart';

part 'user_api.g.dart';

class User {
  User(this.id, this.name);

  final int id;
  final String name;
}

@RestApi(baseUrl: 'https://api.example.com')
abstract class UserApi {
  factory UserApi(Dio dio, {String? baseUrl}) = _UserApi;

  @GET('/users')
  Future<List<User>> listUsers(@Query('active') bool active);

  @GET('/me')
  Future<User> me();

  @GET('/users/{id}')
  Future<User> getUser(@Path() int id);

  @POST('/users')
  Future<User> createUser(@Body() Map<String, dynamic> body);

  @DELETE('/users/{userId}/sessions/{session}')
  Future<void> endSession(@Path('userId') int id, @Path() String session);
}
