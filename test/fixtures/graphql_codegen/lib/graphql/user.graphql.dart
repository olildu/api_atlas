// Trimmed graphql_codegen output for user.graphql.
import 'package:gql/ast.dart';
import 'package:graphql/client.dart' as graphql;
import 'package:graphql_flutter/graphql_flutter.dart' as graphql_flutter;

class Query$GetUser {}

class Variables$Query$GetUser {
  Variables$Query$GetUser({required this.id});

  final String id;
}

const documentNodeQueryGetUser = DocumentNode(definitions: [
  OperationDefinitionNode(
    type: OperationType.query,
    name: NameNode(value: 'GetUser'),
    variableDefinitions: [
      VariableDefinitionNode(
        variable: VariableNode(name: NameNode(value: 'id')),
        type: NamedTypeNode(name: NameNode(value: 'ID'), isNonNull: true),
        defaultValue: DefaultValueNode(value: null),
        directives: [],
      ),
    ],
    directives: [],
    selectionSet: SelectionSetNode(selections: [
      FieldNode(
        name: NameNode(value: 'user'),
        alias: null,
        arguments: [
          ArgumentNode(name: NameNode(value: 'id'), value: VariableNode(name: NameNode(value: 'id'))),
        ],
        directives: [],
        selectionSet: SelectionSetNode(selections: [
          FragmentSpreadNode(name: NameNode(value: 'UserFields'), directives: []),
          FieldNode(
            name: NameNode(value: '__typename'),
            alias: null,
            arguments: [],
            directives: [],
            selectionSet: null,
          ),
        ]),
      ),
    ]),
  ),
  FragmentDefinitionNode(
    name: NameNode(value: 'UserFields'),
    typeCondition: TypeConditionNode(on: NamedTypeNode(name: NameNode(value: 'User'), isNonNull: false)),
    directives: [],
    selectionSet: SelectionSetNode(selections: [
      FieldNode(name: NameNode(value: 'id'), alias: null, arguments: [], directives: [], selectionSet: null),
      FieldNode(name: NameNode(value: 'name'), alias: null, arguments: [], directives: [], selectionSet: null),
    ]),
  ),
]);

class Options$Query$GetUser extends graphql.QueryOptions<Query$GetUser> {
  Options$Query$GetUser({Variables$Query$GetUser? variables})
      : super(document: documentNodeQueryGetUser, variables: {'id': variables?.id});
}

class Options$Mutation$RenameUser extends graphql.MutationOptions<Object?> {
  // The document constant is left out here, so the .graphql source is read.
  Options$Mutation$RenameUser()
      : super(document: const DocumentNode(definitions: []));
}

extension ClientExtension$Query$GetUser on graphql.GraphQLClient {
  Future<graphql.QueryResult<Query$GetUser>> query$GetUser([Options$Query$GetUser? options]) async =>
      await this.query(options ?? Options$Query$GetUser());

  graphql.ObservableQuery<Query$GetUser> watchQuery$GetUser() => throw UnimplementedError();
}

extension ClientExtension$Mutation$RenameUser on graphql.GraphQLClient {
  Future<graphql.QueryResult<Object?>> mutate$RenameUser([Options$Mutation$RenameUser? options]) async =>
      await this.mutate(options ?? Options$Mutation$RenameUser());
}

graphql.QueryResult<Query$GetUser> useQuery$GetUser([Options$Query$GetUser? options]) =>
    throw UnimplementedError();

class Query$GetUser$Widget extends graphql_flutter.Query {
  Query$GetUser$Widget({Options$Query$GetUser? options, required super.builder})
      : super(options: options ?? Options$Query$GetUser());
}
