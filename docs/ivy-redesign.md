# ExpenseHub 0.14 — Ivy redesign preview
Base: 0.13.0+16, feature/lifehub-bridge (8fd61532). Do not merge or replace the known working APK until verified on the target phone.

- Flutter UI, Ivy palette (see THIRD_PARTY_NOTICES.md), two-tab navigation, receipt/OCR and all existing management flows retained.
- Version 11 SQLite migration adds wallet sorting, exclusion, signed audited adjustments and date-specific spending limits. Old balances are not recomputed. Reversals apply a compensating delta; neither adjustment nor reversal is an expense or credit.
- Planner uses the existing explicit record/skip workflow for the next unresolved occurrence. Future recurring series are not expanded; forecast excludes anticipated receipts from available funds.
- Android reminder content is privacy-safe and routes via an opaque event key. Existing reminder rows resolve targets from their keys, including stale occurrence fallback. No lock-screen amounts or names are included.
- Analytics filters apply to recorded expenses, with native currency range, prior-period comparison, grouping drilldown, original currency totals, PDF/CSV export, and one saved preset. Wallet forecast is separate. More advanced tagging, full recurring forecast, widgets and loan tracking are follow-up work.
- Existing LifeHub and PeopleHub contract and Android package identifier are unchanged.

## Verification before replacing a stable build
1. Export encrypted backup from the old install. Restore schemas 5–10 plus schema 11 in a test profile. Verify attachments, wallets, project and people mappings.
2. Check signed balance adjustment / reversal / stale balance rejection and unchanged income/expense stats.
3. Check record/skip and recurring rollover, including month-end and date picker.
4. Tap notification from closed and foreground app, locked and unlocked; open its related record, and test stale/deleted occurrence.
5. Verify dark/light/AMOLED screens on a narrow Android phone, check card readability, OCR and attachments.
6. Compare grouped analytics, missing exchange rates and exported totals. Confirm LifeHub and PeopleHub snapshots.
7. Targeted tests: flutter test test/backup_restore_test.dart test/ivy_redesign_test.dart (no emulator).
