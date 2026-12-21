{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.AvatarSpec (spec) where

import Data.Aeson (encode, object, (.=))
import Database.Persist.Sql (fromSqlKey)
import TestImport

spec :: Spec
spec = withApp $ describe "Private avatars" $ do
    it "requires a session and validates preset choices before changing data" $ do
        get ApiAvatarR
        statusIs 401
        (email, password) <- liftIO adminCredentials
        loginViaApi email password
        let choose :: Text -> YesodExample App ()
            choose value = request $ do
                setMethod "PATCH"
                setUrl ApiAvatarR
                addTokenFromCookie
                addRequestHeader ("Content-Type", "application/json")
                setRequestBody $ encode $ object ["preset" .= (value :: Text)]
        choose "sun"
        statusIs 200
        bodyContains "sun"
        choose "unknown"
        statusIs 400
        get ApiAvatarR
        statusIs 200
        bodyContains "sun"
        request $ do
            setMethod "POST"
            setUrl ApiAvatarR
            addTokenFromCookie
            addRequestHeader ("Content-Type", "image/png")
            setRequestBody "not an image"
        statusIs 400
        request $ do
            setMethod "POST"
            setUrl ApiAvatarR
            addTokenFromCookie
            addRequestHeader ("Content-Type", "image/jpeg")
            setRequestBody "still not an image"
        statusIs 400
        get ApiAvatarR
        bodyContains "sun"
        request $ do
            setMethod "DELETE"
            setUrl ApiAvatarR
            addTokenFromCookie
        statusIs 200
        bodyContains "false"
        get ApiAvatarImageR
        statusIs 404

    it "keeps choices private and refuses impersonation" $ do
        target <- createUserWithRole "avatar.customer@example.org" "Avatar" "Customer" "customer" Nothing []
        (email, password) <- liftIO adminCredentials
        loginViaApi email password
        request $ do
            setMethod "PATCH"
            setUrl ApiAvatarR
            addTokenFromCookie
            addRequestHeader ("Content-Type", "application/json")
            setRequestBody $ encode $ object ["preset" .= ("moon" :: Text)]
        statusIs 200
        request $ do
            setMethod "POST"
            setUrl ApiAdminImpersonateR
            addTokenFromCookie
            addRequestHeader ("Content-Type", "application/json")
            setRequestBody
                $ encode
                $ object ["targetUserId" .= fromSqlKey target, "reason" .= ("Assist customer" :: Text)]
        statusIs 200
        get ApiAvatarR
        statusIs 403
        loginViaApi "avatar.customer@example.org" "RbacTestPass1!"
        get ApiAvatarR
        statusIs 200
        bodyContains "null"
