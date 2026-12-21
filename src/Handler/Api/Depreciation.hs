{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Depreciation (getApiDepreciationR) where

import qualified Auth.Permissions as Perm
import Auth.RBAC
import qualified Control.Exception as E
import qualified Data.Aeson as A
import qualified Data.Aeson.Key as AK
import Data.Aeson.Types (Pair)
import qualified Data.ByteString.Lazy as BL
import Data.FileEmbed (embedFile)
import qualified Data.Map.Strict as M
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import Data.Time (addDays, diffDays, diffUTCTime)
import Database.Depreciation
import Database.Persist.Sql (Single (..), fromSqlKey, rawExecute, rawSql, toSqlKey)
import qualified Handler.Api.AssetExports as X
import Handler.Api.Inventory (InventoryDB, access, allowed, checkAccess, maxMoney, validCurrency)
import Handler.Api.ReportPolicy
import Import hiding (difference)
import qualified System.Timeout as Timeout

type Segment =
    ( Single AssetId
    , Single SiteLocationId
    , Single (Maybe UserId)
    , Single Day
    , Single Day
    , Single Int64
    , Single Text
    , Single Int64
    , Single Int64
    )
type KeyPair = (Int64, Text)
type Amounts = [Maybe Integer]
data Totals = Totals !Amounts !Amounts !Int !Int !Int !AssetId !Text
data Detail
    = Detail !KeyPair !AssetId !Asset !SiteLocationId !(Maybe UserId) !Day !Day !Totals ![UTCTime] !Bool

-- Order matches the table and the export worker. Null means there is no valuation.
figures :: [AssetSnapshot] -> Day -> Day -> Day -> Day -> [AssetEvent] -> Amounts
figures checkpoints start end x y es =
    let before = replay checkpoints (addDays (-1) x) es
        after = replay checkpoints y es
        closing = if y == end then after else Nothing
        dep = maybe 0 (round . charged)
        adj = maybe 0 (toInteger . reductions)
     in [ toInteger . cost <$> closing
        , if x == start then toInteger . book <$> before else Nothing
        , (dep after - dep before) <$ after
        , dep closing <$ closing
        , (adj after - adj before) <$ after
        , toInteger . book <$> closing
        , toInteger . residual <$> closing
        ]

combine :: Totals -> Totals -> Totals
combine (Totals a b c d _ aid name) (Totals x y z w m prev _) =
    let add Nothing j = j
        add i Nothing = i
        add (Just i) (Just j) = Just (i + j)
        plus i j = let r = zipWith add i j in force r
        distinct = if aid == prev then 0 else 1
     in Totals (plus a x) (plus b y) (z + c * distinct) (w + d * distinct) (m + distinct) aid name

difference :: Totals -> Integer
difference (Totals a b _ _ _ _ _) = closing b - closing a
  where
    closing xs = fromMaybe 0 (join (headMay (drop 5 xs)))

numbers :: Amounts -> Value
numbers xs =
    object
        $ zipWith (.=) ["cost", "opening", "period", "accumulated", "adjustments", "closing", "residual"] xs

financial :: Bool -> Totals -> [Pair]
financial summary t@(Totals a b p q n _ _) =
    let missing v = if summary then A.toJSON v else A.toJSON (v > 0)
     in [ "original" .= numbers a
        , "updated" .= numbers b
        , "difference" .= difference t
        , "originalPending" .= missing p
        , "pending" .= missing q
        , "count" .= n
        ]

detailJson :: Detail -> Value
detailJson (Detail (_, code) aid a sid uid x y totals late history) =
    object
        $ [ "id" .= aid
          , "company" .= assetCompanyId a
          , "site" .= sid
          , "user" .= uid
          , "category" .= assetGroupRef a
          , "tag" .= assetTag a
          , "name" .= assetName a
          , "currency" .= code
          , "start" .= x
          , "end" .= y
          , "late" .= late
          , "history" .= history
          ]
        ++ financial False totals

exportRows :: Text -> Text -> Text -> Day -> Day -> [UTCTime] -> Totals -> [[X.Cell]]
exportRows groupName name code x y late totals@(Totals old new p q _ _ _) =
    [ map X.Label [groupName, name, tshow x, tshow y, code, version]
        ++ map (maybe X.Blank (X.Number . fromInteger)) xs
        ++ [ if version == "updated" then X.Number (fromInteger $ difference totals) else X.Blank
           , X.Count pending
           , X.Label (T.intercalate ", " (map tshow late))
           ]
    | (version, xs, pending) <- [("original", old, p), ("updated", new, q)]
    ]

failReport :: Status -> Text -> InventoryDB a
failReport st msg = lift $ sendStatusJSON st $ object ["errors" .= [msg]]

tooLarge :: InventoryDB a
tooLarge =
    failReport
        status413
        "Report exceeds the processing limit. Narrow the date range or filter by company, site, category or asset."

-- A revision is a freshness check only. SQL re-evaluates both identities for every request.
revision :: Text -> InventoryDB Text
revision parameters = do
    let tables =
            [ "asset"
            , "asset_event"
            , "inventory_currency"
            , "asset_category"
            , "company"
            , "site_location"
            , "\"user\""
            , -- Passage of a grant boundary also invalidates a page/export,
              -- even when no row has been updated since the summary.
              "membership where id in (select id from current_membership)"
            , "role_permission"
            , "user_site_location"
            , "inventory_scope"
            ]
        digest table =
            "(select coalesce(bit_xor(hashtextextended(id::text || '/' || xmin::text,0)),0) from "
                <> table
                <> ")"
        sql = "select md5(concat_ws(',',?::text," <> T.intercalate "," (map digest tables) <> "))"
    result <- rawSql sql [PersistText parameters]
    case result of
        [Single token] -> pure token
        _ -> failReport status409 "Refresh report"

getApiDepreciationR :: Handler Value
getApiDepreciationR = do
    ctx <- requirePermission (Perm.inventory "report")
    let date k = lookupGetParam k >>= maybe (invalidArgs ["Expected YYYY-MM-DD"]) pure . (>>= readMay)
        numeric k = do
            value <- lookupGetParam k
            traverse
                ( \t -> case readMay t :: Maybe Int64 of
                    Just n | n >= 0 -> pure n
                    _ -> invalidArgs ["Expected a nonnegative ID or page"]
                )
                value
    start <- date "start"
    end <- date "end"
    dimension <- fromMaybe "company" <$> lookupGetParam "group"
    search <- T.strip . fromMaybe "" <$> lookupGetParam "q"
    ids <- mapM numeric ["company", "site", "category", "user", "id"]
    page <- fromMaybe 0 <$> numeric "page"
    detail <- numeric "detail"
    currency <- fromMaybe "" <$> lookupGetParam "currency"
    previous <- lookupGetParam "snapshot"
    format <- lookupGetParam "export"
    now <- liftIO getCurrentTime
    let actor = entityKey (acActor ctx)
        effective = entityKey (acEffective ctx)
        exporting = isJust format
        pageSize = reportPageSize
        exportPairs = if format == Just "pdf" then maxExportPairsPdf else maxExportPairsTabular
        args =
            [PersistDay start, PersistDay end, PersistText dimension, PersistText search]
                ++ map toPersistValue ids
        identity = [toPersistValue actor, toPersistValue effective]
        queryArgs =
            args
                ++ [toPersistValue detail, PersistText currency]
                ++ identity
                ++ [PersistBool exporting, PersistInt64 (page * pageSize + 1), PersistInt64 ((page + 1) * pageSize)]
    unless
        ( start
            <= end
            && end
            <= utctDay now
            && start
            >= fromGregorian 1 1 1
            && dimension
            `elem` ["company", "site", "category", "user", "id"]
            && T.length search
            <= maxSearchLength
            && (T.null currency || validCurrency currency)
            && all ((<= maxRevisionLength) . T.length) previous
            && page
            <= maxReportPage
            && all (`elem` ["csv", "xlsx", "pdf"]) format
        )
        $ invalidArgs ["Invalid report parameters"]
    when (diffDays end start > maxReportSpanDays)
        $ sendStatusJSON status400
        $ object ["errors" .= ([reportSpanError] :: [Text])]
    when ((exporting || page > 0 || isJust detail) && isNothing previous)
        $ invalidArgs ["Run the report first"]
    addHeader "Cache-Control" "private, no-store"
    withReportSlot actor exporting $ do
        result <- runDB $ do
            rawExecute "set transaction isolation level repeatable read" []
            applyReportDbLimits
            when exporting $ do
                checkAccess (hasPerm (Perm.inventory "export") ctx)
                locks <-
                    rawSql
                        "select pg_try_advisory_xact_lock(1973922302,hashint8(?)),pg_try_advisory_xact_lock(1973922303,1)"
                        [toPersistValue actor]
                unless (locks == [(Single True, Single True)])
                    $ failReport status429 "Another export is running. Try again shortly."
            token <- revision (tshow (args ++ identity))
            when (any (/= token) previous)
                $ failReport status409 "Report data or permissions changed. Run the report again."
            can <- access ctx
            rawExecute
                ("declare inventory_report no scroll cursor for " <> TE.decodeUtf8 $(embedFile "sql/report.sql"))
                queryArgs
            let summary = isNothing detail && not exporting
                loop !groups !details !total = do
                    batch <-
                        rawSql ("fetch forward " <> tshow reportBatchSize <> " from inventory_report") [] ::
                            InventoryDB [Segment]
                    case batch of
                        [] -> pure (groups, reverse details, total)
                        (_, _, _, _, _, _, _, Single countRows, Single size) : _ -> do
                            elapsed <- diffUTCTime <$> liftIO getCurrentTime <*> pure now
                            when (elapsed > maxCalculationSeconds || (exporting && size >= exportPairs)) tooLarge
                            let batchKeys = ordNub [aid | (Single aid, _, _, _, _, _, _, _, _) <- batch]
                            assets <- selectList [AssetId <-. batchKeys] []
                            history <-
                                selectList
                                    [ AssetEventAssetId <-. batchKeys
                                    , AssetEventKind <-. ["value", "approve", "settings"]
                                    , AssetEventEffective <=. end
                                    ]
                                    [Desc AssetEventId, LimitTo (maxBatchEvents + 1)]
                            snaps <-
                                selectList
                                    [AssetSnapshotAssetId <-. batchKeys, AssetSnapshotCutoff <=. end]
                                    [Desc AssetSnapshotCutoff, LimitTo maxBatchSnapshots]
                            when (length history > maxBatchEvents) tooLarge
                            let byAsset = M.fromListWith (++) [(assetEventAssetId e, [e]) | Entity _ e <- history]
                                -- Checkpoints are optional. Replay events if no usable recent snapshot is present.
                                byMonth = M.fromListWith (flip (++)) [(assetSnapshotAssetId s, [s]) | Entity _ s <- snaps]
                                records = M.fromList [(k, a) | Entity k a <- assets]
                                step (!acc, !items) (Single aid, Single sid, Single uid, Single x, Single y, Single gid, Single code, _, _) = do
                                    a <- maybe (failReport status409 "Refresh report") pure (M.lookup aid records)
                                    let c = assetCompanyId a
                                        key = (gid, code)
                                        es = M.findWithDefault [] aid byAsset
                                        checkpoints = M.findWithDefault [] aid byMonth
                                        old = knownAt end es
                                        late = take 10 [assetEventRecorded e | e <- es, utctDay (assetEventRecorded e) > end]
                                        calc xs = force (figures checkpoints start end x y xs)
                                        !prior = calc old
                                        !latest = if null late then prior else calc es
                                        !t = Totals prior latest (fromEnum $ null old) (fromEnum $ null es) 1 aid (assetTag a)
                                        !next = M.insertWith combine key t acc
                                    when exporting $ checkAccess (can "export" c (Just sid) uid)
                                    when (exporting && M.size next + fromIntegral size > fromIntegral exportPairs) tooLarge
                                    pure
                                        ( next
                                        , if summary then items else Detail key aid a sid uid x y t late (allowed can a "view") : items
                                        )
                            (nextGroups, nextRows) <- foldM step (groups, details) batch
                            loop nextGroups nextRows countRows
            (groups, items, total) <- loop M.empty [] 0
            rawExecute "close inventory_report" []
            let valid (Totals a b _ _ _ _ _) = all ((<= toInteger maxMoney) . abs) (catMaybes (a ++ b))
            unless (all valid groups) tooLarge
            let groupIds = map fst (M.keys groups)
                pairs f xs = M.fromList [(fromSqlKey k, f v) | Entity k v <- xs]
            names <- case dimension of
                "company" -> pairs companyName <$> selectList [CompanyId <-. map toSqlKey groupIds] []
                "site" -> pairs siteLocationName <$> selectList [SiteLocationId <-. map toSqlKey groupIds] []
                "category" -> pairs assetCategoryName <$> selectList [AssetCategoryId <-. map toSqlKey groupIds] []
                "user" ->
                    M.insert 0 "Unassigned" . pairs formatFullName <$> selectList [UserId <-. map toSqlKey groupIds] []
                _ -> pure $ M.fromList [(gid, tag) | ((gid, _), Totals _ _ _ _ _ _ tag) <- M.toList groups]
            let title (gid, _) = M.findWithDefault "" gid names <> " #" <> tshow gid
                output =
                    [ object
                        ([AK.fromText dimension .= gid, "groupName" .= title k, "currency" .= code] ++ financial True t)
                    | (k@(gid, code), t) <- M.toAscList groups
                    ]
            case format of
                Nothing ->
                    pure
                        . Left
                        $ object
                            ["snapshot" .= token, "total" .= total, "items" .= if summary then output else map detailJson items]
                Just fmt -> do
                    let header =
                            map
                                X.Label
                                [ "Group"
                                , "Asset"
                                , "From"
                                , "Through"
                                , "Currency"
                                , "Version"
                                , "Acquisition cost"
                                , "Opening value"
                                , "Period depreciation"
                                , "Accumulated"
                                , "Reductions"
                                , "Closing value"
                                , "Residual"
                                , "Change"
                                , "Pending"
                                , "Late entries"
                                ]
                        totals =
                            concat [exportRows (title k) "Total" code start end [] t | (k@(_, code), t) <- M.toAscList groups]
                        rows =
                            concat
                                [ exportRows
                                    (title k)
                                    ("#" <> tshow (fromSqlKey aid) <> " " <> assetTag a <> " " <> assetName a)
                                    code
                                    x
                                    y
                                    late
                                    t
                                | Detail k@(_, code) aid a _ _ x y t late _ <- items
                                ]
                        matrix = header : totals ++ rows
                    when (BL.length (A.encode matrix) > maxReportInputBytes) tooLarge
                    pure $ Right (fmt, matrix)
        case result of
            Left response -> pure response
            Right (fmt, matrix) -> X.sendExport fmt "depreciation" matrix

-- Do not queue behind the ticket pool. One job per actor, at most two
-- concurrent reports and a single memory-intensive renderer per process.
withReportSlot :: UserId -> Bool -> Handler Value -> Handler Value
withReportSlot uid exporting action = do
    slots <- appReportSlots <$> getYesod
    let claim = atomicModifyIORef' slots $ \state@(active, rendering) ->
            if uid `elem` active || length active >= maxConcurrentReports || (exporting && rendering)
                then (state, False)
                else ((uid : active, rendering || exporting), True)
        release acquired = when acquired $ atomicModifyIORef' slots $ \(active, rendering) ->
            ((filter (/= uid) active, rendering && not exporting), ())
        reject status msg = sendStatusJSON status $ object ["errors" .= ([msg] :: [Text])]
    withRunInIO $ \run -> E.bracket claim release $ \acquired ->
        if not acquired
            then run $ reject status429 "Report capacity is busy. Retry shortly."
            else do
                result <- Timeout.timeout (maxReportSeconds * 1000000) (run action)
                maybe (run $ reject status503 "Report time limit exceeded. Narrow your report.") pure result
