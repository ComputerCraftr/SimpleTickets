{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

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

        it "serves the SPA shell on /tickets, /calendar, /login, /signup, and /admin" $ do
            get TicketsPageR
            statusIs 200
            get CalendarPageR
            statusIs 200
            get LoginPageR
            statusIs 200
            get SignupPageR
            statusIs 200
            get AdminPageR
            statusIs 200

        it "returns 200 OK from /api/health" $ do
            get ApiHealthR
            statusIs 200
            bodyContains "\"status\":\"ok\""

        it "returns 401 from /api/meta when logged out" $ do
            get ApiMetaR
            statusIs 401

        it "returns seeded lookup metadata from /api/meta when authenticated" $ do
            (adminEmail, adminPass) <- liftIO adminCredentials
            loginViaApi adminEmail adminPass

            get ApiMetaR
            statusIs 200
            bodyContains "Active"
            bodyContains "Urgent"
            bodyContains "Support"
            bodyContains "EventInfo"
            bodyContains "siteLocations"
            bodyContains "SimpleTickets HQ"
            bodyContains "Headquarters"
            bodyContains "\"roleCode\":\"admin\""

        it "returns active site locations from the public /api/site-locations lookup" $ do
            get ApiSiteLocationsR
            statusIs 200
            bodyContains "Headquarters"
            bodyContains "North Campus"
            bodyContains "\"addressSummary\""
