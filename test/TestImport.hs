{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE QuasiQuotes       #-}
module TestImport
    ( module TestImport
    , module X
    ) where

import Application                 (makeFoundation, makeLogWare)
import ClassyPrelude               as X hiding (Handler, delete, deleteBy)
import Database.Persist            as X hiding (get)
import Database.Persist.Sql        (SqlPersistM, rawExecute, rawSql,
                                    runSqlPersistMPool, unSingle)
import Database.Persist.SqlBackend (getEscapedRawName)
import Database.Seed               (seedDefaultData)
import Foundation                  as X
import Model                       as X
import Test.Hspec                  as X
import Text.Shakespeare.Text       (st)
import Yesod.Auth                  as X
import Yesod.Core.Unsafe           (fakeHandlerGetLogger)
import Yesod.Default.Config2       (loadYamlSettings, useEnv)
import Yesod.Test                  as X

runDB :: SqlPersistM a -> YesodExample App a
runDB query = do
    app <- getTestYesod
    liftIO $ runDBWithApp app query

runDBWithApp :: App -> SqlPersistM a -> IO a
runDBWithApp app query = runSqlPersistMPool query (appConnPool app)

runHandler :: Handler a -> YesodExample App a
runHandler handler = do
    app <- getTestYesod
    fakeHandlerGetLogger appLogger app handler

withApp :: SpecWith (TestApp App) -> Spec
withApp = before $ do
    settings <- loadYamlSettings
        ["config/test-settings.yml", "config/settings.yml"]
        []
        useEnv
    foundation <- makeFoundation settings
    wipeDB foundation
    logWare <- liftIO $ makeLogWare foundation
    return (foundation, logWare)

wipeDB :: App -> IO ()
wipeDB app = runDBWithApp app $ do
    tables <- getTables
    sqlBackend <- ask
    unless (null tables) $ do
        let escapedTables = map (\t -> getEscapedRawName t sqlBackend) tables
            query = "TRUNCATE TABLE " ++ intercalate ", " escapedTables ++ " RESTART IDENTITY CASCADE"
        rawExecute query []
    seedDefaultData

getTables :: DB [Text]
getTables = do
    tables <- rawSql [st|
        SELECT table_name
        FROM information_schema.tables
        WHERE table_schema = 'public'
        AND table_type = 'BASE TABLE';
    |] []
    return $ map unSingle tables

authenticateAs :: Entity User -> YesodExample App ()
authenticateAs (Entity _ u) = do
    request $ do
        setMethod "POST"
        addPostParam "ident" $ userIdent u
        setUrl $ AuthR $ PluginR "dummy" []
