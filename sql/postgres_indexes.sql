-- ============================================================================
-- SimpleTickets: PostgreSQL 19 Full-Text Search, RBAC & Statistics Indexes
-- ============================================================================
-- Idempotent: safe to run repeatedly via psql or automatic Yesod startup.
-- ============================================================================
-- 1. GIN full-text index on ticket.subject
create index if not exists idx_ticket_subject_fts on ticket using gin (to_tsvector('english', coalesce(subject, '')));

-- 2. GIN full-text index on ticket_thread.body
create index if not exists idx_ticket_thread_body_fts on ticket_thread using gin (to_tsvector('english', coalesce(body, '')));

-- 3. Composite B-tree index for chronological thread loading per ticket
create index if not exists idx_ticket_thread_ticket_created on ticket_thread (ticket_id, created_at, id);

-- 4. B-tree index for paginated ticket listings and calendar date-range scans
create index if not exists idx_ticket_created_at on ticket (created_at desc);

-- 5. Composite B-tree index for status + date statistics queries
create index if not exists idx_ticket_status_created on ticket (status_id, created_at);

-- 6. B-tree index for tag filtering
create index if not exists idx_ticket_tag_tag on ticket_tag (tag);

-- 7. Composite B-tree index for site-location filtering & statistics reports
create index if not exists idx_ticket_site_location_created on ticket (site_location_id, created_at);

-- 8. Composite B-tree index for customer "my tickets" portal queries
create index if not exists idx_ticket_requester_created on ticket (requester_id, created_at desc);

-- 9. Site location ownership lookup by company
create index if not exists idx_site_location_company on site_location (company_id, is_active);

-- 10. User membership lookups by company and site
create index if not exists idx_user_company on "user" (company_id);

create index if not exists idx_user_site_location_site on user_site_location (site_location_id, user_id);

-- 11. Impersonation audit trail lookup
create index if not exists idx_impersonation_log_actor on impersonation_log (actor_user_id, started_at desc);
