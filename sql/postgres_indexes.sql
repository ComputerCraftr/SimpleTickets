-- ============================================================================
-- SimpleTickets: PostgreSQL 19 Full-Text Search & Statistics Indexes
-- ============================================================================
-- Adapted from Teamwork Tickets archive indexes for PostgreSQL 19.
-- Idempotent: safe to run repeatedly via psql or automatic Yesod startup.
-- ============================================================================

-- 1. GIN full-text index on ticket.subject
CREATE INDEX IF NOT EXISTS idx_ticket_subject_fts
    ON ticket
    USING GIN (to_tsvector('english', coalesce(subject, '')));

-- 2. GIN full-text index on ticket_thread.body
CREATE INDEX IF NOT EXISTS idx_ticket_thread_body_fts
    ON ticket_thread
    USING GIN (to_tsvector('english', coalesce(body, '')));

-- 3. Composite B-tree index for chronological thread loading per ticket
CREATE INDEX IF NOT EXISTS idx_ticket_thread_ticket_created
    ON ticket_thread (ticket_id, created_at, id);

-- 4. B-tree index for paginated ticket listings and calendar date-range scans
CREATE INDEX IF NOT EXISTS idx_ticket_created_at
    ON ticket (created_at DESC);

-- 5. Composite B-tree index for status + date statistics queries
CREATE INDEX IF NOT EXISTS idx_ticket_status_created
    ON ticket (status_id, created_at);

-- 6. B-tree index for tag filtering
CREATE INDEX IF NOT EXISTS idx_ticket_tag_tag
    ON ticket_tag (tag);
