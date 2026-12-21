{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.InventorySpec (spec) where

import Data.Aeson (encode, object, (.=))
import qualified Data.Text as T
import Database.Depreciation
import Database.Persist.Sql (fromSqlKey, toSqlKey)
import TestImport

spec :: Spec
spec = do
    describe "Asset ledger" $ do
        let jan = fromGregorian 2025 1 1
            end = fromGregorian 2025 1 31
            apr = fromGregorian 2025 4 1
            north = toSqlKey 1
            south = toSqlKey 2
            initial =
                AssetEvent
                    (toSqlKey 1)
                    (toSqlKey 1)
                    Nothing
                    (UTCTime jan 0)
                    jan
                    "value"
                    ""
                    north
                    Nothing
                    (Just 365000)
                    (Just 365)
                    (Just 0)
                    (Just "USD")
            late =
                initial
                    { assetEventKind = "approve"
                    , assetEventAmount = Just 36500
                    , assetEventRecorded = UTCTime (fromGregorian 2025 2 2) 0
                    }
        it "preserves original values after backdated approvals" $ do
            let es = [initial, late]
            fmap book (valuation end (knownAt end es)) `shouldBe` Just 334000
            let checkpoint = snapshot (toSqlKey 1) end es
            replay [checkpoint] end es `shouldBe` valuation end es
            replay [checkpoint] apr [initial] `shouldBe` valuation apr [initial]
            fmap book (valuation end es) `shouldBe` Just 300600
            fmap book (valuation (fromGregorian 2025 12 31) es) `shouldBe` Just 0
        it "splits on receipt without counting the acceptance day twice" $ do
            let es =
                    [ initial{assetEventKind = "register"}
                    , initial
                        { assetEventSite = south
                        , assetEventEffective = fromGregorian 2025 4 16
                        , assetEventKind = "accept"
                        }
                    ]
            allocations apr (fromGregorian 2025 4 30) es
                `shouldBe` [ (north, Nothing, apr, fromGregorian 2025 4 15)
                           , (south, Nothing, fromGregorian 2025 4 16, fromGregorian 2025 4 30)
                           ]
    withApp $ describe "Inventory API" $ do
        it "enforces the report date span for summary, detail and exports" $ do
            (email, password) <- liftIO adminCredentials
            loginViaApi email password
            let params start extra = [("start", start), ("end", "2025-01-01")] ++ extra
            get (ApiDepreciationR, params "2024-01-01" [])
            statusIs 200
            get (ApiDepreciationR, params "2024-01-01" [("q", T.replicate 100 "a")])
            statusIs 200
            get (ApiDepreciationR, params "2024-01-01" [("q", T.replicate 101 "a")])
            statusIs 400
            get (ApiDepreciationR, params "2024-01-01" [("currency", "USDX")])
            statusIs 400
            get (ApiDepreciationR, params "2023-01-01" [])
            statusIs 200
            get (ApiDepreciationR, params "2022-12-31" [])
            statusIs 400
            get (ApiDepreciationR, params "2022-12-31" [("detail", "1"), ("snapshot", "test")])
            statusIs 400
            get (ApiDepreciationR, params "2022-12-31" [("export", "csv"), ("snapshot", "test")])
            statusIs 400

        it "registers, values, transfers and reconciles an asset" $ do
            get ApiAssetsR
            statusIs 401
            (email, password) <- liftIO adminCredentials
            loginViaApi email password
            (cid, sid, dest, cat) <- runDB $ do
                Just (Entity sid s) <- getBy (UniqueSiteLocationCode "HQ")
                Just (Entity did _) <- getBy (UniqueSiteLocationCode "NORTH")
                let cid = siteLocationCompanyId s
                insert_ (InventoryCurrency cid "USD")
                cat <- insert (AssetCategory cid "Printer" 365 0)
                pure (cid, sid, did, cat)
            let send method route body = request $ do
                    setMethod method
                    setUrl route
                    addTokenFromCookie
                    addRequestHeader ("Content-Type", "application/json")
                    setRequestBody (encode body)
                register =
                    send
                        "POST"
                        ApiAssetsR
                        (object ["tag" .= ("T1" :: Text), "name" .= ("Printer" :: Text), "site" .= sid, "category" .= cat])
            register
            statusIs 200
            register
            statusIs 400
            aid <- fmap (maybe (error "missing asset") entityKey) $ runDB $ getBy (UniqueAssetTag cid "T1")
            let change action extra = send "PATCH" (ApiAssetR aid) (object (("action" .= (action :: Text)) : extra))
            change "assign" ["user" .= (999999 :: Int)]
            statusIs 400
            change "transfer" ["site" .= (999999 :: Int), "user" .= (Nothing :: Maybe UserId)]
            statusIs 400
            unchanged <- runDB $ getJust aid
            history <- runDB $ count [AssetEventAssetId ==. aid]
            liftIO $ (assetHolder unchanged, assetSite unchanged, history) `shouldBe` (Nothing, sid, 1)
            change "value" ["amount" .= (365000 :: Int), "date" .= fromGregorian 2025 1 1]
            statusIs 200
            change "damage" ["note" .= ("Dent" :: Text)]
            statusIs 200
            change "transfer" ["site" .= dest, "user" .= (Nothing :: Maybe UserId)]
            statusIs 200
            get (ApiAssetHistoryR aid)
            statusIs 200
            bodyContains "Dent"
            bodyNotContains "\"role\":null"
            get (ApiAssetHistoryR aid, [("start", "2025-01-02"), ("end", "2025-01-02")])
            statusIs 200
            bodyContains "\"items\":[]"
            bodyContains "\"opening\":364000"
            bodyContains "\"book\":363000"
            get (ApiAssetHistoryR aid, [("start", "2025-01-01"), ("end", "2025-01-01")])
            statusIs 200
            bodyContains "\"action\":\"value\""
            bodyNotContains "Dent"
            get (ApiAssetHistoryR aid, [("start", "2025-02-01"), ("end", "2025-01-01")])
            statusIs 400
            get (ApiDepreciationR, [("start", "2025-01-01"), ("end", "2025-01-31")])
            statusIs 200
            bodyContains "334000"

        it "keeps Finance access separate from site transfer rights and accepts once" $ do
            (cid, sid, dest, aid, other) <- runDB $ do
                Just (Entity sid s) <- getBy (UniqueSiteLocationCode "HQ")
                Just (Entity did _) <- getBy (UniqueSiteLocationCode "NORTH")
                let cid = siteLocationCompanyId s
                cat <- insert (AssetCategory cid "Tablet" 365 0)
                now <- liftIO getCurrentTime
                aid <- insert (Asset cid "A1" "Tablet" cat sid Nothing now)
                company <- getJust cid
                secondCompany <- insert company{companyName = "Other"}
                external <- insert s{siteLocationCompanyId = secondCompany, siteLocationCode = "OTHER"}
                pure (cid, sid, did, aid, external)
            let make email site =
                    createUserWithRole email "Staff" "Member" "agent" (Just $ fromSqlKey cid) [(fromSqlKey site, True)]
                send action key site = request $ do
                    setMethod "PATCH"
                    setUrl (ApiAssetR aid)
                    addTokenFromCookie
                    addRequestHeader ("Content-Type", "application/json")
                    setRequestBody
                        $ encode
                        $ object ["action" .= (action :: Text), key .= site, "user" .= (Nothing :: Maybe UserId)]
            sender <- make "sender@example.org" sid
            _ <- make "receiver@example.org" dest
            runDB $ do
                Just (Entity rid _) <- getBy (UniqueRoleCode "finance")
                granted <- liftIO getCurrentTime
                insert_ (Membership sender rid granted Nothing False)
            loginViaApi "sender@example.org" "RbacTestPass1!"
            send "transfer" "site" other
            statusIs 400
            send "transfer" "site" dest
            statusIs 200
            get (ApiAssetsR, [("transfer", "outgoing")])
            statusIs 200
            bodyContains "\"total\":1"
            get (ApiAssetsR, [("transfer", "incoming")])
            bodyContains "\"total\":0"
            current <- runDB $ assetSite <$> getJust aid
            liftIO $ current `shouldBe` sid
            send "accept" "destination" dest
            statusIs 403
            logoutViaApi
            loginViaApi "receiver@example.org" "RbacTestPass1!"
            get (ApiAssetsR, [("transfer", "incoming")])
            statusIs 200
            bodyContains "\"total\":1"
            send "accept" "destination" dest
            statusIs 200
            send "accept" "destination" dest
            statusIs 400
            final <- runDB $ assetSite <$> getJust aid
            liftIO $ final `shouldBe` dest
