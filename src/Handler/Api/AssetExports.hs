{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.AssetExports (Cell (..), sendExport) where

import qualified Data.Aeson as A
import qualified Data.ByteString.Lazy as BL
import Handler.Api.ReportPolicy (exportWorkerHeapMiB, maxExportBytes, maxExportSeconds)
import Handler.Api.Worker (Worker (..), runWorker)
import Import hiding (Number)

data Cell = Label Text | Number Int64 | Count Int | Blank

instance A.ToJSON Cell where
    toJSON (Label v) = A.toJSON v
    toJSON (Number v) = A.toJSON (tshow v)
    toJSON (Count v) = A.toJSON v
    toJSON Blank = A.Null

sendExport :: Text -> Text -> [[Cell]] -> Handler Value
sendExport format _ rows = do
    let mime = case format of
            "csv" -> Just "text/csv; charset=utf-8"
            "xlsx" -> Just "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            "pdf" -> Just "application/pdf"
            _ -> Nothing
    contentType <- maybe (invalidArgs ["Unsupported export format"]) pure mime
    let renderer =
            Worker
                { workerScript = "/app/frontend/asset-export.mts"
                , workerHeapMiB = exportWorkerHeapMiB
                , workerSeconds = maxExportSeconds
                , workerOutputBytes = maxExportBytes
                }
    result <- liftIO $ runWorker renderer [unpack format] (\h -> BL.hPut h (A.encode rows))
    case result of
        Nothing ->
            sendStatusJSON status413
                $ object ["errors" .= (["Export exceeded its size or processing limit."] :: [Text])]
        Just bytes -> do
            addHeader "Content-Disposition" ("attachment; filename=depreciation." <> format)
            sendResponse (TypedContent contentType (toContent bytes))
