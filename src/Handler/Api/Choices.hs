{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Choices (lockedCompany, lockedSite) where

import Database.Persist.Sql (rawSql)
import Import

-- Keep the selected row stable until its dependent mutation commits.
lockedCompany :: CompanyId -> DB (Maybe Company)
lockedCompany cid = do
    rows <- rawSql "select ?? from company where id=? for share" [toPersistValue cid]
    pure (entityVal <$> headMay rows)

lockedSite :: SiteLocationId -> DB (Maybe SiteLocation)
lockedSite sid = do
    rows <- rawSql "select ?? from site_location where id=? for share" [toPersistValue sid]
    pure (entityVal <$> headMay rows)
