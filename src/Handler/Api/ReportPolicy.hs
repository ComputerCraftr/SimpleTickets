{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.ReportPolicy where

import Data.Time (NominalDiffTime)
import Import

maxReportSpanDays :: Integer
maxReportSpanDays = 731

reportPageSize, maxSearchLength, maxReportPage, maxExportPairsPdf, maxExportPairsTabular :: Int64
reportPageSize = 20
maxSearchLength = 100
maxReportPage = 10000000
maxExportPairsPdf = 150
maxExportPairsTabular = 1000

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
