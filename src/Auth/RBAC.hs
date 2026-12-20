{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE RecordWildCards #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Auth.RBAC (
    AuthContext (..),
    sessionActorKey,
    sessionImpersonateKey,
    sessionImpersonateLogKey,
    maybeAuthContext,
    requireAuthContext,
    requirePermission,
    requireAnyPermission,
    requireActorPermission,
    hasPerm,
    loadRolePermissionCodes,
    authSessionJson,
    formatFullName,
) where

import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import qualified Data.Text as T
import Database.Persist.Sql (fromSqlKey, toSqlKey)
import Import

sessionActorKey :: Text
sessionActorKey = "_st_actor_uid"

sessionImpersonateKey :: Text
sessionImpersonateKey = "_st_impersonate_uid"

sessionImpersonateLogKey :: Text
sessionImpersonateLogKey = "_st_impersonate_log_id"

data AuthContext = AuthContext
    { acActor :: Entity User
    , acActorRole :: Maybe (Entity Role)
    , acActorPermissions :: Set Text
    , acEffective :: Entity User
    , acRole :: Maybe (Entity Role)
    , acPermissions :: Set Text
    , acCompany :: Maybe (Entity Company)
    , acSiteLocations :: [(Entity SiteLocation, Bool)]
    , acImpersonating :: Bool
    , acImpersonationLogId :: Maybe ImpersonationLogId
    }

hasPerm :: Text -> AuthContext -> Bool
hasPerm perm ctx = Set.member perm (acPermissions ctx)

maybeAuthContext :: Handler (Maybe AuthContext)
maybeAuthContext = do
    mActorTxt <- lookupSession sessionActorKey
    case mActorTxt >>= readMay of
        Nothing -> return Nothing
        Just actorRawId -> do
            let actorUid = toSqlKey actorRawId :: UserId
            mActorData <- runDB $ loadUserAuthBundle actorUid
            case mActorData of
                Nothing -> do
                    clearAuthSession
                    return Nothing
                Just (actorEnt, actorRole, actorPerms, actorComp, actorSites) ->
                    if not (userIsActive (entityVal actorEnt))
                        then do
                            clearAuthSession
                            return Nothing
                        else do
                            mTargetTxt <- lookupSession sessionImpersonateKey
                            mLogTxt <- lookupSession sessionImpersonateLogKey
                            let mTargetUid = (toSqlKey :: Int64 -> UserId) <$> (mTargetTxt >>= readMay)
                                mLogId = (toSqlKey :: Int64 -> ImpersonationLogId) <$> (mLogTxt >>= readMay)
                            case mTargetUid of
                                Just targetUid | Set.member "accounts.impersonate" actorPerms -> do
                                    mTargetData <- runDB $ loadUserAuthBundle targetUid
                                    case mTargetData of
                                        Just (targetEnt, targetRole, targetPerms, targetComp, targetSites)
                                            | userIsActive (entityVal targetEnt) ->
                                                return
                                                    $ Just
                                                        AuthContext
                                                            { acActor = actorEnt
                                                            , acActorRole = actorRole
                                                            , acActorPermissions = actorPerms
                                                            , acEffective = targetEnt
                                                            , acRole = targetRole
                                                            , acPermissions = Set.intersection actorPerms targetPerms
                                                            , acCompany = targetComp
                                                            , acSiteLocations = targetSites
                                                            , acImpersonating = True
                                                            , acImpersonationLogId = mLogId
                                                            }
                                        _ -> do
                                            deleteSession sessionImpersonateKey
                                            deleteSession sessionImpersonateLogKey
                                            return
                                                $ Just
                                                    AuthContext
                                                        { acActor = actorEnt
                                                        , acActorRole = actorRole
                                                        , acActorPermissions = actorPerms
                                                        , acEffective = actorEnt
                                                        , acRole = actorRole
                                                        , acPermissions = actorPerms
                                                        , acCompany = actorComp
                                                        , acSiteLocations = actorSites
                                                        , acImpersonating = False
                                                        , acImpersonationLogId = Nothing
                                                        }
                                _ -> do
                                    when (isJust mTargetTxt) $ do
                                        deleteSession sessionImpersonateKey
                                        deleteSession sessionImpersonateLogKey
                                    return
                                        $ Just
                                            AuthContext
                                                { acActor = actorEnt
                                                , acActorRole = actorRole
                                                , acActorPermissions = actorPerms
                                                , acEffective = actorEnt
                                                , acRole = actorRole
                                                , acPermissions = actorPerms
                                                , acCompany = actorComp
                                                , acSiteLocations = actorSites
                                                , acImpersonating = False
                                                , acImpersonationLogId = Nothing
                                                }

clearAuthSession :: Handler ()
clearAuthSession = do
    deleteSession sessionActorKey
    deleteSession sessionImpersonateKey
    deleteSession sessionImpersonateLogKey

requireAuthContext :: Handler AuthContext
requireAuthContext = do
    mCtx <- maybeAuthContext
    case mCtx of
        Just ctx -> return ctx
        Nothing ->
            sendStatusJSON status401
                $ object
                    ["errors" .= (["Authentication required. Please sign in."] :: [Text])]

requirePermission :: Text -> Handler AuthContext
requirePermission perm = do
    ctx <- requireAuthContext
    if hasPerm perm ctx
        then return ctx
        else
            sendStatusJSON status403
                $ object
                    ["errors" .= (["Forbidden: missing required permission (" <> perm <> ")."] :: [Text])]

requireAnyPermission :: [Text] -> Handler AuthContext
requireAnyPermission perms = do
    ctx <- requireAuthContext
    if any (`hasPerm` ctx) perms
        then return ctx
        else
            sendStatusJSON status403
                $ object
                    ["errors" .= (["Forbidden: insufficient permissions."] :: [Text])]

requireActorPermission :: Text -> Handler AuthContext
requireActorPermission perm = do
    ctx <- requireAuthContext
    when (acImpersonating ctx)
        $ sendStatusJSON status403
        $ object
            [ "errors"
                .= (["Cannot perform this action while impersonating another user. Stop impersonating first."] :: [Text])
            ]
    if Set.member perm (acActorPermissions ctx)
        then return ctx
        else
            sendStatusJSON status403
                $ object
                    ["errors" .= (["Forbidden: missing required permission (" <> perm <> ")."] :: [Text])]

loadUserAuthBundle ::
    UserId ->
    DB
        ( Maybe
            (Entity User, Maybe (Entity Role), Set Text, Maybe (Entity Company), [(Entity SiteLocation, Bool)])
        )
loadUserAuthBundle uid = do
    mUser <- get uid
    case mUser of
        Nothing -> return Nothing
        Just u -> do
            let roleId = userRoleId u
            mRole <- get roleId
            perms <- loadRolePermissionCodes roleId
            mComp <- case userCompanyId u of
                Nothing -> return Nothing
                Just cid -> fmap (Entity cid) <$> get cid
            siteLinks <-
                selectList [UserSiteLocationUserId ==. uid] [Desc UserSiteLocationIsPrimary, Asc UserSiteLocationId]
            let siteIds = map (userSiteLocationSiteLocationId . entityVal) siteLinks
            siteEnts <- if null siteIds then return [] else selectList [SiteLocationId <-. siteIds] []
            let siteMap = Map.fromList [(entityKey e, e) | e <- siteEnts]
                sites =
                    mapMaybe
                        ( \(Entity _ lnk) ->
                            fmap
                                (\se -> (se, userSiteLocationIsPrimary lnk))
                                (Map.lookup (userSiteLocationSiteLocationId lnk) siteMap)
                        )
                        siteLinks
            return $ Just (Entity uid u, Entity roleId <$> mRole, perms, mComp, sites)

loadRolePermissionCodes :: RoleId -> DB (Set Text)
loadRolePermissionCodes rid = do
    rps <- selectList [RolePermissionRoleId ==. rid] []
    let pids = map (rolePermissionPermissionId . entityVal) rps
    if null pids
        then return Set.empty
        else do
            perms <- selectList [PermissionId <-. pids] []
            return $ Set.fromList $ map (permissionCode . entityVal) perms

authSessionJson :: AuthContext -> Value
authSessionJson AuthContext{..} =
    object
        [ "authenticated" .= True
        , "impersonating" .= acImpersonating
        , "actor" .= userSummaryJson acActor acActorRole
        , "user" .= userSummaryJson acEffective acRole
        , "role" .= fmap roleSummaryJson acRole
        , "permissions" .= Set.toList acPermissions
        , "company" .= fmap companySummaryJson acCompany
        , "siteLocations" .= map siteLinkJson acSiteLocations
        ]

userSummaryJson :: Entity User -> Maybe (Entity Role) -> Value
userSummaryJson (Entity uid u) mRole =
    object
        [ "id" .= fromSqlKey uid
        , "email" .= userEmail u
        , "firstName" .= userFirstName u
        , "lastName" .= userLastName u
        , "name" .= formatFullName u
        , "jobTitle" .= userJobTitle u
        , "phone" .= userPhone u
        , "companyId" .= (fromSqlKey <$> userCompanyId u)
        , "roleCode" .= fmap (roleCode . entityVal) mRole
        , "roleName" .= fmap (roleName . entityVal) mRole
        , "isActive" .= userIsActive u
        ]

roleSummaryJson :: Entity Role -> Value
roleSummaryJson (Entity rid r) =
    object
        [ "id" .= fromSqlKey rid
        , "code" .= roleCode r
        , "name" .= roleName r
        , "description" .= roleDescription r
        ]

companySummaryJson :: Entity Company -> Value
companySummaryJson (Entity cid c) =
    object
        [ "id" .= fromSqlKey cid
        , "name" .= companyName c
        ]

siteLinkJson :: (Entity SiteLocation, Bool) -> Value
siteLinkJson (Entity sid s, isPrimary) =
    object
        [ "id" .= fromSqlKey sid
        , "companyId" .= fromSqlKey (siteLocationCompanyId s)
        , "code" .= siteLocationCode s
        , "name" .= siteLocationName s
        , "isPrimary" .= isPrimary
        , "isPrimaryOffice" .= siteLocationIsPrimaryOffice s
        ]

formatFullName :: User -> Text
formatFullName u =
    let combined = T.strip (userFirstName u <> " " <> userLastName u)
     in if T.null combined then userEmail u else combined
