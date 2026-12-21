{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Database.Seed (
    seedDefaultData,
) where

import Auth.Password (hashPasswordText)
import qualified Auth.Permissions as Perm
import ClassyPrelude.Yesod
import qualified Data.Map.Strict as Map
import qualified Data.Text as T
import qualified Database.Defaults as Defaults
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
    forM_ Perm.inventoryGrants $ \(code, scope, actions) ->
        forM_ (Map.lookup code roleMap) $ \rid -> do
            fresh <- insertUnique (InventoryScope rid scope)
            when (isJust fresh) $ forM_ actions $ \action ->
                forM_ (Map.lookup (Perm.inventory action) permMap) $ \pid ->
                    void $ insertBy (RolePermission rid pid)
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
    mComp <- getBy (UniqueCompanyName Defaults.primaryCompanyName)
    (companyId, primaryAddrId) <- case mComp of
        Just (Entity cid company) -> return (cid, companyPrimaryAddressId company)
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
            cid <-
                insert
                    Company
                        { companyName = Defaults.primaryCompanyName
                        , companyEmail = Just "support@simpletickets.local"
                        , companyDetails = Just "Primary organization and support operations"
                        , companyIndustry = Just "Technology"
                        , companyWebsite = Nothing
                        , companyKind = Just "Primary"
                        , companyPrimaryAddressId = Just hqAddrId
                        , companyCreatedAt = now
                        , companyUpdatedAt = now
                        }

            return (cid, Just hqAddrId)

    hqSiteId <- ensureSite companyId "HQ" "Headquarters" True (pure primaryAddrId) now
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
    ReaderT SqlBackend m (Maybe AddressId) ->
    UTCTime ->
    ReaderT SqlBackend m SiteLocationId
ensureSite companyId code name isPrimary createAddress now = do
    mExisting <- getBy (UniqueSiteLocationCode code)
    case mExisting of
        Just (Entity sid _) -> return sid
        Nothing -> do
            mAddrId <- createAddress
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
ensureSiteWithAddr companyId code name isPrimary (line1, city, st, zipCode, country, tz) now =
    ensureSite companyId code name isPrimary createAddress now
  where
    createAddress =
        Just
            <$> insert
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

seedBootstrapAdmin ::
    (MonadIO m) =>
    Map Text RoleId ->
    CompanyId ->
    SiteLocationId ->
    ReaderT SqlBackend m ()
seedBootstrapAdmin roleMap companyId hqSiteId =
    case Map.lookup Defaults.adminRoleCode roleMap of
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
                        insertAccount
                            [adminRoleId]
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
                                , userCompanyId = Just companyId
                                , userAddressId = Nothing
                                , userIsActive = True
                                , userCreatedAt = now
                                , userUpdatedAt = now
                                }
                    void $ insertBy (UserSiteLocation uid hqSiteId True)

defaultPermissions :: [Permission]
defaultPermissions =
    [ Permission (Perm.inventory a) ("Inventory · " <> a) Nothing
    | a <- ordNub [x | (_, _, xs) <- Perm.inventoryGrants, x <- xs]
    ]
        ++ [ Permission Perm.createTickets "Create Tickets" (Just "Open new support tickets")
           , Permission
                Perm.viewOwnTickets
                "View Own Tickets"
                (Just "View and reply to tickets where user is the requester")
           , Permission
                Perm.viewAllTickets
                "View All Tickets"
                (Just "Search and view all tickets across customers and sites")
           , Permission
                Perm.manageTickets
                "Manage Tickets"
                (Just "Update status/priority/assignee/site, post internal notes, and delete tickets")
           , Permission
                Perm.manageCustomers
                "Manage Customers"
                (Just "View and create customer profiles")
           , Permission
                Perm.viewReports
                "View Statistics & Reports"
                (Just "Access Ticket Statistics Calendar, site/agent reports, and CSV exports")
           , Permission
                Perm.manageSites
                "Manage Sites & Companies"
                (Just "Create and update companies, primary office addresses, and site locations")
           , Permission
                Perm.manageAccounts
                "Manage Accounts & Roles"
                (Just "Create/edit user accounts, assign roles/sites, and update role permissions")
           , Permission
                Perm.impersonateAccounts
                "Impersonate Accounts"
                (Just "Temporarily act as another user with full audit logging")
           ]

defaultRoles :: [(Role, [Text])]
defaultRoles =
    [ (Role "inventory_manager" "Inventory Manager" Nothing True, [])
    , (Role "finance" "Finance" Nothing True, [])
    ]
        ++ [
               ( Role
                    Defaults.customerRoleCode
                    "Customer"
                    (Just "Can submit tickets and view/reply to their own tickets")
                    True
               , customerPermissions
               )
           ,
               ( Role "agent" "Agent" (Just "Support agent who manages tickets across assigned sites") True
               , agentPermissions
               )
           ,
               ( Role
                    "supervisor"
                    "Supervisor"
                    (Just "Support supervisor with ticket statistics and reporting access")
                    True
               , supervisorPermissions
               )
           ,
               ( Role
                    Defaults.adminRoleCode
                    "Admin"
                    (Just "Full administrative control including accounts, roles, sites, reports, and impersonation")
                    True
               , supervisorPermissions ++ [Perm.manageSites, Perm.manageAccounts, Perm.impersonateAccounts]
               )
           ]
  where
    customerPermissions = [Perm.createTickets, Perm.viewOwnTickets]
    agentPermissions = customerPermissions ++ [Perm.viewAllTickets, Perm.manageTickets, Perm.manageCustomers]
    supervisorPermissions = agentPermissions ++ [Perm.viewReports]

activeState :: Text
activeState = "active"

defaultStatuses :: [TicketStatus]
defaultStatuses =
    [ TicketStatus Defaults.statusCode "Active" 1 "#16a34a" activeState
    , TicketStatus "waiting" "Waiting" 2 "#d97706" activeState
    , TicketStatus "resolved" "Resolved" 3 "#2563eb" activeState
    , TicketStatus "closed" "Closed" 4 "#64748b" activeState
    ]

defaultPriorities :: [TicketPriority]
defaultPriorities =
    [ TicketPriority "Low" 1 "#64748b"
    , TicketPriority Defaults.priorityName 2 "#2563eb"
    , TicketPriority "High" 3 "#d97706"
    , TicketPriority "Urgent" 4 "#dc2626"
    ]

defaultTypes :: [TicketType]
defaultTypes =
    [ TicketType Defaults.ticketTypeName 1 activeState
    , TicketType "Problem" 2 activeState
    , TicketType "Incident" 3 activeState
    , TicketType "Feature" 4 activeState
    ]

defaultSources :: [TicketSource]
defaultSources =
    [ TicketSource "Email"
    , TicketSource Defaults.sourceName
    , TicketSource "Phone"
    ]

defaultInboxes :: [Inbox]
defaultInboxes =
    [ Inbox Defaults.inboxName
    , Inbox "Billing"
    , Inbox "Technical"
    ]

defaultThreadTypes :: [ThreadType]
defaultThreadTypes =
    [ ThreadType Defaults.messageThread True
    , ThreadType Defaults.noteThread True
    , ThreadType Defaults.eventThread False
    ]
