import 'package:chopper/chopper.dart';

part 'orders_service.chopper.dart';

// Used by no client: only the paths are known.
@ChopperApi()
abstract class OrdersService extends ChopperService {
  @Get(path: 'orders/{id}')
  Future<Response> order(@Path() String id);
}
