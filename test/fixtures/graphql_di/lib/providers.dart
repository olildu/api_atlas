// The client from Provider.
import 'package:flutter/widgets.dart';
import 'package:graphql/client.dart';
import 'package:provider/provider.dart';

Widget app(Widget child) => MultiProvider(
      providers: [
        Provider<GraphQLClient>(
          create: (_) => GraphQLClient(link: HttpLink('https://provider.example.com/graphql'), cache: GraphQLCache()),
        ),
      ],
      child: child,
    );

Future<void> loadProducts(BuildContext context) =>
    context.read<GraphQLClient>().query(QueryOptions(document: gql('query products { products { id } }')));

Future<void> loadStores(BuildContext context) =>
    Provider.of<GraphQLClient>(context).query(QueryOptions(document: gql('query stores { stores { id } }')));
