{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.TicketsApiSpec (spec) where

import Data.Aeson (encode, object, (.=))
import Data.Time (addDays)
import Database.Persist.Sql (fromSqlKey)
import TestImport

spec :: Spec
spec = withApp $ do
    describe "Tickets REST API" $ do
        it "requires authentication before listing tickets" $ do
            get ApiTicketsR
            statusIs 401

        it "creates, searches via PostgreSQL FTS, updates, replies to, and deletes a ticket" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            mHQ <- runDB $ getBy (UniqueSiteLocationCode "HQ")
            hqRaw <- case mHQ of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded HQ site location"

            -- 1. Create a ticket referencing the normalized HQ site location
            let createBody =
                    object
                        [ "subject" .= ("Chromebook password reset" :: Text)
                        , "body" .= ("Student cannot log into classroom Chromebook" :: Text)
                        , "customerFirstName" .= ("Alex" :: Text)
                        , "customerLastName" .= ("Customer" :: Text)
                        , "customerEmail" .= ("alex@example.org" :: Text)
                        , "siteLocationId" .= hqRaw
                        , "tags" .= (["hardware", "login"] :: [Text])
                        ]

            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode createBody

            statusIs 201
            bodyContains "Chromebook password reset"
            bodyContains "Alex Customer"
            bodyContains "hardware"
            bodyContains "\"siteLocationCode\":\"HQ\""
            bodyContains "\"siteLocationName\":\"Headquarters\""

            -- Grab created TicketId from DB
            tickets <- runDB $ selectList ([] :: [Filter Ticket]) [Asc TicketId]
            Entity tid _ <- case tickets of
                [ent] -> return ent
                _ -> error "Expected exactly 1 ticket in test DB"

            -- 2. Full-text search by subject
            request $ do
                setMethod "GET"
                setUrl ApiTicketsR
                addGetParam "subject" "password"
            statusIs 200
            bodyContains "Chromebook password reset"

            -- 3. Full-text search by thread body
            request $ do
                setMethod "GET"
                setUrl ApiTicketsR
                addGetParam "body" "classroom"
            statusIs 200
            bodyContains "Chromebook password reset"

            -- 4. Search by normalized site location filter
            request $ do
                setMethod "GET"
                setUrl ApiTicketsR
                addGetParam "siteLocationId" (tshow hqRaw)
            statusIs 200
            bodyContains "Chromebook password reset"

            -- 5. Post a Note reply thread
            let replyBody =
                    object
                        [ "body" .= ("Reset completed in admin console" :: Text)
                        , "threadTypeName" .= ("Note" :: Text)
                        ]
            request $ do
                setMethod "POST"
                setUrl $ ApiTicketThreadsR tid
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode replyBody
            statusIs 201
            bodyContains "Reset completed in admin console"

            -- 6. Update status to Resolved (generates EventInfo thread)
            mResolved <- runDB $ getBy (UniqueTicketStatusCode "resolved")
            resolvedId <- case mResolved of
                Just (Entity k _) -> return (fromSqlKey k)
                Nothing -> error "Missing seeded resolved status"

            let patchBody = object ["statusId" .= resolvedId]
            request $ do
                setMethod "PATCH"
                setUrl $ ApiTicketR tid
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode patchBody
            statusIs 200
            bodyContains "Resolved"
            bodyContains "Status changed to Resolved"

            -- 7. Verify detail endpoint includes tags and threads
            get $ ApiTicketR tid
            statusIs 200
            bodyContains "Reset completed in admin console"
            bodyContains "EventInfo"

            -- 8. Delete ticket
            request $ do
                setMethod "DELETE"
                setUrl $ ApiTicketR tid
                addTokenFromCookie
            statusIs 204

            get $ ApiTicketR tid
            statusIs 404

        it "rejects stale selections without changing ticket data" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass
            let send method route payload = request $ do
                    setMethod method
                    setUrl route
                    addTokenFromCookie
                    addRequestHeader ("Content-Type", "application/json")
                    setRequestBody $ encode payload
            send "POST" ApiTicketsR
                $ object ["subject" .= ("Bad reference" :: Text), "priorityId" .= (999999 :: Int)]
            statusIs 400
            send "POST" ApiTicketsR
                $ object ["subject" .= ("Wrong role" :: Text), "customerEmail" .= adminEmail]
            statusIs 400
            (sid, other) <- runDB $ do
                Just (Entity sid site) <- getBy (UniqueSiteLocationCode "HQ")
                company <- getJust (siteLocationCompanyId site)
                other <- insert company{companyName = "Second company"}
                pure (sid, other)
            send "POST" ApiTicketsR
                $ object
                    ["subject" .= ("Wrong site" :: Text), "siteLocationId" .= sid, "companyId" .= other]
            statusIs 400
            countAfterBad <- runDB $ count ([] :: [Filter Ticket])
            liftIO $ countAfterBad `shouldBe` 0
            send "POST" ApiTicketsR $ object ["subject" .= ("Valid reference" :: Text)]
            statusIs 201
            entries <- runDB $ selectList ([] :: [Filter Ticket]) []
            let tid = case entries of
                    [Entity key _] -> key
                    _ -> error "Expected one ticket"
            send "PATCH" (ApiTicketR tid)
                $ object ["subject" .= ("Must not save" :: Text), "statusId" .= (999999 :: Int)]
            statusIs 400
            unchanged <- runDB $ getJust tid
            liftIO $ ticketSubject unchanged `shouldBe` "Valid reference"
            send "POST" (ApiTicketThreadsR tid)
                $ object ["body" .= ("Message" :: Text), "threadTypeName" .= ("Missing type" :: Text)]
            statusIs 400
            threads <- runDB $ count [TicketThreadTicketId ==. tid]
            liftIO $ threads `shouldBe` 0

        it "filters thread history by inclusive UTC day boundaries" $ do
            (email, password) <- liftIO adminCredentials
            loginViaApi email password
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["subject" .= ("History" :: Text)]
            statusIs 201
            tid <- runDB $ do
                Just (Entity tid _) <- selectFirst ([] :: [Filter Ticket]) []
                pure tid
            request $ do
                setMethod "POST"
                setUrl (ApiTicketThreadsR tid)
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["body" .= ("Today event" :: Text)]
            statusIs 201
            today <- utctDay <$> liftIO getCurrentTime
            let tomorrow = addDays 1 today
            get (ApiTicketR tid, [("start", tshow today), ("end", tshow today)])
            statusIs 200
            bodyContains "Today event"
            get (ApiTicketR tid, [("start", tshow tomorrow), ("end", tshow tomorrow)])
            statusIs 200
            bodyNotContains "Today event"
            get (ApiTicketR tid, [("start", tshow tomorrow), ("end", tshow today)])
            statusIs 400

        it "rejects ticket creation with an empty subject" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            let badBody = object ["subject" .= ("   " :: Text)]
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode badBody
            statusIs 400

        it "hydrates normalized requester and site address fields on ticket DTOs" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            mHQ <- runDB $ getBy (UniqueSiteLocationCode "HQ")
            hqRaw <- case mHQ of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded HQ site location"

            mComp <- runDB $ getBy (UniqueCompanyName "SimpleTickets HQ")
            compRaw <- case mComp of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded SimpleTickets HQ company"

            adaUid <-
                createUserWithRole
                    "ada.hydration@example.org"
                    "Ada"
                    "Hydration"
                    "customer"
                    (Just compRaw)
                    []

            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody
                    $ encode
                    $ object
                        [ "subject" .= ("Normalized hydration check" :: Text)
                        , "requesterId" .= (fromSqlKey adaUid :: Int64)
                        , "siteLocationId" .= hqRaw
                        ]
            statusIs 201
            bodyContains ("\"requesterId\":" ++ show (fromSqlKey adaUid :: Int64))
            bodyContains "\"customerName\":\"Ada Hydration\""
            bodyContains "\"customerEmail\":\"ada.hydration@example.org\""
            bodyContains ("\"companyId\":" ++ show compRaw)
            bodyContains "\"companyName\":\"SimpleTickets HQ\""
            bodyContains "\"siteLocationCode\":\"HQ\""
            bodyContains "\"siteLocationName\":\"Headquarters\""
            bodyContains "\"siteAddressSummary\":\"100 Main Plaza, Suite 400, Denver, CO, 80202, US\""
