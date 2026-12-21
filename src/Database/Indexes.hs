{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Database.Indexes (
    ensureIndexes,
    ensureMembershipRules,
    indexStatements,
) where

import ClassyPrelude.Yesod
import Data.FileEmbed (embedFile)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import Database.Persist.Sql (rawExecute)

ensureIndexes :: (MonadIO m) => ReaderT SqlBackend m ()
ensureIndexes = mapM_ (`rawExecute` []) indexStatements

-- This file contains only simple CREATE INDEX statements and full-line comments.
-- Execute one statement per prepared query.
indexStatements :: [Text]
indexStatements =
    let sql = TE.decodeUtf8 $(embedFile "sql/postgres_indexes.sql")
        body = T.unlines $ filter (not . T.isPrefixOf "--" . T.stripStart) $ T.lines sql
     in filter (not . T.null) $ map T.strip $ T.splitOn ";" body

-- Only the development migration path runs this. Production applies the same
-- rules via the reviewed migration with a separate database role.
ensureMembershipRules :: (MonadIO m) => ReaderT SqlBackend m ()
ensureMembershipRules = mapM_ (`rawExecute` []) statements
  where
    sql = TE.decodeUtf8 $(embedFile "sql/membership_rules.sql")
    statements = filter (not . T.null) $ map T.strip $ T.splitOn "-- next statement" sql
