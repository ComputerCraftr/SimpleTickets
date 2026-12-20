{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Database.Seed (
    seedDefaultData,
) where

import Auth.Password (hashPasswordText)
import ClassyPrelude.Yesod
import qualified Data.Map.Strict as Map
import qualified Data.Text as T
import Model
import qualified Prelude as P
import qualified System.Environment as Env

{- | Idempotently populate reference lookup tables, RBAC roles & permissions,
primary Company + Address + SiteLocations, and the bootstrap Admin user.
-}
seedDefaultData :: (MonadIO m) => ReaderT SqlBackend m ()
seedDefaultData = do
    P.mapM_ insertBy defaultStatuses
    P.mapM_ insertBy defaultPriorities
    P.mapM_ insertBy defaultTypes
    P.mapM_ insertBy defaultSources
    P.mapM_ insertBy defaultInboxes
    P.mapM_ insertBy defaultThreadTypes

    permMap <- seedPermissions
    roleMap <- seedRoles permMap
    (companyId, hqSiteId) <- seedPrimaryCompanyAndSites
    seedBootstrapAdmin roleMap companyId hqSiteId

seedPermissions :: (MonadIO m) => ReaderT SqlBackend m (Map Text PermissionId)
seedPermissions = do
    pairs <- forM defaultPermissions $ \p -> do
        res <- insertBy p
        let pid = either entityKey id res
        return (permissionCode p, pid)
    return $ Map.fromList pairs

seedRoles :: (MonadIO m) => Map Text PermissionId -> ReaderT SqlBackend m (Map Text RoleId)
seedRoles permMap = do
    pairs <- forM defaultRoles $ \(roleRec, permCodes) -> do
        res <- insertBy roleRec
        let rid = either entityKey id res
        case res of
            Left _ -> return ()
            Right _ -> forM_ permCodes $ \pCode ->
                case Map.lookup pCode permMap of
                    Just pid -> void $ insertBy (RolePermission rid pid)
                    Nothing -> return ()
        return (roleCode roleRec, rid)
    return $ Map.fromList pairs

seedPrimaryCompanyAndSites :: (MonadIO m) => ReaderT SqlBackend m (CompanyId, SiteLocationId)
seedPrimaryCompanyAndSites = do
    now <- liftIO getCurrentTime
    mComp <- getBy (UniqueCompanyName "SimpleTickets HQ")
    companyId <- case mComp of
        Just (Entity cid _) -> return cid
        Nothing -> do
            hqAddrId <-
                insert
                    Address
                        { addressLine1 = "100 Main Plaza, Suite 400"
                        , addressLine2 = Nothing
                        , addressCity = "Denver"
                        , addressState = Just "CO"
                        , addressPostalCode = Just "80202"
                        , addressCountry = "US"
                        , addressTimezone = "America/Denver"
                        , addressCreatedAt = now
                        , addressUpdatedAt = now
                        }
            insert
                Company
                    { companyName = "SimpleTickets HQ"
                    , companyEmail = Just "support@simpletickets.local"
                    , companyDetails = Just "Primary organization and support operations"
                    , companyIndustry = Just "Technology"
                    , companyWebsite = Nothing
                    , companyKind = Just "Primary"
                    , companyPrimaryAddressId = Just hqAddrId
                    , companyCreatedAt = now
                    , companyUpdatedAt = now
                    }

    mCompany <- get companyId
    let primaryAddrId = mCompany >>= companyPrimaryAddressId

    hqSiteId <- ensureSite companyId "HQ" "Headquarters" True primaryAddrId now
    void
        $ ensureSiteWithAddr
            companyId
            "NORTH"
            "North Campus"
            False
            ("250 North Ave", "Boulder", Just "CO", Just "80302", "US", "America/Denver")
            now
    void
        $ ensureSiteWithAddr
            companyId
            "SOUTH"
            "South Branch"
            False
            ("500 South Pkwy", "Colorado Springs", Just "CO", Just "80903", "US", "America/Denver")
            now
    void
        $ ensureSiteWithAddr
            companyId
            "REMOTE"
            "Remote / Off-Site"
            False
            ("Remote Operations", "Distributed", Nothing, Nothing, "US", "UTC")
            now

    return (companyId, hqSiteId)

ensureSite ::
    (MonadIO m) =>
    CompanyId ->
    Text ->
    Text ->
    Bool ->
    Maybe AddressId ->
    UTCTime ->
    ReaderT SqlBackend m SiteLocationId
ensureSite companyId code name isPrimary mAddrId now = do
    mExisting <- getBy (UniqueSiteLocationCode code)
    case mExisting of
        Just (Entity sid _) -> return sid
        Nothing ->
            insert
                SiteLocation
                    { siteLocationCompanyId = companyId
                    , siteLocationAddressId = mAddrId
                    , siteLocationCode = code
                    , siteLocationName = name
                    , siteLocationIsPrimaryOffice = isPrimary
                    , siteLocationIsActive = True
                    , siteLocationCreatedAt = now
                    , siteLocationUpdatedAt = now
                    }

ensureSiteWithAddr ::
    (MonadIO m) =>
    CompanyId ->
    Text ->
    Text ->
    Bool ->
    (Text, Text, Maybe Text, Maybe Text, Text, Text) ->
    UTCTime ->
    ReaderT SqlBackend m SiteLocationId
ensureSiteWithAddr companyId code name isPrimary (line1, city, st, zipCode, country, tz) now = do
    mExisting <- getBy (UniqueSiteLocationCode code)
    case mExisting of
        Just (Entity sid _) -> return sid
        Nothing -> do
            addrId <-
                insert
                    Address
                        { addressLine1 = line1
                        , addressLine2 = Nothing
                        , addressCity = city
                        , addressState = st
                        , addressPostalCode = zipCode
                        , addressCountry = country
                        , addressTimezone = tz
                        , addressCreatedAt = now
                        , addressUpdatedAt = now
                        }
            insert
                SiteLocation
                    { siteLocationCompanyId = companyId
                    , siteLocationAddressId = Just addrId
                    , siteLocationCode = code
                    , siteLocationName = name
                    , siteLocationIsPrimaryOffice = isPrimary
                    , siteLocationIsActive = True
                    , siteLocationCreatedAt = now
                    , siteLocationUpdatedAt = now
                    }

seedBootstrapAdmin ::
    (MonadIO m) =>
    Map Text RoleId ->
    CompanyId ->
    SiteLocationId ->
    ReaderT SqlBackend m ()
seedBootstrapAdmin roleMap companyId hqSiteId =
    case Map.lookup "admin" roleMap of
        Nothing -> return ()
        Just adminRoleId -> do
            envEmail <- liftIO $ Env.lookupEnv "YESOD_ADMIN_EMAIL"
            envPass <- liftIO $ Env.lookupEnv "YESOD_ADMIN_PASSWORD"
            adminEmail <- case envEmail of
                Just value | not (T.null (T.strip (pack value))) -> return $ T.toLower $ T.strip $ pack value
                _ -> liftIO $ P.ioError $ P.userError "YESOD_ADMIN_EMAIL must be set"
            adminPass <- case envPass of
                Just value | not (T.null (T.strip (pack value))) -> return $ pack value
                _ -> liftIO $ P.ioError $ P.userError "YESOD_ADMIN_PASSWORD must be set"
            mExisting <- getBy (UniqueUserEmail adminEmail)
            case mExisting of
                Just _ -> return ()
                Nothing -> do
                    now <- liftIO getCurrentTime
                    hashed <- hashPasswordText adminPass
                    uid <-
                        insert
                            User
                                { userIdent = adminEmail
                                , userEmail = adminEmail
                                , userFirstName = "System"
                                , userLastName = "Admin"
                                , userJobTitle = Just "System Administrator"
                                , userPhone = Nothing
                                , userMobile = Nothing
                                , userAvatarUrl = Nothing
                                , userPassword = Just hashed
                                , userRoleId = adminRoleId
                                , userCompanyId = Just companyId
                                , userAddressId = Nothing
                                , userIsActive = True
                                , userCreatedAt = now
                                , userUpdatedAt = now
                                }
                    void $ insertBy (UserSiteLocation uid hqSiteId True)

defaultPermissions :: [Permission]
defaultPermissions =
    [ Permission "tickets.create" "Create Tickets" (Just "Open new support tickets")
    , Permission
        "tickets.view_own"
        "View Own Tickets"
        (Just "View and reply to tickets where user is the requester")
    , Permission
        "tickets.view_all"
        "View All Tickets"
        (Just "Search and view all tickets across customers and sites")
    , Permission
        "tickets.manage"
        "Manage Tickets"
        (Just "Update status/priority/assignee/site, post internal notes, and delete tickets")
    , Permission
        "customers.manage"
        "Manage Customers"
        (Just "View and create customer profiles")
    , Permission
        "reports.view"
        "View Statistics & Reports"
        (Just "Access Ticket Statistics Calendar, site/agent reports, and CSV exports")
    , Permission
        "sites.manage"
        "Manage Sites & Companies"
        (Just "Create and update companies, primary office addresses, and site locations")
    , Permission
        "accounts.manage"
        "Manage Accounts & Roles"
        (Just "Create/edit user accounts, assign roles/sites, and update role permissions")
    , Permission
        "accounts.impersonate"
        "Impersonate Accounts"
        (Just "Temporarily act as another user with full audit logging")
    ]

defaultRoles :: [(Role, [Text])]
defaultRoles =
    [
        ( Role "customer" "Customer" (Just "Can submit tickets and view/reply to their own tickets") True
        , ["tickets.create", "tickets.view_own"]
        )
    ,
        ( Role "agent" "Agent" (Just "Support agent who manages tickets across assigned sites") True
        , ["tickets.create", "tickets.view_own", "tickets.view_all", "tickets.manage", "customers.manage"]
        )
    ,
        ( Role
            "supervisor"
            "Supervisor"
            (Just "Support supervisor with ticket statistics and reporting access")
            True
        ,
            [ "tickets.create"
            , "tickets.view_own"
            , "tickets.view_all"
            , "tickets.manage"
            , "customers.manage"
            , "reports.view"
            ]
        )
    ,
        ( Role
            "admin"
            "Admin"
            (Just "Full administrative control including accounts, roles, sites, reports, and impersonation")
            True
        ,
            [ "tickets.create"
            , "tickets.view_own"
            , "tickets.view_all"
            , "tickets.manage"
            , "customers.manage"
            , "reports.view"
            , "sites.manage"
            , "accounts.manage"
            , "accounts.impersonate"
            ]
        )
    ]

defaultStatuses :: [TicketStatus]
defaultStatuses =
    [ TicketStatus "active" "Active" 1 "#16a34a" "active"
    , TicketStatus "waiting" "Waiting" 2 "#d97706" "active"
    , TicketStatus "resolved" "Resolved" 3 "#2563eb" "active"
    , TicketStatus "closed" "Closed" 4 "#64748b" "active"
    ]

defaultPriorities :: [TicketPriority]
defaultPriorities =
    [ TicketPriority "Low" 1 "#64748b"
    , TicketPriority "Normal" 2 "#2563eb"
    , TicketPriority "High" 3 "#d97706"
    , TicketPriority "Urgent" 4 "#dc2626"
    ]

defaultTypes :: [TicketType]
defaultTypes =
    [ TicketType "Question" 1 "active"
    , TicketType "Problem" 2 "active"
    , TicketType "Incident" 3 "active"
    , TicketType "Feature" 4 "active"
    ]

defaultSources :: [TicketSource]
defaultSources =
    [ TicketSource "Email"
    , TicketSource "Web"
    , TicketSource "Phone"
    ]

defaultInboxes :: [Inbox]
defaultInboxes =
    [ Inbox "Support"
    , Inbox "Billing"
    , Inbox "Technical"
    ]

defaultThreadTypes :: [ThreadType]
defaultThreadTypes =
    [ ThreadType "Message" True
    , ThreadType "Note" True
    , ThreadType "EventInfo" False
    ]
