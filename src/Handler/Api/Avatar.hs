{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Avatar where

import Auth.RBAC
import qualified Control.Exception as E
import Data.Aeson (withObject)
import Data.Aeson.Types (parseMaybe)
import qualified Data.ByteString as BS
import Database.Persist.Sql (Single (..), rawSql)
import Import
import qualified Network.Wai as Wai
import qualified System.Directory as D
import qualified System.Exit as Exit
import qualified System.IO as IO
import qualified System.Process as P
import qualified System.Timeout as Timeout

badAvatar :: Text -> Handler a
badAvatar msg = sendStatusJSON status400 $ object ["errors" .= [msg]]

owner :: Handler UserId
owner = do
    addHeader "Cache-Control" "private, no-store"
    ctx <- requireAuthContext
    when (acImpersonating ctx) $ permissionDenied "Stop impersonating to manage your avatar"
    pure $ entityKey (acActor ctx)

saveAvatar :: UserId -> Maybe Text -> Maybe ByteString -> Handler Value
saveAvatar uid preset image = do
    now <- liftIO getCurrentTime
    runDB
        $ void
        $ upsert
            (Avatar uid preset image now)
            [AvatarPreset =. preset, AvatarImage =. image, AvatarUpdatedAt =. now]
    pure $ object ["preset" .= preset, "uploaded" .= isJust image]

getApiAvatarR :: Handler Value
getApiAvatarR = do
    uid <- owner
    rows <-
        runDB $ rawSql "select preset, image is not null from avatar where user_id=?" [toPersistValue uid] ::
            Handler [(Single (Maybe Text), Single Bool)]
    pure $ case rows of
        [(Single preset, Single uploaded)] -> object ["preset" .= preset, "uploaded" .= uploaded]
        _ -> object ["preset" .= (Nothing :: Maybe Text), "uploaded" .= False]

patchApiAvatarR :: Handler Value
patchApiAvatarR = do
    uid <- owner
    payload <- requireCheckJsonBody
    preset <-
        maybe (badAvatar "Choose an avatar preset") pure
            $ parseMaybe (withObject "avatar" (\o -> o .: "preset")) payload
    unless (preset `elem` (["sun", "moon", "leaf", "wave"] :: [Text]))
        $ badAvatar "Choose an avatar preset"
    saveAvatar uid (Just preset) Nothing

deleteApiAvatarR :: Handler Value
deleteApiAvatarR = do
    uid <- owner
    runDB $ deleteBy (UniqueAvatar uid)
    pure $ object ["preset" .= (Nothing :: Maybe Text), "uploaded" .= False]

getApiAvatarImageR :: Handler TypedContent
getApiAvatarImageR = do
    uid <- owner
    record <- runDB $ getBy (UniqueAvatar uid)
    bytes <- maybe notFound pure (record >>= avatarImage . entityVal)
    addHeader "Cache-Control" "private, no-store"
    addHeader "X-Content-Type-Options" "nosniff"
    pure $ TypedContent "image/png" (toContent bytes)

postApiAvatarR :: Handler Value
postApiAvatarR = do
    uid <- owner
    contentType <- lookupHeader "Content-Type"
    unless (contentType `elem` [Just "image/png", Just "image/jpeg"])
        $ badAvatar "Upload a PNG or JPEG image"
    req <- waiRequest
    slots <- appAvatarBusy <$> getYesod
    let acquire = atomicModifyIORef' slots $ \busy -> if busy then (True, False) else (True, True)
        release taken = when taken $ atomicWriteIORef slots False
    withRunInIO $ \run -> E.bracket acquire release $ \taken ->
        if not taken
            then run $ sendStatusJSON status429 $ object ["errors" .= (["Avatar processing is busy"] :: [Text])]
            else run $ do
                let readBounded total chunks = do
                        chunk <- liftIO $ Wai.getRequestBodyChunk req
                        let size = total + BS.length chunk
                        when (toInteger size > toInteger avatarUploadLimit)
                            $ sendStatusJSON status413
                            $ object ["errors" .= (["Avatar is too large"] :: [Text])]
                        if BS.null chunk then pure $ BS.concat $ reverse chunks else readBounded size (chunk : chunks)
                bytes <- readBounded 0 []
                let png = BS.take 8 bytes == BS.pack [137, 80, 78, 71, 13, 10, 26, 10]
                    jpeg = BS.take 3 bytes == BS.pack [255, 216, 255]
                unless ((contentType == Just "image/png" && png) || (contentType == Just "image/jpeg" && jpeg))
                    $ badAvatar "Image type does not match its contents"
                result <- liftIO $ do
                    tmp <- D.getTemporaryDirectory
                    E.bracket
                        (IO.openBinaryTempFile tmp "st-avatar-input")
                        (\(p, h) -> IO.hClose h `E.catch` ignore >> D.removeFile p `E.catch` ignore)
                        $ \(input, h) ->
                            E.bracket
                                (IO.openBinaryTempFile tmp "st-avatar-output")
                                (\(p, h') -> IO.hClose h' `E.catch` ignore >> D.removeFile p `E.catch` ignore)
                                $ \(output, h') -> do
                                    BS.hPut h bytes
                                    IO.hClose h
                                    IO.hClose h'
                                    result' <-
                                        Timeout.timeout 10000000
                                            $ P.readProcessWithExitCode
                                                "node"
                                                ["--max-old-space-size=128", "/app/frontend/avatar-worker.mts", input, output]
                                                ""
                                    case result' of
                                        Just (Exit.ExitSuccess, _, _) -> do
                                            size <- D.getFileSize output
                                            if size > 262144 then pure Nothing else Just <$> BS.readFile output
                                        _ -> pure Nothing
                image <- maybe (badAvatar "Unable to process avatar image") pure result
                saveAvatar uid Nothing (Just image)
  where
    ignore :: E.IOException -> IO ()
    ignore _ = pure ()
