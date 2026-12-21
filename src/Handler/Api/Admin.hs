{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE RecordWildCards #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Admin (
    getApiSiteLocationsR,
    getApiAdminSiteLocationsR,
    postApiAdminSiteLocationsR,
    patchApiAdminSiteLocationR,
    patchApiAdminCompanyR,
    getApiAdminUsersR,
    postApiAdminUsersR,
    patchApiAdminUserR,
    getApiAdminRolesR,
    patchApiAdminRolePermissionsR,
    postApiAdminImpersonateR,
    getApiAdminImpersonationLogsR,
    formatAddressSummary,
    addressEntityJson,
    siteLocationRichJson,
) where

import Auth.Password (hashPasswordText, passwordLengthError)
import qualified Auth.Permissions as Perm
import Auth.RBAC
import Data.Aeson (withObject, (.!=), (.:!), (.:?))
import qualified Data.Aeson.KeyMap as KeyMap
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import qualified Data.Text as T
import qualified Database.Defaults as Defaults
import Database.Persist.Sql (fromSqlKey, rawExecute, rawSql, toSqlKey)
import Handler.Api.Choices
import Import

data AddressInput = AddressInput
    { aiLine1 :: Text
    , aiLine2 :: Maybe Text
    , aiCity :: Text
    , aiState :: Maybe Text
    , aiPostalCode :: Maybe Text
    , aiCountry :: Maybe Text
    , aiTimezone :: Maybe Text
    }

instance FromJSON AddressInput where
    parseJSON = withObject "AddressInput" $ \o ->
        AddressInput
            <$> o
            .: "line1"
            <*> o
            .:? "line2"
            <*> o
            .: "city"
            <*> o
            .:? "state"
            <*> o
            .:? "postalCode"
            <*> o
            .:? "country"
            <*> o
            .:? "timezone"

data CreateSiteReq = CreateSiteReq
    { csrCompanyId :: Int64
    , csrCode :: Text
    , csrName :: Text
    , csrIsPrimaryOffice :: Bool
    , csrAddress :: Maybe AddressInput
    }

instance FromJSON CreateSiteReq where
    parseJSON = withObject "CreateSiteReq" $ \o ->
        CreateSiteReq
            <$> o
            .: "companyId"
            <*> o
            .: "code"
            <*> o
            .: "name"
            <*> o
            .:? "isPrimaryOffice"
            .!= False
            <*> o
            .:? "address"

data UpdateSiteReq = UpdateSiteReq
    { usrCompanyId :: Maybe Int64
    , usrCode :: Maybe Text
    , usrName :: Maybe Text
    , usrIsPrimaryOffice :: Maybe Bool
    , usrIsActive :: Maybe Bool
    , usrAddress :: Maybe AddressInput
    }

instance FromJSON UpdateSiteReq where
    parseJSON = withObject "UpdateSiteReq" $ \o ->
        UpdateSiteReq
            <$> o
            .:? "companyId"
            <*> o
            .:? "code"
            <*> o
            .:? "name"
            <*> o
            .:? "isPrimaryOffice"
            <*> o
            .:? "isActive"
            <*> o
            .:? "address"

data UpdateCompanyReq = UpdateCompanyReq
    { ucrName :: Maybe Text
    , ucrEmail :: Maybe Text
    , ucrDetails :: Maybe Text
    , ucrIndustry :: Maybe Text
    , ucrWebsite :: Maybe Text
    , ucrKind :: Maybe Text
    , ucrPrimaryAddress :: Maybe AddressInput
    }

instance FromJSON UpdateCompanyReq where
    parseJSON = withObject "UpdateCompanyReq" $ \o ->
        UpdateCompanyReq
            <$> o
            .:? "name"
            <*> o
            .:? "email"
            <*> o
            .:? "details"
            <*> o
            .:? "industry"
            <*> o
            .:? "website"
            <*> o
            .:? "kind"
            <*> o
            .:? "primaryAddress"

data CreateUserReq = CreateUserReq
    { curFirstName :: Text
    , curLastName :: Text
    , curEmail :: Text
    , curPassword :: Text
    , curJobTitle :: Maybe Text
    , curPhone :: Maybe Text
    , curRoleIds :: [Int64]
    , curCompanyId :: Maybe Int64
    , curSiteLocationIds :: [Int64]
    , curPrimarySiteLocationId :: Maybe Int64
    }

instance FromJSON CreateUserReq where
    parseJSON = withObject "CreateUserReq" $ \o ->
        CreateUserReq
            <$> o
            .: "firstName"
            <*> o
            .: "lastName"
            <*> o
            .: "email"
            <*> o
            .: "password"
            <*> o
            .:? "jobTitle"
            <*> o
            .:? "phone"
            <*> (if KeyMap.member "roleIds" o then o .: "roleIds" else (: []) <$> o .: "roleId")
            <*> o
            .:? "companyId"
            <*> o
            .:? "siteLocationIds"
            .!= []
            <*> o
            .:? "primarySiteLocationId"

data UpdateUserReq = UpdateUserReq
    { uurFirstName :: Maybe Text
    , uurLastName :: Maybe Text
    , uurEmail :: Maybe Text
    , uurPassword :: Maybe Text
    , uurJobTitle :: Maybe Text
    , uurPhone :: Maybe Text
    , uurRoleIds :: Maybe [Int64]
    , uurCompanyId :: Maybe (Maybe Int64)
    , uurIsActive :: Maybe Bool
    , uurSiteLocationIds :: Maybe [Int64]
    , uurPrimarySiteLocationId :: Maybe Int64
    }

instance FromJSON UpdateUserReq where
    parseJSON = withObject "UpdateUserReq" $ \o ->
        UpdateUserReq
            <$> o
            .:? "firstName"
            <*> o
            .:? "lastName"
            <*> o
            .:? "email"
            <*> o
            .:? "password"
            <*> o
            .:? "jobTitle"
            <*> o
            .:? "phone"
            <*> (if KeyMap.member "roleIds" o then Just <$> o .: "roleIds" else fmap (: []) <$> o .:? "roleId")
            <*> o
            .:! "companyId"
            <*> o
            .:? "isActive"
            <*> o
            .:? "siteLocationIds"
            <*> o
            .:? "primarySiteLocationId"

data UpdateRolePermsReq = UpdateRolePermsReq
    { urpPermissionCodes :: [Text]
    , urpScope :: Maybe Text
    }

instance FromJSON UpdateRolePermsReq where
    parseJSON = withObject "UpdateRolePermsReq" $ \o ->
        UpdateRolePermsReq <$> o .: "permissionCodes" <*> o .:? "scope"

data StartImpersonationReq = StartImpersonationReq
    { sirTargetUserId :: Int64
    , sirReason :: Maybe Text
    }

instance FromJSON StartImpersonationReq where
    parseJSON = withObject "StartImpersonationReq" $ \o ->
        StartImpersonationReq
            <$> o
            .: "targetUserId"
            <*> o
            .:? "reason"

-- | Public endpoint returning active site locations joined with company and address.
getApiSiteLocationsR :: Handler Value
getApiSiteLocationsR = do
    items <- runDB $ loadSiteLocations True
    returnJson $ object ["items" .= items]

getApiAdminSiteLocationsR :: Handler Value
getApiAdminSiteLocationsR = do
    void $ requirePermission Perm.manageSites
    items <- runDB $ loadSiteLocations False
    returnJson $ object ["items" .= items]

postApiAdminSiteLocationsR :: Handler Value
postApiAdminSiteLocationsR = do
    void $ requirePermission Perm.manageSites
    req <- requireCheckJsonBody :: Handler CreateSiteReq
    let codeClean = T.toUpper $ T.strip (csrCode req)
        nameClean = T.strip (csrName req)
    when (T.null codeClean || T.null nameClean)
        $ sendStatusJSON status400
        $ object
            ["errors" .= (["Site code and name are required."] :: [Text])]

    now <- liftIO getCurrentTime
    res <- runDB $ do
        mDup <- getBy (UniqueSiteLocationCode codeClean)
        case mDup of
            Just _ -> return $ Left (status409, "Site location code already exists." :: Text)
            Nothing -> do
                let compKey = toSqlKey (csrCompanyId req) :: CompanyId
                mComp <- lockedCompany compKey
                case mComp of
                    Nothing -> return $ Left (status400, "Referenced company does not exist.")
                    Just _ -> do
                        mAddrId <- mapM (\ai -> insertAddress ai now) (csrAddress req)
                        sid <-
                            insert
                                SiteLocation
                                    { siteLocationCompanyId = compKey
                                    , siteLocationAddressId = mAddrId
                                    , siteLocationCode = codeClean
                                    , siteLocationName = nameClean
                                    , siteLocationIsPrimaryOffice = csrIsPrimaryOffice req
                                    , siteLocationIsActive = True
                                    , siteLocationCreatedAt = now
                                    , siteLocationUpdatedAt = now
                                    }
                        mLoaded <- loadSingleSiteLocation sid
                        return $ Right mLoaded

    case res of
        Left (st, errMsg) -> sendStatusJSON st $ object ["errors" .= ([errMsg] :: [Text])]
        Right (Just v) -> sendStatusJSON status201 $ object ["data" .= v]
        Right Nothing -> sendStatusJSON status404 $ object ["errors" .= (["Site not found."] :: [Text])]

patchApiAdminSiteLocationR :: SiteLocationId -> Handler Value
patchApiAdminSiteLocationR sid = do
    void $ requirePermission Perm.manageSites
    req <- requireCheckJsonBody :: Handler UpdateSiteReq
    now <- liftIO getCurrentTime

    res <- runDB $ do
        rawExecute "LOCK TABLE site_location IN SHARE ROW EXCLUSIVE MODE" []
        forM_ (usrCompanyId req) $ \cid -> do
            company <- lockedCompany (toSqlKey cid)
            when (isNothing company) $ lift $ invalidArgs ["Select an existing company"]
        mSite <-
            fmap entityVal
                . headMay
                <$> ( rawSql "select ?? from site_location where id=? for update" [toPersistValue sid] ::
                        DB [Entity SiteLocation]
                    )
        assigned <- exists [AssetSite ==. sid]
        moving <- exists [AssetTransferDestination ==. sid]
        historical <- exists [AssetEventSite ==. sid]
        when
            ( (assigned || moving || historical)
                && maybe
                    False
                    (\cid -> maybe False ((/= toSqlKey cid) . siteLocationCompanyId) mSite)
                    (usrCompanyId req)
            )
            $ lift
            $ invalidArgs ["A site with asset history cannot change companies"]
        when ((assigned || moving) && usrIsActive req == Just False)
            $ lift
            $ invalidArgs ["Transfer assets before closing this site"]
        case mSite of
            Nothing -> return $ Left (status404, "Site location not found." :: Text)
            Just existing -> do
                mAddrUpdate <- case usrAddress req of
                    Nothing -> return Nothing
                    Just ai -> case siteLocationAddressId existing of
                        Just aid -> do
                            updateAddress aid ai now
                            return Nothing
                        Nothing -> do
                            aid <- insertAddress ai now
                            return (Just (SiteLocationAddressId =. Just aid))

                let updates =
                        catMaybes
                            [ (\cid -> SiteLocationCompanyId =. toSqlKey cid) <$> usrCompanyId req
                            , (\c -> SiteLocationCode =. T.toUpper c) <$> nonEmptyTrim (usrCode req)
                            , (SiteLocationName =.) <$> nonEmptyTrim (usrName req)
                            , (SiteLocationIsPrimaryOffice =.) <$> usrIsPrimaryOffice req
                            , (SiteLocationIsActive =.) <$> usrIsActive req
                            , mAddrUpdate
                            ]
                update sid (updates ++ [SiteLocationUpdatedAt =. now])
                mLoaded <- loadSingleSiteLocation sid
                return $ Right mLoaded

    case res of
        Left (st, errMsg) -> sendStatusJSON st $ object ["errors" .= ([errMsg] :: [Text])]
        Right (Just v) -> returnJson $ object ["data" .= v]
        Right Nothing -> sendStatusJSON status404 $ object ["errors" .= (["Site not found."] :: [Text])]

patchApiAdminCompanyR :: CompanyId -> Handler Value
patchApiAdminCompanyR cid = do
    void $ requirePermission Perm.manageSites
    req <- requireCheckJsonBody :: Handler UpdateCompanyReq
    now <- liftIO getCurrentTime

    mResult <- runDB $ do
        mExisting <- get cid
        case mExisting of
            Nothing -> return Nothing
            Just existing -> do
                mAddrUpdate <- case ucrPrimaryAddress req of
                    Nothing -> return Nothing
                    Just ai -> case companyPrimaryAddressId existing of
                        Just aid -> do
                            updateAddress aid ai now
                            return Nothing
                        Nothing -> do
                            aid <- insertAddress ai now
                            return (Just (CompanyPrimaryAddressId =. Just aid))

                let updates =
                        catMaybes
                            [ (CompanyName =.) <$> nonEmptyTrim (ucrName req)
                            , (\v -> CompanyEmail =. nonEmptyTrim (Just v)) <$> ucrEmail req
                            , (\v -> CompanyDetails =. nonEmptyTrim (Just v)) <$> ucrDetails req
                            , (\v -> CompanyIndustry =. nonEmptyTrim (Just v)) <$> ucrIndustry req
                            , (\v -> CompanyWebsite =. nonEmptyTrim (Just v)) <$> ucrWebsite req
                            , (\v -> CompanyKind =. nonEmptyTrim (Just v)) <$> ucrKind req
                            , mAddrUpdate
                            ]
                update cid (updates ++ [CompanyUpdatedAt =. now])
                mUpdated <- get cid
                forM mUpdated $ \comp -> do
                    mAddr <- case companyPrimaryAddressId comp of
                        Nothing -> return Nothing
                        Just aid -> fmap (Entity aid) <$> get aid
                    return $ companyRichJson (Entity cid comp) mAddr

    case mResult of
        Nothing -> sendStatusJSON status404 $ object ["errors" .= (["Company not found."] :: [Text])]
        Just v -> returnJson $ object ["data" .= v]

getApiAdminUsersR :: Handler Value
getApiAdminUsersR = do
    void $ requirePermission Perm.manageAccounts
    items <- runDB loadAllUsersRich
    returnJson $ object ["items" .= items]

postApiAdminUsersR :: Handler Value
postApiAdminUsersR = do
    ctx <- requirePermission Perm.manageAccounts
    req <- requireCheckJsonBody :: Handler CreateUserReq
    let firstClean = T.strip (curFirstName req)
        lastClean = T.strip (curLastName req)
        emailClean = T.toLower $ T.strip (curEmail req)
        passRaw = curPassword req

    let errs =
            catMaybes
                [ if T.null firstClean then Just ("First name is required." :: Text) else Nothing
                , if T.null lastClean then Just "Last name is required." else Nothing
                , if not ("@" `T.isInfixOf` emailClean) then Just "Valid email is required." else Nothing
                , passwordLengthError passRaw
                ]
    unless (null errs)
        $ sendStatusJSON status400
        $ object ["errors" .= errs]

    now <- liftIO getCurrentTime
    passHash <- hashPasswordText passRaw

    res <- runDB $ do
        valid <-
            validateUserReferences (curCompanyId req) (curSiteLocationIds req) (curPrimarySiteLocationId req)
        unless valid
            $ lift
            $ invalidArgs ["Select an existing company and active sites, with a primary site in the selection."]
        mDup <- getBy (UniqueUserEmail emailClean)
        case mDup of
            Just _ -> return $ Left (status409, "An account with that email already exists." :: Text)
            Nothing -> do
                mRole <- grantable ctx (curRoleIds req)
                case mRole of
                    Nothing -> return $ Left (status400, "Select roles you can grant.")
                    Just _ -> do
                        uid <-
                            insertAccount
                                (map toSqlKey (ordNub (curRoleIds req)))
                                User
                                    { userIdent = emailClean
                                    , userEmail = emailClean
                                    , userFirstName = firstClean
                                    , userLastName = lastClean
                                    , userJobTitle = nonEmptyTrim (curJobTitle req)
                                    , userPhone = nonEmptyTrim (curPhone req)
                                    , userMobile = Nothing
                                    , userAvatarUrl = Nothing
                                    , userPassword = Just passHash
                                    , userCompanyId = toSqlKey <$> curCompanyId req
                                    , userAddressId = Nothing
                                    , userIsActive = True
                                    , userCreatedAt = now
                                    , userUpdatedAt = now
                                    }
                        replaceUserSites uid (curSiteLocationIds req) (curPrimarySiteLocationId req)
                        mRich <- loadSingleUserRich uid
                        return $ Right mRich

    case res of
        Left (st, errMsg) -> sendStatusJSON st $ object ["errors" .= ([errMsg] :: [Text])]
        Right (Just v) -> sendStatusJSON status201 $ object ["data" .= v]
        Right Nothing -> sendStatusJSON status404 $ object ["errors" .= (["User not found."] :: [Text])]

patchApiAdminUserR :: UserId -> Handler Value
patchApiAdminUserR targetUid = do
    ctx <- requirePermission Perm.manageAccounts
    req <- requireCheckJsonBody :: Handler UpdateUserReq
    now <- liftIO getCurrentTime

    when (entityKey (acActor ctx) == targetUid && uurIsActive req == Just False)
        $ sendStatusJSON status400
        $ object
            ["errors" .= (["You cannot deactivate your own account."] :: [Text])]

    mPassHash <- case nonEmptyTrim (uurPassword req) of
        Nothing -> return Nothing
        Just p -> do
            forM_ (passwordLengthError p) $ \message ->
                sendStatusJSON status400
                    $ object
                        ["errors" .= [message]]
            Just <$> hashPasswordText p

    res <- runDB $ do
        rawExecute "LOCK TABLE membership IN SHARE ROW EXCLUSIVE MODE" []
        rawExecute "LOCK TABLE \"user\" IN SHARE ROW EXCLUSIVE MODE" []
        mExisting <-
            fmap entityVal
                . headMay
                <$> ( rawSql "select ?? from \"user\" where id=? for update" [toPersistValue targetUid] ::
                        DB [Entity User]
                    )
        siteLinks <- selectList [UserSiteLocationUserId ==. targetUid] []
        let company = case uurCompanyId req of
                Just requested -> requested
                Nothing -> fromSqlKey <$> (mExisting >>= userCompanyId)
            sites =
                fromMaybe
                    (map (fromSqlKey . userSiteLocationSiteLocationId . entityVal) siteLinks)
                    (uurSiteLocationIds req)
        roleExists <- case uurRoleIds req of
            Nothing -> return True
            Just ids -> isJust <$> grantable ctx ids
        ok <- validateUserReferences company sites (uurPrimarySiteLocationId req)
        unless (roleExists && ok)
            $ lift
            $ invalidArgs
                ["Select existing roles, a valid company and active sites with a primary site in the selection."]
        forM_ (uurCompanyId req) $ \cid -> when ((mExisting >>= userCompanyId) /= fmap toSqlKey cid) $ do
            assigned <- exists [AssetHolder ==. Just targetUid]
            moving <- exists [AssetTransferHolder ==. Just targetUid]
            when (assigned || moving) $ lift $ invalidArgs ["Clear asset assignments before changing company"]
        case mExisting of
            Nothing -> return $ Left (status404, "User not found." :: Text)
            Just existing -> do
                -- Prevent demoting or deactivating the last active admin
                mAdminRole <- getBy (UniqueRoleCode Defaults.adminRoleCode)
                current <- map entityKey <$> loadRoles targetUid
                let isCurrentlyAdmin = maybe False ((`elem` current) . entityKey) mAdminRole
                    willStayAdmin = case uurRoleIds req of
                        Nothing -> isCurrentlyAdmin
                        Just ids -> maybe False ((`elem` ids) . fromSqlKey . entityKey) mAdminRole
                    willStayActive = fromMaybe (userIsActive existing) (uurIsActive req)
                if isCurrentlyAdmin && userIsActive existing && (not willStayAdmin || not willStayActive)
                    then do
                        activeAdmins <- case mAdminRole of
                            Nothing -> return 0
                            Just (Entity adminRid _) -> do
                                links <- selectList [MembershipRoleId ==. adminRid] []
                                count [UserId <-. map (membershipUserId . entityVal) links, UserIsActive ==. True]
                        if activeAdmins <= 1
                            then return $ Left (status400, "Cannot demote or deactivate the last active admin.")
                            else applyUserUpdate targetUid req mPassHash now
                    else applyUserUpdate targetUid req mPassHash now

    case res of
        Left (st, errMsg) -> sendStatusJSON st $ object ["errors" .= ([errMsg] :: [Text])]
        Right (Just v) -> returnJson $ object ["data" .= v]
        Right Nothing -> sendStatusJSON status404 $ object ["errors" .= (["User not found."] :: [Text])]

applyUserUpdate ::
    UserId -> UpdateUserReq -> Maybe Text -> UTCTime -> DB (Either (Status, Text) (Maybe Value))
applyUserUpdate targetUid req mPassHash now = do
    let mNewEmail = fmap T.toLower (nonEmptyTrim (uurEmail req))
    emailConflict <- case mNewEmail of
        Nothing -> return False
        Just em -> do
            mOther <- getBy (UniqueUserEmail em)
            return $ case mOther of
                Just (Entity otherId _) -> otherId /= targetUid
                Nothing -> False
    if emailConflict
        then return $ Left (status409, "Another account already uses that email address.")
        else do
            let updates =
                    catMaybes
                        [ (UserFirstName =.) <$> nonEmptyTrim (uurFirstName req)
                        , (UserLastName =.) <$> nonEmptyTrim (uurLastName req)
                        , (UserEmail =.) <$> mNewEmail
                        , (UserIdent =.) <$> mNewEmail
                        , (\h -> UserPassword =. Just h) <$> mPassHash
                        , (\v -> UserJobTitle =. nonEmptyTrim (Just v)) <$> uurJobTitle req
                        , (\v -> UserPhone =. nonEmptyTrim (Just v)) <$> uurPhone req
                        , (\mCid -> UserCompanyId =. (toSqlKey <$> mCid)) <$> uurCompanyId req
                        , (UserIsActive =.) <$> uurIsActive req
                        ]
            forM_ (uurRoleIds req) $ \ids -> do
                deleteWhere [MembershipUserId ==. targetUid]
                insertMany_ [Membership targetUid (toSqlKey rid) | rid <- ordNub ids]
            update targetUid (updates ++ [UserUpdatedAt =. now])
            case (uurSiteLocationIds req, uurPrimarySiteLocationId req) of
                (Just siteIds, primary) -> replaceUserSites targetUid siteIds primary
                (Nothing, Just primary) -> do
                    links <- selectList [UserSiteLocationUserId ==. targetUid] []
                    let siteIds = map (fromSqlKey . userSiteLocationSiteLocationId . entityVal) links
                    replaceUserSites targetUid siteIds (Just primary)
                _ -> return ()
            Right <$> loadSingleUserRich targetUid

getApiAdminRolesR :: Handler Value
getApiAdminRolesR = do
    void $ requirePermission Perm.manageAccounts
    (rolesVal, permsVal) <- runDB $ do
        scopes <- selectList [] []
        let scopeMap = Map.fromList [(inventoryScopeRoleId v, inventoryScopeScope v) | Entity _ v <- scopes]
        roleEnts <- selectList [] [Asc RoleId]
        permEnts <- selectList [] [Asc PermissionId]
        rpEnts <- selectList [] []
        let permMap = Map.fromList [(entityKey p, permissionCode (entityVal p)) | p <- permEnts]
            rolePermMap =
                Map.fromListWith
                    (++)
                    [ (rolePermissionRoleId rp, maybeToList (Map.lookup (rolePermissionPermissionId rp) permMap))
                    | Entity _ rp <- rpEnts
                    ]
            rJson =
                [ object
                    [ "id" .= fromSqlKey rid
                    , "code" .= roleCode r
                    , "name" .= roleName r
                    , "description" .= roleDescription r
                    , "scope" .= Map.lookup rid scopeMap
                    , "isSystem" .= roleIsSystem r
                    , "permissionCodes" .= ordNub (fromMaybe [] (Map.lookup rid rolePermMap))
                    ]
                | Entity rid r <- roleEnts
                ]
            pJson =
                [ object
                    [ "id" .= fromSqlKey pid
                    , "code" .= permissionCode p
                    , "name" .= permissionName p
                    , "description" .= permissionDescription p
                    ]
                | Entity pid p <- permEnts
                ]
        return (rJson, pJson)
    returnJson
        $ object
            [ "roles" .= rolesVal
            , "permissions" .= permsVal
            ]

patchApiAdminRolePermissionsR :: RoleId -> Handler Value
patchApiAdminRolePermissionsR rid = do
    ctx <- requirePermission Perm.manageAccounts
    req <- requireCheckJsonBody :: Handler UpdateRolePermsReq
    unless
        ( all (`elem` ["personal", "sites", "company", "all"]) (urpScope req)
            && any ((== Defaults.adminRoleCode) . roleCode . entityVal) (acRole ctx)
            && not (acImpersonating ctx)
        )
        $ permissionDenied "Invalid permission or scope"

    res <- runDB $ do
        mRole <- get rid
        case mRole of
            Nothing -> return $ Left (status404, "Role not found." :: Text)
            Just r ->
                if roleCode r == Defaults.adminRoleCode && notElem Perm.manageAccounts (urpPermissionCodes req)
                    then return $ Left (status400, "Admin role must retain " <> Perm.manageAccounts <> " permission.")
                    else do
                        permEnts <- selectList [PermissionCode <-. urpPermissionCodes req] []
                        when (length permEnts /= length (ordNub (urpPermissionCodes req)))
                            $ lift
                            $ invalidArgs ["Select existing permissions"]
                        forM_ (urpScope req) $ \scope -> void $ upsert (InventoryScope rid scope) [InventoryScopeScope =. scope]
                        deleteWhere [RolePermissionRoleId ==. rid]
                        forM_ permEnts $ \(Entity pid _) ->
                            void $ insertBy (RolePermission rid pid)
                        let assigned = map (permissionCode . entityVal) permEnts
                        return
                            $ Right
                            $ object
                                [ "id" .= fromSqlKey rid
                                , "code" .= roleCode r
                                , "name" .= roleName r
                                , "permissionCodes" .= assigned
                                ]

    case res of
        Left (st, errMsg) -> sendStatusJSON st $ object ["errors" .= ([errMsg] :: [Text])]
        Right val -> returnJson $ object ["data" .= val]

postApiAdminImpersonateR :: Handler Value
postApiAdminImpersonateR = do
    ctx <- requireActorPermission Perm.impersonateAccounts
    req <- requireCheckJsonBody :: Handler StartImpersonationReq
    let actorUid = entityKey (acActor ctx)
        targetUid = toSqlKey (sirTargetUserId req) :: UserId

    when (actorUid == targetUid)
        $ sendStatusJSON status400
        $ object
            ["errors" .= (["You cannot impersonate your own account."] :: [Text])]

    mTarget <- runDB $ get targetUid
    case mTarget of
        Nothing ->
            sendStatusJSON status404
                $ object
                    ["errors" .= (["Target user not found."] :: [Text])]
        Just targetUser -> do
            unless (userIsActive targetUser)
                $ sendStatusJSON status400
                $ object
                    ["errors" .= (["Cannot impersonate an inactive user account."] :: [Text])]

            targetPermissions <-
                runDB $ loadRoles targetUid >>= fmap Set.unions . mapM (loadRolePermissionCodes . entityKey)
            unless (targetPermissions `Set.isSubsetOf` acActorPermissions ctx)
                $ sendStatusJSON status403
                $ object ["errors" .= (["Cannot impersonate an account with permissions you do not have."] :: [Text])]

            now <- liftIO getCurrentTime
            logId <-
                runDB
                    $ insert
                        ImpersonationLog
                            { impersonationLogActorUserId = actorUid
                            , impersonationLogTargetUserId = targetUid
                            , impersonationLogReason = nonEmptyTrim (sirReason req)
                            , impersonationLogStartedAt = now
                            , impersonationLogEndedAt = Nothing
                            }

            setSession sessionImpersonateKey (tshow (fromSqlKey targetUid))
            setSession sessionImpersonateLogKey (tshow (fromSqlKey logId))

            newCtx <- requireAuthContext
            returnJson (authSessionJson newCtx)

impersonationLogLimit :: Int
impersonationLogLimit = 100

getApiAdminImpersonationLogsR :: Handler Value
getApiAdminImpersonationLogsR = do
    void $ requireAnyPermission [Perm.impersonateAccounts, Perm.manageAccounts]
    items <- runDB $ do
        logs <- selectList [] [Desc ImpersonationLogStartedAt, LimitTo impersonationLogLimit]
        let uids =
                ordNub
                    $ concatMap (\(Entity _ l) -> [impersonationLogActorUserId l, impersonationLogTargetUserId l]) logs
        userEnts <- if null uids then return [] else selectList [UserId <-. uids] []
        let uMap = Map.fromList [(entityKey e, entityVal e) | e <- userEnts]
        return
            [ object
                [ "id" .= fromSqlKey lid
                , "actorId" .= fromSqlKey (impersonationLogActorUserId l)
                , "actorName" .= fmap formatFullName (Map.lookup (impersonationLogActorUserId l) uMap)
                , "actorEmail" .= fmap userEmail (Map.lookup (impersonationLogActorUserId l) uMap)
                , "targetId" .= fromSqlKey (impersonationLogTargetUserId l)
                , "targetName" .= fmap formatFullName (Map.lookup (impersonationLogTargetUserId l) uMap)
                , "targetEmail" .= fmap userEmail (Map.lookup (impersonationLogTargetUserId l) uMap)
                , "reason" .= impersonationLogReason l
                , "startedAt" .= impersonationLogStartedAt l
                , "endedAt" .= impersonationLogEndedAt l
                ]
            | Entity lid l <- logs
            ]
    returnJson $ object ["items" .= items]

-- Helpers

insertAddress :: AddressInput -> UTCTime -> DB AddressId
insertAddress AddressInput{..} now =
    insert
        Address
            { addressLine1 = T.strip aiLine1
            , addressLine2 = nonEmptyTrim aiLine2
            , addressCity = T.strip aiCity
            , addressState = nonEmptyTrim aiState
            , addressPostalCode = nonEmptyTrim aiPostalCode
            , addressCountry = fromMaybe "US" (nonEmptyTrim aiCountry)
            , addressTimezone = fromMaybe "UTC" (nonEmptyTrim aiTimezone)
            , addressCreatedAt = now
            , addressUpdatedAt = now
            }

updateAddress :: AddressId -> AddressInput -> UTCTime -> DB ()
updateAddress aid AddressInput{..} now =
    update
        aid
        [ AddressLine1 =. T.strip aiLine1
        , AddressLine2 =. nonEmptyTrim aiLine2
        , AddressCity =. T.strip aiCity
        , AddressState =. nonEmptyTrim aiState
        , AddressPostalCode =. nonEmptyTrim aiPostalCode
        , AddressCountry =. fromMaybe "US" (nonEmptyTrim aiCountry)
        , AddressTimezone =. fromMaybe "UTC" (nonEmptyTrim aiTimezone)
        , AddressUpdatedAt =. now
        ]

validateUserReferences :: Maybe Int64 -> [Int64] -> Maybe Int64 -> DB Bool
validateUserReferences mCompany sites primary = do
    companyValid <- case mCompany of
        Nothing -> return True
        Just cid -> isJust <$> lockedCompany (toSqlKey cid)
    siteRecords <- mapM (lockedSite . toSqlKey) (sort $ ordNub sites)
    let sitesValid = all (maybe False siteLocationIsActive) siteRecords
        primaryValid = maybe True (`elem` sites) primary
    return $ companyValid && sitesValid && primaryValid

replaceUserSites :: UserId -> [Int64] -> Maybe Int64 -> DB ()
replaceUserSites uid rawIds mPrimary = do
    deleteWhere [UserSiteLocationUserId ==. uid]
    let uniqueIds = ordNub rawIds
        resolvedPrimary = case mPrimary of
            Just p | p `elem` uniqueIds -> Just p
            _ -> headMay uniqueIds
    forM_ uniqueIds $ \sid -> do
        let key = toSqlKey sid :: SiteLocationId
        insert_ (UserSiteLocation uid key (resolvedPrimary == Just sid))

loadSiteLocations :: Bool -> DB [Value]
loadSiteLocations onlyActive = do
    let flt = [SiteLocationIsActive ==. True | onlyActive]
    sites <- selectList flt [Asc SiteLocationName, Asc SiteLocationId]
    compMap <- entityMap <$> selectList [] []
    addrMap <- entityMap <$> selectList [] []
    return $ map (\s -> siteLocationRichJson s compMap addrMap) sites

loadSingleSiteLocation :: SiteLocationId -> DB (Maybe Value)
loadSingleSiteLocation sid = do
    mSite <- get sid
    case mSite of
        Nothing -> return Nothing
        Just s -> do
            compMap <-
                maybe Map.empty (Map.singleton (siteLocationCompanyId s)) <$> get (siteLocationCompanyId s)
            addrMap <- case siteLocationAddressId s of
                Nothing -> return Map.empty
                Just aid -> maybe Map.empty (Map.singleton aid) <$> get aid
            return $ Just $ siteLocationRichJson (Entity sid s) compMap addrMap

loadAllUsersRich :: DB [Value]
loadAllUsersRich = do
    users <- selectList [] [Asc UserLastName, Asc UserFirstName, Asc UserId]
    members <- membershipMap
    roleMap <- entityMap <$> selectList [] []
    compMap <- entityMap <$> selectList [] []
    siteMap <- entityMap <$> selectList [] []
    links <- selectList [] [Desc UserSiteLocationIsPrimary, Asc UserSiteLocationId]
    let linkMap =
            Map.fromListWith
                (++)
                [ (userSiteLocationUserId l, [l])
                | Entity _ l <- links
                ]
    return $ map (\u -> userRichJson members u roleMap compMap siteMap linkMap) users

loadSingleUserRich :: UserId -> DB (Maybe Value)
loadSingleUserRich uid = do
    mUser <- get uid
    case mUser of
        Nothing -> return Nothing
        Just u -> do
            members <- membershipMap
            roleMap <- entityMap <$> selectList [] []
            compMap <- entityMap <$> selectList [] []
            siteMap <- entityMap <$> selectList [] []
            links <-
                selectList [UserSiteLocationUserId ==. uid] [Desc UserSiteLocationIsPrimary, Asc UserSiteLocationId]
            let linkMap = Map.singleton uid (map entityVal links)
            return $ Just $ userRichJson members (Entity uid u) roleMap compMap siteMap linkMap

userRichJson ::
    Map UserId [RoleId] ->
    Entity User ->
    Map RoleId Role ->
    Map CompanyId Company ->
    Map SiteLocationId SiteLocation ->
    Map UserId [UserSiteLocation] ->
    Value
userRichJson members (Entity uid u) roleMap compMap siteMap linkMap =
    let ids = Map.findWithDefault [] uid members
        mRole = headMay ids >>= (\rid -> Map.lookup rid roleMap)
        mComp = userCompanyId u >>= (`Map.lookup` compMap)
        uLinks = fromMaybe [] (Map.lookup uid linkMap)
        sitesJson =
            mapMaybe
                ( \lnk ->
                    fmap
                        ( \s ->
                            object
                                [ "id" .= fromSqlKey (userSiteLocationSiteLocationId lnk)
                                , "code" .= siteLocationCode s
                                , "name" .= siteLocationName s
                                , "isPrimary" .= userSiteLocationIsPrimary lnk
                                ]
                        )
                        (Map.lookup (userSiteLocationSiteLocationId lnk) siteMap)
                )
                uLinks
     in object
            [ "id" .= fromSqlKey uid
            , "email" .= userEmail u
            , "firstName" .= userFirstName u
            , "lastName" .= userLastName u
            , "name" .= formatFullName u
            , "jobTitle" .= userJobTitle u
            , "phone" .= userPhone u
            , "roleId" .= headMay ids
            , "roleIds" .= ids
            , "roleCode" .= fmap roleCode mRole
            , "roleName" .= fmap roleName mRole
            , "companyId" .= (fromSqlKey <$> userCompanyId u)
            , "companyName" .= fmap companyName mComp
            , "isActive" .= userIsActive u
            , "siteLocations" .= sitesJson
            , "createdAt" .= userCreatedAt u
            ]

siteLocationRichJson ::
    Entity SiteLocation ->
    Map CompanyId Company ->
    Map AddressId Address ->
    Value
siteLocationRichJson (Entity sid s) compMap addrMap =
    let mComp = Map.lookup (siteLocationCompanyId s) compMap
        mAddr = siteLocationAddressId s >>= (\aid -> fmap (Entity aid) (Map.lookup aid addrMap))
     in object
            [ "id" .= fromSqlKey sid
            , "companyId" .= fromSqlKey (siteLocationCompanyId s)
            , "companyName" .= fmap companyName mComp
            , "code" .= siteLocationCode s
            , "name" .= siteLocationName s
            , "isPrimaryOffice" .= siteLocationIsPrimaryOffice s
            , "isActive" .= siteLocationIsActive s
            , "address" .= fmap addressEntityJson mAddr
            , "addressSummary" .= fmap (formatAddressSummary . entityVal) mAddr
            ]

companyRichJson :: Entity Company -> Maybe (Entity Address) -> Value
companyRichJson (Entity cid c) mAddr =
    object
        [ "id" .= fromSqlKey cid
        , "name" .= companyName c
        , "email" .= companyEmail c
        , "details" .= companyDetails c
        , "industry" .= companyIndustry c
        , "website" .= companyWebsite c
        , "kind" .= companyKind c
        , "primaryAddress" .= fmap addressEntityJson mAddr
        , "addressSummary" .= fmap (formatAddressSummary . entityVal) mAddr
        ]

addressEntityJson :: Entity Address -> Value
addressEntityJson (Entity aid a) =
    object
        [ "id" .= fromSqlKey aid
        , "line1" .= addressLine1 a
        , "line2" .= addressLine2 a
        , "city" .= addressCity a
        , "state" .= addressState a
        , "postalCode" .= addressPostalCode a
        , "country" .= addressCountry a
        , "timezone" .= addressTimezone a
        , "summary" .= formatAddressSummary a
        ]

formatAddressSummary :: Address -> Text
formatAddressSummary a =
    let cityState =
            T.intercalate ", "
                $ filter
                    (not . T.null)
                    [ addressCity a
                    , fromMaybe "" (addressState a)
                    ]
        parts =
            filter
                (not . T.null)
                [ addressLine1 a
                , fromMaybe "" (addressLine2 a)
                , cityState
                , fromMaybe "" (addressPostalCode a)
                , addressCountry a
                ]
     in T.intercalate ", " parts

entityMap :: (Ord (Key a)) => [Entity a] -> Map (Key a) a
entityMap ents = Map.fromList [(entityKey e, entityVal e) | e <- ents]

nonEmptyTrim :: Maybe Text -> Maybe Text
nonEmptyTrim Nothing = Nothing
nonEmptyTrim (Just t) =
    let s = T.strip t
     in if T.null s then Nothing else Just s

grantable :: AuthContext -> [Int64] -> DB (Maybe ())
grantable ctx ids = do
    roles <- selectList [RoleId <-. map toSqlKey ids] []
    perms <- Set.unions <$> mapM (loadRolePermissionCodes . entityKey) roles
    let admin = any ((== Defaults.adminRoleCode) . roleCode . entityVal) (acRole ctx)
        scoped = any (T.isPrefixOf "inventory.") perms
    pure
        $ if not (null ids)
            && (admin || not scoped)
            && length roles
            == length (ordNub ids)
            && perms
            `Set.isSubsetOf` acPermissions ctx
            && not (acImpersonating ctx)
            then Just ()
            else Nothing
