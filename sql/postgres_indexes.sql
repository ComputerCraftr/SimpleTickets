-- ============================================================================
-- SimpleTickets: PostgreSQL 19 Full-Text Search, RBAC & Statistics Indexes
-- ============================================================================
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

-- 7. Composite B-tree index for site-location filtering & statistics reports
CREATE INDEX IF NOT EXISTS idx_ticket_site_location_created
    ON ticket (site_location_id, created_at);

-- 8. Composite B-tree index for customer "my tickets" portal queries
CREATE INDEX IF NOT EXISTS idx_ticket_requester_created
    ON ticket (requester_id, created_at DESC);

-- 9. Site location ownership lookup by company
CREATE INDEX IF NOT EXISTS idx_site_location_company
    ON site_location (company_id, is_active);

-- 10. User membership lookups by company and site
CREATE INDEX IF NOT EXISTS idx_user_company
    ON "user" (company_id);

CREATE INDEX IF NOT EXISTS idx_user_site_location_site
    ON user_site_location (site_location_id, user_id);

-- 11. Impersonation audit trail lookup
CREATE INDEX IF NOT EXISTS idx_impersonation_log_actor
    ON impersonation_log (actor_user_id, started_at DESC);
