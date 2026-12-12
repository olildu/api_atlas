A small app to try api_atlas on. Its calls go through an `ApiClient` wrapper around Dio, as in most apps:

```
$ dart pub get
$ api_atlas list
GET   https://api.example.com/v1/orders/{id}  lib/orders_api.dart:18  ApiClient.get
POST  https://api.example.com/v1/orders       lib/orders_api.dart:20  ApiClient.post
```
