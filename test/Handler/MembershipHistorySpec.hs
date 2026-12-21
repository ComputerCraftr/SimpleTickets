{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.MembershipHistorySpec (spec) where

import TestImport

spec :: Spec
spec = withApp $ describe "Membership history" $ do
    it "selects intervals overlapping the UTC day without authorizing past grants" $ do
        let email = "history@example.org"
            midnight d = UTCTime (fromGregorian 2025 1 d) 0
            noon = UTCTime (fromGregorian 2025 1 2) 43200
        uid <- createUserWithRole email "History" "Viewer" "customer" Nothing []
        runDB $ do
            Just (Entity rid _) <- getBy (UniqueRoleCode "finance")
            insertMany_
                [ Membership uid rid (midnight 1) (Just $ midnight 2) True
                , Membership uid rid noon (Just $ midnight 3) False
                , Membership uid rid (midnight 3) (Just $ midnight 4) False
                ]
        (admin, pw) <- liftIO adminCredentials
        loginViaApi admin pw
        let route = ApiMembershipsR uid
        get (route, [("start", "2025-01-02"), ("end", "2025-01-02")])
        statusIs 200
        bodyContains "Finance"
        bodyContains "2025-01-02T12:00:00"
        bodyNotContains "2025-01-01T00"
        bodyNotContains "2025-01-04T00"
        get (route, [("start", "2025-01-01"), ("end", "2025-01-01")])
        bodyContains "\"imported\":true"
        get (route, [("start", "2025-01-04"), ("end", "2025-01-04")])
        bodyContains "\"items\":[]"
        get (route, [("start", "2025-01-05"), ("end", "2025-01-04")])
        statusIs 400
        get (route, [("start", "2025-02-29")])
        statusIs 400
        logoutViaApi
        loginViaApi email "RbacTestPass1!"
        get route
        statusIs 403
        get (ApiDepreciationR, [("start", "2025-01-02"), ("end", "2025-01-02")])
        statusIs 403
