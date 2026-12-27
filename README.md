# ExpenseHub

Offline-first Flutter work and personal expense tracker. Local SQLite, local account security, wallets, currency conversion, expense and project records, savings, budgets, reports and encrypted full-data backups.

## Offline Intelligence Center

- Conversational local GGUF assistant with saved history by workspace, streaming responses and bounded context. Quick rule-based fallback works without model weights.
- Smart notification inbox: deduplicated 80% and 100% budget warnings using available dated currency conversion; missing rates are identified.
- Automation CRUD: daily, weekly and monthly reminders, wallet low-balance and budget threshold rules. Rules create notifications, never financial transactions.
- Android notifications are opt-in and contain no financial details on the lock screen.
- Checks run on app opening/unlock, returning from financial management and every three minutes while open. Planner reminders opt into inexact, privacy-safe Android alarms around 9 AM; reboot restores future schedules. Android battery policy and force-stop can delay or prevent delivery.
- Schema 7 includes automation rules and notification history. Existing schema-5 and schema-6 encrypted backups remain importable.
- Optional on-device GGUF intent routing via llama.cpp; recommended Qwen3 0.6B Q4_K_M. Import the model from local storage, without network access. The quick rule-based assistant remains available without it. Model weights are excluded from backups. Android 8+ is required for the native inference plugin.

## Build

Run the Android workflow under GitHub Actions and download the ExpenseHub-Android-arm64-release artifact. The workflow generates the Android platform and installs the biometric activity, privacy-safe native notification channel, launcher icon, and OCR configuration. It runs Flutter analysis and unit tests before building.

## Architecture

`ExpenseRepository` is the persistence boundary; `SqliteRepository` is the local implementation. `IntelligenceEngine` uses read-only reports, validated local rules, and a deduplicated notification table. It has no network access or AI provider credentials.

## v0.8.1

- Review and confirm assistant action drafts for expense, wallet credit, transfer, savings, budget, planned spending/receiving, pocket money and reminders.
- Pocket money uses normal wallets with a configurable low-balance alert.
- Upcoming spending and receiving, with daily/weekly/monthly/yearly recurrence, action history, explicit recording or skipping, and month-end clamping. Planning never changes the balance.
- Smart alerts for upcoming, due, overdue, low pocket money and seven-day wallet shortfalls, excluding unreceived funds.
- Schema 8 backs up planner entries, resolved occurrence history, pocket settings and chat history; schema 5–7 backups remain importable.

## AssistantHub graph context
Approve the installed AssistantHub from Export for ChatGPT / AI > AssistantHub context. A minimal structured snapshot is encrypted locally and served only to the approved installed package/certificate. Source refresh happens while in use; timestamps reveal staleness. Revoke to stop reads; exported copies cannot be recalled. No app data changes are allowed via this provider. The APK pipeline builds ARM64 without automatic Flutter analysis/tests; tests remain in the repository.

## 0.14 preview
See [Ivy redesign preview](docs/ivy-redesign.md) and [third-party notices](THIRD_PARTY_NOTICES.md). Source is distributed under GPL-3.0-only.
