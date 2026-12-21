{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Worker (Worker (..), runWorker) where

import qualified Control.Exception as E
import qualified Data.ByteString as BS
import Import
import qualified System.Directory as D
import qualified System.Exit as Exit
import qualified System.IO as IO
import qualified System.Process as P
import qualified System.Timeout as Timeout

data Worker = Worker
    { workerScript :: FilePath
    , workerHeapMiB :: Int
    , workerSeconds :: Int
    , workerOutputBytes :: Integer
    }

-- The application chooses the script and both paths. Keep the input and
-- output private and release both files on failure, timeout or cancellation.
runWorker :: Worker -> [String] -> (IO.Handle -> IO ()) -> IO (Maybe ByteString)
runWorker worker args writeInput = do
    tmp <- D.getTemporaryDirectory
    let withWorkerFile suffix = E.bracket (IO.openBinaryTempFile tmp ("st-" <> suffix)) cleanup
    withWorkerFile "input" $ \(input, h) ->
        withWorkerFile "output" $ \(output, out) -> do
            writeInput h
            IO.hClose h
            IO.hClose out
            let flags = ["--max-old-space-size=" <> show (workerHeapMiB worker), workerScript worker]
            done <-
                Timeout.timeout (workerSeconds worker * 1000000)
                    $ P.readProcessWithExitCode "node" (flags ++ args ++ [input, output]) ""
            case done of
                Just (Exit.ExitSuccess, _, _) -> do
                    size <- D.getFileSize output
                    if size <= 0 || size > workerOutputBytes worker then pure Nothing else Just <$> BS.readFile output
                _ -> pure Nothing
  where
    cleanup (file, stream) = do
        IO.hClose stream `E.catch` ignore
        D.removeFile file `E.catch` ignore
    ignore :: E.IOException -> IO ()
    ignore _ = pure ()
