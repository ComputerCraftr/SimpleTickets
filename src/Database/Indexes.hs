{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Database.Indexes (
    ensureIndexes,
) where

import ClassyPrelude.Yesod
import Database.Persist.Sql (rawExecute)

{- | Idempotently create PostgreSQL full-text search, RBAC, and statistics indexes.
Mirrors sql/postgres_indexes.sql so Docker and test setups apply them automatically.
-}
ensureIndexes :: (MonadIO m) => ReaderT SqlBackend m ()
ensureIndexes = mapM_ (`rawExecute` []) indexStatements

indexStatements :: [Text]
indexStatements =
    [ "CREATE INDEX IF NOT EXISTS idx_ticket_subject_fts ON ticket USING GIN (to_tsvector('english', coalesce(subject, '')))"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_thread_body_fts ON ticket_thread USING GIN (to_tsvector('english', coalesce(body, '')))"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_thread_ticket_created ON ticket_thread (ticket_id, created_at, id)"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_created_at ON ticket (created_at DESC)"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_status_created ON ticket (status_id, created_at)"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_tag_tag ON ticket_tag (tag)"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_site_location_created ON ticket (site_location_id, created_at)"
    , "CREATE INDEX IF NOT EXISTS idx_ticket_requester_created ON ticket (requester_id, created_at DESC)"
    , "CREATE INDEX IF NOT EXISTS idx_site_location_company ON site_location (company_id, is_active)"
    , "CREATE INDEX IF NOT EXISTS idx_user_company ON \"user\" (company_id)"
    , "CREATE INDEX IF NOT EXISTS idx_user_site_location_site ON user_site_location (site_location_id, user_id)"
    , "CREATE INDEX IF NOT EXISTS idx_impersonation_log_actor ON impersonation_log (actor_user_id, started_at DESC)"
    ]
