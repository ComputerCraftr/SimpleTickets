{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
module Handler.Api.Stats
    ( getApiStatsCalendarR
    ) where

import qualified Data.Text as T
import qualified Data.Time.Calendar as Cal
import qualified Data.Time.Format as TimeFmt
import Database.Persist.Sql (PersistValue (..), Single (..), rawSql)
import Handler.Api.Types
import Import
import Network.HTTP.Types.Status (status400)

getApiStatsCalendarR :: Handler Value
getApiStatsCalendarR = do
    today <- utctDay <$> liftIO getCurrentTime
    let (currentYear, _, _) = Cal.toGregorian today
        defaultStart = Cal.fromGregorian currentYear 1 1
        defaultEnd   = Cal.fromGregorian currentYear 12 31

    mStartTxt    <- lookupGetParam "start"
    mEndTxt      <- lookupGetParam "end"
    mInboxTxt    <- lookupGetParam "inboxId"
    mPriorityTxt <- lookupGetParam "priorityId"

    startDay <- parseDayOrDefault "start" defaultStart mStartTxt
    endDay   <- parseDayOrDefault "end" defaultEnd mEndTxt

    when (startDay > endDay) $
        sendStatusJSON status400 $ object
            [ "errors" .= (["start date must be on or before end date."] :: [Text]) ]

    when (Cal.diffDays endDay startDay > 731) $
        sendStatusJSON status400 $ object
            [ "errors" .= (["Date range cannot exceed 24 months (731 days)."] :: [Text]) ]

    mInboxId    <- parseOptionalInt64 "inboxId" mInboxTxt
    mPriorityId <- parseOptionalInt64 "priorityId" mPriorityTxt

    let extraFilters = catMaybes
            [ (\iid -> ("t.inbox_id = ?", PersistInt64 iid)) <$> mInboxId
            , (\pid -> ("t.priority_id = ?", PersistInt64 pid)) <$> mPriorityId
            ]
        filterSql = mconcat [ " AND " <> c | (c, _) <- extraFilters ]
        baseParams = [PersistDay startDay, PersistDay endDay] ++ map snd extraFilters

        dailySql =
            "SELECT "
            <> "(t.created_at AT TIME ZONE 'UTC')::date AS day, "
            <> "COUNT(*)::int AS total_created, "
            <> "COUNT(*) FILTER (WHERE COALESCE(ts.code, 'active') IN ('active', 'waiting'))::int AS open_count, "
            <> "COUNT(*) FILTER (WHERE ts.code IN ('resolved', 'closed'))::int AS resolved_count, "
            <> "COUNT(*) FILTER (WHERE LOWER(COALESCE(tp.name, '')) IN ('high', 'urgent'))::int AS high_priority_count, "
            <> "ROUND(AVG(t.response_time_mins))::int AS avg_response_mins, "
            <> "ROUND(AVG(t.resolution_time_mins))::int AS avg_resolution_mins "
            <> "FROM ticket t "
            <> "LEFT JOIN ticket_status ts ON ts.id = t.status_id "
            <> "LEFT JOIN ticket_priority tp ON tp.id = t.priority_id "
            <> "WHERE (t.created_at AT TIME ZONE 'UTC')::date >= ?::date "
            <> "  AND (t.created_at AT TIME ZONE 'UTC')::date <= ?::date"
            <> filterSql
            <> " GROUP BY 1 ORDER BY 1 ASC"

        summarySql =
            "SELECT "
            <> "COUNT(*)::int AS total_tickets, "
            <> "COUNT(*) FILTER (WHERE COALESCE(ts.code, 'active') IN ('active', 'waiting'))::int AS open_tickets, "
            <> "COUNT(*) FILTER (WHERE ts.code IN ('resolved', 'closed'))::int AS resolved_tickets, "
            <> "COUNT(*) FILTER (WHERE LOWER(COALESCE(tp.name, '')) IN ('high', 'urgent'))::int AS high_priority_tickets, "
            <> "ROUND(AVG(t.response_time_mins))::int AS avg_response_mins, "
            <> "ROUND(AVG(t.resolution_time_mins))::int AS avg_resolution_mins "
            <> "FROM ticket t "
            <> "LEFT JOIN ticket_status ts ON ts.id = t.status_id "
            <> "LEFT JOIN ticket_priority tp ON tp.id = t.priority_id "
            <> "WHERE (t.created_at AT TIME ZONE 'UTC')::date >= ?::date "
            <> "  AND (t.created_at AT TIME ZONE 'UTC')::date <= ?::date"
            <> filterSql

    (dayRows, summaryRows) <- runDB $ do
        dRows <- rawSql dailySql baseParams
            :: DB [(Single Cal.Day, Single Int, Single Int, Single Int, Single Int, Single (Maybe Int), Single (Maybe Int))]
        sRows <- rawSql summarySql baseParams
            :: DB [(Single Int, Single Int, Single Int, Single Int, Single (Maybe Int), Single (Maybe Int))]
        return (dRows, sRows)

    let days =
            [ CalendarDayStatDto
                { cdsDate                  = pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" d)
                , cdsTotalCreated          = tot
                , cdsOpenCount             = opn
                , cdsResolvedCount         = res
                , cdsHighPriorityCount     = hi
                , cdsAvgResponseTimeMins   = avgResp
                , cdsAvgResolutionTimeMins = avgResol
                }
            | (Single d, Single tot, Single opn, Single res, Single hi, Single avgResp, Single avgResol) <- dayRows
            ]

        (busiestDate, busiestCount) = foldl'
            (\acc@(bestD, bestC) item ->
                if cdsTotalCreated item > bestC
                    then (Just (cdsDate item), cdsTotalCreated item)
                    else acc
            )
            (Nothing, 0)
            days

        summaryDto = case summaryRows of
            ((Single tot, Single opn, Single res, Single hi, Single avgResp, Single avgResol) : _) ->
                CalendarSummaryDto
                    { csTotalTickets          = tot
                    , csOpenTickets           = opn
                    , csResolvedTickets       = res
                    , csHighPriorityTickets   = hi
                    , csAvgResponseTimeMins   = avgResp
                    , csAvgResolutionTimeMins = avgResol
                    , csBusiestDate           = busiestDate
                    , csBusiestDayCount       = busiestCount
                    }
            [] ->
                CalendarSummaryDto 0 0 0 0 Nothing Nothing Nothing 0

    returnJson CalendarStatsDto
        { cstStartDate = pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" startDay)
        , cstEndDate   = pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" endDay)
        , cstSummary   = summaryDto
        , cstDays      = days
        }

parseDayOrDefault :: Text -> Cal.Day -> Maybe Text -> Handler Cal.Day
parseDayOrDefault _ defDay Nothing = return defDay
parseDayOrDefault field defDay (Just raw) =
    let cleaned = T.strip raw
    in if T.null cleaned
        then return defDay
        else case TimeFmt.parseTimeM True TimeFmt.defaultTimeLocale "%Y-%m-%d" (unpack cleaned) of
            Just d  -> return d
            Nothing -> sendStatusJSON status400 $ object
                [ "errors" .= ([field <> " must be formatted as YYYY-MM-DD."] :: [Text]) ]

parseOptionalInt64 :: Text -> Maybe Text -> Handler (Maybe Int64)
parseOptionalInt64 _ Nothing = return Nothing
parseOptionalInt64 field (Just raw) =
    let cleaned = T.strip raw
    in if T.null cleaned
        then return Nothing
        else case readMay cleaned of
            Just n  -> return (Just n)
            Nothing -> sendStatusJSON status400 $ object
                [ "errors" .= ([field <> " must be a valid integer."] :: [Text]) ]
