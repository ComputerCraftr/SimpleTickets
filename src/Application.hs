{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}
{-# LANGUAGE ViewPatterns #-}
{-# LANGUAGE NoImplicitPrelude #-}
{-# OPTIONS_GHC -fno-warn-orphans #-}

module Application (
    getApplicationDev,
    appMain,
    develMain,
    makeFoundation,
    makeLogWare,

    -- * for DevelMain
    getApplicationRepl,
    shutdownApp,

    -- * for GHCI
    handler,
    db,
) where

import Control.Monad.Logger (NoLoggingT, liftLoc, runLoggingT, runNoLoggingT)
import Database.Indexes (ensureIndexes)
import Database.Persist.Postgresql (
    createPostgresqlPool,
    pgConnStr,
    pgPoolSize,
    runSqlPool,
    withPostgresqlConn,
 )
import Database.Schema (
    SchemaMode (..),
    checkSchemaDrift,
    parseSchemaMode,
    printSchemaSQL,
    requireProductionSchema,
 )
import Database.Seed (seedDefaultData)
import Import
import Language.Haskell.TH.Syntax (qLocation)
import Network.HTTP.Client.TLS (getGlobalManager)
import Network.Wai (Middleware)
import Network.Wai.Handler.Warp (
    Settings,
    defaultSettings,
    defaultShouldDisplayException,
    getPort,
    runSettings,
    setHost,
    setOnException,
    setPort,
 )
import Network.Wai.Middleware.RequestLogger (
    Destination (Logger),
    IPAddrSource (..),
    OutputFormat (..),
    destination,
    mkRequestLogger,
    outputFormat,
 )
import qualified Prelude as P
import qualified System.Environment as Env
import System.Log.FastLogger (
    defaultBufSize,
    newStdoutLoggerSet,
    toLogStr,
 )

import Handler.Api.Admin
import Handler.Api.Auth
import Handler.Api.Meta
import Handler.Api.Stats
import Handler.Api.Tickets
import Handler.Common
import Handler.Home

mkYesodDispatch "App" resourcesApp

makeFoundation :: AppSettings -> IO App
makeFoundation appSettings = do
    schemaModeValue <- Env.lookupEnv "YESOD_SCHEMA_MODE"
    schemaMode <- P.either (P.ioError . P.userError) pure $ parseSchemaMode schemaModeValue
    appHttpManager <- getGlobalManager
    appLogger <- newStdoutLoggerSet defaultBufSize >>= makeYesodLogger
    let mkFoundation appConnPool = App{..}
        tempFoundation = mkFoundation $ error "connPool forced in tempFoundation"
        logFunc = messageLoggerSource tempFoundation appLogger

    pool <-
        flip runLoggingT logFunc
            $ createPostgresqlPool
                (pgConnStr $ appDatabaseConf appSettings)
                (pgPoolSize $ appDatabaseConf appSettings)

    let prepareSchema = case schemaMode of
            MigrateSchema -> runMigration migrateAll >> ensureIndexes
            VerifySchema -> requireProductionSchema
    runLoggingT (runSqlPool (prepareSchema >> seedDefaultData) pool) logFunc

    return $ mkFoundation pool

makeApplication :: App -> IO Application
makeApplication foundation = do
    logWare <- makeLogWare foundation
    appPlain <- toWaiAppPlain foundation
    return $ logWare $ defaultMiddlewaresNoLogging appPlain

makeLogWare :: App -> IO Middleware
makeLogWare foundation =
    mkRequestLogger
        def
            { outputFormat =
                if appDetailedRequestLogging $ appSettings foundation
                    then Detailed True
                    else
                        Apache
                            ( if appIpFromHeader $ appSettings foundation
                                then FromFallback
                                else FromSocket
                            )
            , destination = Logger $ loggerSet $ appLogger foundation
            }

warpSettings :: App -> Settings
warpSettings foundation =
    setPort (appPort $ appSettings foundation)
        $ setHost (appHost $ appSettings foundation)
        $ setOnException
            ( \_req e ->
                when (defaultShouldDisplayException e)
                    $ messageLoggerSource
                        foundation
                        (appLogger foundation)
                        $(qLocation >>= liftLoc)
                        "yesod"
                        LevelError
                        (toLogStr $ "Exception from Warp: " ++ show e)
            )
            defaultSettings

getApplicationDev :: IO (Settings, Application)
getApplicationDev = do
    settings <- getAppSettings
    foundation <- makeFoundation settings
    wsettings <- getDevSettings $ warpSettings foundation
    app <- makeApplication foundation
    return (wsettings, app)

getAppSettings :: IO AppSettings
getAppSettings = loadYamlSettings [configSettingsYml] [] useEnv

develMain :: IO ()
develMain = develMainHelper getApplicationDev

appMain :: IO ()
appMain = do
    args <- Env.getArgs
    case args of
        ["--print-schema-sql"] -> runSchemaInspector printSchemaSQL
        ["--check-schema-drift"] -> runSchemaInspector checkSchemaDrift
        _ -> do
            settings <-
                loadYamlSettingsArgs
                    [configSettingsYmlValue]
                    useEnv
            foundation <- makeFoundation settings
            app <- makeApplication foundation
            runSettings (warpSettings foundation) app

runSchemaInspector :: ReaderT SqlBackend (NoLoggingT IO) () -> IO ()
runSchemaInspector inspect = do
    settings <- loadYamlSettings [] [configSettingsYmlValue] useEnv
    -- Neither inspector constructs the application foundation or seeds data.
    runNoLoggingT $ withPostgresqlConn (pgConnStr $ appDatabaseConf settings) $ \backend ->
        runReaderT inspect backend

getApplicationRepl :: IO (Int, App, Application)
getApplicationRepl = do
    settings <- getAppSettings
    foundation <- makeFoundation settings
    wsettings <- getDevSettings $ warpSettings foundation
    app1 <- makeApplication foundation
    return (getPort wsettings, foundation, app1)

shutdownApp :: App -> IO ()
shutdownApp _ = return ()

handler :: Handler a -> IO a
handler h = getAppSettings >>= makeFoundation >>= flip unsafeHandler h

db :: ReaderT SqlBackend Handler a -> IO a
db = handler . runDB
