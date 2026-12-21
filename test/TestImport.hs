{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE QuasiQuotes #-}
{-# LANGUAGE NoImplicitPrelude #-}

module TestImport (
    module TestImport,
    module X,
) where

import Application (makeFoundationWith, makeLogWare, shutdownApp)
import Auth.Password (hashPasswordText)
import ClassyPrelude as X hiding (Handler, delete, deleteBy)
import Data.Aeson (Value, encode, object, (.=))
import qualified Data.Text as T
import Database.Persist as X hiding (get)
import Database.Persist.Sql (
    SqlPersistM,
    rawExecute,
    rawSql,
    runSqlPersistMPool,
    toSqlKey,
    unSingle,
 )
import Database.Persist.SqlBackend (getEscapedRawName)
import Database.Seed (seedDefaultData)
import Foundation as X
import Model as X
import qualified System.Environment as Env
import Test.Hspec as X
import Text.Shakespeare.Text (st)
import Yesod.Auth as X
import Yesod.Core.Unsafe (fakeHandlerGetLogger)
import Yesod.Default.Config2 (loadYamlSettings, useEnv)
import Yesod.Test as X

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
withApp = beforeAll setup . afterAll (shutdownApp . fst) . beforeWith reset
  where
    setup = do
        settings <-
            loadYamlSettings
                ["config/test-settings.yml", "config/settings.yml"]
                []
                useEnv
        foundation <- makeFoundationWith (pure ()) settings
        logWare <- makeLogWare foundation
        return (foundation, logWare)
    reset fixture = wipeDB (fst fixture) >> pure fixture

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
    tables <-
        rawSql
            [st|
        SELECT table_name
        FROM information_schema.tables
        WHERE table_schema = 'public'
        AND table_type = 'BASE TABLE';
    |]
            []
    return $ map unSingle tables

authenticateAs :: Entity User -> YesodExample App ()
authenticateAs (Entity _ u) = do
    request $ do
        setMethod "POST"
        addPostParam "ident" $ userIdent u
        setUrl $ AuthR $ PluginR "dummy" []

{- | Bootstrap admin credentials, mirroring the env-var defaults in Database.Seed
(@YESOD_ADMIN_EMAIL@ / @YESOD_ADMIN_PASSWORD@).
-}
adminCredentials :: IO (Text, Text)
adminCredentials = do
    envEmail <- Env.lookupEnv "YESOD_ADMIN_EMAIL"
    envPass <- Env.lookupEnv "YESOD_ADMIN_PASSWORD"
    let adminEmail = T.toLower $ T.strip $ maybe "admin@simpletickets.local" T.pack envEmail
        adminPass = maybe "Admin12345!" T.pack envPass
    return (adminEmail, adminPass)

-- | Fetches the CSRF cookie required before unsafe-method JSON API requests.
primeCsrf :: YesodExample App ()
primeCsrf = do
    get ApiCsrfR
    statusIs 200

-- | Signs in through the unified JSON auth API and asserts a 200 session response.
loginViaApi :: Text -> Text -> YesodExample App ()
loginViaApi email pass = do
    primeCsrf
    request $ do
        setMethod "POST"
        setUrl ApiAuthLoginR
        addTokenFromCookie
        addRequestHeader ("Content-Type", "application/json")
        setRequestBody $ encode (object ["email" .= email, "password" .= pass])
    statusIs 200

-- | Signs up through the public JSON auth API and asserts the expected status.
signupViaApi :: Value -> Int -> YesodExample App ()
signupViaApi payload expectedStatus = do
    primeCsrf
    request $ do
        setMethod "POST"
        setUrl ApiAuthSignupR
        addTokenFromCookie
        addRequestHeader ("Content-Type", "application/json")
        setRequestBody $ encode payload
    statusIs expectedStatus

-- | Signs out through the JSON auth API and asserts a 204 response.
logoutViaApi :: YesodExample App ()
logoutViaApi = do
    request $ do
        setMethod "POST"
        setUrl ApiAuthLogoutR
        addTokenFromCookie
    statusIs 204

{- | Inserts a user with the given seeded role code and an Argon2id-hashed
password, optionally linked to one company and many site locations.
-}
createUserWithRole ::
    -- | Email (also used as the login identifier)
    Text ->
    -- | First name
    Text ->
    -- | Last name
    Text ->
    -- | Seeded role code (e.g. "agent")
    Text ->
    -- | Optional company id
    Maybe Int64 ->
    -- | (Site location id, is primary) links
    [(Int64, Bool)] ->
    YesodExample App UserId
createUserWithRole email givenName familyName seedRoleCode mCompanyId siteLinks = runDB $ do
    passHash <- hashPasswordText "RbacTestPass1!"
    mRole <- getBy (UniqueRoleCode seedRoleCode)
    roleKey <- case mRole of
        Just (Entity rid _) -> return rid
        Nothing -> error ("Missing seeded role: " ++ unpack seedRoleCode)
    now <- liftIO getCurrentTime
    uid <-
        insert
            User
                { userIdent = email
                , userEmail = email
                , userFirstName = givenName
                , userLastName = familyName
                , userJobTitle = Nothing
                , userPhone = Nothing
                , userMobile = Nothing
                , userAvatarUrl = Nothing
                , userPassword = Just passHash
                , userRoleId = roleKey
                , userCompanyId = toSqlKey <$> mCompanyId
                , userAddressId = Nothing
                , userIsActive = True
                , userCreatedAt = now
                , userUpdatedAt = now
                }
    forM_ siteLinks $ \(rawSiteId, isPrimary) ->
        void $ insertBy (UserSiteLocation uid (toSqlKey rawSiteId) isPrimary)
    return uid
