{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
module Handler.Home
    ( getHomeR
    , getTicketsPageR
    , getCalendarPageR
    ) where

import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import Import
import System.Directory (doesFileExist)
import System.FilePath ((</>))
import Text.Blaze.Html (preEscapedToHtml)

-- | Serve the compiled Vue 3 + Tailwind CSS v4 SPA shell from static/dist/index.html,
-- injecting Yesod CSRF meta tags for the API client. Falls back to a minimal shell
-- if frontend assets have not been compiled yet (e.g., during backend-only test runs).
getHomeR :: Handler Html
getHomeR = do
    staticDir <- appStaticDir . appSettings <$> getYesod
    let indexPath = staticDir </> "dist" </> "index.html"
    exists <- liftIO $ doesFileExist indexPath
    if exists
        then do
            rawHtml <- liftIO $ TIO.readFile indexPath
            let metaTags = mconcat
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
        else return $ preEscapedToHtml $ mconcat
            [ "<!doctype html><html lang=\"en\"><head>"
            , "<meta charset=\"UTF-8\">"
            , "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">"
            , "<meta name=\"csrf-header\" content=\"", csrfMetaHeaderName, "\">"
            , "<meta name=\"csrf-cookie\" content=\"", csrfMetaCookieName, "\">"
            , "<title>SimpleTickets</title>"
            , "</head><body><div id=\"app\">"
            , "<main><h1>SimpleTickets</h1>"
            , "<p>Frontend assets not built yet. Run <code>npm run build</code> in <code>frontend/</code>.</p>"
            , "</main></div></body></html>"
            ]

getTicketsPageR :: Handler Html
getTicketsPageR = getHomeR

getCalendarPageR :: Handler Html
getCalendarPageR = getHomeR
