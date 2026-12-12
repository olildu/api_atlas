// Requests queued as objects and sent later; also rebuilt from storage.
import 'graphql_mixin.dart';

class QueuedRequest {
  QueuedRequest({required this.document, this.variables = const {}});

  factory QueuedRequest.mutation(String document,
          {Map<String, dynamic> variables = const {}}) =>
      QueuedRequest(document: document, variables: variables);

  factory QueuedRequest.fromJson(Map<String, dynamic> json) =>
      QueuedRequest(document: json['document'] as String);

  final String document;
  final Map<String, dynamic> variables;
}

class RequestSender with GraphQLMixin {
  Future<void> send(QueuedRequest request) =>
      mutation(request.document, variables: request.variables);
}

class LikesSync {
  LikesSync(this._queue);

  final List<QueuedRequest> _queue;

  void like(String id) =>
      _queue.add(QueuedRequest.mutation(_like, variables: {'id': id}));

  void unlike(String id) => _queue.add(
      QueuedRequest.mutation(r'mutation unlike($id: ID!) { unlike(id: $id) }'));
}

const _like = r'mutation like($id: ID!) { like(id: $id) { id } }';
