import 'dart:convert';

import '../inventory/inventory.dart';

String renderJson(Inventory inventory) => '${const JsonEncoder.withIndent('  ').convert(inventory.toJson())}\n';
