// No widget names this Cubit, so it is reported on its own.
import 'package:bloc/bloc.dart';

import '../api_client.dart';

class ProductsCubit extends Cubit<String> {
  ProductsCubit(this._api) : super('');

  final ApiClient _api;

  Future<void> load() async => emit(await _api.get('/v1/products'));
}
