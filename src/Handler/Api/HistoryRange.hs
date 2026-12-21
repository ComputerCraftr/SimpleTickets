{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.HistoryRange (historyRange, utcBounds, containsDay) where

import Data.Time (addDays)
import Import

-- Calendar bounds are inclusive. Timestamp queries stop at the following UTC
-- midnight, so sub-second events at the end of the requested day still count.
historyRange :: Handler (Maybe Day, Maybe Day)
historyRange = do
    let parse key = do
            value <- lookupGetParam key
            case value of
                Just text | not (null text) -> case readMay text of
                    Just day | day >= fromGregorian 1 1 1 && tshow day == text -> pure (Just day)
                    _ -> invalidArgs ["Use YYYY-MM-DD for history dates"]
                _ -> pure Nothing
    start <- parse "start"
    end <- parse "end"
    when (liftA2 (>) start end == Just True) $ invalidArgs ["Start must not be after end"]
    pure (start, end)

utcBounds :: (Maybe Day, Maybe Day) -> (Maybe UTCTime, Maybe UTCTime)
utcBounds (start, end) = (fmap (`UTCTime` 0) start, fmap (\d -> UTCTime (addDays 1 d) 0) end)

containsDay :: (Maybe Day, Maybe Day) -> Day -> Bool
containsDay (start, end) day = all (<= day) start && all (>= day) end
