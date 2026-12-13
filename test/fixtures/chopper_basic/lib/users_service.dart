import 'package:chopper/chopper.dart';

part 'users_service.chopper.dart';

@ChopperApi(baseUrl: '/users')
abstract class UsersService extends ChopperService {
  static UsersService create([ChopperClient? client]) => _$UsersService(client);

  @Get()
  Future<Response> list(@Query() int page, @Query('q') String search);

  @Get(path: '/{id}')
  Future<Response> byId(@Path() String id);

  @Post()
  Future<Response> add(@Body() Map<String, dynamic> body);

  @Put(path: '{id}')
  Future<Response> update(@Path('id') String userId, @Body() Map<String, dynamic> body);

  @Delete(path: '/{id}')
  Future<Response> remove(@Path() String id);

  Future<Response> notAnEndpoint();
}
