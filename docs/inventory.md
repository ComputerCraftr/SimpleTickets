# Inventory and depreciation

## Configure access

Open Administration and assign one or more roles. Each inventory permission uses the scope of the role granting it. Scopes cover personal assignments, linked sites, the company or all companies. Impersonation also checks the operator's rights. A Customer who is also an Agent can work in both capacities, including on their own tickets.

| Default role | Scope | Inventory actions |
| --- | --- | --- |
| Customer | Personal | View assigned assets and report damage |
| Agent | Sites | Register, edit, assign, transfer and record damage |
| Supervisor | Sites | Agent actions plus costs, reports, export and adjustment approval |
| Inventory Manager | Company | Agent actions and categories |
| Finance | Company | View, enter costs, configure depreciation, approve adjustments and export reports |
| Administrator | All | All actions including currency, bulk updates and backdating |

## Register and move assets

1. In Inventory → Settings, set the company's currency before entering financial data. This is a one-time choice. Create categories and set their useful life in days and residual amount.
2. Add an asset with a company-specific tag, name, category and active site. A user is optional and must belong to that company. Search by internal ID, tag or name. For longer lists, narrow the search to find choices beyond the first 50.
3. Open an asset to change its holder or choose another site. Keep, change or clear the holder. The sender remains responsible until the receiving site confirms receipt. Use Incoming or Outgoing to review pending transfers. Staff authorized at both sites can complete the move directly. The receiving site gets the whole UTC day of acceptance.
4. Finance opens the Finance queue and records acquisition cost and in-service date. A missing cost remains pending. Category terms are copied for new registrations. Individual overrides and prospective bulk changes are separate actions.
5. Record damage from the asset page. Damage alone leaves value unchanged. To reduce value, approve an amount with a reason. It takes effect on approval unless an authorized operator backdates it. Review the asset timeline and monthly balances for the effect.

## Read history

In Administration → Accounts, open Role history for a user. In Inventory, open an asset to filter its timeline. Both calendar endpoints are inclusive UTC dates. A single day runs from midnight up to, but excluding, the following midnight. Leave an endpoint blank for an open range. The ticket detail API also accepts optional `start` and `end` dates in `YYYY-MM-DD` format for thread entries.

- A role is active from its exact grant timestamp up to, but excluding, its revocation timestamp. Removal takes effect immediately. Adding the same role again creates a separate interval. Intervals for the same account and role cannot overlap. History shows intervals that intersect the selected dates. A role removed at midnight does not appear on the following day.
- Only current permissions authorize access, including when viewing a past period. Impersonation requires current operator authority. Inventory checks both accounts. Revoking the last active administrator is refused. If access changes, refresh the page and run the report again before exporting.
- Version 4 records imported memberships from the migration instant. Their earlier validity is unknown. New attributed actions reference a grant and resolve its canonical role. A displayed role name does not reconstruct past permission settings. Older ticket author roles are retained. Missing evidence stays unknown.
- Asset timelines use effective dates and show the UTC recording time separately. A backdated adjustment uses the grant at recording time. The opening value includes events through the previous day, even when hidden by the filter. The closing value includes the final day through today. Transfer acceptance assigns that whole day to the receiving site once.

## Reconcile reports

Choose monthly, quarterly, annual or custom dates through today. The requested range may span at most 731 days. Earlier events remain available for calculating opening balances. Group by company, site, category, holder or asset and drill into a currency group. Site and holder changes can produce several intervals for one asset. Daily straight-line charges start on the in-service date. After a reduction the remaining depreciable amount is spread across the remaining days. Calculations use fractional minor units until rounding cumulative amounts at reporting boundaries.

Original figures reflect events recorded by the end of the period in UTC. Updated figures include late financial registration and approved backdated events from their effective dates. Compare opening and closing book values, cost, period and accumulated depreciation, reductions, residual value, change and pending counts. Never add different currencies together.

Reports page 20 groups or intervals at a time. Each group total includes its complete authorized population. Rerun after a data or permission change (HTTP 409). One process admits two reports, one export and one request per actor at a time. Retry later on HTTP 429. A statement has 15 seconds, calculation has a 30-second budget and the overall request has 60 seconds.

CSV, XLSX and PDF downloads use the report filters and revision. Each group total and each detail interval contributes two rows for the original and updated figures. Narrow the filters on HTTP 413. The PDF limit is 300 data rows and the CSV and XLSX limit is 2,000. The worker has 30 seconds, a 128 MiB JavaScript heap limit, a 1 MiB input limit and an 8 MiB output limit. The heap limit excludes native memory. These are bounded synchronous exports. There is no background queue for larger files.

## Schedule and verify

After [schema deployment](../README.md#postgresql-schema-and-privileges), schedule this command externally after each UTC month-end. It fills missed months from recorded history and skips existing checkpoints. Reports can replay the ledger without a checkpoint.

```bash
docker compose -f docker-compose.prod.yml exec -T web /app/bin/simple-tickets --inventory-snapshots
```

Run `python3 scripts/check_compose.py` with a local Chromium executable configured in `CHROMIUM_PATH` for disposable browser checks. For the larger check, load [the scale fixture](../test/fixtures/inventory_scale.sql) once into a disposable seeded database. Set the disposable admin credentials and run `SIMPLETICKETS_SCALE_TEST=1 node frontend/check-browser.ts http://127.0.0.1:PORT` against that stack. The test checks two currencies, totals, bounded pages, repeated navigation and oversize rejection. Never load fixtures into a live database.
