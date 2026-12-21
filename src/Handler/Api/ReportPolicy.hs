{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.ReportPolicy where

import Data.Time (NominalDiffTime)
import Database.Persist.Sql (Single (..), rawExecute, rawSql)
import Import

maxReportSpanDays :: Integer
maxReportSpanDays = 731

reportPageSize, maxReportPage, maxExportPairsPdf, maxExportPairsTabular :: Int64
reportPageSize = 20
maxReportPage = 10000000
maxExportPairsPdf = 150
maxExportPairsTabular = 1000

maxSearchLength, maxRevisionLength :: Int
maxSearchLength = 100
-- The SQL revision is 32 hexadecimal characters.
maxRevisionLength = 32

maxReportInputBytes :: Int64
maxReportInputBytes = 1048576

maxReportSeconds, maxExportSeconds :: Int
maxReportSeconds = 60
maxExportSeconds = 30

maxExportBytes :: Integer
maxExportBytes = 8 * 1024 * 1024

-- Replay limits apply to each batch. Admission limits apply per process.
reportBatchSize, maxBatchEvents, maxBatchSnapshots, maxConcurrentReports :: Int
reportBatchSize = 128
maxBatchEvents = 4096
maxBatchSnapshots = 256
maxConcurrentReports = 2

maxCalculationSeconds :: NominalDiffTime
maxCalculationSeconds = 30

reportStatementTimeout :: Text
reportStatementTimeout = "15s"

exportWorkerHeapMiB :: Int
exportWorkerHeapMiB = 128

reportSpanError :: Text
reportSpanError = "Start and end must be at most " <> tshow maxReportSpanDays <> " days apart."

-- Statistics return full breakdowns or a complete CSV. Fetch one extra row
-- so overflow is distinguishable from a report that exactly fits.
maxStatsGroups, maxStatsCsvRows :: Int
maxStatsGroups = 1000
maxStatsCsvRows = 2000

applyReportDbLimits :: DB ()
applyReportDbLimits = do
    void
        ( rawSql "select set_config('statement_timeout', ?, true)" [PersistText reportStatementTimeout] ::
            DB [Single Text]
        )
    rawExecute "set local work_mem='4MB'" []
