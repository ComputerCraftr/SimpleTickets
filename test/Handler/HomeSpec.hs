{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.HomeSpec (spec) where

import TestImport

spec :: Spec
spec = withApp $ do
    describe "CSRF bootstrap" $ do
        it "returns the token names" $ do
            get ApiCsrfR
            statusIs 200
            bodyContains "\"cookie\":\"XSRF-TOKEN\""
            bodyContains "\"header\":\"x-xsrf-token\""

        it "leaves the home page to NGINX" $ do
            get HomeR
            statusIs 404

    describe "Health and lookup endpoints" $ do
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
