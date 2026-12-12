// Calls under lib/legacy/ are excluded by api_atlas.yaml.
import 'package:http/http.dart' as http;

Future<http.Response> fetchProfile() => http.get(Uri.parse('https://api.example.com/me'));
