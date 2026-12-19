{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
module Handler.HomeSpec (spec) where

import TestImport

spec :: Spec
spec = withApp $ do
    describe "SPA shell and health endpoints" $ do
        it "serves the Vue SPA shell at /" $ do
            get HomeR
            statusIs 200
            bodyContains "SimpleTickets"
            bodyContains "csrf-header"
            bodyContains "darkreader-lock"
            bodyContains "https://www.enable-javascript.com/"

        it "serves the SPA shell on /tickets and /calendar" $ do
            get TicketsPageR
            statusIs 200
            get CalendarPageR
            statusIs 200

        it "returns 200 OK from /api/health" $ do
            get ApiHealthR
            statusIs 200
            bodyContains "\"status\":\"ok\""

        it "returns seeded lookup metadata from /api/meta" $ do
            get ApiMetaR
            statusIs 200
            bodyContains "Active"
            bodyContains "Urgent"
            bodyContains "Support"
            bodyContains "EventInfo"
