// ferry requests, sent directly and through ferry_flutter's Operation widget.
import 'package:ferry/ferry.dart';
import 'package:ferry_flutter/ferry_flutter.dart';

import 'graphql/__generated__/user.req.gql.dart';

class UserRepository {
  UserRepository(this._client);

  final Client _client;

  Stream<Object?> user(String id) => _client.request(GGetUserReq((b) {}));

  Stream<Object?> delete() {
    final request = GDeleteUserReq();
    return _client.request(request);
  }
}

Object userCard(Client client) => Operation(
    client: client,
    operationRequest: GGetUserReq(),
    builder: (response) => response);
