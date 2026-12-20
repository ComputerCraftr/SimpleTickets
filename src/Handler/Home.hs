{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Home (
    getHomeR,
    getLoginPageR,
    getSignupPageR,
    getTicketsPageR,
    getCalendarPageR,
    getAdminPageR,
) where

import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import Import
import System.Directory (doesFileExist)
import Text.Blaze.Html (preEscapedToHtml)

{- | Serve the compiled Vue 3 + Tailwind CSS v4 SPA shell from static/dist/index.html,
injecting Yesod CSRF meta tags for the API client. Falls back to an accessible shell
with Dark Reader lock and a <noscript> enable-javascript.com warning if frontend
assets have not been compiled yet (e.g., during backend-only test runs).
-}
getHomeR :: Handler Html
getHomeR = do
    staticDir <- appStaticDir . appSettings <$> getYesod
    let indexPath = staticDir </> "dist" </> "index.html"
    fileExists <- liftIO $ doesFileExist indexPath
    if fileExists
        then do
            rawHtml <- liftIO $ TIO.readFile indexPath
            let metaTags =
                    mconcat
                        [ "<meta name=\"csrf-header\" content=\""
                        , csrfMetaHeaderName
                        , "\">\n"
                        , "<meta name=\"csrf-cookie\" content=\""
                        , csrfMetaCookieName
                        , "\">\n"
                        ]
                injected =
                    if "</head>" `T.isInfixOf` rawHtml
                        then T.replace "</head>" (metaTags <> "</head>") rawHtml
                        else metaTags <> rawHtml
            return $ preEscapedToHtml injected
        else
            return
                $ preEscapedToHtml
                $ mconcat
                    [ "<!doctype html><html lang=\"en\"><head>"
                    , "<meta charset=\"UTF-8\">"
                    , "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">"
                    , "<meta name=\"color-scheme\" content=\"light dark\">"
                    , "<meta name=\"darkreader-lock\">"
                    , "<meta name=\"csrf-header\" content=\""
                    , csrfMetaHeaderName
                    , "\">"
                    , "<meta name=\"csrf-cookie\" content=\""
                    , csrfMetaCookieName
                    , "\">"
                    , "<title>SimpleTickets</title>"
                    , "</head><body>"
                    , "<noscript><div role=\"alert\">"
                    , "JavaScript is required to use SimpleTickets. Visit "
                    , "<a href=\"https://www.enable-javascript.com/\" target=\"_blank\" rel=\"noopener noreferrer\">"
                    , "https://www.enable-javascript.com/</a> for instructions."
                    , "</div></noscript>"
                    , "<div id=\"app\">"
                    , "<main><h1>SimpleTickets</h1>"
                    , "<p>Frontend assets not built yet. Run <code>npm run build</code> in <code>frontend/</code>.</p>"
                    , "</main></div></body></html>"
                    ]

getLoginPageR :: Handler Html
getLoginPageR = getHomeR

getSignupPageR :: Handler Html
getSignupPageR = getHomeR

getTicketsPageR :: Handler Html
getTicketsPageR = getHomeR

getCalendarPageR :: Handler Html
getCalendarPageR = getHomeR

getAdminPageR :: Handler Html
getAdminPageR = getHomeR
