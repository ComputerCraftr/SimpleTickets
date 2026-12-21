{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.CalendarStatsSpec (spec) where

import Data.Aeson (encode, object, (.=))
import Database.Persist.Sql (fromSqlKey)
import Handler.Api.ReportPolicy (maxStatsCsvRows)
import TestImport

spec :: Spec
spec = withApp $ do
    describe "Calendar Statistics API" $ do
        it "requires authentication" $ do
            get ApiStatsCalendarR
            statusIs 401
            get ApiStatsReportsR
            statusIs 401
            get ApiStatsReportsCsvR
            statusIs 401

        it "shares the date boundary across statistics and CSV" $ do
            (email, password) <- liftIO adminCredentials
            loginViaApi email password
            forM_ [ApiStatsCalendarR, ApiStatsReportsR, ApiStatsReportsCsvR] $ \route -> do
                get (route, [("start", "2023-01-01"), ("end", "2025-01-01")])
                statusIs 200
                get (route, [("start", "2022-12-31"), ("end", "2025-01-01")])
                statusIs 400
                bodyContains "731 days"

        it "aggregates daily counts and period summary across a date range" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            mResolved <- runDB $ getBy (UniqueTicketStatusCode "resolved")
            resolvedId <- case mResolved of
                Just (Entity k _) -> return (fromSqlKey k)
                Nothing -> error "Missing seeded resolved status"

            mHigh <- runDB $ getBy (UniqueTicketPriorityName "High")
            highId <- case mHigh of
                Just (Entity k _) -> return (fromSqlKey k)
                Nothing -> error "Missing seeded High priority"

            mHQ <- runDB $ getBy (UniqueSiteLocationCode "HQ")
            hqRaw <- case mHQ of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded HQ site location"

            mNorth <- runDB $ getBy (UniqueSiteLocationCode "NORTH")
            northRaw <- case mNorth of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded NORTH site location"

            mComp <- runDB $ getBy (UniqueCompanyName "SimpleTickets HQ")
            compRaw <- case mComp of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded SimpleTickets HQ company"

            let ticket1 =
                    object
                        [ "subject" .= ("Morning outage" :: Text)
                        , "siteLocationId" .= hqRaw
                        , "priorityId" .= highId
                        , "responseTimeMins" .= (10 :: Int)
                        , "resolutionTimeMins" .= (60 :: Int)
                        , "createdAt" .= ("2026-09-10T09:00:00Z" :: Text)
                        ]
                ticket2 =
                    object
                        [ "subject" .= ("Password help" :: Text)
                        , "siteLocationId" .= northRaw
                        , "statusId" .= resolvedId
                        , "responseTimeMins" .= (20 :: Int)
                        , "resolutionTimeMins" .= (40 :: Int)
                        , "createdAt" .= ("2026-09-10T14:00:00Z" :: Text)
                        ]

            forM_ [ticket1, ticket2] $ \payload -> do
                request $ do
                    setMethod "POST"
                    setUrl ApiTicketsR
                    addTokenFromCookie
                    addRequestHeader ("Content-Type", "application/json")
                    setRequestBody $ encode payload
                statusIs 201

            request $ do
                setMethod "GET"
                setUrl ApiStatsCalendarR
                addGetParam "start" "2026-09-01"
                addGetParam "end" "2026-09-30"

            statusIs 200
            bodyContains "\"totalTickets\":2"
            bodyContains "\"openTickets\":1"
            bodyContains "\"resolvedTickets\":1"
            bodyContains "\"highPriorityTickets\":1"
            bodyContains "\"busiestDate\":\"2026-09-10\""
            bodyContains "\"busiestDayCount\":2"
            bodyContains "\"avgResponseTimeMins\":15"

            -- Site location filter narrows to a single ticket
            request $ do
                setMethod "GET"
                setUrl ApiStatsCalendarR
                addGetParam "start" "2026-09-01"
                addGetParam "end" "2026-09-30"
                addGetParam "siteLocationId" (tshow hqRaw)
            statusIs 200
            bodyContains "\"totalTickets\":1"

            -- Company filter resolves through the site locations' primary company
            request $ do
                setMethod "GET"
                setUrl ApiStatsCalendarR
                addGetParam "start" "2026-09-01"
                addGetParam "end" "2026-09-30"
                addGetParam "companyId" (tshow compRaw)
            statusIs 200
            bodyContains "\"totalTickets\":2"

        it "returns 400 when start date is after end date" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            request $ do
                setMethod "GET"
                setUrl ApiStatsCalendarR
                addGetParam "start" "2026-10-01"
                addGetParam "end" "2026-09-01"
            statusIs 400

        it "serves site/company/agent breakdown reports and formula-safe CSV" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            mResolved <- runDB $ getBy (UniqueTicketStatusCode "resolved")
            resolvedRaw <- case mResolved of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded resolved status"

            mHQ <- runDB $ getBy (UniqueSiteLocationCode "HQ")
            hqRaw <- case mHQ of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded HQ site location"

            mNorth <- runDB $ getBy (UniqueSiteLocationCode "NORTH")
            northRaw <- case mNorth of
                Just (Entity k _) -> return (fromSqlKey k :: Int64)
                Nothing -> error "Missing seeded NORTH site location"

            let octTickets =
                    [ object
                        [ "subject" .= ("October report alpha" :: Text)
                        , "siteLocationId" .= hqRaw
                        , "responseTimeMins" .= (5 :: Int)
                        , "resolutionTimeMins" .= (15 :: Int)
                        , "createdAt" .= ("2026-10-05T09:00:00Z" :: Text)
                        ]
                    , object
                        [ "subject" .= ("October report beta" :: Text)
                        , "siteLocationId" .= northRaw
                        , "statusId" .= resolvedRaw
                        , "createdAt" .= ("2026-10-06T10:00:00Z" :: Text)
                        ]
                    , object
                        [ "subject" .= ("=SUM(A1)" :: Text)
                        , "createdAt" .= ("2026-10-07T11:00:00Z" :: Text)
                        ]
                    ]

            forM_ octTickets $ \payload -> do
                request $ do
                    setMethod "POST"
                    setUrl ApiTicketsR
                    addTokenFromCookie
                    addRequestHeader ("Content-Type", "application/json")
                    setRequestBody $ encode payload
                statusIs 201

            request $ do
                setMethod "GET"
                setUrl ApiStatsReportsR
                addGetParam "start" "2026-10-01"
                addGetParam "end" "2026-10-31"
            statusIs 200
            bodyContains "\"totalTickets\":3"
            bodyContains "\"bySiteLocation\""
            bodyContains "\"byCompany\""
            bodyContains "\"byAgent\""
            bodyContains "\"byStatus\""
            bodyContains "\"byPriority\""
            bodyContains "Headquarters"
            bodyContains "North Campus"
            bodyContains "Unassigned"
            bodyContains "SimpleTickets HQ"

            -- CSV export neutralizes formula-injection prefixes
            request $ do
                setMethod "GET"
                setUrl ApiStatsReportsCsvR
                addGetParam "start" "2026-10-01"
                addGetParam "end" "2026-10-31"
            statusIs 200
            bodyContains "Ticket ID,Subject,Status,Priority,Site Code,Site Name,Company"
            bodyContains "October report alpha"
            bodyContains "'=SUM(A1)"

            let exportOctober = get (ApiStatsReportsCsvR, [("start", "2026-10-01"), ("end", "2026-10-31")])
            sample <- runDB $ do
                Just (Entity _ t) <- selectFirst ([] :: [Filter Ticket]) []
                insertMany_ (replicate (maxStatsCsvRows - length octTickets) t)
                pure t
            exportOctober
            statusIs 200
            runDB $ insert_ sample
            exportOctober
            statusIs 413
            bodyContains "Narrow the date range"
