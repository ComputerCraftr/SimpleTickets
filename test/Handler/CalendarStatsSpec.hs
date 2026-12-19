{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
module Handler.CalendarStatsSpec (spec) where

import Data.Aeson (encode, object, (.=))
import Database.Persist.Sql (fromSqlKey)
import TestImport

spec :: Spec
spec = withApp $ do
    describe "Calendar Statistics API" $ do
        it "aggregates daily counts and period summary across a date range" $ do
            get ApiHealthR
            statusIs 200

            mResolved <- runDB $ getBy (UniqueTicketStatusCode "resolved")
            resolvedId <- case mResolved of
                Just (Entity k _) -> return (fromSqlKey k)
                Nothing           -> error "Missing seeded resolved status"

            mHigh <- runDB $ getBy (UniqueTicketPriorityName "High")
            highId <- case mHigh of
                Just (Entity k _) -> return (fromSqlKey k)
                Nothing           -> error "Missing seeded High priority"

            let ticket1 = object
                    [ "subject"            .= ("Morning outage" :: Text)
                    , "priorityId"         .= highId
                    , "responseTimeMins"   .= (10 :: Int)
                    , "resolutionTimeMins" .= (60 :: Int)
                    , "createdAt"          .= ("2026-09-10T09:00:00Z" :: Text)
                    ]
                ticket2 = object
                    [ "subject"            .= ("Password help" :: Text)
                    , "statusId"           .= resolvedId
                    , "responseTimeMins"   .= (20 :: Int)
                    , "resolutionTimeMins" .= (40 :: Int)
                    , "createdAt"          .= ("2026-09-10T14:00:00Z" :: Text)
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

        it "returns 400 when start date is after end date" $ do
            request $ do
                setMethod "GET"
                setUrl ApiStatsCalendarR
                addGetParam "start" "2026-10-01"
                addGetParam "end" "2026-09-01"
            statusIs 400
