# Kalos Contract

Shared TypeScript library providing database types, RPC wrappers, and Supabase client factories. **Source of truth for all schema changes.**

## Tech Stack

- **Language**: TypeScript 5.3
- **Build**: tsup 8.0
- **Database**: Supabase PostgreSQL
- **Package**: GitHub-hosted npm package

## Project Structure

```
kalos-contract/
├── src/
│   ├── index.ts                # Main exports
│   ├── types/
│   │   ├── database.ts         # Generated Supabase types
│   │   └── helpers.ts          # Type utilities
│   ├── supabase/
│   │   └── client.ts           # Client factories
│   ├── rpc/
│   │   └── index.ts            # RPC wrappers
│   └── queries/
│       └── public.ts           # Public query helpers
├── supabase/
│   ├── migrations/             # 76 canonical migrations
│   │   ├── 20240101000000_migration_0000.sql
│   │   ├── 20240101000001_migration_0001.sql
│   │   └── ...
│   ├── functions/              # Edge functions
│   ├── seed.sql                # Dev seed data
│   └── config.toml             # Supabase CLI config
├── scripts/                    # Migration utilities
├── package.json
├── tsup.config.ts
└── DATABASE_WORKFLOW.md
```

## Exports

### Client Factories

```typescript
// Browser (Vite, Next.js)
createSupabaseBrowserClient({
  url: string,
  anonKey: string,
  storageKey?: string,
  enableTimeoutMs?: number,      // Default: 30s
})

// Expo (React Native + PWA)
createSupabaseExpoClient({
  url: string,
  anonKey: string,
  storage: Storage,              // Required
  storageKey?: string,           // Default 'sb-auth-token' (la webapp e la nuova app la condividono)
  detectSessionInUrl?: boolean,  // true solo sul web (token di reset nell'hash)
  lock?: LockFunc,               // Da iOS/Android: processLock di supabase-js (v0.3.5)
})

// Validation
assertSupabaseConfig(url, anonKey)
```

### Type Exports

```typescript
type Database        // Full schema type
type Tables<T>       // Table row type
type TablesInsert<T> // Insert type
type TablesUpdate<T> // Update type
type Enums           // Enum types
type Views           // View types

// Usage:
type Lesson = Tables<'lessons'>
type NewBooking = TablesInsert<'bookings'>
```

### RPC Wrappers

```typescript
// User booking
bookLesson(client, {lessonId, subscriptionId?})
cancelBooking(client, {bookingId})
bookEvent(client, {eventId})
cancelEventBooking(client, {bookingId})

// Staff booking
staffBookLesson(client, {lessonId, clientId, subscriptionId?})
staffCancelBooking(client, {bookingId})
staffBookEvent(client, {eventId, clientId})
staffCancelEventBooking(client, {bookingId})
```

### Public Query Helpers

```typescript
getPublicSchedule(client, {from?, to?})
getPublicPricing(client)
getPublicActivities(client)
getPublicOperators(client)
getPublicEvents(client, {from?, to?})
fromPublic(client, viewName)  // Generic view access
```

## Commands

```bash
npm install          # Install dependencies
npm run build        # Compile with tsup
npm run typecheck    # Type check only
npm run clean        # Remove dist/
npm run verify       # Full verification

# Database
npm run db:start     # Start local Supabase
npm run db:stop      # Stop local Supabase
npm run db:link      # Connect to remote
npm run db:push      # Apply migrations to remote
npm run db:diff      # Generate migration from changes
npm run db:migrations:list  # Show migration history
npm run verify:migrations   # Check migration integrity
```

## Database Schema

### Core Tables

| Table | Purpose |
|-------|---------|
| `profiles` | User accounts (1:1 with auth.users) |
| `clients` | CRM records (staff-managed) |
| `activities` | Class types/disciplines |
| `operators` | Instructors/staff |
| `lessons` | Scheduled classes |
| `bookings` | Lesson reservations |
| `plans` | Subscription packages |
| `subscriptions` | Active subscriptions |
| `subscription_usages` | Credit tracking |
| `events` | Special events |
| `event_bookings` | Event registrations |
| `promotions` | Discount codes |
| `waitlist` | Lista d'attesa delle lezioni piene (usata dalla sessione 3 in poi) |

### Associazione, incassi e Finanze (dal 2026-09-23, contract v0.3.0)

| Tabella | A cosa serve |
|---|---|
| `association_settings` | Dati dell'associazione, riga unica: da qui escono le ricevute |
| `association_years` | Quota per anno solare: importo e data di decadenza, decisi dal Consiglio Direttivo |
| `member_applications` | Domande di ammissione (art. 4), con le accettazioni registrate |
| `members` | Libro soci (art. 22): numero, ammissione, cessazione |
| `member_fees` | Quota dovuta o pagata, una riga per persona e anno |
| `volunteers`, `volunteer_reimbursements` | Registro dei volontari e rimborsi con allegato obbligatorio |
| `transactions` | Registro degli incassi; i rimborsi sono righe negative |
| `receipts`, `receipt_sequences` | Ricevute numerate per anno, senza buchi |
| `expense_categories`, `recurring_expenses` | Categorie modificabili e spese ricorrenti da confermare |
| `compensation_models`, `compensation_components`, `compensation_tiers`, `compensation_assignments`, `compensation_entries` | Compensi a mattoni (dalla v0.3.14 con le spese della lezione e il tetto a lezione, dalla v0.3.17 con un modello predefinito), congelati quando il mese si chiude |
| `compensation_line_overrides` | Le modifiche al compenso di una singola lezione o evento, per persona (02/11/2026) |
| `event_operators` | Chi tiene un evento, per calcolarne il compenso |
| `activity_groups`, `locations` | Gruppi di attività e luoghi (sito e app) |
| `trials` | Lezioni di prova: una per attività, sempre gratuite; «convertita» = ha comprato dopo la prova (dalla v0.3.13 non scala ingressi) |
| `site_rebuild_state` | Riga unica: quando il sito va ricostruito e com'è andata l'ultima build (sessione 6) |
| `stripe_events`, `stripe_payments`, `stripe_refunds` | Pagamenti online: memoria del webhook, pagamenti (con `source`, `metadata`, `is_duplicate`), rimborsi |
| `stripe_checkout_attempts` | Limite orario dei checkout delle donazioni per impronta dell'IP (interna) |
| `rendiconto_voci`, `account_transfers`, `operator_compensation_settings`, `compensation_payments` | Finanze (sessione 7): voci del Modello D, giroconti, ritenuta per persona, pagamenti dei compensi |
| `bank_closings`, `bank_statement_lines`, `bank_line_links`, `bank_rules` | Chiusure con l'estratto conto (v0.3.20): periodi, righe del PDF, abbinamenti col registro, spese ricorrenti ricordate |
| `external_participants`, `commercial_invoices` | Esterni (deroga dello staff per chi non si iscrive) e fatture da emettere per le entrate commerciali (v0.3.24) |

### Communication Tables

| Table | Purpose |
|-------|---------|
| `notification_queue` | Pending notifications to send |
| `notification_logs` | Sent notification history |
| `notification_preferences` | User channel preferences |
| `notification_reads` | Read status tracking |
| `device_tokens` | Push notification tokens |
| `announcements` | Broadcast messages |
| `newsletter_campaigns` | Email campaigns |
| `newsletter_sends` | Campaign send history |

### Enums

- `booking_status`: booked, canceled, attended, no_show
- `subscription_status`: active, completed, expired, canceled
- `notification_category`: lesson_reminder, subscription_expiry, entries_low, re_engagement, first_lesson, milestone, birthday, new_event, announcement, practice_reminder, practice_resume, journal_reminder, feedback_request, waitlist_promotion, member_application_decided, membership_fee_due, trial_followup, trial_booked, trial_booked_staff
- `feedback_kind`: practice, lesson, onboarding, event, trial
- `notification_channel`: push, email
- `notification_status`: pending, sent, failed, skipped

### Public Views

- `public_site_schedule` - Lesson calendar
- `public_site_pricing` - Subscription plans
- `public_site_activities` - Activities
- `public_site_operators` - Instructors
- `public_site_events` - Events (dalla v0.3.18 con `performer_names`, chi li tiene)

## RPC Functions (PostgreSQL)

### book_lesson(p_lesson_id, p_subscription_id)
- Validates: deadline, capacity, subscription (obbligatorio dalla v0.3.6: `SUBSCRIPTION_REQUIRED`)
- Creates booking
- Deducts subscription credits
- Returns: `{ok, reason?, booking_id?}`

### cancel_booking(p_booking_id)
- Validates: ownership, cancellation deadline
- Marks booking canceled
- Restores subscription credits
- Returns: `{ok, reason?}`

### book_event(p_event_id)
- Validates: capacity, no double-booking
- Creates event booking
- Returns: `{ok, reason?, booking_id?}`

### cancel_event_booking(p_booking_id)
- Validates: ownership
- Marks booking canceled
- Returns: `{ok, reason?}`

### Soci e incassi dal gestionale (v0.3.1, sessione 4)

| Funzione | Cosa fa |
|---|---|
| `staff_settle_transaction(p_transaction_id, p_method?, p_occurred_on?, p_issue_receipt?, p_causale?)` | Salda un incasso "da saldare": `pending` → `paid` con metodo e data veri, più la ricevuta. Tutto lo staff |
| `staff_pay_member_fee(p_client_id, p_year, p_amount_cents?, p_method?, p_occurred_on?, p_issue_receipt?, p_note?)` | Quota di un anno in un gesto: crea la riga se manca, rifiuta il doppio pagamento, incasso e ricevuta |
| `staff_get_member_statuses(p_client_ids[])` | `{ members_only, statuses: { client_id: stato } }` con gli stati di `internal.member_booking_status`; dalla v0.3.24 anche `externals: { client_id: { reason, ends_on } }` (deroghe «esterno» attive oggi) |
| `issue_receipt` (corretta) | Codice fiscale e indirizzo presi anche dalla domanda ancora in attesa (dal 08/12/2026 la quota si paga solo dopo la delibera) |

**Edge function `receipt-pdf`:** `POST { receipt_id }` con il token dell'utente → PDF della ricevuta,
ridisegnato dalla riga di `receipts` (dati congelati all'emissione) con `_shared/receiptPdf.ts`, lo
stesso disegno che useranno email, Stripe e app. Nessun file salvato.
Dal 21/12/2026 niente riga per la firma (richiesta dell'utente): al suo posto «Documento emesso
elettronicamente da …». Se cambia il disegno vanno ripubblicate `receipt-pdf`, `send-receipt` e
`stripe-webhook` (quest'ultima senza JWT).

### Pagamenti online con Stripe (v0.3.2, sessione 5)

Tutto in **[STRIPE_SETUP.md](STRIPE_SETUP.md)**: come funziona, account, webhook, secret, go-live,
spegnimento d'emergenza, prove in locale senza account (`scripts/stripe-local/`).

| Funzione | Chi | Cosa fa |
|---|---|---|
| `prepare_my_fee_payment(p_year?)` | cliente | Si può pagare online la propria quota? Importo deciso dal DB; crea la riga della quota se manca |
| `staff_prepare_stripe_refund(p_transaction_id, p_amount_cents)` | Finanze | Controlli prima del rimborso sulla carta |
| `stripe_apply_payment_state(p_payload)` | solo service_role | **L'unico punto che scrive un pagamento**: incasso, quota, ricevuta, commissione, rimborsi. Idempotente, serializzato sulla riga |
| `stripe_checkout_expired`, `stripe_event_received`, `stripe_event_done`, `stripe_register_checkout_attempt`, `receipt_claim_send`, `receipt_mark_sent` | solo service_role | Servizio del webhook e dell'invio delle ricevute |
| `issue_receipt`, `staff_refund_transaction` | staff / Finanze | Stessa firma; il corpo sta in `internal.issue_receipt_core` e `internal.refund_transaction_core`. `staff_refund_transaction` rifiuta gli incassi online (`USE_STRIPE_REFUND`) |

**Mai dati di prova nel registro:** un pagamento `livemode = false` scrive incassi, ricevute e uscite
solo con l'interruttore `stripe_test_ledger`, che esiste solo nel seed locale.

**Edge function:** `stripe-checkout` (quota col token, donazioni anche anonime), `stripe-webhook`
(senza JWT, firma di Stripe; ogni evento rilegge il pagamento dall'API e chiama
`stripe_apply_payment_state`), `stripe-refund` (Finanze), `send-receipt` (staff: invia o reinvia la
ricevuta con il PDF), `member-application` (domanda dal sito con IP e dispositivo presi dal server,
email con il PDF della domanda). Condivise: `_shared/stripe.ts`, `receiptEmail.ts`,
`applicationPdf.ts`, `receiptData.ts`, `http.ts`, e `ses.ts` con `sendRawEmail` (allegati via
`Content.Raw`). Test delle email: `supabase/functions/tests/email_test.ts`.

**Storage:** i bucket si creano in produzione con gli script di `supabase/storage/`
(`npx supabase db query --linked -f supabase/storage/<bucket>.sql`), non da migrazione.

### Gruppi, luoghi, prove e lista d'attesa (v0.3.3, sessione 6)

| Funzione | Chi | Cosa fa |
|---|---|---|
| `staff_add_to_waitlist(p_lesson_id, p_client_id)` | staff | Mette in fila per una lezione piena (anche chi non ha l'app: `waitlist.user_id` ora può essere NULL) |
| `staff_remove_from_waitlist(p_waitlist_id)` | staff | Toglie dalla fila; se aveva un posto offerto, passa al successivo |
| `submit_trial_feedback(p_trial_id, p_rating, p_answers?, p_comment?)` | cliente | Questionario dopo la prova (feedback `kind = 'trial'`, risposte in `metadata.answers`). Domande in `src/labels.ts` (`TRIAL_FEEDBACK_QUESTIONS`) |
| `staff_book_trial`, `staff_create_client_and_book_trial` | staff | Come prima, più la conferma `trial_booked` con l'invito all'app; la scheda creata al volo si toglie se la prova non va |
| `book_lesson`, `staff_book_lesson`, `join_waitlist` | — | Stessa firma: **un posto offerto a chi è in fila conta come occupato** (risposta `FULL` con `waitlist_offer: true`) |

- **Prove:** una prova disdetta si riprenota (la riga si riusa); lo stato segue la prenotazione
  (trigger `bookings_sync_trial_status`), tranne quando è già `converted`.
- **Lista d'attesa:** offerte su disdetta, aumento dei posti e dal job `internal.cron_waitlist`
  (pg_cron ogni 5 minuti, solo in produzione); chi prenota esce dalla fila da solə.
- **Promemoria** (`queue_lesson_reminders`): luogo e orario nel testo, testo dedicato alle prove, e
  niente invio a chi ha spento push ed email per i promemoria.
- **Ricostruzione del sito:** trigger su `locations`, `activity_groups`, `activities`, `events` (e
  l'interruttore `cinque_per_mille`) → `site_rebuild_state.requested_at`; il job
  `internal.cron_site_rebuild` (pg_cron ogni 5 minuti, solo in produzione) dopo 3 minuti di quiete
  chiama l'edge function **`site-rebuild`**, che chiama il build hook di Netlify (secret
  `NETLIFY_BUILD_HOOK_URL`) e scrive l'esito; ops-health avvisa se fallisce.
- **Interruttore `cinque_per_mille`**, spento: sito e app mostrano il 5x1000 solo acceso.
- **View del sito:** `public_site_events` nasconde gli eventi non pubblicati e aggiunge indirizzo del
  luogo e contributo; `public_site_activities` aggiunge nome del luogo predefinito e `trial_enabled`.
- **Etichette condivise** (`src/labels.ts`): `EVENT_TYPE_LABELS`, `EVENT_TYPE_LABELS_PLURAL`.

### Finanze (v0.3.4, sessione 7)

Contabilità per cassa dell'associazione, dal 19/08/2026, con il rendiconto nello schema del
**Modello D** degli enti del Terzo Settore (DM 5 marzo 2020). Tutto solo Finanze
(`can_access_finance()`: admin e Tesoriere, dal 22/10/2026 tutto lo staff, vedi sotto).

| Oggetto | Cosa fa |
|---|---|
| `rendiconto_voci` | Le 58 voci del Modello D (entrate e uscite A–E, imposte, investimenti e disinvestimenti). Sola lettura: le categorie di uscita (`expense_categories.rendiconto_bucket`) e le righe (`expenses.rendiconto_voce`, `transactions.rendiconto_voce`) ci puntano; un trigger rifiuta una voce di entrata su un'uscita e viceversa |
| `account_transfers` | Giroconti fra i conti (enum `cash_account`: banca e, dalla v0.3.15, Stripe; la cassa non c'è più dalla v0.3.19): in pratica solo gli accrediti di Stripe, con `stripe_payout_id` |
| `association_settings.opening_cash_cents` / `opening_bank_cents` | Saldi al 19/08/2026; si impostano con `finance_set_opening_balances`. Dalla v0.3.19 la cassa è sempre 0 (vincolo) |
| `expenses.payment_method` | Conto dell'uscita (Stripe = commissioni, il resto banca; fino alla v0.3.18 i contanti andavano in cassa). Trigger `internal.expenses_before_write`: allinea `category` da `category_id`, conferma le uscite a mano, e dall'API impedisce di inserire, cambiare o cancellare le uscite automatiche (`payout`, `stripe_fee`, `volunteer`) |
| `operator_compensation_settings` | Ritenuta d'acconto per persona (tabella a parte: `operators` è leggibile dal sito) |
| `compensation_payments` | Un pagamento per persona e mese: lordo, ritenuta, netto, uscite collegate. `compensation_entries.payment_id`. I compensi congelati ora si scrivono solo con le funzioni |

| Funzione | Cosa fa |
|---|---|
| `finance_income_lines(p_from, p_to)` | Entrate del periodo, riga per riga (rimborsi in negativo): conto, voce del rendiconto (`internal.income_voce`: A1 quote, A4 donazioni, A3/A7 contributi da associatə/terzi secondo `internal.client_is_member_on`, B per le commerciali), ricevuta, abbonamento, evento |
| `finance_income_allocations(p_from, p_to)` | Entrate per attività ed evento: un abbonamento si divide in proporzione alle lezioni prenotate con esso (resto dei centesimi alle quote più grandi); `unused` = abbonamento senza prenotazioni, `unlinked` = incasso non collegato |
| `finance_account_balances(p_at)` | Saldi di banca e (v0.3.15) Stripe a fine giornata; `cash_cents` sempre 0 dalla v0.3.19 |
| `finance_set_opening_balances(p_cash_cents, p_bank_cents)` | Saldo iniziale; dalla v0.3.19 una cassa diversa da 0 risponde `NO_CASH_ACCOUNT` |
| `staff_register_payment` | Stessa firma: accetta `rendiconto_voce` nel payload, solo dalle Finanze |
| `generate_recurring_expenses(p_month?)` | Recupera i mesi mancanti fino a quello in corso (mai oltre); una ricorrenza riattivata riparte dal mese in corso |
| `confirm_expense(p_expense_id, p_amount_cents?, p_expense_date?, p_payment_method?)` | Conferma con importo, data e metodo veri; l'importo della ritenuta non si cambia (`AMOUNT_LOCKED`) |
| `staff_pay_volunteer_reimbursement(p_reimbursement_id, p_paid_on?, p_method?)` | L'uscita è del giorno del pagamento |
| `calculate_compensation_v2` | Mese in ora italiana, durata vera della lezione, operatrici archiviate incluse; in più `activity_id` |
| `staff_freeze_compensation` | Congela solo quello che è già avvenuto; risponde anche `future` e `no_model` |
| `staff_unfreeze_compensation(p_month_start, p_operator_id?)` | Riapre i congelati non pagati |
| `staff_pay_compensation(p_operator_id, p_month_start, p_paid_on?, p_method?, p_withholding_percent?, p_gross_cents?, p_note?)` | Paga una persona per un mese: netto come uscita del giorno, ritenuta come uscita da confermare con scadenza il 16 del mese dopo (F24). Sostituisce `staff_mark_compensation_paid` |
| `staff_undo_compensation_payment(p_payment_id)` | Annulla un pagamento sbagliato |
| `staff_save_compensation_model(p_payload)` | Modello, spese, mattoni, scaglioni e tetti in un colpo solo (`INVALID_MODEL` e niente di scritto se un mattone è sbagliato) |
| `preview_compensation(p_model_id, p_duration_minutes, p_participants, p_revenue_cents)` | Prova di un modello |
| `staff_set_default_compensation_model(p_model_id)` | (v0.3.17) Il modello che vale per chi non ha un modello assegnato |

Test: `supabase/tests/finanze.test.sql` (66).

### v0.3.5 (sessione 8)

- La **lista d'attesa si scrive solo con le funzioni**: tolte due policy del 2024 rimaste attive
  (migrazione `20260924200000`). `access_model.test.sql` ora elenca anche le scritture dirette
  concesse ai clienti.
- `createSupabaseExpoClient` accetta `lock` (additivo): la nuova app Expo (`kalos-app`) passa
  `processLock` su iOS e Android.

### v0.3.6 (dopo la sessione 8)

- **`book_lesson` vuole sempre un abbonamento** (migrazione `20260928090000`): con
  `p_subscription_id` NULL risponde `SUBSCRIPTION_REQUIRED` e non prenota. Prima il controllo stava
  solo nell'interfaccia della webapp. Senza abbonamento prenota solo lo staff (`staff_book_lesson`,
  con l'incasso da saldare); le prove passano da `book_trial_lesson`. La regola "solo soci" viene
  prima, quindi `NOT_A_MEMBER` e `MEMBERSHIP_FEE_DUE` restano le risposte di chi non è in regola.

### v0.3.7 (sessione 9: acquisti dall'app)

Migrazioni `20260928120000` (valore enum `trial_booked_staff`), `…120100` (abbonamenti che partono
dal primo ingresso) e `…120200` (pagamenti dall'app, eventi, avviso della prova).

- **`plans.sold_in_app`**: il piano si compra dall'app (interruttore del gestionale, spento di partenza).
- **D5, abbonamento che parte dal primo ingresso** (`subscriptions.starts_on_first_entry`,
  `activation_deadline`, `first_entry_on`): nato da un acquisto in app, `started_at` resta il giorno
  del pagamento e non si sposta mai; `expires_at` è provvisoria (acquisto + 60 + validità) finché non
  c'è un ingresso, poi primo ingresso (o scadenza di attivazione, se viene prima) + validità.
  Ingresso = prenotazione con l'abbonamento, non di prova, prenotata / partecipata / assente, su
  lezione non cancellata; ricalcolo con i trigger su `bookings` e `lessons`
  (`internal.recompute_first_entry`). Lo staff che cambia le date a mano spegne il primo ingresso.
  `book_lesson` e `staff_book_lesson` rispondono `OUTSIDE_SUBSCRIPTION_WINDOW` (con `valid_until`)
  se una lezione più vicina lascerebbe fuori una prenotazione già fatta.
- **`book_lesson` non risponde più `PLAN_NOT_FOUND` per un piano archiviato**: gli abbonamenti già
  venduti restano validi (i clienti leggono il piano con `plans_select_own_subscription`).
- **Acquisti dall'app:** `prepare_my_plan_purchase`, `prepare_my_event_payment`,
  `prepare_my_settlement`, `get_my_open_payments`, `get_my_payment_status` (cliente, solo le proprie
  righe). `stripe-checkout` con gli scopi `subscription`, `event`, `settlement` e `client: 'app'`;
  `stripe_apply_payment_state` passa l'incasso a `internal.stripe_record_income` (quota e donazioni
  come prima). Dettagli in [STRIPE_SETUP.md](STRIPE_SETUP.md) §1bis.
- **Eventi:** `book_event` controlla la capienza anche riattivando un'iscrizione disdetta e risponde
  `EVENT_CONCLUDED` a evento finito; `cancel_event_booking` risponde `PAID_CONTACT_STUDIO` a chi
  disdice (non staff) un'iscrizione già pagata.
- **Avviso allo staff per le prove dall'app** (`internal.queue_trial_booked_staff`, categoria
  `trial_booked_staff`): admin e operatrice della lezione, push web se c'è, altrimenti email.
- Wrapper TS: `prepareMyPlanPurchase`, `prepareMyEventPayment`, `prepareMySettlement`,
  `getMyOpenPayments`, `getMyPaymentStatus` e i loro tipi.
- Un "da saldare" superato (quota versata per un'altra strada, iscrizione disdetta o già pagata,
  abbonamento cancellato) non si paga più: `NO_LONGER_DUE`, e un pagamento già partito diventa un
  doppione (`internal.pending_still_payable`). I contributi si chiedono solo per gli eventi dal
  19/08/2026 (`association_settings.ledger_start_date`).
- Test: `supabase/tests/sessione9.test.sql` (65), `verify-access` (+11), scenari
  `scripts/stripe-local/run-scenarios-app.mjs` (31).

### v0.3.8 (sessione 10: profilo e contenuti dell'app)

Migrazione `20260928160000`.

- **La Bussola è dei soci (D6; tolta del tutto nella v0.3.16):** `request_bussola` non chiede più
  il Community Pass (spento dalla sessione 3) ma di essere sociə in regola, cioè poter partecipare (`internal.member_booking_status`
  in `ok` o `fee_due_grace`), anche con "solo soci" spenta. Risposte: `NOT_A_MEMBER`,
  `PENDING_ADMISSION`, `MEMBERSHIP_FEE_DUE`, `NOTE_TOO_LONG` (oltre 1000 caratteri), `ALREADY_OPEN`.
  `cancel_bussola_request`: il cliente ritira solo una richiesta ancora da fissare
  (`ALREADY_SCHEDULED`), quella di un'altra persona risponde `NOT_FOUND`.
- **Le proprie ricevute:** `get_my_receipts()` (elenco, con metodo, tipo e stato dell'incasso) e
  `get_my_receipt(p_receipt_id)` (i campi del PDF). `receipt-pdf` le usa per chi non è staff, sempre col
  token di chi chiede (`_shared/receiptData.ts` → `loadMyReceiptPdfData`).
- **Interruttore `home_practice`**: spento, la Pratica a casa nell'app la vede solo lo staff. Acceso
  in produzione dal 03/11/2026, con le pratiche vere del gestionale.
- Wrapper TS: `getMyReceipts`, `getJourneySummary`, `getJourneyTimeline` e i loro tipi.
- Test: `supabase/tests/sessione10.test.sql` (24), `verify-access` (+7).

### v0.3.9 (sessione 11: notifiche, impostazioni e account nell'app)

Migrazione `20260929120000`.

- **Dove porta una notifica:** `internal.notification_path(categoria, data)` dà il percorso dell'app
  (`/lesson/<id>`, `/subscriptions`, `/announcement/<id>`, `/journal`, `/feedback/trial/<id>`…); il
  trigger `notification_queue_set_url` lo scrive in `data.url` di ogni riga nuova (un `url` già
  presente vince solo se è un percorso dell'app). Lo usano il service worker dell'app, le push Expo e
  il pulsante delle email; `get_my_notifications` ha in più `path` (anche per i log di prima).
- **Messaggio dopo la prova (F6):** trigger `bookings_trial_followup` → `internal.queue_trial_followup`
  quando una prova diventa «partecipata»: `trial_followup` con il questionario, un'ora dopo la fine
  della lezione e mai fra le 21 e le 9 (ora italiana), una volta sola per prova, niente a chi ha già
  risposto. Dietro l'interruttore **`trial_followup`**, spento fino al lancio della nuova app.
- **Eliminazione dell'account:** `delete_account_data(p_user_id)`, solo `service_role`, in una
  transazione (vedi ACCESS_MODEL.md). `internal.handle_new_user` riattiva la scheda di chi si
  registra di nuovo con la stessa email (prima la registrazione falliva sull'indice unico).
- **I propri dati:** `update_my_profile(p_full_name, p_phone, p_birthday)` (profilo e scheda
  insieme; `INVALID_NAME`, `INVALID_PHONE`, `INVALID_BIRTHDAY`), `accept_my_legal_documents()`.
- **Interruttore `app_version_gate`**, spento: `payload` con `ios` e `android` (`min`, `latest`,
  `store_url`) e `message`.
- **Edge function:** `delete-account` riscritta sopra `delete_account_data` (risposte `UNAUTHORIZED`,
  `STAFF_ACCOUNT` 403, `DATA_DELETE_FAILED`, `AUTH_DELETE_FAILED`); `process-notification-queue`
  manda le push Expo (`DeviceNotRegistered` disattiva il token, ticket in `expo_receipt_id`,
  `EXPO_ACCESS_TOKEN` facoltativo) e mette `data.url` nel pulsante delle email.
- **Storage:** `supabase/storage/bug-reports.sql`, il bucket delle segnalazioni com'è in produzione.
- Wrapper TS: `getMyNotifications`, `updateMyProfile`, `acceptMyLegalDocuments` e i loro tipi.
- Test: `supabase/tests/sessione11.test.sql` (50), `verify-access` (+9).

### Dopo la v0.3.9: cosa copre un piano (solo dati, nessun tag)

Migrazione `20260929180000`. Un piano vale per le attività di `plan_activities`; **senza attività
vale per tutte** (`book_lesson`, `staff_book_lesson`, nuova app). `plans.discipline` è solo
un'etichetta. I piani in listino che avevano solo la disciplina ricevono le attività non eliminate
della stessa disciplina; il modulo del gestionale ora ne chiede sempre almeno una.

### v0.3.10 (verifica generale del 30/09/2026)

Migrazioni `20260930100000`…`100700` (più `20260929180000`, i piani «a disciplina»). Dettagli e motivi
in `docs/ISSUES.md` del repo dei documenti.

- **Notifiche:** `internal.get_notification_channel` dà un canale solo se si può usare (push accesa e
  un dispositivo, oppure email accesa con un indirizzo che non rimbalza); NULL = non accodare, in tutte
  le code (niente più `COALESCE(…, 'email')`). `internal.notification_exists` guarda coda (qualsiasi
  stato) e log: una notifica saltata non si riaccoda. «Ci manchi!» al massimo ogni 30 giorni
  finché la persona non torna (v0.3.11, decisione dell'utente: nella v0.3.10 era una volta per
  assenza, fino a 60 giorni). Promemoria della sera alle 20:00 italiane (prima a mezzanotte) e ritirati se la prenotazione
  non è più attiva o la lezione cambia orario o si archivia (trigger). `queue_new_event` solo per
  eventi pubblicati, una volta per evento e canale, email solo a chi riceve la newsletter. Annunci:
  push con le preferenze, ritirate o rimesse se l'annuncio cambia, ricorrenti in ora italiana.
  `queue_feedback_request` solo service_role. Categoria nuova `lesson_canceled`.
  `internal.rome_today()` è «oggi in Italia».
- **Soci:** quota senza importo deliberato mai scaduta; decadenza 2026 al 31/12/2026 (decisione del
  30/09); chi era cessatə e rifà domanda segue la domanda. `staff_set_member_fee`: esonero, pagata
  senza incasso e rimborso solo Finanze (`FINANCE_ONLY`). `submit_member_application` accetta canale,
  IP e dispositivo solo da service_role (con `user_id` nel payload). `staff_create_member_application`
  con `p_client_id` NULL crea la scheda (`CLIENT_EMAIL_EXISTS`).
- **Note dello staff** in `client_staff_notes` (solo staff); `clients.notes` resta vuota (trigger),
  il profilo non copia più le note. `internal.append_client_staff_note` per i messaggi automatici.
- **Registrazione** (`internal.handle_new_user`): email senza maiuscole, `accepted_privacy_at` e
  `accepted_terms_at` nei metadata registrati con l'ora del server, `newsletter_opt_out` rispettato.
  `set_my_newsletter_subscription(p_subscribed)` per l'app.
- **Prenotazioni:** abbonamenti eliminati mai usabili; finestra sul giorno italiano; schede archiviate
  non prenotano dall'app (`CLIENT_NOT_FOUND`); lezioni individuali che spostano l'ingresso invece di
  regalarlo; lista d'attesa solo per chi potrebbe prenotare (`internal.lesson_booking_obstacle`);
  `staff_update_booking_status` rifiuta di «riattivare» una disdetta (`BOOKING_CANCELED`); evento
  iniziato non disdicibile dall'app; una prova `no_show` non si converte.
- **Ricevute:** una annullata si sostituisce (`receipts.replaced_transaction_id`, senza chiave esterna
  di proposito); `staff_undo_compensation_payment` rifiuta con la ritenuta già confermata.
- **Gestionale:** `staff_save_plan`, `staff_archive_lessons`.
- **Permessi e pulizia:** `search_path` fisso su tutte le SECURITY DEFINER; anon legge di `operators`
  solo le colonne pubbliche; `social_connections.access_token` non leggibile dall'API; tolte 8
  funzioni senza chiamanti e due indici doppi.
- **Edge function:** `unsubscribe-newsletter` senza JWT (prima nessunə riusciva a disiscriversi);
  token dei link in `_shared/unsubscribe.ts`, senza segreto di ripiego; `send-newsletter` e
  `retry-newsletter` con una sola esecuzione per campagna, un invio per indirizzo, mai a disiscrittə
  o rimbalzati, prova prima dell'invio a chi invia (o `NEWSLETTER_TEST_EMAIL`/`_CLIENT_ID`);
  `process-notification-queue` con HTML sempre in escape, niente email a indirizzi rimbalzati, niente
  promemoria di lezioni già iniziate, code push ed email separate, link «Scegli quali messaggi
  ricevere»; `ses-webhook` segna rimbalzi e segnalazioni di spam anche per le email di servizio;
  `execute-scheduled-campaigns` con i passi del wizard giusti e una sola esecuzione; `meta-publish-post`
  accetta la chiave di sistema; `member-application` registra la domanda con la chiave di sistema.
  Tolte: `resend-webhook` e `_shared/resend.ts` (SES stabile da un mese), `send-push` e
  `recalculate-stats` (mai pubblicate), `schedule-notifications` (nessun chiamante) e il workflow
  `notification-cron.yml`.
- **Pulizie programmate** (`20260930100700`): `internal.purge_rejected_applications()` (domande
  respinte cancellate dopo 12 mesi, come dice la privacy) e `internal.cleanup_job_history()` (storico
  di pg_cron a 30 giorni); i due job si creano a mano in produzione (comandi nella migrazione).
- **TS:** `RpcError` (errore con `code`, `details`, `hint`; stesso messaggio di prima),
  `setMyNewsletterSubscription`, `staffSavePlan`, `staffArchiveLessons`.
- **Test:** `supabase/tests/verifica_30_09.test.sql` (69), `verify-access` 221.

### v0.3.12 (05/10/2026: ingressi rimasti leggibili)

Migrazione `20261005100000`. `subscriptions_with_remaining` non aveva mai avuto un GRANT esplicito e la
leggeva solo service_role: dal 30/09 il gestionale la legge in blocco (Dashboard, Abbonamenti,
Clienti, prenotazioni di lezioni ed eventi) e quelle pagine ricevevano `permission denied` (42501).
Ora `GRANT SELECT ... TO authenticated`; è `security_invoker`, quindi lo staff vede tuttə e ciascun
cliente solo i propri abbonamenti. `access_model.test.sql` elenca ora anche le relazioni **chiuse ad
authenticated** per scelta: una tabella o view nuova che serve alle app e nasce senza GRANT fa
fallire il test. Test: `supabase/tests/ingressi_rimasti.test.sql` (7).

### v0.3.13 (05/10/2026: la prova è sempre gratuita)

Migrazione `20261005110000`, decisione dell'utente del 05/10 che sostituisce F1/F2: **la lezione di
prova non scala mai un ingresso** dagli abbonamenti comprati dopo (prima diventava il primo ingresso,
e un pacchetto da un ingresso comprato dopo la prova nasceva «completato»).
`internal.convert_trial_on_new_subscription` segna ancora la prova `converted` (= ha comprato dopo la
prova, per la pagina Prove) ma non scrive più la riga `TRIAL` in `subscription_usages`; il messaggio
`trial_followup` invita agli abbonamenti senza parlare di primo ingresso. Le righe `TRIAL` esistenti
sono state tolte e il trigger sulla cancellazione ha ricalcolato lo stato degli abbonamenti.
Test: `supabase/tests/prove_gratuite.test.sql` (8); aggiornati `trials`, `sessione9`, `sessione11`.

### v0.3.14 (07/10/2026: spese della lezione nei modelli di compenso)

Migrazioni `20261007100000` (valori dell'enum) e `…100100`. Richiesta della tesoreria per Yoga e
Meditazione: dagli incassi della lezione si tolgono le spese fisse, quello che resta va all'insegnante
fino a un tetto e il resto allo Studio. Il calcolo (`internal.compute_compensation`) ora è:

```
incassi − spese (mattoni cost_*) = quello che resta
compenso = altri mattoni + scaglione → tetti (a lezione e orario: vale il più basso) → minimo → mai < 0
allo Studio = quello che resta − compenso   (può essere negativo)
```

- **Spese della lezione**, nuovi valori di `compensation_component_kind`: `cost_per_lesson`,
  `cost_per_hour`, `cost_per_participant` e `cost_percent_of_revenue` (era `room_fee_percent`,
  rinominato). Il nome della spesa sta in `compensation_components.note`. **Servono solo al calcolo:
  non diventano uscite** (l'affitto vero si registra in Uscite).
- **`percent_of_margin`**: percentuale di quello che resta dopo le spese (zero se le spese superano
  gli incassi, senza mangiare gli altri mattoni). `percent_of_revenue` resta sugli incassi lordi.
- **`compensation_models.max_per_lesson_cents`**: tetto a lezione, salvato da `staff_save_compensation_model`.
- **Cambia il significato della «Trattenuta sala»**: prima si sottraeva dal compenso, ora dagli
  incassi. «100% degli incassi − 15% di sala» si scrive «spesa 15% sugli incassi + 100% di quello che
  resta». In produzione al 07/10 non c'era nessun modello né compenso congelato.
- Il dettaglio del calcolo (`breakdown`, anche in `preview_compensation` e `calculate_compensation_v2`)
  ha in più `costs` (`kind`, `note`, `amount_cents`), `costs_cents`, `margin_cents`, `studio_cents`;
  fra i `components` c'è il nuovo `max_lesson_cap`.
- Test: `supabase/tests/compensation.test.sql` (27, con la ricetta di Yoga e Meditazione).

### v0.3.15 (07/10/2026: Stripe è un conto)

Migrazioni `20261007120000` (valore `stripe` dell'enum `cash_account`) e `…120100`. Prima un
pagamento con carta contava «in banca» dal giorno del pagamento, ma i soldi restano su Stripe finché
Stripe non li accredita sul conto: «In banca» del gestionale non tornava con l'estratto conto.

- **Tre conti:** `internal.cash_account_for` manda il metodo `stripe` sul conto **Stripe** (pagamenti
  con carta e commissioni, che hanno già `payment_method = 'stripe'`); `finance_account_balances`
  restituisce anche `stripe_cents`, e `total_cents` lo comprende. `bank_cents` ora è solo il conto
  corrente. `finance_income_lines` dà `account = 'stripe'` ai pagamenti con carta.
- **Accrediti = giroconti Stripe → banca** nel giorno di arrivo (`account_transfers.stripe_payout_id`,
  unico; vincolo: un giroconto tocca Stripe solo se è un accredito). Li scrive solo
  **`stripe_apply_payout_state(p_payout)`** (solo service_role, idempotente: `recorded`, `updated`,
  `unchanged`, `removed` se l'accredito fallisce o si annulla, `waiting` finché è in viaggio,
  `ignored` se di prova senza `stripe_test_ledger`). Dall'API niente giroconti che toccano Stripe e
  niente modifiche agli accrediti, tranne la nota (`internal.account_transfers_before_write`,
  `AUTOMATIC_TRANSFER`).
- **Edge function:** `stripe-webhook` gestisce `payout.paid`, `payout.failed`, `payout.canceled`,
  `payout.updated` (`reconcilePayout` in `_shared/stripe.ts`); **`stripe-reconcile`** (solo Finanze,
  la chiama il gestionale aprendo le Finanze) rilegge gli accrediti dall'inizio della contabilità e
  confronta il conto Stripe del registro con il saldo vero (disponibile + in arrivo + accrediti in
  viaggio), più `payouts_enabled` e il calendario degli accrediti. `scripts/stripe-setup.mjs` ha gli
  eventi `payout.*` e `--update-events` per aggiungerli all'endpoint esistente senza cambiarne il
  segreto. Dettagli in [STRIPE_SETUP.md](STRIPE_SETUP.md).
- **Rendiconto:** invariato; il saldo di Stripe a fine anno sta nei «Depositi bancari e postali»
  (lo somma il gestionale).
- Test: `supabase/tests/stripe_conto.test.sql` (32), `finanze.test.sql` aggiornato (carta su Stripe),
  `verify-access` (+3), scenari `scripts/stripe-local/run-scenarios-payouts.mjs` (21).

### v0.3.16 (07/10/2026: via la Bussola)

Migrazione `20261007190000`. Su decisione dell'utente la Bussola (consulenza 1:1 di 15' per i soci,
chiesta dall'app e fissata dallo staff come lezione individuale) non c'è più, con tutta la sua
gestione. In produzione non c'era nessuna richiesta.

- **Tolti:** `request_bussola`, `cancel_bussola_request` (e i wrapper `requestBussola`,
  `cancelBussolaRequest`, `RequestBussolaParams`, `RequestBussolaResult`), la tabella
  `bussola_requests` e il tipo `bussola_request_status`. `delete_account_data` non annulla più le
  richieste di Bussola. La migrazione si ferma se trova una richiesta aperta.
- **Community Pass** (spento, nessuna app lo usa): via il vantaggio «Bussola inclusa» e il valore
  `bussola` di `pass_benefit_type` (tipo ricreato senza; `PassBenefitType` di conseguenza).
- Restano «Bussola Interiore» (attività passata, cancellata, con le sue lezioni nello storico) e le
  «Bussole» del brand (i valori): non c'entrano con la consulenza.
- Test: `sessione10.test.sql` senza la parte della Bussola (9), `access_model.test.sql` senza le due
  funzioni, `verify-access` senza il controllo della Bussola.

### v0.3.17 (08/10/2026: il modello di compenso predefinito)

Migrazione `20261008110000`. Richiesta dell'utente: una ricetta che valga di base senza assegnarla a
ogni persona («dagli incassi della lezione si tolgono affitto sala, usura dei materiali e accoglienza;
quello che resta va all'insegnante fino a 40 € a lezione, il resto rimane all'Associazione»).

- **`compensation_models.is_default`**: al massimo un modello (indice unico parziale), sempre attivo
  (vincolo `compensation_models_default_is_active`).
- **`internal.resolve_compensation_model`**: prima l'assegnazione per l'attività, poi quella generale,
  poi il **predefinito**. Il modello scelto per un evento (`event_operators.model_id`) vince ancora.
  Senza predefinito il calcolo è quello di prima (`NO_MODEL`); i volontari restano esclusi.
- **`staff_set_default_compensation_model(p_model_id)`** (Finanze): `SAVED`, `MODEL_NOT_FOUND`,
  `MODEL_INACTIVE`, `NOT_FINANCE`; toglie il segno al predefinito di prima.
- **`staff_save_compensation_model`**: stessa firma; disattivare il predefinito risponde
  `DEFAULT_MODEL_ACTIVE`.
- La migrazione non crea modelli: in produzione il modello della richiesta («Compenso Standard») era
  già stato creato dal gestionale l'08/10, e il predefinito si sceglie da lì.
- Test: `supabase/tests/compenso_predefinito.test.sql` (26), `verify-access` (+3).

### v0.3.18 (22/10/2026: chi tiene l'evento sul sito)

Migrazione `20261022110000`. Search Console ha segnalato i dati strutturati degli eventi del sito
senza `performer`. `public_site_events` ha in fondo **`performer_names`** (`text[]`): i nomi di chi
tiene l'evento (`event_operators`), solo le persone che il sito mostra già (attive, visibili sul
sito, non cancellate, come in `public_site_operators`), in ordine alfabetico; vuoto se non c'è
nessunə. `event_operators` resta chiusa ad anon (porta anche il modello di compenso).
Test: `access_model.test.sql` invariato, `verify-access` invariato.

### v0.3.19 (22/10/2026: niente cassa)

Migrazione `20261022130000`. Decisione dell'utente: l'associazione **non ha una cassa fisica**, i
pochi contanti dei soci si versano subito sul conto. Il conto «cassa» della sessione 7 teneva quei
contanti fuori dalla banca finché non si registrava un giroconto: in produzione mostrava 245 € «in
cassa» (sette quote del 07/10) che erano già in banca.

- **`internal.cash_account_for`**: il metodo `cash` va in **banca** dal giorno dell'incasso (Stripe
  resta sul conto Stripe). Il metodo resta `cash` su incassi e ricevute («Contanti»): cambia solo il
  conto. Seguono `finance_income_lines` (`account`) e `finance_account_balances`.
- **Unione dei conti:** il saldo iniziale di cassa passa alla banca e i giroconti fra cassa e banca
  si cancellano (diventerebbero banca → banca); il totale non cambia. In produzione non c'era
  nessuno dei due.
- **Vincoli:** `association_settings_no_cash` (`opening_cash_cents = 0`) e `account_transfers_no_cash`
  (nessun giroconto tocca la cassa); dall'API il trigger `internal.account_transfers_before_write`
  risponde `NO_CASH_ACCOUNT`, e così `finance_set_opening_balances` con una cassa diversa da 0.
- **Restano per compatibilità:** il valore `cash` di `cash_account`, la colonna `opening_cash_cents`,
  `cash_cents` nella risposta dei saldi (sempre 0), la firma di `finance_set_opening_balances`.
- Rendiconto (Modello D): la riga «Cassa» dello schema resta, a 0.
- Test: `supabase/tests/senza_cassa.test.sql` (9), `finanze.test.sql` e `stripe_conto.test.sql`
  aggiornati (test:db 568), `verify-access` 228 (l'accredito di prova lo scrive service_role).

### Dopo la v0.3.19: eliminare un operatore (22/10/2026, nessun tag)

Migrazione `20261022150000`. Richiesta dell'utente: dal gestionale un operatore si deve poter
eliminare, non solo disattivare; decisione dell'utente: **lo storico tiene il nome**.

- **`staff_delete_operator(p_operator_id, p_dry_run = false)`** (solo admin, `NOT_ADMIN`): rifiuta
  con lezioni o eventi non ancora finiti (`UPCOMING`, con `upcoming_lessons` e `upcoming_events`).
  Senza storico (nessuna lezione, anche archiviata, evento, compenso congelato o pagato, uscita,
  registro dei volontari, vecchio payout) cancella la riga (`DELETED`; assegnazioni dei modelli e
  ritenuta vanno via in cascata). Con uno storico tiene la riga solo per il nome (`NAME_KEPT`):
  `deleted_at`, non attiva e non sul sito, senza bio, foto, discipline, ordine e account collegato;
  nome, ruolo, rapporto con l'associazione, assegnazioni e ritenuta restano per i compensi dei mesi
  in cui ha lavorato. `p_dry_run` dice solo cosa farebbe (`DRY_RUN`, `keeps_name`, `lessons`,
  `events`). Restituisce `image_url` (se nessun'altra scheda la usa) da cancellare dallo storage.
- **Vincolo `operators_deleted_is_hidden`:** una scheda eliminata non torna attiva né visibile sul sito.
- **Niente DELETE diretto:** `operators_write_admin` (ALL) è diventata `operators_insert_admin` e
  `operators_update_admin`, e authenticated non ha più DELETE su `operators`.
- Lo staff legge ancora le schede eliminate (nomi nello storico); anon e clienti no, come per quelle
  non attive. Tipi: `staff_delete_operator` in `src/types/database.ts`.
- Test: `supabase/tests/elimina_operatore.test.sql` (31), `access_model.test.sql`, `verify-access` (+4).

### v0.3.20 (22/10/2026: chiusura con l'estratto conto)

Migrazione `20261022160000`, bucket `supabase/storage/estratti-conto.sql`. Richiesta dell'utente: a
fine mese si carica il PDF dei movimenti della banca («Movimenti Globali» di Relax Banking, BCC
Venezia Giulia) e il gestionale lo confronta col registro, proponendo le correzioni. Il PDF lo legge
il gestionale nel browser; qui resta la traccia, che **non blocca** i movimenti del periodo
(decisione dell'utente).

| Oggetto | Cosa fa |
|---|---|
| `bank_closings` | Un periodo chiuso: dal giorno dopo la chiusura precedente (la prima dal 19/08/2026) fino a ieri al massimo. `opening_cents` = saldo della banca della chiusura prima (la prima: `opening_bank_cents`), `closing_cents` = più i movimenti del PDF (vincolo), `ledger_cents` = saldo del gestionale a fine periodo quando si chiude, `account_ref` (numero del rapporto, uguale da una chiusura all'altra), PDF in `file_path` |
| `bank_statement_lines` | I movimenti del PDF dentro il periodo (data contabile e valuta, importo con segno, causale, descrizione, `note` per una riga lasciata senza movimento) |
| `bank_line_links` | Riga ↔ incasso, uscita o accredito di Stripe (più incassi in contanti per un versamento). Un movimento del registro sta in una riga sola (unici); `closing_id` = la chiusura che ha abbinato, anche una riga rimasta aperta prima. Se il movimento si cancella l'abbinamento se ne va (cascade) e la riga torna aperta |
| `bank_rules` | Spese ricorrenti ricordate: causale (uguale, senza maiuscole) e/o testo nella descrizione → categoria, fornitore, descrizione, voce. Uniche per causale e testo |
| `finance_save_bank_closing(p_payload)` | Salva periodo, righe, abbinamenti e `carry_links` (righe di chiusure prima abbinate adesso). Ogni riga abbinata torna al centesimo (`internal.bank_link_cents`, stesse regole di `finance_account_balances`). Risposte `SAVED`, `NOT_FINANCE`, `INVALID_PERIOD`, `PERIOD_NOT_OVER`, `PERIOD_NOT_CONTIGUOUS` (con `expected_from`), `ACCOUNT_MISMATCH`, `INVALID_LINE`, `LINE_OUTSIDE_PERIOD`, `LINK_NOT_BANK`, `ALREADY_LINKED`, `LINE_NOT_OPEN`, `LINK_AMOUNT_MISMATCH` (con `detail`) |
| `finance_delete_bank_closing(p_closing_id)` | Annulla **solo l'ultima** (`LAST_ONLY`): ogni saldo di partenza è quello della precedente. Restituisce `file_path` da togliere dal bucket |

- **Permessi:** tutto solo Finanze. Chiusure, righe e abbinamenti si leggono con le policy e si
  scrivono solo con le due funzioni; le regole si scrivono direttamente (policy `bank_rules_all_finance`).
  Bucket `estratti-conto` privato, solo PDF fino a 10 MB, `can_access_finance()`.
- **Il PDF non ha saldi:** per questo i periodi sono contigui e il saldo della banca passa da una
  chiusura all'altra.
- Test: `supabase/tests/chiusura_banca.test.sql` (30), `access_model.test.sql` con le due funzioni,
  `verify-access` (+7, senza scritture: gira anche sulla produzione).
- Il tag comprende anche «eliminare un operatore» (sezione sopra), uscito senza tag.

### Dopo la v0.3.20: le operatrici in tutte le sezioni (22/10/2026, nessun tag)

Migrazione `20261022170000`, bucket `supabase/storage/bug-reports.sql`. Richiesta dell'utente:
anche le operatrici hanno tutte le sezioni del gestionale, con le azioni che contengono (Finanze,
rimborsi ai volontari, annulli e rimborsi degli incassi, esoneri, Marketing, Annunci, Segnalazioni).

- **`can_access_finance()`** vale per operator, admin e finance (prima admin e finance): policy,
  RPC e l'edge function `stripe-reconcile` seguono senza altre modifiche. Il nome resta.
- **Segnalazioni:** `bug_reports_select_own_or_staff`, `bug_reports_update_staff`,
  `bug_reports_delete_staff` (prima `…_admin`, con `is_admin()`); nel bucket `bug-reports`
  `bug_reports_staff_*` al posto di `bug_reports_admins_*`.
- **Marketing e Annunci** erano già `is_staff()` nel database.
- **Restano all'admin:** schede dello staff, ruoli, `association_settings`, `association_years`,
  `feature_flags`. `is_finance()` resta e non la usa nessuno.
- Nessun tipo nuovo: il gestionale non ha bisogno di un bump.
- Test: `supabase/tests/operatori_tutte_le_sezioni.test.sql` (17); nei test che provavano «chi non
  è delle Finanze non passa» con un'operatrice ora c'è unə cliente; `verify-access` con le
  operatrici nelle Finanze e nelle Segnalazioni, e fuori da quota e schede dello staff.

### Dopo la v0.3.20: il compenso di una singola lezione (02/11/2026, nessun tag)

Migrazione `20261102100000`. Richiesta dell'utente: nel ricontrollare il mese, le voci del compenso di
ogni lezione devono essere modificabili per le particolarità di quella lezione.

| Oggetto | Cosa fa |
|---|---|
| `compensation_line_overrides` | Una riga per persona e lezione (o evento): `model_id`, `revenue_cents`, `costs` (`[{note, amount_cents}]`, al posto delle spese del modello; vuoto = nessuna spesa), `amount_cents` (al posto di mattoni, scaglioni, tetti e minimo), `note` obbligatoria. NULL = come da calcolo. Si legge dalle Finanze, si scrive solo con le funzioni |
| `internal.compute_compensation_line` | Il calcolo, con le due sostituzioni facoltative; `compute_compensation` lo chiama senza, così la formula è una sola |
| `calculate_compensation_v2` | Stessa firma. Una riga modificata ha `breakdown.override` (`note`, i valori cambiati, `base` con modello, incassi e importo senza modifiche). Il congelamento lo copia nella riga congelata |
| `preview_compensation_override(p_model_id, p_duration_minutes, p_participants, p_revenue_cents, p_costs?, p_amount_cents?)` | La prova mentre si scrive; non legge la lezione e non salva |
| `staff_save_compensation_override(p_payload)` | Salva. `SAVED`, `NOT_FINANCE`, `INVALID_OVERRIDE`, `LINE_NOT_FOUND` (non è di quella persona, o è volontariə), `LINE_FROZEN`, `LINE_PAID`, `REASON_REQUIRED`, `NO_CHANGES`, `MODEL_NOT_FOUND`, `MODEL_DISABLED`, `MODEL_REQUIRED` |
| `staff_delete_compensation_override(p_operator_id, p_lesson_id?, p_event_id?)` | Torna al calcolo del modello. `RESET`, `NOT_FINANCE`, `INVALID_OVERRIDE`, `LINE_FROZEN`, `LINE_PAID` |

- **Sta in una tabella a parte** perché «Riapri» cancella le righe congelate: le modifiche sopravvivono.
- **Una riga congelata o pagata non cambia:** prima si riapre il mese o si annulla il pagamento.
- Ciò che non si cambia resta dal vivo. Presenti e durata non si modificano: vengono dalla lezione. Le
  spese scritte qui, come quelle dei modelli, non diventano uscite.
- Tipi: tabella e funzioni in `src/types/database.ts`; il gestionale le chiama con `rpcV0310` finché non
  c'è un tag.
- Test: `supabase/tests/compenso_per_lezione.test.sql` (64), `access_model.test.sql`, `verify-access` (+11,
  senza scritture).

### v0.3.21: statistiche d'uso dell'app, solo totali (03/11/2026)

Migrazione `20261103120000`. Richiesta dell'utente: capire quante persone usano l'app, in quali pagine,
quanti fanno partire le pratiche, quanti guardano eventi o attività. **Decisione dell'utente: solo
totali, «non mi serve sapere chi»**; nessun fornitore esterno.

| Oggetto | Cosa fa |
|---|---|
| `internal.app_usage_counts` | I contatori, per giorno e per mese: `views` (ogni apertura), `people` (ognuna una volta nel periodo). Metrica, pagina, `target_id`, passaggio. Nessun riferimento a persone: restano nel tempo e vanno nei backup |
| `internal.app_usage_seen`, `internal.app_usage_salts` | Impronte (sha256 di chiave del mese + account + periodo + cosa) e chiave del mese, per contare una volta sola. Quelle del giorno scadono il giorno dopo, quelle del mese e la chiave a fine mese. Fuori dai backup |
| `record_app_usage(p_hits)` | L'app segnala `[{metric, page?, target_id?, step?}]`, al massimo 30 voci. Metriche: `open`, `page`, `practice_start`, `practice_step`, `practice_complete`, `practice_audio`. Il giorno è quello italiano del server. Toglie impronte e chiavi scadute, quindi non serve un job di pg_cron |
| `staff_get_app_usage(p_month?)` | I totali di un mese per il gestionale: `totals`, `previous`, `days`, `pages`, `events`, `activities`, `practices`. Risposta `NOT_STAFF` per chi non è staff |

- **Lo staff non si conta.** Pagine in un elenco fisso (una sconosciuta diventa `altro`), bersagli solo se
  esistono e solo per evento, attività, lezione, team, piano, pratica, annuncio. **Una rotta nuova dell'app
  va aggiunta all'elenco di `record_app_usage`**, a `src/domain/usage.ts` dell'app e ai nomi in
  `src/features/usage/constants.ts` del gestionale; se manca, nel gestionale si vede «Altre pagine».
  Dal 14/11/2026 (migrazione `20261114140000`) c'è anche `activities`, la pagina «Le nostre attività»
  aperta dalla card di Esplora.
- Una lezione si conta sulla sua attività; quella individuale solo come pagina. Diario, notifiche,
  segnalazioni e questionari non dicono mai quale voce è stata aperta.
- **Il limite:** durante il mese in corso chi ha accesso diretto al database potrebbe rifare il calcolo
  per un account preciso; finito il mese nessuno. Le persone di mesi diversi non si sommano.
- Iscrizioni e prenotazioni nei numeri comprendono quelle inserite dallo staff, che il database non distingue.
- Wrapper TS: `recordAppUsage`, `staffGetAppUsage`. L'app (ferma alla v0.3.10) chiama senza tipi, come
  `src/data/newsletter.ts`.
- Test: `supabase/tests/statistiche_app.test.sql` (36), `access_model.test.sql`, `verify-access`.

### v0.3.22: citazioni e domande per il Diario nelle pratiche (12/11/2026)

Migrazione `20261112120000`. Richiesta dell'utente: portare nella Pratica a casa le tre pratiche di
scrittura dei Cerchi Sociali sulla cura, con le domande a cui si risponde dentro la pratica.

- **`practice_block_type`** ha due valori nuovi: `quote` (`content` = brano, `caption` = fonte:
  autore, titolo, editore, anno) e `journal_prompt` (`content` = domanda, `caption` = suggerimento
  facoltativo).
- **La risposta è una nota del Diario:** l'app la salva in `journal_entries` (`title` NULL, `body` =
  domanda + riga vuota + risposta, `practice_id`). Nessuna colonna nuova e nessuna policy cambiata: la
  nota resta privata e la prima del giorno vale 10 Punti Kalòs come le altre.
- Un'app che non conosce un tipo di blocco non lo mostra.
- Test: `supabase/tests/pratiche_diario.test.sql` (8).

### Calendario collegato (14/11/2026)

Migrazione `20261114120000`. Richiesta dell'utente: collegare il calendario di Studio Kalòs a Google
Calendar o al calendario del telefono. Decisioni dell'utente: **solo le proprie prenotazioni**, e un
collegamento **che si aggiorna da solo** (iscrizione al calendario, non un evento alla volta).

| Oggetto | Cosa fa |
|---|---|
| `internal.calendar_feeds` | Un token segreto per scheda cliente (64 cifre esadecimali), `last_read_at` (al più una scrittura all'ora). Fuori dall'API. Si cancella se la scheda perde o cambia l'account o viene archiviata (trigger `clients_drop_calendar_feed`) |
| `get_my_calendar_feed()` | Cliente: il proprio token, creato la prima volta. `NOT_AUTHENTICATED`, `CLIENT_NOT_FOUND` |
| `reset_my_calendar_feed()` | Cliente: un token nuovo; i calendari collegati col vecchio smettono di aggiornarsi |
| `calendar_feed_items(p_token)` | Solo service_role: `{found, items}` con le lezioni e gli eventi non disdetti dagli ultimi 60 giorni in poi (lezioni non archiviate, eventi attivi), con luogo (della lezione o predefinito dell'attività; dell'evento o il testo dello staff), indirizzo e chi tiene la lezione. Un evento senza fine dura due ore |

- **Edge function `calendar-feed`** (senza JWT, `config.toml`): `GET /functions/v1/calendar-feed/<token>.ics`
  → iCalendar (`_shared/calendar.ts`: date in UTC, testo in escape, righe piegate a 75 byte, nome
  «Studio Kalòs», `REFRESH-INTERVAL` di un'ora), `Cache-Control: private, max-age=900`. 404 uguale per
  ogni token sconosciuto. Test: `supabase/functions/tests/calendar_test.ts`.
- L'app dà `webcal://…` a iPhone e Mac, `https://calendar.google.com/calendar/render?cid=<webcal>` a
  Google (anche per Android), e il link `https://…` da copiare per gli altri calendari.
- Google rilegge un calendario collegato ogni qualche ora (non si cambia); iPhone secondo le sue
  impostazioni. La disdetta si fa dall'app.
- Wrapper TS: `getMyCalendarFeed`, `resetMyCalendarFeed`, `MyCalendarFeedResult`.
- Test: `supabase/tests/calendario_collegato.test.sql` (24), `access_model.test.sql`, `verify-access` (+6).

### Rendere amministratore un account (25/11/2026, nessun tag)

Migrazione `20261125120000`. Richiesta dell'utente: dare il ruolo admin dal gestionale con un
pulsante, invece che dal SQL Editor di Supabase.

- **`promote_profile_to_admin(p_profile_id)`** (solo admin, `FORBIDDEN`): porta a `admin` un profilo
  `user`, `operator` o `finance`. `PROFILE_NOT_FOUND` per un account inesistente o eliminato,
  `ALREADY_ADMIN` senza scrivere niente. Risponde `{ ok, role, previous_role }`. Non declassa mai:
  per togliere il ruolo resta l'intervento a mano.
- Nel gestionale: «Rendi amministratore» nella scheda cliente, accanto a «Rendi operatore».
- Tipi: la funzione in `src/types/database.ts`; il gestionale la chiama con `rpcV0310` finché non c'è
  un tag.
- Test: `supabase/tests/rendi_amministratore.test.sql` (13), `access_model.test.sql`, `verify-access`
  (+2, senza scritture).

### v0.3.23: il percorso dell'associazione (08/12/2026)

Migrazione `20261208120000`. Richiesta dell'utente, dopo le indicazioni del commercialista del 27/11
(un pagamento di chi non è sociə, o fatto prima del verbale di ammissione, è un'entrata commerciale):
**domanda (solo online) → ammissione deliberata con il verbale → conferma alla persona → quota →
attività.** Ogni passo è bloccato finché non c'è il precedente, anche per lo staff, senza eccezioni.
Restano aperti a tuttə la **prova gratuita** (interruttore `trial_for_non_members`) e gli **eventi a 0 €**.

- **`internal.member_booking_status`**: con la domanda in attesa lo stato è sempre `pending_admission`
  (`fee_unpaid` non esce più). Si prenota solo con `ok`: `fee_due_grace` (ammessə, quota dell'anno da
  versare) e `pending_admission` non passano più. `internal.member_gate_reason(stato)` dà il motivo:
  `MEMBERSHIP_FEE_DUE`, **`PENDING_ADMISSION`** (nuovo) o `NOT_A_MEMBER`.
- **Subito, senza interruttore:** `prepare_my_fee_payment` e `staff_pay_member_fee` solo per sociə
  ammessə (`PENDING_ADMISSION` con la domanda in attesa); la conferma della delibera, trigger
  `member_applications_queue_decided` → `internal.queue_member_application_decided` (categoria
  `member_application_decided`, esisteva ma non la accodava nessuno): all'ammissione l'invito a versare
  la quota, al rifiuto il motivo (statuto, art. 4).
- **Con `members_only` acceso:** `book_lesson`, `staff_book_lesson`, `lesson_booking_obstacle`
  (quindi `join_waitlist`), `create_trial_booking` (senza `trial_for_non_members`),
  `prepare_my_plan_purchase`; `book_event` e `staff_book_event` **solo per gli eventi a pagamento**;
  `prepare_my_event_payment` anche per le iscrizioni di prima della regola; `staff_register_payment`
  per `subscription` ed `event` (anche «da saldare»); **trigger `subscriptions_member_gate`** sugli
  abbonamenti scritti dal gestionale (errore `P0001` con il motivo nel messaggio; non vale per
  service_role, cioè il webhook di Stripe). `staff_update_booking_status` segna sempre la presenza a
  una prova.
- **`get_my_membership_status`**: anno in ora italiana, in più `member_gate` e `members_only`.
- **Edge function `member-application`**: l'email dopo la domanda non dice più «con la quota puoi già
  prenotare».
- `staff_create_member_application` (domanda su carta) resta nel database ma il gestionale non la
  offre più: la domanda si fa solo online (decisione dell'utente).
- Tipi: `MemberGate`, `PENDING_ADMISSION` in `PrepareMyFeePaymentReason` e `PreparePurchaseReason`,
  `member_gate` e `members_only` in `GetMyMembershipStatusResult`.
- Le quattro funzioni di prenotazione e le altre undici sono copiate dall'ultima definizione,
  identica alla produzione l'08/12 (impronta md5 del corpo), con il solo controllo dei soci cambiato.
- Test: `supabase/tests/percorso_soci.test.sql` (26); aggiornati `booking_rules`, `soci_incassi`,
  `online_payments`.

### v0.3.24: esterni e fatture da emettere (09/12/2026)

Migrazione `20261209120000`. Richiesta dell'utente: chi **non vuole iscriversi** partecipa lo stesso
ad abbonamenti, lezioni ed eventi a pagamento, come **esterno**: solo tramite lo staff dal gestionale
(mai dall'app), con il **motivo** (perché non si iscrive) e i **dati completi per la fattura**
elettronica prima della deroga; al prezzo dei soci **più l'IVA**; l'incasso è un'**entrata
commerciale**: niente ricevuta associativa, una riga in **«Fatture da emettere»**, la fattura la fa a
mano l'utente con Aruba e poi la segna come emessa.

| Oggetto | Cosa fa |
|---|---|
| `association_settings.commercial_vat_percent` | IVA aggiunta al prezzo dei soci per gli esterni: 22 finché l'associazione non è iscritta al RUNTS, poi 0 |
| `external_participants` | Una riga per scheda: `reason`, `billing_name`, `billing_fiscal_code` (CF 16 caratteri o P.IVA 11 cifre, maiuscolo), `billing_street`, `billing_zip` (5 cifre), `billing_city`, `billing_province` (2 lettere), `billing_email` facoltativa, `starts_on`, `ends_on` (NULL = finché non si revoca), `revoked_at`. Si legge con `is_staff()`, si scrive solo con le funzioni |
| `commercial_invoices` | Una riga per incasso commerciale pagato (`transaction_id` unico): dati di fatturazione copiati dall'esterno (possono mancare), `total_cents` IVA inclusa, `vat_percent`, `taxable_cents` = round(totale × 100 / (100 + IVA)), `vat_cents` = totale − imponibile; `status` `to_issue` / `issued` (numero e data) / `canceled` (motivo); `note`. Si legge con `can_access_finance()`, si scrive solo con le funzioni e i trigger |
| `staff_set_external_participant(p_client_id, p_reason, p_billing_name, p_billing_fiscal_code, p_billing_street, p_billing_zip, p_billing_city, p_billing_province, p_billing_email?, p_ends_on?)` | Staff. `SAVED` (con `client_id`, `starts_on`, `ends_on`), `NOT_STAFF`, `CLIENT_NOT_FOUND`, `REASON_REQUIRED`, `BILLING_REQUIRED`, `INVALID_FISCAL_CODE`, `INVALID_ZIP`, `INVALID_PROVINCE`, `INVALID_EMAIL`, `INVALID_END_DATE`, `ALREADY_MEMBER` (stato `ok`). Rifarla aggiorna i dati e toglie una revoca (che riparte da oggi) |
| `staff_revoke_external_participant(p_client_id)` | Staff. `REVOKED`, `NOT_STAFF`, `NOT_EXTERNAL`, `ALREADY_REVOKED`; la riga resta |
| `staff_get_external_pricing()` | Staff. `{ ok, vat_percent }` |
| `staff_mark_invoice_issued(p_invoice_id, p_invoice_number, p_invoice_date, p_note?)` | Finanze. `ISSUED`, `NOT_FINANCE`, `INVOICE_NOT_FOUND`, `ALREADY_ISSUED`, `INVOICE_CANCELED`, `NUMBER_REQUIRED`, `DATE_REQUIRED`, `BILLING_INCOMPLETE`, `NUMBER_ALREADY_USED` (stesso numero, senza maiuscole, nello stesso anno). La nota data qui sostituisce quella che c'era (il gestionale la precompila); NULL la lascia |
| `staff_reopen_invoice(p_invoice_id)` | Finanze. Emessa o annullata → da emettere, con l'importo riportato sul netto dei rimborsi. `REOPENED`, `NOT_FINANCE`, `INVOICE_NOT_FOUND`, `NOT_ISSUED`, `TRANSACTION_VOID` |
| `staff_cancel_invoice(p_invoice_id, p_reason)` | Finanze. `CANCELED`, `NOT_FINANCE`, `REASON_REQUIRED`, `INVOICE_NOT_FOUND`, `ALREADY_ISSUED` (una emessa si riapre o si fa la nota di credito), `ALREADY_CANCELED` |
| `staff_update_invoice_billing(p_invoice_id, p_billing_name, p_billing_fiscal_code, p_billing_street, p_billing_zip, p_billing_city, p_billing_province, p_billing_email?)` | Finanze, solo da emettere. `SAVED`, `NOT_FINANCE`, `INVOICE_NOT_FOUND`, `ALREADY_ISSUED`, `INVOICE_CANCELED` e gli errori dei dati |

- **Lo staff con la deroga passa:** `staff_book_lesson`, `staff_book_event`, `staff_register_payment` e
  il trigger `subscriptions_member_gate` usano `internal.staff_gate_response` (NULL se
  `internal.external_active`, altrimenti `member_gate_response`). Per lezioni ed eventi futuri la
  deroga deve valere anche quel giorno: «Fino al» non lascia prenotare oltre la sua data. Le funzioni dell'app
  (`book_lesson`, `book_event`, `prepare_my_*`, `lesson_booking_obstacle`, `create_trial_booking`) non
  cambiano: l'esterno dall'app riceve ancora `NOT_A_MEMBER`.
- **`staff_register_payment`:** risponde in più `commercial` (boolean) e `invoice_id` (la fattura da
  emettere, se l'incasso è pagato). Un incasso commerciale non ha la ricevuta anche con
  `issue_receipt`; quello di abbonamento o evento di un esterno attivo non in regola è sempre
  commerciale (`internal.payment_is_external`).
- **`issue_receipt`** rifiuta un'entrata commerciale: `COMMERCIAL_NEEDS_INVOICE`. Quindi
  `staff_settle_transaction` su un «da saldare» commerciale risponde `ok` con
  `receipt: { ok: false, reason: 'COMMERCIAL_NEEDS_INVOICE' }`.
- **Dall'app un'entrata commerciale non si salda:** `prepare_my_settlement` e il ramo «da saldare» di
  `prepare_my_event_payment` rispondono `COMMERCIAL_STAFF_ONLY` (con Stripe il webhook emetterebbe la
  ricevuta associativa), e `get_my_open_payments` non la elenca. La salda solo lo staff.
- **`staff_update_booking_status`:** la presenza si segna sempre (non è un pagamento); via
  `MEMBERSHIP_NOT_APPROVED`.
- **Rete di sicurezza** (trigger su `transactions`): `transactions_mark_commercial` (BEFORE INSERT o
  UPDATE di stato, scheda, data, tipo, `is_commercial`) segna `is_commercial` su abbonamenti ed eventi
  di chi non era sociə alla data (`internal.is_member_on`: conta il giorno), dal 19/08/2026, e su
  `kind = 'commercial'`; **il segno non si toglie**, nemmeno con una modifica diretta della riga.
  `transactions_commercial_invoice` (AFTER INSERT o UPDATE di stato, `is_commercial`, importo; anche
  sulle righe di rimborso) crea la fattura da emettere quando l'incasso commerciale è pagato, sul
  **netto dei rimborsi** (`internal.transaction_net_cents`) e con l'IVA del momento; con l'incasso
  annullato annulla quella ancora da emettere. `internal.sync_commercial_invoice`: una fattura da
  emettere segue i rimborsi (importo e IVA sul netto; rimborsato tutto → annullata «Incasso
  rimborsato», e torna da emettere se il rimborso si annulla); una già emessa non si tocca (nota di
  credito a mano). **`internal.stripe_issue_receipt`** (webhook) non emette la ricevuta associativa
  per un'entrata commerciale. `receipts_note_commercial`: una ricevuta associativa emessa comunque
  (prima della regola, o da `issue_receipt_core`) finisce nella nota.
- **Rendiconto:** `internal.income_voce` non cambia, ma un abbonamento o un evento di chi non è sociə
  ora è commerciale: va in **E-B3** (B, prestazioni e cessioni a terzi) e non più in E-A7; con la
  voce scelta a mano vince quella. L'importo è IVA inclusa.
- **Recupero:** gli incassi passati dal 19/08/2026 (in produzione 6, 103,98 €, tutti con la ricevuta
  associativa) diventano commerciali e hanno la fattura da emettere, con la nota della ricevuta da
  sistemare col commercialista.
- Le funzioni dello staff cambiate sono copiate dall'ultima definizione, identica alla produzione il
  09/12 (md5 del corpo), con il solo controllo dei soci cambiato.
- Wrapper TS: `staffGetMemberStatuses`, `staffSetExternalParticipant`,
  `staffRevokeExternalParticipant`, `staffGetExternalPricing`, `staffMarkInvoiceIssued`,
  `staffReopenInvoice`, `staffCancelInvoice`, `staffUpdateInvoiceBilling` e i loro tipi
  (`BillingDetails`, `CommercialInvoiceStatus`, …).
- Test: `supabase/tests/esterni_fatture.test.sql` (69), `access_model.test.sql`; aggiornati `finanze`
  (B3 al posto di A7), `receipts`, `soci_incassi`, `sessione9`, `sessione10`, `verifica_30_09` (incassi con
  ricevuta o «da saldare» pagabili dall'app: da sociə, o donazioni).

### Domanda di ammissione: dati obbligatori (21/12/2026, nessun tag)

Migrazione `20261221120000`. Richiesta dell'utente: il libro soci deve avere tutti i dati. Le domande
online erano complete; quelle senza dati venivano dalla carta (tolta l'08/12), ma il database le
accettava ancora.
- **`internal.member_application_problem(payload)`**: NULL se la domanda è completa, altrimenti la
  risposta da dare, con i campi in `fields`: `MISSING_REQUIRED_FIELDS` (nome, cognome, codice fiscale,
  data, luogo e provincia di nascita, residenza, email, telefono), `GUARDIAN_REQUIRED` (dati del
  genitore, sotto i 18 anni), `INVALID_FISCAL_CODE`. La usano `submit_member_application` e
  `staff_create_member_application`.
- **`internal.is_valid_fiscal_code(codice, nascita)`**: forma (anche omocodia), carattere di controllo,
  corrispondenza con la data di nascita. Le stesse regole stanno nel sito (`utils/codiceFiscale.ts`) e
  nell'app (`src/domain/fiscalCode.ts`): vanno cambiate insieme.
- **Eccezione:** il codice fiscale può mancare solo con la provincia «EE» (residenza all'estero).
- Le domande già registrate non si toccano: il controllo non è un vincolo sulla tabella.
- Test: `supabase/tests/domanda_dati_obbligatori.test.sql` (24); aggiornati i dati di prova di
  `booking_rules`, `percorso_soci`, `online_payments`, `soci_incassi`, `verifica_30_09` e degli script
  `scripts/stripe-local`.

### get_my_client_id()
- Returns current user's client_id
- **Non crea la scheda cliente**: restituisce NULL se non c'è. La scheda nasce dal trigger su
  `auth.users` alla registrazione, oppure da `submit_member_application` se manca.

### Notification RPCs

| Function | Purpose |
|----------|---------|
| `get_my_notifications(p_limit, p_offset)` | Centro notifiche: log degli ultimi 30 giorni e annunci in corso, con `path` (v0.3.9) |
| `get_unread_notifications_count()` | Quante da leggere |
| `mark_notification_read(p_notification_log_id, p_announcement_id)` | Segna letta (uno dei due) |
| `mark_all_notifications_read()` | Segna tutte lette |
| `deactivate_device_token(p_token)` | Il dispositivo smette di ricevere (all'uscita dall'app) |
| `internal.get_notification_channel(p_client_id, p_category)` | Push se accesa e c'è un dispositivo attivo, altrimenti email se accesa |
| `internal.queue_*` | Le code (promemoria, scadenze, annunci, prove…): non raggiungibili dall'API |

La registrazione dei dispositivi passa dall'edge function `register-push-token` (push web: il testo
JSON dell'iscrizione; app: `ExponentPushToken[…]`).

## Foto nello storage (07/10/2026, nessun tag)

Le foto si comprimono nel gestionale, nel browser di chi le carica. Accanto a ogni originale, che è al
massimo 2400×3600 px, il gestionale salva le versioni ridotte in `varianti/<percorso>/w480|w960|w1600|w2400`
(WebP) e `jpeg1200`. Sito, app e newsletter leggono queste versioni; se una manca, ripiegano
sull'originale. Regole, qualità e motivi in **[supabase/storage/FOTO.md](supabase/storage/FOTO.md)**.

- **Non usare il ridimensionamento di Supabase (`render/image`):** il piano gratuito non lo include.
- **Newsletter:** `send-newsletter` e `retry-newsletter` mettono nell'email la versione `jpeg1200`
  (`_shared/fotoEmail.ts`, che controlla con HEAD che esista).
- **Backup:** dal 13/10 il backup notturno non copia `varianti/` (si ricreano dagli originali, FOTO.md)
  e scarica da Supabase solo i file nuovi o cambiati: gli altri li copia dentro S3
  (`storage-sync.mjs snapshot`), per non consumare il traffico in uscita di Supabase (BACKUP.md).

## Row-Level Security e permessi

Modello completo e regole per funzioni, tabelle e view nuove: **[ACCESS_MODEL.md](ACCESS_MODEL.md)**.
In breve: "tutto chiuso" — anon e authenticated eseguono solo le funzioni elencate in
`supabase/tests/access_model.test.sql` (le funzioni nuove nascono chiuse), anon legge solo i dati
pubblici del sito e non scrive nulla. Verifiche: `npm run test:db` e `npm run verify:access`.

## Migration Workflow

1. **Create migration:**
   ```bash
   npm run db:diff   # Or manually create in supabase/migrations/
   ```

2. **Test locally:**
   ```bash
   npm run db:start
   supabase db reset
   npm run verify
   npm run test:db        # modello di accesso (pgTAP)
   npm run verify:access  # ruoli simulati via API
   ```

3. **Apply to production:**
   ```bash
   npm run db:link
   npm run db:push
   ```

4. **Rigenera i tipi TS, prima del commit:**
   ```bash
   npm run codegen:check   # npm run codegen (src/types/database.ts) + confronto
   ```
   Serve Docker, col Supabase locale acceso e tutte le migrazioni applicate (passo 2). La CI
   (**Codegen Drift Check**) rifà lo stesso da zero: su una PR fallisce se `database.ts` è diverso,
   su `main` lo rigenera e fa lei il commit (`chore(codegen): tipi TS rigenerati dalla CI…`). Senza
   Docker si mergia e si aspetta la CI. Dal 23/11/2026 non ci sono più `codegen/schema.json` e i
   modelli Kotlin (servivano solo alla KMP archiviata; erano la causa dei fallimenti del 07/10, 22/10,
   02/11 e 12/11). Se la CI cade a `supabase start` con «address already in use», è la macchina di
   GitHub: si rilancia il job.

5. **Release** (dopo che il Codegen Drift Check è verde, e dopo un `git pull`: il tag va
   sull'eventuale commit dei tipi fatto dalla CI):
   ```bash
   # Update version in package.json
   git commit -am "feat: description"
   git tag v0.1.X
   git push origin main --tags
   ```

6. **Update consumers:**
   ```json
   {"@kalos/contract": "https://github.com/AndreaScocchi/kalos-contract.git#v0.1.X"}
   ```

## Versioning

Current: **v0.3.24**

Consumers reference via git tag:
```json
{
  "@kalos/contract": "https://github.com/AndreaScocchi/kalos-contract.git#v0.1.5"
}
```

## Build Output

```
dist/
├── index.js      # CommonJS
├── index.mjs     # ES Modules
├── index.d.ts    # TypeScript definitions
└── sourcemaps
```

## Key Files to Know

- [src/index.ts](src/index.ts) - All exports
- [src/types/database.ts](src/types/database.ts) - Generated types
- [src/supabase/client.ts](src/supabase/client.ts) - Client factories
- [src/rpc/index.ts](src/rpc/index.ts) - RPC wrappers
- [supabase/migrations/](supabase/migrations/) - Schema source of truth
- [DATABASE_WORKFLOW.md](DATABASE_WORKFLOW.md) - Detailed migration guide
- [ACCESS_MODEL.md](ACCESS_MODEL.md) - Chi può leggere, scrivere ed eseguire cosa; regole per funzioni/tabelle/view nuove
- [BACKUP.md](BACKUP.md) - Backup notturno cifrato su S3 (UE), avvisi email, procedura di ripristino
- [STRIPE_SETUP.md](STRIPE_SETUP.md) - Pagamenti online: account, webhook, secret, go-live, prove in locale
- [supabase/storage/FOTO.md](supabase/storage/FOTO.md) - Foto: compressione nel gestionale, versioni ridotte, chi le legge

## Important Rules

1. **All schema changes go here** - Never modify database from app/management/website
2. **Forward-only migrations** - Never modify applied migrations
3. **Version before release** - Always tag releases
4. **Verify before push** - Run `npm run verify` before `db:push`
5. **I file generati seguono lo schema** - Dopo ogni migrazione `npm run codegen`, o il commit della CI su `main` prima del tag (passo 4 sopra)
