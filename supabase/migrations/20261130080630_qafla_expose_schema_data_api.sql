alter role authenticator set pgrst.db_schemas = 'public, graphql_public, qafla';
notify pgrst, 'reload config';
