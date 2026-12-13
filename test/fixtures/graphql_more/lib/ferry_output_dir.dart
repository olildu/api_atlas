// A ferry request generated into a folder named by `output_dir`.
import 'package:ferry/ferry.dart';

import 'orders/generated/orders.req.gql.dart';

Stream<Object?> orders(Client client) => client.request(GGetOrdersReq());
