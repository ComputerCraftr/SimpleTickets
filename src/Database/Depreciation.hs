{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Database.Depreciation where

import ClassyPrelude.Yesod
import qualified Data.List as List
import Data.Time (addDays, diffDays)
import Model
import qualified Prelude as P

-- Money is stored in minor units. Keep fractional charges until a reporting boundary.
data Balance = Balance
    { cost :: Int64
    , charged :: Rational
    , reductions :: Int64
    , residual :: Int64
    , service :: Day
    , expires :: Day
    }
    deriving (Eq, Show)

book :: Balance -> Int64
book b = cost b - reductions b - round (charged b)

valuation :: Day -> [AssetEvent] -> Maybe Balance
valuation = replay []

-- A late entry invalidates any later checkpoint for the updated view only.
-- Snapshots come in descending month order. Never start from rounded totals.
replay :: [AssetSnapshot] -> Day -> [AssetEvent] -> Maybe Balance
replay checkpoints cutoff events = do
    initialEvent <- find ((== "value") . assetEventKind) ordered
    amount <- assetEventAmount initialEvent
    life <- assetEventLife initialEvent
    floorValue <- assetEventResidual initialEvent
    let start = assetEventEffective initialEvent
        resume sn = do
            let d = assetSnapshotCutoff sn
                invalid e = isJust (assetEventCurrency e) && assetEventEffective e <= d && utctDay (assetEventRecorded e) > d
            guard (d <= cutoff && not (any invalid ordered))
            saved <-
                Balance
                    <$> assetSnapshotCost sn
                    <*> (assetSnapshotExactCharge sn >>= readMay)
                    <*> pure (assetSnapshotAdjustments sn)
                    <*> assetSnapshotResidual sn
                    <*> assetSnapshotService sn
                    <*> assetSnapshotExpires sn
            pure (addDays 1 d, saved)
        (cursor, initial) =
            fromMaybe
                (start, Balance amount 0 0 floorValue start (addDays (fromIntegral life) start))
                (headMay $ mapMaybe resume checkpoints)
        accrue b from untilDay =
            let days = diffDays (expires b) from
                used = min days (diffDays untilDay from)
                remaining = fromIntegral (cost b - reductions b - residual b) - charged b
             in if used <= 0
                    then b
                    else b{charged = charged b + max 0 remaining * fromIntegral used / fromIntegral days}
        step (from, b) e =
            let d = assetEventEffective e
                advanced = accrue b from d
                changed = case assetEventKind e of
                    "approve" -> advanced{reductions = reductions b + fromMaybe 0 (assetEventAmount e)}
                    "settings" ->
                        advanced
                            { expires = maybe (expires b) (\n -> addDays (fromIntegral n) start) (assetEventLife e)
                            , residual = fromMaybe (residual b) (assetEventResidual e)
                            }
                    _ -> advanced
             in (d, changed)
        (lastDate, final) = List.foldl' step (cursor, initial) (filter ((>= cursor) . assetEventEffective) ordered)
    pure $ accrue final lastDate (addDays 1 cutoff)
  where
    ordered = List.sortOn assetEventEffective [e | e <- events, assetEventEffective e <= cutoff]

knownAt :: Day -> [AssetEvent] -> [AssetEvent]
knownAt cutoff = filter ((<= cutoff) . utctDay . assetEventRecorded)

-- Split at handovers. Rounding cumulative differences keeps site and company totals equal.
allocations :: Day -> Day -> [AssetEvent] -> [(SiteLocationId, Maybe UserId, Day, Day)]
allocations start end events = case moves of
    [] -> []
    initialEvent : _ ->
        [ (assetEventSite e, assetEventHolder e, a, b)
        | (a, b) <- zip breaks (map (addDays (-1)) (P.drop 1 breaks))
        , a <= b
        , let e = fromMaybe initialEvent (headMay (reverse (takeWhile ((<= a) . assetEventEffective) moves)))
        ]
  where
    moves =
        List.sortOn assetEventEffective
            $ filter ((`elem` ["register", "assign", "accept"]) . assetEventKind) events
    breaks =
        ordNub
            $ [start]
            ++ [d | e <- moves, let d = assetEventEffective e, d > start, d <= end]
            ++ [addDays 1 end]

previousMonth :: Day -> Day
previousMonth d = let (_, _, day) = toGregorian d in addDays (negate (fromIntegral day)) d

snapshot :: AssetId -> Day -> [AssetEvent] -> AssetSnapshot
snapshot aid d es =
    AssetSnapshot
        aid
        d
        (headMay $ mapMaybe assetEventCurrency original)
        (cost <$> b)
        (maybe 0 (round . charged) b)
        (maybe 0 reductions b)
        (tshow . charged <$> b)
        (service <$> b)
        (expires <$> b)
        (residual <$> b)
  where
    original = knownAt d es
    b = valuation d original

snapshotJob :: (MonadIO m) => ReaderT SqlBackend m ()
snapshotJob = do
    lastMonth <- previousMonth . utctDay <$> liftIO getCurrentTime
    let batch filters = do
            assets <- selectList filters [Asc AssetId, LimitTo 128]
            mapM_ (saveMonths lastMonth) assets
            forM_ (lastMay assets) $ \lastAsset -> batch [AssetId >. entityKey lastAsset]
    batch []
  where
    saveMonths lastMonth (Entity aid a) = do
        known <- selectList [AssetSnapshotAssetId ==. aid] []
        let missing =
                filter (`notElem` map (assetSnapshotCutoff . entityVal) known)
                    $ takeWhile (>= utctDay (assetCreated a)) (P.iterate previousMonth lastMonth)
        unless (null missing) $ do
            es <- map entityVal <$> selectList [AssetEventAssetId ==. aid] [Asc AssetEventId]
            forM_ missing $ \d -> void $ insertUnique (snapshot aid d es)
