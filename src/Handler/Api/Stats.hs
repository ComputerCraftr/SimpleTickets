{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Stats (
    getApiStatsCalendarR,
    getApiStatsReportsR,
    getApiStatsReportsCsvR,
) where

import qualified Auth.Permissions as Perm
import Auth.RBAC (requirePermission)
import qualified Data.ByteString as BS
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import qualified Data.Time.Calendar as Cal
import qualified Data.Time.Format as TimeFmt
import Database.Persist.Sql (Single (..), rawSql)
import Handler.Api.ReportPolicy
import Handler.Api.Types
import Import

limited :: Int -> Text -> Text
limited n query = query <> " limit " <> tshow (n + 1)

statsOverflow :: Handler a
statsOverflow =
    sendStatusJSON status413
        $ object
            [ "errors"
                .= (["Statistics exceed the report limit. Narrow the date range or add filters."] :: [Text])
            ]

getApiStatsCalendarR :: Handler Value
getApiStatsCalendarR = do
    void $ requirePermission Perm.viewReports
    (startDay, endDay, filterSql, baseParams) <- parseStatsQueryParams

    let dailySql =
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
                <> "LEFT JOIN \"user\" req_u ON req_u.id = t.requester_id "
                <> "LEFT JOIN site_location sl ON sl.id = t.site_location_id "
                <> "WHERE (t.created_at AT TIME ZONE 'UTC')::date >= ?::date "
                <> "  AND (t.created_at AT TIME ZONE 'UTC')::date <= ?::date"
                <> filterSql
                <> " GROUP BY 1 ORDER BY 1 ASC"

        summarySql = buildSummarySql filterSql

    (dayRows, summaryRows) <- runDB $ do
        applyReportDbLimits
        dRows <-
            rawSql dailySql baseParams ::
                DB
                    [ ( Single Cal.Day
                      , Single Int
                      , Single Int
                      , Single Int
                      , Single Int
                      , Single (Maybe Int)
                      , Single (Maybe Int)
                      )
                    ]
        sRows <-
            rawSql summarySql baseParams ::
                DB [(Single Int, Single Int, Single Int, Single Int, Single (Maybe Int), Single (Maybe Int))]
        return (dRows, sRows)

    let days =
            [ CalendarDayStatDto
                { cdsDate = pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" d)
                , cdsTotalCreated = tot
                , cdsOpenCount = opn
                , cdsResolvedCount = res
                , cdsHighPriorityCount = hi
                , cdsAvgResponseTimeMins = avgResp
                , cdsAvgResolutionTimeMins = avgResol
                }
            | (Single d, Single tot, Single opn, Single res, Single hi, Single avgResp, Single avgResol) <-
                dayRows
            ]

        (busiestDate, busiestCount) =
            foldl'
                ( \acc@(_bestD, bestC) item ->
                    if cdsTotalCreated item > bestC
                        then (Just (cdsDate item), cdsTotalCreated item)
                        else acc
                )
                (Nothing, 0)
                days

        summaryDto = buildSummaryDto summaryRows busiestDate busiestCount

    returnJson
        CalendarStatsDto
            { cstStartDate = pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" startDay)
            , cstEndDate = pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" endDay)
            , cstSummary = summaryDto
            , cstDays = days
            }

getApiStatsReportsR :: Handler Value
getApiStatsReportsR = do
    void $ requirePermission Perm.viewReports
    (startDay, endDay, filterSql, baseParams) <- parseStatsQueryParams

    let baseFromWhere =
            "FROM ticket t "
                <> "LEFT JOIN ticket_status ts ON ts.id = t.status_id "
                <> "LEFT JOIN ticket_priority tp ON tp.id = t.priority_id "
                <> "LEFT JOIN \"user\" req_u ON req_u.id = t.requester_id "
                <> "LEFT JOIN \"user\" ag_u ON ag_u.id = t.assigned_to_id "
                <> "LEFT JOIN site_location sl ON sl.id = t.site_location_id "
                <> "LEFT JOIN company comp ON comp.id = COALESCE(req_u.company_id, sl.company_id) "
                <> "WHERE (t.created_at AT TIME ZONE 'UTC')::date >= ?::date "
                <> "  AND (t.created_at AT TIME ZONE 'UTC')::date <= ?::date"
                <> filterSql

        summarySql = buildSummarySql filterSql

        bySiteSql =
            "SELECT "
                <> "sl.id, COALESCE(sl.code, 'UNASSIGNED'), COALESCE(sl.name, 'Unspecified Site'), "
                <> "COUNT(*)::int, "
                <> "COUNT(*) FILTER (WHERE COALESCE(ts.code, 'active') IN ('active', 'waiting'))::int, "
                <> "COUNT(*) FILTER (WHERE ts.code IN ('resolved', 'closed'))::int, "
                <> "ROUND(AVG(t.response_time_mins))::int, "
                <> "ROUND(AVG(t.resolution_time_mins))::int "
                <> baseFromWhere
                <> " GROUP BY sl.id, sl.code, sl.name ORDER BY COUNT(*) DESC, sl.name ASC"

        byCompanySql =
            "SELECT "
                <> "comp.id, COALESCE(comp.name, 'Unspecified Company'), "
                <> "COUNT(*)::int, "
                <> "COUNT(*) FILTER (WHERE COALESCE(ts.code, 'active') IN ('active', 'waiting'))::int, "
                <> "COUNT(*) FILTER (WHERE ts.code IN ('resolved', 'closed'))::int "
                <> baseFromWhere
                <> " GROUP BY comp.id, comp.name ORDER BY COUNT(*) DESC, comp.name ASC"

        byAgentSql =
            "SELECT "
                <> "ag_u.id, COALESCE(NULLIF(TRIM(COALESCE(ag_u.first_name, '') || ' ' || COALESCE(ag_u.last_name, '')), ''), 'Unassigned'), "
                <> "COUNT(*)::int, "
                <> "COUNT(*) FILTER (WHERE COALESCE(ts.code, 'active') IN ('active', 'waiting'))::int, "
                <> "COUNT(*) FILTER (WHERE ts.code IN ('resolved', 'closed'))::int, "
                <> "ROUND(AVG(t.resolution_time_mins))::int "
                <> baseFromWhere
                <> " GROUP BY ag_u.id, ag_u.first_name, ag_u.last_name ORDER BY COUNT(*) DESC"

        byStatusSql =
            "SELECT COALESCE(ts.name, 'Unspecified'), COUNT(*)::int "
                <> baseFromWhere
                <> " GROUP BY ts.name ORDER BY COUNT(*) DESC"

        byPrioritySql =
            "SELECT COALESCE(tp.name, 'Unspecified'), COUNT(*)::int "
                <> baseFromWhere
                <> " GROUP BY tp.name ORDER BY COUNT(*) DESC"

    (summaryRows, siteRows, compRows, agentRows, statusRows, prioRows) <- runDB $ do
        applyReportDbLimits
        sRows <-
            rawSql summarySql baseParams ::
                DB [(Single Int, Single Int, Single Int, Single Int, Single (Maybe Int), Single (Maybe Int))]
        siRows <-
            rawSql (limited maxStatsGroups bySiteSql) baseParams ::
                DB
                    [ ( Single (Maybe Int64)
                      , Single Text
                      , Single Text
                      , Single Int
                      , Single Int
                      , Single Int
                      , Single (Maybe Int)
                      , Single (Maybe Int)
                      )
                    ]
        coRows <-
            rawSql (limited maxStatsGroups byCompanySql) baseParams ::
                DB [(Single (Maybe Int64), Single Text, Single Int, Single Int, Single Int)]
        agRows <-
            rawSql (limited maxStatsGroups byAgentSql) baseParams ::
                DB [(Single (Maybe Int64), Single Text, Single Int, Single Int, Single Int, Single (Maybe Int))]
        stRows <-
            rawSql (limited maxStatsGroups byStatusSql) baseParams ::
                DB [(Single Text, Single Int)]
        prRows <-
            rawSql (limited maxStatsGroups byPrioritySql) baseParams ::
                DB [(Single Text, Single Int)]
        return (sRows, siRows, coRows, agRows, stRows, prRows)
    when
        ( any
            (> maxStatsGroups)
            [length siteRows, length compRows, length agentRows, length statusRows, length prioRows]
        )
        statsOverflow

    returnJson
        $ object
            [ "startDate" .= T.pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" startDay)
            , "endDate" .= T.pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" endDay)
            , "summary" .= buildSummaryDto summaryRows Nothing 0
            , "bySiteLocation"
                .= [ object
                        [ "siteLocationId" .= sid
                        , "siteCode" .= scode
                        , "siteName" .= sname
                        , "totalTickets" .= tot
                        , "openTickets" .= opn
                        , "resolvedTickets" .= res
                        , "avgResponseTimeMins" .= avgResp
                        , "avgResolutionTimeMins" .= avgResol
                        ]
                   | ( Single sid
                        , Single scode
                        , Single sname
                        , Single tot
                        , Single opn
                        , Single res
                        , Single avgResp
                        , Single avgResol
                        ) <-
                        siteRows
                   ]
            , "byCompany"
                .= [ object
                        [ "companyId" .= cid
                        , "companyName" .= cname
                        , "totalTickets" .= tot
                        , "openTickets" .= opn
                        , "resolvedTickets" .= res
                        ]
                   | (Single cid, Single cname, Single tot, Single opn, Single res) <- compRows
                   ]
            , "byAgent"
                .= [ object
                        [ "agentId" .= aid
                        , "agentName" .= aname
                        , "totalAssigned" .= tot
                        , "openTickets" .= opn
                        , "resolvedTickets" .= res
                        , "avgResolutionTimeMins" .= avgResol
                        ]
                   | (Single aid, Single aname, Single tot, Single opn, Single res, Single avgResol) <- agentRows
                   ]
            , "byStatus"
                .= [ object ["label" .= lbl, "count" .= cnt]
                   | (Single lbl, Single cnt) <- statusRows
                   ]
            , "byPriority"
                .= [ object ["label" .= lbl, "count" .= cnt]
                   | (Single lbl, Single cnt) <- prioRows
                   ]
            ]

getApiStatsReportsCsvR :: Handler TypedContent
getApiStatsReportsCsvR = do
    void $ requirePermission Perm.viewReports
    (_startDay, _endDay, filterSql, baseParams) <- parseStatsQueryParams

    let csvSql =
            "SELECT "
                <> "t.id, t.subject, "
                <> "COALESCE(ts.name, ''), COALESCE(tp.name, ''), "
                <> "COALESCE(sl.code, ''), COALESCE(sl.name, ''), "
                <> "COALESCE(comp.name, ''), "
                <> "COALESCE(NULLIF(TRIM(COALESCE(req_u.first_name, '') || ' ' || COALESCE(req_u.last_name, '')), ''), ''), "
                <> "COALESCE(NULLIF(TRIM(COALESCE(ag_u.first_name, '') || ' ' || COALESCE(ag_u.last_name, '')), ''), 'Unassigned'), "
                <> "(t.created_at AT TIME ZONE 'UTC')::date, "
                <> "t.response_time_mins, t.resolution_time_mins "
                <> "FROM ticket t "
                <> "LEFT JOIN ticket_status ts ON ts.id = t.status_id "
                <> "LEFT JOIN ticket_priority tp ON tp.id = t.priority_id "
                <> "LEFT JOIN \"user\" req_u ON req_u.id = t.requester_id "
                <> "LEFT JOIN \"user\" ag_u ON ag_u.id = t.assigned_to_id "
                <> "LEFT JOIN site_location sl ON sl.id = t.site_location_id "
                <> "LEFT JOIN company comp ON comp.id = COALESCE(req_u.company_id, sl.company_id) "
                <> "WHERE (t.created_at AT TIME ZONE 'UTC')::date >= ?::date "
                <> "  AND (t.created_at AT TIME ZONE 'UTC')::date <= ?::date"
                <> filterSql
                <> " ORDER BY t.created_at DESC, t.id DESC"

    rows <-
        runDB (applyReportDbLimits >> rawSql (limited maxStatsCsvRows csvSql) baseParams) ::
            Handler
                [ ( (Single Int64, Single Text, Single Text, Single Text, Single Text, Single Text)
                  , (Single Text, Single Text, Single Text, Single Cal.Day, Single (Maybe Int), Single (Maybe Int))
                  )
                ]

    when (length rows > maxStatsCsvRows) statsOverflow
    let headerRow =
            "Ticket ID,Subject,Status,Priority,Site Code,Site Name,Company,Requester,Assigned Agent,Created Date,Response Mins,Resolution Mins"
        bodyRows =
            [ T.intercalate
                ","
                [ tshow tid
                , csvCell subj
                , csvCell st
                , csvCell pr
                , csvCell scode
                , csvCell sname
                , csvCell cname
                , csvCell rname
                , csvCell aname
                , pack (TimeFmt.formatTime TimeFmt.defaultTimeLocale "%Y-%m-%d" d)
                , maybe "" tshow mResp
                , maybe "" tshow mResol
                ]
            | ( (Single tid, Single subj, Single st, Single pr, Single scode, Single sname)
                , (Single cname, Single rname, Single aname, Single d, Single mResp, Single mResol)
                ) <-
                rows
            ]
        csvBody = TE.encodeUtf8 (T.unlines (headerRow : bodyRows))
    when (toInteger (BS.length csvBody) > maxExportBytes) statsOverflow

    addHeader "Content-Disposition" "attachment; filename=\"ticket-statistics-report.csv\""
    return $ TypedContent "text/csv; charset=utf-8" (toContent csvBody)

-- | RFC 4180 CSV cell quoting with formula-injection neutralization.
csvCell :: Text -> Text
csvCell raw =
    let safe =
            case T.uncons raw of
                Just (c, _) | c `elem` ['=', '+', '-', '@', '\t', '\r'] -> "'" <> raw
                _ -> raw
        escaped = T.replace "\"" "\"\"" safe
     in "\"" <> escaped <> "\""

parseStatsQueryParams :: Handler (Cal.Day, Cal.Day, Text, [PersistValue])
parseStatsQueryParams = do
    today <- utctDay <$> liftIO getCurrentTime
    let (currentYear, _, _) = Cal.toGregorian today
        defaultStart = Cal.fromGregorian currentYear 1 1
        defaultEnd = Cal.fromGregorian currentYear 12 31

    mStartTxt <- lookupGetParam "start"
    mEndTxt <- lookupGetParam "end"
    mInboxTxt <- lookupGetParam "inboxId"
    mPriorityTxt <- lookupGetParam "priorityId"
    mSiteTxt <- lookupGetParam "siteLocationId"
    mCompanyTxt <- lookupGetParam "companyId"

    startDay <- parseDayOrDefault "start" defaultStart mStartTxt
    endDay <- parseDayOrDefault "end" defaultEnd mEndTxt

    when (startDay > endDay)
        $ sendStatusJSON status400
        $ object
            ["errors" .= (["start date must be on or before end date."] :: [Text])]

    when (Cal.diffDays endDay startDay > maxReportSpanDays)
        $ sendStatusJSON status400
        $ object
            [ "errors"
                .= ([reportSpanError] :: [Text])
            ]

    mInboxId <- parseOptionalInt64 "inboxId" mInboxTxt
    mPriorityId <- parseOptionalInt64 "priorityId" mPriorityTxt
    mSiteId <- parseOptionalInt64 "siteLocationId" mSiteTxt
    mCompanyId <- parseOptionalInt64 "companyId" mCompanyTxt

    let extraFilters =
            catMaybes
                [ (\iid -> ("t.inbox_id = ?", PersistInt64 iid)) <$> mInboxId
                , (\pid -> ("t.priority_id = ?", PersistInt64 pid)) <$> mPriorityId
                , (\sid -> ("t.site_location_id = ?", PersistInt64 sid)) <$> mSiteId
                , (\cid -> ("COALESCE(req_u.company_id, sl.company_id) = ?", PersistInt64 cid)) <$> mCompanyId
                ]
        filterSql = mconcat [" AND " <> c | (c, _) <- extraFilters]
        baseParams = [PersistDay startDay, PersistDay endDay] ++ map snd extraFilters

    return (startDay, endDay, filterSql, baseParams)

buildSummarySql :: Text -> Text
buildSummarySql filterSql =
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
        <> "LEFT JOIN \"user\" req_u ON req_u.id = t.requester_id "
        <> "LEFT JOIN site_location sl ON sl.id = t.site_location_id "
        <> "WHERE (t.created_at AT TIME ZONE 'UTC')::date >= ?::date "
        <> "  AND (t.created_at AT TIME ZONE 'UTC')::date <= ?::date"
        <> filterSql

buildSummaryDto ::
    [(Single Int, Single Int, Single Int, Single Int, Single (Maybe Int), Single (Maybe Int))] ->
    Maybe Text ->
    Int ->
    CalendarSummaryDto
buildSummaryDto summaryRows busiestDate busiestCount =
    case summaryRows of
        ((Single tot, Single opn, Single res, Single hi, Single avgResp, Single avgResol) : _) ->
            CalendarSummaryDto
                { csTotalTickets = tot
                , csOpenTickets = opn
                , csResolvedTickets = res
                , csHighPriorityTickets = hi
                , csAvgResponseTimeMins = avgResp
                , csAvgResolutionTimeMins = avgResol
                , csBusiestDate = busiestDate
                , csBusiestDayCount = busiestCount
                }
        [] ->
            CalendarSummaryDto 0 0 0 0 Nothing Nothing Nothing 0

parseDayOrDefault :: Text -> Cal.Day -> Maybe Text -> Handler Cal.Day
parseDayOrDefault _ defDay Nothing = return defDay
parseDayOrDefault field defDay (Just raw) =
    let cleaned = T.strip raw
     in if T.null cleaned
            then return defDay
            else case TimeFmt.parseTimeM True TimeFmt.defaultTimeLocale "%Y-%m-%d" (unpack cleaned) of
                Just d -> return d
                Nothing ->
                    sendStatusJSON status400
                        $ object
                            ["errors" .= ([field <> " must be formatted as YYYY-MM-DD."] :: [Text])]

parseOptionalInt64 :: Text -> Maybe Text -> Handler (Maybe Int64)
parseOptionalInt64 _ Nothing = return Nothing
parseOptionalInt64 field (Just raw) =
    let cleaned = T.strip raw
     in if T.null cleaned
            then return Nothing
            else case readMay cleaned of
                Just n -> return (Just n)
                Nothing ->
                    sendStatusJSON status400
                        $ object
                            ["errors" .= ([field <> " must be a valid integer."] :: [Text])]
