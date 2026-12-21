{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.AuthRbacSpec (spec) where

import Application (makeFoundation, shutdownApp)
import Auth.RBAC (loadActiveMemberships)
import qualified Control.Exception as E
import Data.Aeson (encode, object, (.=))
import Database.Persist.Sql (fromSqlKey, toSqlKey)
import Database.Seed (seedDefaultData)
import qualified System.Environment as Env
import TestImport
import Yesod.Default.Config2 (loadYamlSettings, useEnv)

spec :: Spec
spec = withApp $ do
    describe "Bootstrap and restart" $ do
        it "preserves modified permissions and does not duplicate bootstrap records on restart" $ do
            (roleId, permissionId) <- runDB $ do
                mRole <- getBy (UniqueRoleCode "agent")
                let rid = maybe (error "Missing agent role") entityKey mRole
                mPermission <- getBy (UniquePermissionCode "tickets.view_all")
                let pid = maybe (error "Missing permission") entityKey mPermission
                deleteBy (UniqueRolePermission rid pid)
                return (rid, pid)
            settings <- liftIO $ loadYamlSettings ["config/test-settings.yml", "config/settings.yml"] [] useEnv
            (permission, companies, admins, sites) <- liftIO
                $ E.bracket (makeFoundation settings) shutdownApp
                $ \restarted -> runDBWithApp restarted $ do
                    entry <- getBy (UniqueRolePermission roleId permissionId)
                    companyCount <- count [CompanyName ==. "SimpleTickets HQ"]
                    (email, _) <- liftIO adminCredentials
                    adminCount <- count [UserEmail ==. email]
                    siteCount <- count [SiteLocationCode ==. "HQ"]
                    return (entry, companyCount, adminCount, siteCount)
            liftIO $ do
                permission `shouldBe` Nothing
                (companies, admins, sites) `shouldBe` (1, 1, 1)

        it "rejects missing or whitespace-only bootstrap credentials" $ do
            app <- getTestYesod
            let check name invalid = do
                    original <- Env.lookupEnv name
                    E.bracket_
                        (maybe (Env.unsetEnv name) (Env.setEnv name) invalid)
                        (maybe (Env.unsetEnv name) (Env.setEnv name) original)
                        (runDBWithApp app seedDefaultData `shouldThrow` anyIOException)
            liftIO $ do
                check "YESOD_ADMIN_EMAIL" Nothing
                check "YESOD_ADMIN_EMAIL" (Just "   ")
                check "YESOD_ADMIN_PASSWORD" Nothing
                check "YESOD_ADMIN_PASSWORD" (Just "   ")

    describe "Impersonation permissions" $ do
        it "rejects a target with permissions the actor does not have" $ do
            _ <- createUserWithRole "limited@example.org" "Limited" "Agent" "agent" Nothing []
            (adminEmail, _) <- liftIO adminCredentials
            target <- runDB $ do
                role <- getBy (UniqueRoleCode "agent")
                let rid = maybe (error "agent role missing") entityKey role
                permission <- getBy (UniquePermissionCode "accounts.impersonate")
                let pid = maybe (error "permission missing") entityKey permission
                void $ insertBy (RolePermission rid pid)
                getBy (UniqueUserEmail adminEmail)
            let targetId = maybe (error "admin missing") entityKey target
            loginViaApi "limited@example.org" "RbacTestPass1!"
            request $ do
                setMethod "POST"
                setUrl ApiAdminImpersonateR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["targetUserId" .= (fromSqlKey targetId :: Int64)]
            statusIs 403

        it "removes impersonated permissions when the actor loses them" $ do
            targetId <- createUserWithRole "target.agent@example.org" "Target" "Agent" "agent" Nothing []
            (email, password) <- liftIO adminCredentials
            loginViaApi email password
            request $ do
                setMethod "POST"
                setUrl ApiAdminImpersonateR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["targetUserId" .= (fromSqlKey targetId :: Int64)]
            statusIs 200
            bodyContains "tickets.view_all"
            runDB $ do
                role <- getBy (UniqueRoleCode "admin")
                permission <- getBy (UniquePermissionCode "tickets.view_all")
                let rid = maybe (error "admin role missing") entityKey role
                    pid = maybe (error "permission missing") entityKey permission
                deleteBy (UniqueRolePermission rid pid)
            get ApiAuthMeR
            statusIs 200
            bodyNotContains "tickets.view_all"

    describe "CSRF protection" $ do
        it "rejects a login without the CSRF token" $ do
            primeCsrf
            request $ do
                setMethod "POST"
                setUrl ApiAuthLoginR
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object ["email" .= ("admin@simpletickets.local" :: Text), "password" .= ("invalid" :: Text)]
            statusIs 403

    describe "Reference validation" $ do
        it "rejects signup with a missing, inactive, or mismatched site or company" $ do
            (siteId, companyId) <- runDB $ do
                found <- getBy (UniqueSiteLocationCode "NORTH")
                let Entity sid site = fromMaybe (error "missing site") found
                update sid [SiteLocationIsActive =. False]
                return (fromSqlKey sid :: Int64, fromSqlKey (siteLocationCompanyId site) :: Int64)
            let signup sid cid name =
                    signupViaApi
                        ( object
                            [ "firstName" .= ("Test" :: Text)
                            , "lastName" .= ("User" :: Text)
                            , "email" .= ("invalid@example.org" :: Text)
                            , "password" .= ("LongPassword1!" :: Text)
                            , "siteLocationId" .= sid
                            , "companyId" .= cid
                            , "companyName" .= name
                            ]
                        )
                        400
            signup (999999 :: Int64) companyId ("SimpleTickets HQ" :: Text)
            signup siteId companyId ("SimpleTickets HQ" :: Text)
            runDB $ update (toSqlKey siteId :: SiteLocationId) [SiteLocationIsActive =. True]
            signup siteId (999999 :: Int64) ("SimpleTickets HQ" :: Text)
            signup siteId companyId ("Different Company" :: Text)

        it "rejects invalid admin account references and ticket sites" $ do
            (email, password) <- liftIO adminCredentials
            loginViaApi email password
            (roleId, siteId, companyId) <- runDB $ do
                role <- getBy (UniqueRoleCode "customer")
                let rid = maybe (error "missing role") entityKey role
                found <- getBy (UniqueSiteLocationCode "NORTH")
                let Entity sid site = fromMaybe (error "missing site") found
                return
                    (fromSqlKey rid :: Int64, fromSqlKey sid :: Int64, fromSqlKey (siteLocationCompanyId site) :: Int64)
            let createUser :: Int64 -> [Int64] -> Int64 -> YesodExample App ()
                createUser company sites primary = do
                    request $ do
                        setMethod "POST"
                        setUrl ApiAdminUsersR
                        addTokenFromCookie
                        addRequestHeader ("Content-Type", "application/json")
                        setRequestBody
                            $ encode
                            $ object
                                [ "firstName" .= ("Test" :: Text)
                                , "lastName" .= ("User" :: Text)
                                , "email" .= ("new.account@example.org" :: Text)
                                , "password" .= ("LongPassword1!" :: Text)
                                , "roleId" .= roleId
                                , "companyId" .= company
                                , "siteLocationIds" .= sites
                                , "primarySiteLocationId" .= primary
                                ]
                    statusIs 400
            let customerEmail = "customer.sites@example.org" :: Text
                customer :: [Int64] -> YesodExample App ()
                customer sites = request $ do
                    setMethod "POST"
                    setUrl ApiCustomersR
                    addTokenFromCookie
                    addRequestHeader ("Content-Type", "application/json")
                    setRequestBody
                        $ encode
                        $ object
                            [ "email" .= customerEmail
                            , "firstName" .= ("Test" :: Text)
                            , "lastName" .= ("Sites" :: Text)
                            , "companyId" .= companyId
                            , "siteLocationIds" .= sites
                            ]
            customer [siteId, 999999]
            statusIs 400
            absent <- runDB $ count [UserEmail ==. customerEmail]
            liftIO $ absent `shouldBe` 0
            customer [siteId]
            statusIs 201
            createUser (999999 :: Int64) [siteId] siteId
            createUser companyId [siteId] (999999 :: Int64)
            createUser companyId [999999 :: Int64] (999999 :: Int64)
            uid <-
                createUserWithRole
                    "existing.account@example.org"
                    "Existing"
                    "Account"
                    "customer"
                    (Just companyId)
                    [(siteId, True)]
            request $ do
                setMethod "PATCH"
                setUrl (ApiAdminUserR uid)
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["primarySiteLocationId" .= (999999 :: Int64)]
            statusIs 400
            request $ do
                setMethod "PATCH"
                setUrl (ApiAdminUserR uid)
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["companyId" .= (999999 :: Int64)]
            statusIs 400
            request $ do
                setMethod "PATCH"
                setUrl (ApiAdminUserR uid)
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["companyId" .= (Nothing :: Maybe Int64)]
            statusIs 200
            updated <- runDB $ getBy (UniqueUserEmail "existing.account@example.org")
            liftIO $ (updated >>= userCompanyId . entityVal) `shouldBe` Nothing
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object ["subject" .= ("Bad site" :: Text), "siteLocationId" .= (999999 :: Int64)]
            statusIs 400
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["subject" .= ("Valid site" :: Text), "siteLocationId" .= siteId]
            statusIs 201
            ticket <- runDB $ selectFirst [TicketSubject ==. "Valid site"] []
            let ticketId = maybe (error "ticket missing") entityKey ticket
            request $ do
                setMethod "PATCH"
                setUrl (ApiTicketR ticketId)
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["siteLocationId" .= (999999 :: Int64)]
            statusIs 400

    describe "Auth & RBAC enforcement" $ do
        it "rejects unauthenticated API access with 401" $ do
            get ApiTicketsR
            statusIs 401
            get ApiMetaR
            statusIs 401
            get ApiStatsCalendarR
            statusIs 401
            get ApiStatsReportsR
            statusIs 401
            get ApiAdminUsersR
            statusIs 401
            get ApiAdminImpersonationLogsR
            statusIs 401

        it "supports customer signup, duplicate rejection, login, /me, and logout" $ do
            mNorth <- runDB $ getBy (UniqueSiteLocationCode "NORTH")
            northRaw <- case mNorth of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded NORTH site location"

            let signupBody =
                    object
                        [ "firstName" .= ("Casey" :: Text)
                        , "lastName" .= ("Signup" :: Text)
                        , "email" .= ("casey.signup@example.org" :: Text)
                        , "password" .= ("Str0ngPassphrase!" :: Text)
                        , "companyName" .= ("SimpleTickets HQ" :: Text)
                        , "siteLocationId" .= northRaw
                        ]
            signupViaApi signupBody 201
            bodyContains "\"authenticated\":true"
            bodyContains "\"roleCode\":\"customer\""
            bodyContains "casey.signup@example.org"

            -- Normalized relationships: exactly one Company and one primary
            -- UserSiteLocation link created for the new customer.
            signupChecks <- runDB $ do
                mComp <- getBy (UniqueCompanyName "SimpleTickets HQ")
                mUser <- getBy (UniqueUserEmail "casey.signup@example.org")
                links <- case mUser of
                    Nothing -> return []
                    Just (Entity uid _) -> selectList [UserSiteLocationUserId ==. uid] []
                return
                    ( fmap (companyName . entityVal) mComp
                    , length links
                    , all (userSiteLocationIsPrimary . entityVal) links
                    , fmap (userCompanyId . entityVal) mUser
                    )
            let (mCompName, linkCount, primaryFlag, mUserCompany) = signupChecks
            liftIO $ do
                mCompName `shouldBe` (Just "SimpleTickets HQ" :: Maybe Text)
                linkCount `shouldBe` (1 :: Int)
                primaryFlag `shouldBe` True
                isJust mUserCompany `shouldBe` True

            -- Duplicate email is rejected with 409
            signupViaApi signupBody 409
            bodyContains "already exists"

            -- Passwords shorter than 10 characters are rejected with 400
            let shortBody =
                    object
                        [ "firstName" .= ("Short" :: Text)
                        , "lastName" .= ("Pass" :: Text)
                        , "email" .= ("short.pass@example.org" :: Text)
                        , "password" .= ("short" :: Text)
                        ]
            signupViaApi shortBody 400

            -- Login with valid credentials succeeds
            loginViaApi "casey.signup@example.org" "Str0ngPassphrase!"
            bodyContains "\"authenticated\":true"
            bodyContains "\"roleCode\":\"customer\""

            -- /me reflects the active session
            get ApiAuthMeR
            statusIs 200
            bodyContains "\"authenticated\":true"

            -- Wrong password is rejected with a uniform 401
            request $ do
                setMethod "POST"
                setUrl ApiAuthLoginR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "email" .= ("casey.signup@example.org" :: Text)
                        , "password" .= ("WrongPass123!" :: Text)
                        ]
            statusIs 401
            bodyContains "Invalid email or password"

            -- Logout clears the session
            logoutViaApi
            get ApiAuthMeR
            statusIs 200
            bodyContains "\"authenticated\":false"

        it "isolates customers to their own tickets, public threads, and non-admin APIs" $ do
            mNorth <- runDB $ getBy (UniqueSiteLocationCode "NORTH")
            northId <- case mNorth of
                Just (Entity k _) -> return k
                Nothing -> error "Missing seeded NORTH site location"

            -- Rosa signs up as a customer with a company and primary site
            let rosaBody =
                    object
                        [ "firstName" .= ("Rosa" :: Text)
                        , "lastName" .= ("Isolation" :: Text)
                        , "email" .= ("rosa.isolation@example.org" :: Text)
                        , "password" .= ("R0saPassphrase!" :: Text)
                        , "companyName" .= ("SimpleTickets HQ" :: Text)
                        , "siteLocationId" .= (fromSqlKey northId :: Int64)
                        ]
            signupViaApi rosaBody 201

            mRosa <- runDB $ getBy (UniqueUserEmail "rosa.isolation@example.org")
            rosaUid <- case mRosa of
                Just (Entity k _) -> return k
                Nothing -> error "Rosa missing after signup"

            -- Rosa creates a ticket at the NORTH site
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "subject" .= ("Rosa projector failure" :: Text)
                        , "body" .= ("The conference room projector shows no signal" :: Text)
                        , "siteLocationId" .= (fromSqlKey northId :: Int64)
                        ]
            statusIs 201
            bodyContains "\"siteLocationCode\":\"NORTH\""
            bodyContains ("\"requesterId\":" ++ show (fromSqlKey rosaUid :: Int64))

            -- Verify the normalized Ticket -> User / SiteLocation relationships
            rosaTid <- runDB $ do
                mTicket <- selectFirst [TicketSubject ==. "Rosa projector failure"] []
                case mTicket of
                    Just (Entity k t) -> do
                        liftIO $ do
                            ticketRequesterId t `shouldBe` Just rosaUid
                            ticketSiteLocationId t `shouldBe` Just northId
                        return k
                    Nothing -> do
                        liftIO $ expectationFailure "Rosa's ticket was not persisted"
                        error "Rosa's ticket missing"

            -- Admin creates a ticket for a different customer (Vic)
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "subject" .= ("Vic's unrelated outage" :: Text)
                        , "body" .= ("Unrelated billing question" :: Text)
                        , "customerFirstName" .= ("Vic" :: Text)
                        , "customerLastName" .= ("Other" :: Text)
                        , "customerEmail" .= ("vic.other@example.org" :: Text)
                        ]
            statusIs 201

            mVicTicket <- runDB $ selectFirst [TicketSubject ==. "Vic's unrelated outage"] []
            vicTid <- case mVicTicket of
                Just (Entity k _) -> return k
                Nothing -> error "Vic's ticket missing"

            -- Admin posts an internal Note on Rosa's ticket
            request $ do
                setMethod "POST"
                setUrl $ ApiTicketThreadsR rosaTid
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "body" .= ("Internal diagnostics queued" :: Text)
                        , "threadTypeName" .= ("Note" :: Text)
                        ]
            statusIs 201

            -- Rosa logs in and verifies data isolation
            loginViaApi "rosa.isolation@example.org" "R0saPassphrase!"

            -- Only her own tickets are listed, with hydrated company info
            get ApiTicketsR
            statusIs 200
            bodyContains "Rosa projector failure"
            bodyContains "\"count\":1"
            bodyContains "SimpleTickets HQ"
            bodyNotContains "Vic's unrelated outage"

            -- Other users' tickets are forbidden
            get $ ApiTicketR vicTid
            statusIs 403

            request $ do
                setMethod "POST"
                setUrl $ ApiTicketThreadsR vicTid
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["body" .= ("Should not be allowed" :: Text)]
            statusIs 403

            -- Her own ticket detail hides internal Note threads
            get $ ApiTicketR rosaTid
            statusIs 200
            bodyContains "Rosa projector failure"
            bodyNotContains "Internal diagnostics queued"

            -- Customer replies are forced to the public Message thread type
            request $ do
                setMethod "POST"
                setUrl $ ApiTicketThreadsR rosaTid
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "body" .= ("Thanks for looking into this" :: Text)
                        , "threadTypeName" .= ("Note" :: Text)
                        ]
            statusIs 201
            bodyContains "\"threadTypeName\":\"Message\""

            -- Statistics and admin APIs are forbidden for customers
            get ApiStatsCalendarR
            statusIs 403
            get ApiStatsReportsR
            statusIs 403
            get ApiStatsReportsCsvR
            statusIs 403
            get ApiAdminUsersR
            statusIs 403
            request $ do
                setMethod "POST"
                setUrl ApiAdminImpersonateR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["targetUserId" .= (1 :: Int64)]
            statusIs 403

            logoutViaApi

        it "allows agents to manage tickets across sites but blocks reports and admin APIs" $ do
            mHQ <- runDB $ getBy (UniqueSiteLocationCode "HQ")
            hqId <- case mHQ of
                Just (Entity k _) -> return k
                Nothing -> error "Missing seeded HQ site location"
            mNorth <- runDB $ getBy (UniqueSiteLocationCode "NORTH")
            northId <- case mNorth of
                Just (Entity k _) -> return k
                Nothing -> error "Missing seeded NORTH site location"
            mComp <- runDB $ getBy (UniqueCompanyName "SimpleTickets HQ")
            compRaw <- case mComp of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded SimpleTickets HQ company"

            agentUid <-
                createUserWithRole
                    "pat.agent@example.org"
                    "Pat"
                    "Agent"
                    "agent"
                    (Just compRaw)
                    [(fromSqlKey hqId, True), (fromSqlKey northId, False)]
            adaUid <-
                createUserWithRole
                    "ada.customer@example.org"
                    "Ada"
                    "Customer"
                    "customer"
                    (Just compRaw)
                    []
            gusUid <-
                createUserWithRole
                    "gus.other@example.org"
                    "Gus"
                    "Other"
                    "customer"
                    (Just compRaw)
                    []

            loginViaApi "pat.agent@example.org" "RbacTestPass1!"
            bodyContains "\"roleCode\":\"agent\""

            -- Agent creates a ticket on behalf of Ada at the NORTH site
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "subject" .= ("Agent triage hardware fault" :: Text)
                        , "body" .= ("Laptop will not boot after firmware update" :: Text)
                        , "requesterId" .= (fromSqlKey adaUid :: Int64)
                        , "siteLocationId" .= (fromSqlKey northId :: Int64)
                        , "assignedToId" .= (fromSqlKey agentUid :: Int64)
                        , "tags" .= (["hardware"] :: [Text])
                        ]
            statusIs 201
            bodyContains "\"siteLocationCode\":\"NORTH\""
            bodyContains "Pat Agent"
            bodyContains "hardware"

            mAdaTicket <- runDB $ selectFirst [TicketSubject ==. "Agent triage hardware fault"] []
            adaTid <- case mAdaTicket of
                Just (Entity k _) -> return k
                Nothing -> error "Ada's ticket missing"

            -- Agent creates a second ticket for a different requester (Gus)
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "subject" .= ("Agent triage second fault" :: Text)
                        , "requesterId" .= (fromSqlKey gusUid :: Int64)
                        ]
            statusIs 201

            -- Agents see tickets across customers and sites (tickets.view_all)
            get ApiTicketsR
            statusIs 200
            bodyContains "Agent triage hardware fault"
            bodyContains "Agent triage second fault"
            bodyContains "Ada Customer"
            bodyContains "Gus Other"

            -- Internal Notes are allowed for agents (tickets.manage)
            request $ do
                setMethod "POST"
                setUrl $ ApiTicketThreadsR adaTid
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "body" .= ("Escalating to field technician" :: Text)
                        , "threadTypeName" .= ("Note" :: Text)
                        ]
            statusIs 201
            bodyContains "\"threadTypeName\":\"Note\""

            -- Status updates are allowed for agents
            mResolved <- runDB $ getBy (UniqueTicketStatusCode "resolved")
            resolvedRaw <- case mResolved of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded resolved status"
            request $ do
                setMethod "PATCH"
                setUrl $ ApiTicketR adaTid
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["statusId" .= resolvedRaw]
            statusIs 200
            bodyContains "Status changed to Resolved"

            -- Reports and admin APIs remain forbidden for agents
            get ApiStatsCalendarR
            statusIs 403
            get ApiStatsReportsR
            statusIs 403
            get ApiStatsReportsCsvR
            statusIs 403
            get ApiAdminUsersR
            statusIs 403
            get ApiAdminSiteLocationsR
            statusIs 403

            -- Meta includes customer lookups for agents (customers.manage)
            get ApiMetaR
            statusIs 200
            bodyContains "ada.customer@example.org"

            logoutViaApi

        it "allows supervisors to view calendar, reports, and CSV but not impersonation" $ do
            mHQ <- runDB $ getBy (UniqueSiteLocationCode "HQ")
            hqId <- case mHQ of
                Just (Entity k _) -> return k
                Nothing -> error "Missing seeded HQ site location"
            mNorth <- runDB $ getBy (UniqueSiteLocationCode "NORTH")
            northId <- case mNorth of
                Just (Entity k _) -> return k
                Nothing -> error "Missing seeded NORTH site location"
            mComp <- runDB $ getBy (UniqueCompanyName "SimpleTickets HQ")
            compRaw <- case mComp of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded SimpleTickets HQ company"
            mHigh <- runDB $ getBy (UniqueTicketPriorityName "High")
            highRaw <- case mHigh of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded High priority"
            mResolved <- runDB $ getBy (UniqueTicketStatusCode "resolved")
            resolvedRaw <- case mResolved of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded resolved status"

            supUid <-
                createUserWithRole
                    "sam.supervisor@example.org"
                    "Sam"
                    "Supervisor"
                    "supervisor"
                    (Just compRaw)
                    [(fromSqlKey hqId, True)]
            coraUid <-
                createUserWithRole
                    "cora.requester@example.org"
                    "Cora"
                    "Requester"
                    "customer"
                    (Just compRaw)
                    []

            loginViaApi "sam.supervisor@example.org" "RbacTestPass1!"

            -- Two tickets in the September window at different sites
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "subject" .= ("Supervisor outage report" :: Text)
                        , "requesterId" .= (fromSqlKey coraUid :: Int64)
                        , "siteLocationId" .= (fromSqlKey hqId :: Int64)
                        , "assignedToId" .= (fromSqlKey supUid :: Int64)
                        , "priorityId" .= highRaw
                        , "responseTimeMins" .= (30 :: Int)
                        , "resolutionTimeMins" .= (90 :: Int)
                        , "createdAt" .= ("2026-09-15T10:00:00Z" :: Text)
                        ]
            statusIs 201

            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "subject" .= ("Supervisor laptop swap" :: Text)
                        , "requesterId" .= (fromSqlKey coraUid :: Int64)
                        , "siteLocationId" .= (fromSqlKey northId :: Int64)
                        , "statusId" .= resolvedRaw
                        , "createdAt" .= ("2026-09-16T10:00:00Z" :: Text)
                        ]
            statusIs 201

            -- Calendar statistics with period summary
            request $ do
                setMethod "GET"
                setUrl ApiStatsCalendarR
                addGetParam "start" "2026-09-01"
                addGetParam "end" "2026-09-30"
            statusIs 200
            bodyContains "\"totalTickets\":2"
            bodyContains "\"openTickets\":1"
            bodyContains "\"resolvedTickets\":1"
            bodyContains "\"busiestDate\":\"2026-09-15\""
            bodyContains "\"avgResponseTimeMins\":30"

            -- Calendar honors the siteLocationId filter
            request $ do
                setMethod "GET"
                setUrl ApiStatsCalendarR
                addGetParam "start" "2026-09-01"
                addGetParam "end" "2026-09-30"
                addGetParam "siteLocationId" (tshow (fromSqlKey hqId :: Int64))
            statusIs 200
            bodyContains "\"totalTickets\":1"

            -- Breakdown reports across sites, companies, agents, statuses, priorities
            request $ do
                setMethod "GET"
                setUrl ApiStatsReportsR
                addGetParam "start" "2026-09-01"
                addGetParam "end" "2026-09-30"
            statusIs 200
            bodyContains "\"bySiteLocation\""
            bodyContains "\"byCompany\""
            bodyContains "\"byAgent\""
            bodyContains "\"byStatus\""
            bodyContains "\"byPriority\""
            bodyContains "Headquarters"
            bodyContains "North Campus"
            bodyContains "SimpleTickets HQ"
            bodyContains "Sam Supervisor"

            -- Formula-safe CSV export
            request $ do
                setMethod "GET"
                setUrl ApiStatsReportsCsvR
                addGetParam "start" "2026-09-01"
                addGetParam "end" "2026-09-30"
            statusIs 200
            bodyContains "Ticket ID,Subject,Status,Priority"
            bodyContains "Supervisor outage report"

            -- Impersonation is admin-only
            request $ do
                setMethod "POST"
                setUrl ApiAdminImpersonateR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["targetUserId" .= (fromSqlKey coraUid :: Int64)]
            statusIs 403

            logoutViaApi

        it "supports admin company/site/account management and audited impersonation" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            mAdminUser <- runDB $ getBy (UniqueUserEmail adminEmail)
            adminUid <- case mAdminUser of
                Just (Entity k _) -> return k
                Nothing -> error "Bootstrap admin missing"

            mHQ <- runDB $ getBy (UniqueSiteLocationCode "HQ")
            hqRaw <- case mHQ of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded HQ site location"
            mCustRole <- runDB $ getBy (UniqueRoleCode "customer")
            custRoleRaw <- case mCustRole of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded customer role"
            mAgentRole <- runDB $ getBy (UniqueRoleCode "agent")
            agentRoleRaw <- case mAgentRole of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded agent role"
            mAdminRole <- runDB $ getBy (UniqueRoleCode "admin")
            adminRoleRaw <- case mAdminRole of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded admin role"

            request $ do
                setMethod "PATCH"
                setUrl (ApiAdminUserR adminUid)
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["roleIds" .= [custRoleRaw]]
            statusIs 400
            bodyContains "last active admin"
            get ApiAuthMeR
            statusIs 200
            bodyContains "accounts.manage"

            -- Create a Company with a normalized primary office Address
            request $ do
                setMethod "POST"
                setUrl ApiCompaniesR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "name" .= ("Westwind Logistics" :: Text)
                        , "email" .= ("ops@westwind.example.org" :: Text)
                        , "primaryAddress"
                            .= object
                                [ "line1" .= ("9 Harbor Way" :: Text)
                                , "city" .= ("Seattle" :: Text)
                                , "state" .= ("WA" :: Text)
                                , "postalCode" .= ("98101" :: Text)
                                , "country" .= ("US" :: Text)
                                , "timezone" .= ("America/Los_Angeles" :: Text)
                                ]
                        ]
            statusIs 201
            bodyContains "Westwind Logistics"

            mWestComp <- runDB $ getBy (UniqueCompanyName "Westwind Logistics")
            westCompRaw <- case mWestComp of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Westwind Logistics company missing"

            -- Create a SiteLocation under the new Company with its own Address
            request $ do
                setMethod "POST"
                setUrl ApiAdminSiteLocationsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "companyId" .= westCompRaw
                        , "code" .= ("WEST" :: Text)
                        , "name" .= ("West Dock" :: Text)
                        , "isPrimaryOffice" .= True
                        , "address"
                            .= object
                                [ "line1" .= ("9 Harbor Way Pier 2" :: Text)
                                , "city" .= ("Seattle" :: Text)
                                , "state" .= ("WA" :: Text)
                                , "postalCode" .= ("98101" :: Text)
                                , "country" .= ("US" :: Text)
                                , "timezone" .= ("America/Los_Angeles" :: Text)
                                ]
                        ]
            statusIs 201
            bodyContains "\"code\":\"WEST\""

            mWestSite <- runDB $ getBy (UniqueSiteLocationCode "WEST")
            westSiteRaw <- case mWestSite of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "WEST site location missing"

            -- Create a customer account with a single company and site
            request $ do
                setMethod "POST"
                setUrl ApiAdminUsersR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "firstName" .= ("Nina" :: Text)
                        , "lastName" .= ("Ng" :: Text)
                        , "email" .= ("nina.ng@example.org" :: Text)
                        , "password" .= ("NinaPass12345!" :: Text)
                        , "roleId" .= custRoleRaw
                        , "companyId" .= westCompRaw
                        , "siteLocationIds" .= ([westSiteRaw] :: [Int64])
                        , "primarySiteLocationId" .= westSiteRaw
                        ]
            statusIs 201
            bodyContains "nina.ng@example.org"

            mNina <- runDB $ getBy (UniqueUserEmail "nina.ng@example.org")
            ninaUid <- case mNina of
                Just (Entity k _) -> return k
                Nothing -> error "Nina missing after admin creation"

            -- Create an agent assigned to multiple sites with a primary selection
            request $ do
                setMethod "POST"
                setUrl ApiAdminUsersR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "firstName" .= ("Art" :: Text)
                        , "lastName" .= ("Agent" :: Text)
                        , "email" .= ("art.agent2@example.org" :: Text)
                        , "password" .= ("ArtPass12345!" :: Text)
                        , "roleIds" .= [custRoleRaw, agentRoleRaw, agentRoleRaw]
                        , "companyId" .= westCompRaw
                        , "siteLocationIds" .= ([westSiteRaw, hqRaw] :: [Int64])
                        , "primarySiteLocationId" .= hqRaw
                        ]
            statusIs 201

            mArt <- runDB $ getBy (UniqueUserEmail "art.agent2@example.org")
            artUid <- case mArt of
                Just (Entity k _) -> return k
                Nothing -> error "Art missing after admin creation"
            memberships <- runDB $ selectList [MembershipUserId ==. artUid] []
            liftIO
                $ sort (map (fromSqlKey . membershipRoleId . entityVal) memberships)
                `shouldBe` sort [custRoleRaw, agentRoleRaw]
            let setRoles :: [Int64] -> YesodExample App ()
                setRoles roles = request $ do
                    setMethod "PATCH"
                    setUrl (ApiAdminUserR artUid)
                    addTokenFromCookie
                    addRequestHeader ("Content-Type", "application/json")
                    setRequestBody $ encode $ object ["roleIds" .= (roles :: [Int64])]
            setRoles [custRoleRaw]
            statusIs 200
            loginViaApi "art.agent2@example.org" "ArtPass12345!"
            get ApiAuthMeR
            statusIs 200
            bodyNotContains "tickets.view_all"
            loginViaApi adminEmail adminPass
            (allAfterRevoke, activeAfterRevoke) <- runDB $ do
                allRows <- selectList [MembershipUserId ==. artUid] []
                active <- loadActiveMemberships artUid
                pure (allRows, active)
            liftIO $ do
                length allAfterRevoke `shouldBe` 2
                map (membershipRoleId . entityVal) activeAfterRevoke `shouldBe` [toSqlKey custRoleRaw]
            setRoles [custRoleRaw]
            statusIs 200
            unchangedCount <- runDB $ count [MembershipUserId ==. artUid]
            liftIO $ unchangedCount `shouldBe` 2
            setRoles [custRoleRaw, agentRoleRaw]
            statusIs 200
            loginViaApi "art.agent2@example.org" "ArtPass12345!"
            get ApiAuthMeR
            statusIs 200
            bodyContains "tickets.view_all"
            loginViaApi adminEmail adminPass
            regranted <-
                runDB
                    $ selectList
                        [MembershipUserId ==. artUid, MembershipRoleId ==. toSqlKey agentRoleRaw]
                        [Asc MembershipId]
            liftIO $ do
                length regranted `shouldBe` 2
                map (isJust . membershipRevokedAt . entityVal) regranted `shouldBe` [True, False]

            artLinks <- runDB $ selectList [UserSiteLocationUserId ==. artUid] []
            liftIO $ do
                length artLinks `shouldBe` (2 :: Int)
                sort (map (userSiteLocationIsPrimary . entityVal) artLinks) `shouldBe` ([False, True] :: [Bool])

            -- Roles & permissions matrix is readable
            get ApiAdminRolesR
            statusIs 200
            bodyContains "\"permissionCodes\""
            bodyContains "tickets.view_all"
            bodyContains "accounts.impersonate"

            -- The admin role must retain accounts.manage
            request $ do
                setMethod "PATCH"
                setUrl $ ApiAdminRolePermissionsR (toSqlKey adminRoleRaw :: RoleId)
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        ["permissionCodes" .= (["tickets.create"] :: [Text])]
            statusIs 400
            bodyContains "accounts.manage"

            -- Agent role permissions can be updated
            request $ do
                setMethod "PATCH"
                setUrl $ ApiAdminRolePermissionsR (toSqlKey agentRoleRaw :: RoleId)
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        ["permissionCodes" .= (["tickets.create", "tickets.view_all", "tickets.manage"] :: [Text])]
            statusIs 200
            bodyContains "\"permissionCodes\""

            -- Impersonate Nina with a reason
            request $ do
                setMethod "POST"
                setUrl ApiAdminImpersonateR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "targetUserId" .= (fromSqlKey ninaUid :: Int64)
                        , "reason" .= ("Supporting Nina during outage" :: Text)
                        ]
            statusIs 200
            bodyContains "\"impersonating\":true"
            bodyContains "nina.ng@example.org"

            -- While impersonating: customer-scoped ticket access only
            get ApiTicketsR
            statusIs 200

            -- While impersonating: reports and admin APIs are blocked
            get ApiStatsReportsR
            statusIs 403
            get ApiAdminUsersR
            statusIs 403

            -- Nested impersonation is rejected
            request $ do
                setMethod "POST"
                setUrl ApiAdminImpersonateR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["targetUserId" .= (fromSqlKey adminUid :: Int64)]
            statusIs 403
            bodyContains "Stop impersonating"

            -- Stop impersonating restores the admin actor session
            request $ do
                setMethod "POST"
                setUrl ApiAuthImpersonateStopR
                addTokenFromCookie
            statusIs 200
            bodyContains "\"impersonating\":false"
            bodyContains (unpack adminEmail)

            -- Admin access is restored
            get ApiAdminUsersR
            statusIs 200
            get ApiStatsReportsR
            statusIs 200

            -- Self-impersonation is rejected
            request $ do
                setMethod "POST"
                setUrl ApiAdminImpersonateR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["targetUserId" .= (fromSqlKey adminUid :: Int64)]
            statusIs 400
            bodyContains "your own account"

            -- Impersonation audit log includes actor, target, and reason
            get ApiAdminImpersonationLogsR
            statusIs 200
            bodyContains (unpack adminEmail)
            bodyContains "nina.ng@example.org"
            bodyContains "Supporting Nina during outage"

            -- The audit row records the actor, target, and a stamped endedAt
            mLog <- runDB $ selectFirst [ImpersonationLogTargetUserId ==. ninaUid] []
            liftIO $ case mLog of
                Just (Entity _ l) -> do
                    impersonationLogActorUserId l `shouldBe` adminUid
                    impersonationLogTargetUserId l `shouldBe` ninaUid
                    impersonationLogReason l `shouldBe` Just "Supporting Nina during outage"
                    impersonationLogEndedAt l `shouldSatisfy` isJust
                Nothing -> expectationFailure "Impersonation audit log entry missing"

            logoutViaApi
