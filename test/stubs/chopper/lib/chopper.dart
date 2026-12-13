class ChopperApi {
  const ChopperApi({this.baseUrl = ''});

  final String baseUrl;
}

class Method {
  const Method(this.method, {this.path = ''});

  final String method;
  final String path;
}

class Get extends Method {
  const Get({super.path}) : super('GET');
}

class Post extends Method {
  const Post({super.path}) : super('POST');
}

class Put extends Method {
  const Put({super.path}) : super('PUT');
}

class Patch extends Method {
  const Patch({super.path}) : super('PATCH');
}

class Delete extends Method {
  const Delete({super.path}) : super('DELETE');
}

class Path {
  const Path([this.name]);

  final String? name;
}

class Query {
  const Query([this.name]);

  final String? name;
}

class Body {
  const Body();
}

class Response<T> {
  T? get body => null;
}

abstract class ChopperService {
  ChopperClient? client;
}

class ChopperClient {
  ChopperClient({this.baseUrl, Iterable<ChopperService> services = const []});

  final Uri? baseUrl;

  T getService<T extends ChopperService>() => throw UnimplementedError();
}
