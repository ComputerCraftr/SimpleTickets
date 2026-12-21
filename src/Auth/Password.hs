{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Auth.Password (
    hashPasswordText,
    passwordLengthError,
    verifyPasswordText,
) where

import ClassyPrelude.Yesod
import Data.Password.Argon2 (
    Argon2,
    PasswordCheck (..),
    PasswordHash (..),
    checkPassword,
    hashPassword,
    mkPassword,
 )
import qualified Data.Text as T

-- | Hash a plaintext password using OWASP-recommended Argon2id.
hashPasswordText :: (MonadIO m) => Text -> m Text
hashPasswordText plain =
    unPasswordHash <$> hashPassword (mkPassword plain)

-- | Verify a plaintext password against a stored Argon2id hash.
verifyPasswordText :: Text -> Text -> Bool
verifyPasswordText plain storedHash =
    case checkPassword (mkPassword plain) (PasswordHash storedHash :: PasswordHash Argon2) of
        PasswordCheckSuccess -> True
        PasswordCheckFail -> False

passwordLengthError :: Text -> Maybe Text
passwordLengthError password
    | T.length password < minimumLength =
        Just $ "Password must be at least " <> tshow minimumLength <> " characters."
    | otherwise = Nothing
  where
    minimumLength = 10
