# LifeHub finance snapshot
In ExpenseHub, Settings > Backup & restore > Export LifeHub summary. Choose personal, work or both, protect with a password and save the .lhfinance file. In LifeHub, open ExpenseHub integration and import this encrypted file. The file is equivalent to the read-only projection of an ExpenseHub full backup, but omits private receipt attachments, contact data, raw expenses, individual notes and authentication. No financial records are changed. Re-export to refresh.

### LifeHub master projects (0.10)
LifeHub creates and owns personal/work projects. Reauthorize both companions and use Projects → Sync to retrieve the approved catalog. The catalog is automatically pulled while unlocked and foregrounded. Project names may be duplicated in LifeHub; ExpenseHub preserves a unique, stable local alias and uses the master UUID for synchronization. Legacy projects can be linked explicitly from the LifeHub editor. Budgets, expenses and savings stay within ExpenseHub; savings reserve funds only once. Project financial data is returned by read-only finance projection with per-currency savings and same-currency budget usage. Deleted/completed master projects are retained locally and excluded from new expense selections. Schema 9 adds project mapping/status and savings project associations and accepts old schema 5–8 backups.

### 0.11 connected preview
PeopleHub contact catalog pairing is independent of LifeHub finance/project
pairing. While open and unlocked, ExpenseHub refreshes names and roles into
stable numeric local people/vendor rows with PeopleHub UUID columns. Explicit
legacy aliases adopt old IDs; no name-based merges. Archive/missing catalog
identities remain linked to past expenses but are excluded from new selection.
Backup schema 10 accepts schema 5–9 and preserves UUID mappings. Optional
reverse sharing of per-contact expense totals/counts by workspace and currency
deduplicates a transaction linked to the same contact as person and vendor.
AI report export under Backup & restore is a user-mediated Markdown export
with aggregate or detailed mode, not a backup and not an API integration.
