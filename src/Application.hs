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
    makeFoundationWith,
    makeLogWare,

    -- * for DevelMain
    getApplicationRepl,
    shutdownApp,

    -- * for GHCI
    handler,
    db,
) where

import qualified Control.Exception as E
import Control.Monad.Logger (LoggingT, NoLoggingT, liftLoc, runLoggingT, runNoLoggingT)
import Data.Pool (destroyAllResources)
import Database.Depreciation (snapshotJob)
import Database.Indexes (ensureIndexes, ensureMembershipRules)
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
    rmLoggerSet,
    toLogStr,
 )

import Handler.Api.Admin
import Handler.Api.Auth
import Handler.Api.Avatar
import Handler.Api.Depreciation
import Handler.Api.Inventory
import Handler.Api.Memberships
import Handler.Api.Meta
import Handler.Api.Stats
import Handler.Api.Tickets
import Handler.Common
import Handler.Home

mkYesodDispatch "App" resourcesApp

makeFoundation :: AppSettings -> IO App
makeFoundation = makeFoundationWith seedDefaultData

-- Tests reset and seed their own fixtures after preparing the schema.
makeFoundationWith :: ReaderT SqlBackend (LoggingT IO) () -> AppSettings -> IO App
makeFoundationWith initialize appSettings = do
    schemaModeValue <- Env.lookupEnv "YESOD_SCHEMA_MODE"
    schemaMode <- P.either (P.ioError . P.userError) pure $ parseSchemaMode schemaModeValue
    appHttpManager <- getGlobalManager
    appReportSlots <- newIORef ([], False)
    appAvatarBusy <- newIORef False
    E.bracketOnError (newStdoutLoggerSet defaultBufSize) rmLoggerSet $ \logs -> do
        appLogger <- makeYesodLogger logs
        let mkFoundation appConnPool = App{..}
            tempFoundation = mkFoundation $ error "connPool forced in tempFoundation"
            logFunc = messageLoggerSource tempFoundation appLogger
            createPool =
                flip runLoggingT logFunc
                    $ createPostgresqlPool
                        (pgConnStr $ appDatabaseConf appSettings)
                        (pgPoolSize $ appDatabaseConf appSettings)
            prepareSchema = case schemaMode of
                MigrateSchema -> runMigration migrateAll >> ensureIndexes >> ensureMembershipRules
                VerifySchema -> requireProductionSchema
        E.bracketOnError createPool destroyAllResources $ \pool -> do
            runLoggingT (runSqlPool (prepareSchema >> initialize) pool) logFunc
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
    (settings, _, app) <- developmentApplication
    return (settings, app)

developmentApplication :: IO (Settings, App, Application)
developmentApplication =
    E.bracketOnError (getAppSettings >>= makeFoundation) shutdownApp $ \foundation -> do
        settings <- getDevSettings $ warpSettings foundation
        app <- makeApplication foundation
        return (settings, foundation, app)

getAppSettings :: IO AppSettings
getAppSettings = loadYamlSettings [configSettingsYml] [] useEnv

develMain :: IO ()
develMain = develMainHelper getApplicationDev

appMain :: IO ()
appMain = do
    args <- Env.getArgs
    case args of
        ["--inventory-snapshots"] -> runSchemaInspector (requireProductionSchema >> snapshotJob)
        ["--print-schema-sql"] -> runSchemaInspector printSchemaSQL
        ["--check-schema-drift"] -> runSchemaInspector checkSchemaDrift
        _ -> do
            settings <-
                loadYamlSettingsArgs
                    [configSettingsYmlValue]
                    useEnv
            E.bracket (makeFoundation settings) shutdownApp $ \foundation -> do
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
    (settings, foundation, app) <- developmentApplication
    return (getPort settings, foundation, app)

shutdownApp :: App -> IO ()
shutdownApp app =
    destroyAllResources (appConnPool app) `E.finally` rmLoggerSet (loggerSet $ appLogger app)

-- Reuse the foundation returned by getApplicationRepl across GHCi commands.
handler :: App -> Handler a -> IO a
handler = unsafeHandler

db :: App -> ReaderT SqlBackend Handler a -> IO a
db app = handler app . runDB
