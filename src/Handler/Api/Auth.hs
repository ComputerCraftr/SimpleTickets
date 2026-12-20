{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Auth (
    postApiAuthSignupR,
    postApiAuthLoginR,
    postApiAuthLogoutR,
    getApiAuthMeR,
    postApiAuthImpersonateStopR,
) where

import Auth.Password (hashPasswordText, verifyPasswordText)
import Auth.RBAC
import Data.Aeson (withObject, (.:?))
import qualified Data.Text as T
import Database.Persist.Sql (fromSqlKey, toSqlKey)
import Import

data SignupReq = SignupReq
    { srFirstName :: Text
    , srLastName :: Text
    , srEmail :: Text
    , srPassword :: Text
    , srPhone :: Maybe Text
    , srJobTitle :: Maybe Text
    , srCompanyId :: Maybe Int64
    , srCompanyName :: Maybe Text
    , srSiteLocationId :: Maybe Int64
    }

instance FromJSON SignupReq where
    parseJSON = withObject "SignupReq" $ \o ->
        SignupReq
            <$> o
            .: "firstName"
            <*> o
            .: "lastName"
            <*> o
            .: "email"
            <*> o
            .: "password"
            <*> o
            .:? "phone"
            <*> o
            .:? "jobTitle"
            <*> o
            .:? "companyId"
            <*> o
            .:? "companyName"
            <*> o
            .:? "siteLocationId"

data LoginReq = LoginReq
    { lrEmail :: Text
    , lrPassword :: Text
    }

instance FromJSON LoginReq where
    parseJSON = withObject "LoginReq" $ \o ->
        LoginReq
            <$> o
            .: "email"
            <*> o
            .: "password"

postApiAuthSignupR :: Handler Value
postApiAuthSignupR = do
    req <- requireCheckJsonBody :: Handler SignupReq
    let firstClean = T.strip (srFirstName req)
        lastClean = T.strip (srLastName req)
        emailClean = T.toLower $ T.strip (srEmail req)
        passRaw = srPassword req

    let validationErrors =
            catMaybes
                [ if T.null firstClean then Just ("First name is required." :: Text) else Nothing
                , if T.null lastClean then Just "Last name is required." else Nothing
                , if not (isValidEmail emailClean) then Just "A valid email address is required." else Nothing
                , if T.length passRaw < 10 then Just "Password must be at least 10 characters long." else Nothing
                ]
    unless (null validationErrors)
        $ sendStatusJSON status400
        $ object ["errors" .= validationErrors]

    relationshipError <- runDB $ do
        site <- case srSiteLocationId req of
            Nothing -> return Nothing
            Just sid -> get (toSqlKey sid :: SiteLocationId)
        company <- case srCompanyId req of
            Nothing -> return Nothing
            Just cid -> get (toSqlKey cid :: CompanyId)
        let invalidSite = isJust (srSiteLocationId req) && maybe True (not . siteLocationIsActive) site
            invalidCompany = isJust (srCompanyId req) && isNothing company
            wrongCompany = case (site, srCompanyId req) of
                (Just loc, Just cid) -> siteLocationCompanyId loc /= toSqlKey cid
                _ -> False
            wrongName = case (srCompanyId req, nonEmptyTrim (srCompanyName req)) of
                (Just _, Just name) -> maybe True ((/= name) . companyName) company
                _ -> False
        namedMismatch <- case (site, nonEmptyTrim (srCompanyName req)) of
            (Just loc, Just name) -> do
                siteCompany <- get (siteLocationCompanyId loc)
                return $ maybe True ((/= name) . companyName) siteCompany
            _ -> return False
        return (invalidSite || invalidCompany || wrongCompany || wrongName || namedMismatch)
    when relationshipError
        $ sendStatusJSON status400
        $ object ["errors" .= (["Select an active site belonging to the selected company."] :: [Text])]

    now <- liftIO getCurrentTime
    passHash <- hashPasswordText passRaw

    createRes <- runDB $ do
        mExisting <- getBy (UniqueUserEmail emailClean)
        case mExisting of
            Just _ -> return $ Left ("An account with this email address already exists." :: Text)
            Nothing -> do
                mCustRole <- getBy (UniqueRoleCode "customer")
                case mCustRole of
                    Nothing -> return $ Left "Customer role is not configured."
                    Just (Entity custRoleId _) -> do
                        mSite <- case srSiteLocationId req of
                            Nothing -> return Nothing
                            Just sid -> do
                                let key = toSqlKey sid :: SiteLocationId
                                fmap (Entity key) <$> get key

                        resolvedCompanyId <- resolveSignupCompany req mSite now

                        uid <-
                            insert
                                User
                                    { userIdent = emailClean
                                    , userEmail = emailClean
                                    , userFirstName = firstClean
                                    , userLastName = lastClean
                                    , userJobTitle = nonEmptyTrim (srJobTitle req)
                                    , userPhone = nonEmptyTrim (srPhone req)
                                    , userMobile = Nothing
                                    , userAvatarUrl = Nothing
                                    , userPassword = Just passHash
                                    , userRoleId = custRoleId
                                    , userCompanyId = resolvedCompanyId
                                    , userAddressId = Nothing
                                    , userIsActive = True
                                    , userCreatedAt = now
                                    , userUpdatedAt = now
                                    }

                        forM_ mSite $ \(Entity sid _) ->
                            void $ insertBy (UserSiteLocation uid sid True)

                        return $ Right uid

    case createRes of
        Left errMsg ->
            let code = if "already exists" `T.isInfixOf` errMsg then status409 else status400
             in sendStatusJSON code $ object ["errors" .= ([errMsg] :: [Text])]
        Right uid -> do
            setSession sessionActorKey (tshow (fromSqlKey uid))
            deleteSession sessionImpersonateKey
            deleteSession sessionImpersonateLogKey
            ctx <- requireAuthContext
            sendStatusJSON status201 (authSessionJson ctx)

postApiAuthLoginR :: Handler Value
postApiAuthLoginR = do
    req <- requireCheckJsonBody :: Handler LoginReq
    let emailClean = T.toLower $ T.strip (lrEmail req)
        passRaw = lrPassword req

    mUserEnt <- runDB $ getBy (UniqueUserEmail emailClean)
    case mUserEnt of
        Just (Entity uid u)
            | userIsActive u
            , Just storedHash <- userPassword u
            , verifyPasswordText passRaw storedHash -> do
                setSession sessionActorKey (tshow (fromSqlKey uid))
                deleteSession sessionImpersonateKey
                deleteSession sessionImpersonateLogKey
                ctx <- requireAuthContext
                returnJson (authSessionJson ctx)
        _ ->
            sendStatusJSON status401
                $ object
                    ["errors" .= (["Invalid email or password."] :: [Text])]

postApiAuthLogoutR :: Handler Value
postApiAuthLogoutR = do
    mLogTxt <- lookupSession sessionImpersonateLogKey
    case mLogTxt >>= readMay of
        Just logRawId -> do
            now <- liftIO getCurrentTime
            runDB $ update (toSqlKey logRawId :: ImpersonationLogId) [ImpersonationLogEndedAt =. Just now]
        Nothing -> return ()
    deleteSession sessionActorKey
    deleteSession sessionImpersonateKey
    deleteSession sessionImpersonateLogKey
    sendStatusJSON status204 (object [])

getApiAuthMeR :: Handler Value
getApiAuthMeR = do
    mCtx <- maybeAuthContext
    case mCtx of
        Nothing -> returnJson $ object ["authenticated" .= False]
        Just ctx -> returnJson (authSessionJson ctx)

postApiAuthImpersonateStopR :: Handler Value
postApiAuthImpersonateStopR = do
    mActorTxt <- lookupSession sessionActorKey
    mImpTxt <- lookupSession sessionImpersonateKey
    when (isNothing mActorTxt)
        $ sendStatusJSON status401
        $ object ["errors" .= (["Authentication required."] :: [Text])]
    when (isNothing mImpTxt)
        $ sendStatusJSON status400
        $ object ["errors" .= (["No active impersonation session."] :: [Text])]

    mLogTxt <- lookupSession sessionImpersonateLogKey
    case mLogTxt >>= readMay of
        Just logRawId -> do
            now <- liftIO getCurrentTime
            runDB $ update (toSqlKey logRawId :: ImpersonationLogId) [ImpersonationLogEndedAt =. Just now]
        Nothing -> return ()

    deleteSession sessionImpersonateKey
    deleteSession sessionImpersonateLogKey

    ctx <- requireAuthContext
    returnJson (authSessionJson ctx)

resolveSignupCompany :: SignupReq -> Maybe (Entity SiteLocation) -> UTCTime -> DB (Maybe CompanyId)
resolveSignupCompany req mSite now =
    case srCompanyId req of
        Just cid -> do
            mComp <- get (toSqlKey cid :: CompanyId)
            return $ fmap (const (toSqlKey cid)) mComp
        Nothing -> case nonEmptyTrim (srCompanyName req) of
            Just cname -> do
                mExisting <- getBy (UniqueCompanyName cname)
                case mExisting of
                    Just (Entity cid _) -> return (Just cid)
                    Nothing ->
                        Just
                            <$> insert
                                Company
                                    { companyName = cname
                                    , companyEmail = Nothing
                                    , companyDetails = Nothing
                                    , companyIndustry = Nothing
                                    , companyWebsite = Nothing
                                    , companyKind = Just "Customer"
                                    , companyPrimaryAddressId = Nothing
                                    , companyCreatedAt = now
                                    , companyUpdatedAt = now
                                    }
            Nothing -> case mSite of
                Just (Entity _ site) -> return $ Just (siteLocationCompanyId site)
                Nothing -> fmap entityKey <$> getBy (UniqueCompanyName "SimpleTickets HQ")

isValidEmail :: Text -> Bool
isValidEmail e =
    case T.splitOn "@" e of
        [localPart, domainPart] ->
            not (T.null localPart)
                && not (T.null domainPart)
                && "."
                `T.isInfixOf` domainPart
                && not (T.any (== ' ') e)
        _ -> False

nonEmptyTrim :: Maybe Text -> Maybe Text
nonEmptyTrim Nothing = Nothing
nonEmptyTrim (Just t) =
    let s = T.strip t
     in if T.null s then Nothing else Just s
