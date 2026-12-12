import 'package:http/http.dart' as http;

Future<http.Response> fetchProfileV1() => http.get(Uri.parse('https://api.example.com/v1/me'));
