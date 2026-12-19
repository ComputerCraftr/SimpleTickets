{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
module Handler.TicketsApiSpec (spec) where

import Data.Aeson (encode, object, (.=))
import Database.Persist.Sql (fromSqlKey)
import TestImport

spec :: Spec
spec = withApp $ do
    describe "Tickets REST API" $ do
        it "creates, searches via PostgreSQL FTS, updates, replies to, and deletes a ticket" $ do
            -- Prime CSRF cookie
            get ApiHealthR
            statusIs 200

            -- 1. Create a ticket
            let createBody = object
                    [ "subject"           .= ("Chromebook password reset" :: Text)
                    , "body"              .= ("Student cannot log into classroom Chromebook" :: Text)
                    , "customerFirstName" .= ("Alex" :: Text)
                    , "customerLastName"  .= ("Customer" :: Text)
                    , "customerEmail"     .= ("alex@example.org" :: Text)
                    , "tags"              .= (["hardware", "login"] :: [Text])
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

            -- Grab created TicketId from DB
            tickets <- runDB $ selectList ([] :: [Filter Ticket]) [Asc TicketId]
            Entity tid _ <- case tickets of
                [ent] -> return ent
                _     -> error "Expected exactly 1 ticket in test DB"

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

            -- 4. Post a Note reply thread
            let replyBody = object
                    [ "body"           .= ("Reset completed in admin console" :: Text)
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

            -- 5. Update status to Resolved (generates EventInfo thread)
            mResolved <- runDB $ getBy (UniqueTicketStatusCode "resolved")
            resolvedId <- case mResolved of
                Just (Entity k _) -> return (fromSqlKey k)
                Nothing           -> error "Missing seeded resolved status"

            let patchBody = object [ "statusId" .= resolvedId ]
            request $ do
                setMethod "PATCH"
                setUrl $ ApiTicketR tid
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode patchBody
            statusIs 200
            bodyContains "Resolved"
            bodyContains "Status changed to Resolved"

            -- 6. Verify detail endpoint includes tags and threads
            get $ ApiTicketR tid
            statusIs 200
            bodyContains "Reset completed in admin console"
            bodyContains "EventInfo"

            -- 7. Delete ticket
            request $ do
                setMethod "DELETE"
                setUrl $ ApiTicketR tid
                addTokenFromCookie
            statusIs 204

            get $ ApiTicketR tid
            statusIs 404

        it "rejects ticket creation with an empty subject" $ do
            get ApiHealthR
            statusIs 200

            let badBody = object [ "subject" .= ("   " :: Text) ]
            request $ do
                setMethod "POST"
                setUrl ApiTicketsR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode badBody
            statusIs 400
