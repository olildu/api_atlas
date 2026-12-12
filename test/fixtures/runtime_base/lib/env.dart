import 'dart:io';

class Env {
  static final apiUrl = Platform.environment['API_URL'] ?? '';
  static final billingSite = Platform.environment['BILLING_SITE'] ?? '';
}
