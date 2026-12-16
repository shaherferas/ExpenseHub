# ExpenseHub v0.1

Offline Flutter work and personal expense tracker. Local SQLite, projects, expense CRUD, payment-source labels, search and category totals by currency. No SAP, server or authentication.

## Build
Run the Android workflow under GitHub Actions and download the ExpenseHub-Android artifact. Locally, run `flutter create --platforms=android .`, `flutter pub get`, and `flutter build apk --debug`.

## Architecture
ExpenseRepository is the persistence boundary; SqliteRepository is the local implementation. ErpAdapter is an extension contract. Multi-user authentication, authorization and sync are future work.

## Limitations
Initial development build, not a full clone. Payment sources are labels, not account balances. Receipts, reimbursements, backups and exports are future work. Debug signing is for testing only.
