{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.AssetExports (Cell (..), sendExport) where

import qualified Control.Exception as E
import qualified Data.Aeson as A
import qualified Data.ByteString as BS
import qualified Data.ByteString.Lazy as BL
import Handler.Api.ReportPolicy (exportWorkerHeapMiB, maxExportBytes, maxExportSeconds)
import Import hiding (Number, path)
import qualified System.Directory as D
import qualified System.Exit as Exit
import qualified System.IO as IO
import qualified System.Process as P
import qualified System.Timeout as Timeout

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
    result <- liftIO $ do
        tmp <- D.getTemporaryDirectory
        E.bracket
            (IO.openBinaryTempFile tmp "st-export-input")
            (\(path, h) -> IO.hClose h `E.catch` ignore >> D.removeFile path `E.catch` ignore)
            $ \(input, h) ->
                E.bracket
                    (IO.openBinaryTempFile tmp "st-export-output")
                    (\(path, out) -> IO.hClose out `E.catch` ignore >> D.removeFile path `E.catch` ignore)
                    $ \(output, out) -> do
                        BL.hPut h (A.encode rows)
                        IO.hClose h
                        IO.hClose out
                        done <-
                            Timeout.timeout (maxExportSeconds * 1000000)
                                $ P.readProcessWithExitCode
                                    "node"
                                    [ "--max-old-space-size=" <> show exportWorkerHeapMiB
                                    , "/app/frontend/asset-export.mts"
                                    , unpack format
                                    , input
                                    , output
                                    ]
                                    ""
                        case done of
                            Just (Exit.ExitSuccess, _, _) -> do
                                size <- D.getFileSize output
                                if size > maxExportBytes then pure Nothing else Just <$> BS.readFile output
                            _ -> pure Nothing
    case result of
        Nothing ->
            sendStatusJSON status413
                $ object ["errors" .= (["Export exceeded its size or processing limit."] :: [Text])]
        Just bytes -> do
            addHeader "Content-Disposition" ("attachment; filename=depreciation." <> format)
            sendResponse (TypedContent contentType (toContent bytes))
  where
    ignore :: E.IOException -> IO ()
    ignore _ = pure ()
