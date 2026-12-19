{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
module Database.Indexes
    ( ensureIndexes
    ) where

import ClassyPrelude.Yesod
import Database.Persist.Sql (rawExecute)

-- | Idempotently create PostgreSQL full-text search and statistics indexes.
-- Mirrors sql/postgres_indexes.sql so Docker and test setups apply them automatically.
ensureIndexes :: MonadIO m => ReaderT SqlBackend m ()
ensureIndexes = mapM_ (`rawExecute` []) indexStatements

indexStatements :: [Text]
indexStatements =
    [ "CREATE INDEX IF NOT EXISTS idx_ticket_subject_fts ON ticket USING GIN (to_tsvector('english', coalesce(subject, '')))"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_thread_body_fts ON ticket_thread USING GIN (to_tsvector('english', coalesce(body, '')))"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_thread_ticket_created ON ticket_thread (ticket_id, created_at, id)"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_created_at ON ticket (created_at DESC)"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_status_created ON ticket (status_id, created_at)"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_tag_tag ON ticket_tag (tag)"
    ]
