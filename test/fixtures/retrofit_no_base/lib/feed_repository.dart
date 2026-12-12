import 'feed_api.dart';

class FeedRepository {
  FeedRepository(this._api);

  final FeedApi _api;

  Future<List<String>> firstPage(String feedId) => _api.items(feedId, 1);

  Future<bool> isUp() async => await _api.health('mobile') == 'ok';

  Future<void> save(String feedId, Map<String, dynamic> item) => _api.updateItem(feedId, item);

  Future<void> rename(String feedId, String name) => _api.rename(feedId, name);
}
