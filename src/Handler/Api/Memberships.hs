{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Memberships (getApiMembershipsR) where

import qualified Auth.Permissions as Perm
import Auth.RBAC (ensureCurrentGrants, requirePermission)
import qualified Data.Map.Strict as Map
import Handler.Api.HistoryRange
import Import

getApiMembershipsR :: UserId -> Handler Value
getApiMembershipsR uid = do
    ctx <- requirePermission Perm.manageAccounts
    (start, stop) <- utcBounds <$> historyRange
    pageText <- fromMaybe "0" <$> lookupGetParam "page"
    let pageSize = 50
    page <- case readMay pageText of
        Just n | n >= 0 && n <= maxBound `div` pageSize -> pure n
        _ -> invalidArgs ["Invalid history page"]
    addHeader "Cache-Control" "private, no-store"
    runDB $ do
        ensureCurrentGrants ctx
        void $ get404 uid
        rows <-
            selectList
                ( [MembershipUserId ==. uid]
                    ++ maybe [] (\t -> [MembershipGrantedAt <. t]) stop
                    ++ maybe [] (\t -> [FilterOr [MembershipRevokedAt ==. Nothing, MembershipRevokedAt >. Just t]]) start
                )
                [Desc MembershipGrantedAt, Desc MembershipId, OffsetBy (page * pageSize), LimitTo (pageSize + 1)]
        let grants = map entityVal $ take pageSize rows
        roles <- selectList [RoleId <-. map membershipRoleId grants] []
        let names = Map.fromList [(rid, roleName r) | Entity rid r <- roles]
        pure
            $ object
                [ "items"
                    .= [ object
                            [ "role" .= Map.lookup (membershipRoleId m) names
                            , "grantedAt" .= membershipGrantedAt m
                            , "revokedAt" .= membershipRevokedAt m
                            , "imported" .= membershipImported m
                            ]
                       | m <- grants
                       ]
                , "more" .= (length rows > pageSize)
                ]
