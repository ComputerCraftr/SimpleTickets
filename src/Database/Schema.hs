{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Database.Schema (
    SchemaMode (..),
    parseSchemaMode,
    requireProductionSchema,
    printSchemaSQL,
    checkSchemaDrift,
) where

import ClassyPrelude.Yesod
import qualified Data.Text.IO as TIO
import Database.Persist.Sql (Single (..), getMigration, printMigration, rawSql)
import Model (migrateAll)
import qualified Prelude as P

data SchemaMode = MigrateSchema | VerifySchema
    deriving (Eq, Show)

parseSchemaMode :: Maybe String -> Either String SchemaMode
parseSchemaMode Nothing = Right MigrateSchema
parseSchemaMode (Just "migrate") = Right MigrateSchema
parseSchemaMode (Just "verify") = Right VerifySchema
parseSchemaMode (Just _) = Left "YESOD_SCHEMA_MODE must be migrate or verify"

expectedSchemaVersion :: Int
expectedSchemaVersion = 3

requireProductionSchema :: (MonadIO m) => ReaderT SqlBackend m ()
requireProductionSchema = do
    marker <- rawSql "SELECT to_regclass('public.schema_migrations')::text" []
    case marker :: [Single (Maybe Text)] of
        [Single (Just _)] -> do
            versions <- rawSql "SELECT version FROM public.schema_migrations ORDER BY version" []
            case versions :: [Single Int] of
                xs | map unSingle xs == [1 .. expectedSchemaVersion] -> pure ()
                _ ->
                    liftIO
                        $ P.ioError
                        $ P.userError
                        $ "Unexpected SimpleTickets schema version; expected all versions through "
                        ++ P.show expectedSchemaVersion
                        ++ ". Apply the reviewed PostgreSQL migration before starting the web app."
        _ ->
            liftIO
                $ P.ioError
                $ P.userError
                    "Missing public.schema_migrations; apply the reviewed SimpleTickets PostgreSQL migration before starting the web app."

printSchemaSQL :: (MonadIO m) => ReaderT SqlBackend m ()
printSchemaSQL = printMigration migrateAll

checkSchemaDrift :: (MonadIO m) => ReaderT SqlBackend m ()
checkSchemaDrift = do
    statements <- getMigration migrateAll
    unless (null statements) $ liftIO $ do
        P.mapM_ TIO.putStrLn statements
        P.ioError $ P.userError "Persistent model differs from the installed PostgreSQL schema."
