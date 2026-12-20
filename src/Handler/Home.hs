{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Home (getApiCsrfR, getHomeR) where

import Import

getHomeR :: Handler Html
getHomeR = notFound

getApiCsrfR :: Handler Value
getApiCsrfR = do
    addHeader "Cache-Control" "no-store"
    returnJson $ object ["header" .= csrfMetaHeaderName, "cookie" .= csrfMetaCookieName]
