{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Choices (lockedCompany, lockedSite, validateUserReferences, replaceUserSites) where

import Database.Persist.Sql (rawSql, toSqlKey)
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

validateUserReferences :: Maybe Int64 -> [Int64] -> Maybe Int64 -> DB Bool
validateUserReferences mCompany sites primary = do
    companyValid <- case mCompany of
        Nothing -> return True
        Just cid -> isJust <$> lockedCompany (toSqlKey cid)
    siteRecords <- mapM (lockedSite . toSqlKey) (sort $ ordNub sites)
    let sitesValid = all (maybe False siteLocationIsActive) siteRecords
        primaryValid = maybe True (`elem` sites) primary
    return $ companyValid && sitesValid && primaryValid

replaceUserSites :: UserId -> [Int64] -> Maybe Int64 -> DB ()
replaceUserSites uid rawIds mPrimary = do
    deleteWhere [UserSiteLocationUserId ==. uid]
    let uniqueIds = ordNub rawIds
        resolvedPrimary = case mPrimary of
            Just p | p `elem` uniqueIds -> Just p
            _ -> headMay uniqueIds
    forM_ uniqueIds $ \sid -> do
        let key = toSqlKey sid :: SiteLocationId
        insert_ (UserSiteLocation uid key (resolvedPrimary == Just sid))
