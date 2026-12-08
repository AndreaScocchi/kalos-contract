# Modello di accesso al database

Chi può leggere, scrivere ed eseguire cosa, e le regole per non riaprire i buchi chiusi nella
sessione 1 del 2026-09-22 ([piano](../docs/PIANO-APS-E-NUOVA-APP.md) §0).

**La fonte di verità sono i test:** [supabase/tests/access_model.test.sql](supabase/tests/access_model.test.sql)
contiene l'elenco esatto di funzioni e tabelle aperte ad anon e authenticated, e fallisce se una
migrazione ne apre altre. Questa pagina spiega il perché.

## Ruoli

| Ruolo Postgres | Chi è | Come si riconosce |
|---|---|---|
| `anon` | Chiunque abbia la chiave pubblica (è nel codice del sito) | nessun login |
| `authenticated` | Clienti, operatrici, admin, Tesoriere | login; il ruolo applicativo è `profiles.role` (`user`, `operator`, `admin`, `finance`) |
| `service_role` | Edge function e automazioni | chiave segreta, mai nei client |
| `postgres` | Cron (`pg_cron`), trigger e RPC `SECURITY DEFINER` | proprietario degli oggetti |

Helper usati da policy e RPC: `is_staff()` (operator, admin, finance), `is_admin()`,
`can_access_finance()` (dal 22/10/2026 operator, admin, finance; prima admin e finance),
`get_my_client_id()`.

**Le operatrici in tutte le sezioni (22/10/2026, migrazione `20261022170000`).** Richiesta
dell'utente: le operatrici hanno tutte le sezioni del gestionale, con le azioni che contengono.
`can_access_finance()` vale per tutto lo staff, quindi dove qui sotto si legge «solo Finanze» oggi
vuol dire tutto lo staff (compensi e ritenute di tuttə compresi: l'utente lo sa e l'ha confermato).
Le Segnalazioni (`bug_reports` e bucket `bug-reports`) usano `is_staff()` al posto di `is_admin()`.
Restano solo all'admin (`is_admin()`): le schede dello staff (`operators_insert_admin`,
`operators_update_admin`, `staff_delete_operator`), i ruoli (`promote_profile_to_operator`,
`promote_profile_to_admin`, `guard_profile_privileged_columns`), `association_settings`, `association_years` (importo e
scadenza della quota) e `feature_flags`. Per separare di nuovo le Finanze basta riportare
`can_access_finance()` ad admin e finance: policy, funzioni ed edge function la chiamano già.

## Regola base: tutto chiuso

- **Funzioni.** Una funzione in `public` non è eseguibile da `anon` né da `authenticated` finché
  non riceve un `GRANT EXECUTE` esplicito. Vale anche per quelle future: dal 2026-09-22 i default
  privileges di `postgres` non danno più EXECUTE a PUBLIC. `service_role` le esegue tutte.
- **Schema `internal`.** Dal 2026-09-23 le funzioni interne non stanno più in `public` ma in uno
  schema che **PostgREST non espone** (`config.toml` elenca solo `public` e `graphql_public`), e su
  cui `anon` e `authenticated` non hanno `USAGE`. Dall'API non sono "vietate": non esistono
  proprio, e nessun `GRANT` distratto in una migrazione futura può riaprirle. Ci arrivano solo i
  trigger, le altre funzioni e `service_role`.
- **Tabelle.** RLS è attivo su tutte. `anon` legge solo i dati pubblici del sito e non scrive
  nulla. Nessuno ha TRUNCATE, REFERENCES, TRIGGER o MAINTAIN tramite l'API. `service_role` legge e
  scrive tutte le tabelle (le edge function ne hanno bisogno: fino al 2026-09-22 non poteva, e
  disiscrizioni, bounce ed eliminazione account fallivano). Anche le tabelle future nascono così.

### Cosa è aperto ad `anon`

- **Lettura:** `activities`, `lessons` (solo di gruppo), `operators` attive (dal 30/09/2026 solo le
  colonne pubbliche: non `engagement_type`, `is_admin`, `profile_id`), `plans`, `plan_activities`,
  `promotions` in corso, `events` attivi, `feature_flags`, `pass_tiers`, `pass_tier_benefits`,
  `activity_groups` e `locations` (i luoghi con `show_on_site`), le view `public_site_*` e
  `lesson_occupancy` (solo conteggi).
- **Funzioni:** gli helper delle policy (per anon restituiscono false o null) e i conteggi pubblici
  degli eventi (`get_event_booking_count`, `get_events_booking_counts`).

### Cosa è aperto ad `authenticated`

Solo RPC che controllano login e ruolo **al loro interno**:
- **cliente:** prenotazioni (`book_*`, `cancel_*`), percorso e pratica, notifiche, token push,
  feedback;
- **staff:** `staff_*`, tessere, campagne, `promote_profile_to_operator` e (dal 25/11/2026)
  `promote_profile_to_admin` (solo admin; non declassano mai),
  `queue_new_event`; dal 22/10/2026 `staff_delete_operator` (solo admin): è l'unico modo di
  eliminare una scheda di `operators`, perché authenticated non ha più DELETE sulla tabella e una
  cancellazione diretta toglierebbe il nome alle lezioni passate;
- **soci:** `submit_member_application`, `get_my_membership_status`, `get_my_member_card`;
- **prove e lista d'attesa:** `book_trial_lesson`, `join_waitlist`, `leave_waitlist`;
- **incassi (staff):** `staff_register_payment`, `issue_receipt`, `void_receipt`,
  `staff_refund_transaction`, `staff_set_member_fee`, `staff_create_member_application`,
  `staff_decide_member_applications`, `staff_book_trial`, `staff_create_client_and_book_trial`,
  `staff_unconvert_trial`; dalla sessione 4 `staff_settle_transaction` (salda un "da saldare":
  correggere o annullare resta alle Finanze, che dal 22/10/2026 sono tutto lo staff),
  `staff_pay_member_fee` (quota dell'anno in una transazione sola) e `staff_get_member_statuses`
  (espone allo staff la regola "solo soci" di `internal.member_booking_status`). `void_receipt` e
  `staff_refund_transaction` controllano `can_access_finance()`;
- **pagamenti online (sessione 5):** `prepare_my_fee_payment` (il cliente chiede se può pagare la
  propria quota; l'importo lo decide il database) e `staff_prepare_stripe_refund` (solo Finanze).
  Dalla sessione 5 `staff_refund_transaction` rifiuta gli incassi online (`USE_STRIPE_REFUND`): si
  rimborsano sulla carta, dall'edge function `stripe-refund`;
- **lista d'attesa e prove (sessione 6):** `staff_add_to_waitlist` e `staff_remove_from_waitlist`
  (staff), `submit_trial_feedback` (cliente, solo per una propria prova fatta);
- **acquisti dall'app (sessione 9):** `prepare_my_plan_purchase`, `prepare_my_event_payment`,
  `prepare_my_settlement` (si può pagare? l'importo lo decide il database; con i pagamenti spenti
  `PAYMENTS_DISABLED`), `get_my_open_payments` e `get_my_payment_status` (letture per l'app, perché
  i clienti non leggono `transactions`, `receipts` e `stripe_payments`). Tutte lavorano solo sulle
  righe di chi chiama (`get_my_client_id()`): le righe altrui rispondono come inesistenti;
- **profilo dell'app (sessione 10):** `get_my_receipts` (elenco delle ricevute degli incassi della
  propria scheda) e `get_my_receipt` (i dati del PDF di una propria ricevuta; una altrui risponde
  `RECEIPT_NOT_FOUND`). `receipts` e `transactions` restano chiuse ai clienti: sull'incasso ci sono le
  note dello staff. (La Bussola, `request_bussola` per i soci in regola, è stata tolta nella
  v0.3.16 con la sua tabella);
- **notifiche e account (sessione 11):** `update_my_profile` (nome, telefono e compleanno sul
  proprio profilo e sulla propria scheda: la scheda cliente resta chiusa alle scritture dirette) e
  `accept_my_legal_documents` (privacy e termini accettati con l'ora del server). `delete_account_data`
  è **solo di service_role**: la chiama l'edge function `delete-account` con l'utente letto dal token,
  e rifiuta gli account dello staff (`STAFF_ACCOUNT`). Il centro notifiche usa le funzioni già aperte
  (`get_my_notifications`, ora con `path`, `get_unread_notifications_count`, `mark_*`,
  `deactivate_device_token`); le preferenze si scrivono direttamente nelle proprie righe di
  `notification_preferences`, come prima;
- **verifica del 30/09/2026 (v0.3.10):** `set_my_newsletter_subscription` (la persona accende o spegne
  la newsletter); per lo staff `staff_save_plan` (piano e attività in una transazione, almeno
  un'attività) e `staff_archive_lessons` (disdette con ingresso restituito e avviso «Lezione
  annullata»). **Chiuse:** `queue_feedback_request` (solo service_role: prima unə cliente poteva
  accodare migliaia di righe con date a piacere). **Tolte** perché senza chiamanti:
  `register_device_token`, `get_financial_kpis`, `get_revenue_breakdown`,
  `set_notification_quiet_hours`, `get_my_notification_settings`, `get_practice_metrics`,
  `get_activity_booking_counts`, `get_auth_email_stats`, `queue_new_event` a 3 parametri.
  `submit_member_application` resta aperta, ma canale, IP e dispositivo li accetta solo da
  service_role (l'edge function `member-application`); `staff_set_member_fee` esonera, segna pagata o
  rimborsata solo con `can_access_finance()`;
- **statistiche d'uso dell'app (v0.3.21):** `record_app_usage` (l'app segnala cosa è stato aperto; lo
  staff non si conta; solo voci di un elenco chiuso e bersagli che esistono, al massimo 30 per chiamata,
  perché unə cliente non possa creare righe a piacere) e `staff_get_app_usage` (`is_staff()`). Le tabelle
  (`internal.app_usage_*`) stanno nello schema `internal`: dall'API non esistono. Vedi sotto;
- **calendario collegato (14/11/2026):** `get_my_calendar_feed` e `reset_my_calendar_feed`, solo la
  propria scheda (`get_my_client_id()`). `calendar_feed_items(p_token)` resta a service_role: la chiama
  l'edge function `calendar-feed`, senza JWT, e la sicurezza è il token segreto. Vedi sotto;
- **Finanze:** `calculate_operator_compensation`, `calculate_compensation_v2`,
  `get_monthly_revenue_by_*`,
  `staff_freeze_compensation`, `generate_recurring_expenses`, `confirm_expense`,
  `staff_pay_volunteer_reimbursement` e, dalla sessione 7, `finance_income_lines`,
  `finance_income_allocations`, `finance_account_balances`, `finance_set_opening_balances`,
  `staff_unfreeze_compensation`, `staff_pay_compensation` (al posto di
  `staff_mark_compensation_paid`), `staff_undo_compensation_payment`,
  `staff_save_compensation_model`, `preview_compensation`, dalla v0.3.17
  `staff_set_default_compensation_model` e, dalla v0.3.20, `finance_save_bank_closing` e
  `finance_delete_bank_closing` (tutte con `can_access_finance()`).
  `staff_register_payment` accetta la voce del rendiconto solo dalle Finanze;
- **esterni e fatture da emettere (v0.3.24, 09/12/2026):** `staff_set_external_participant`,
  `staff_revoke_external_participant` e `staff_get_external_pricing` (`is_staff()`: la deroga per chi
  partecipa senza iscriversi la dà solo lo staff, mai l'app); `staff_mark_invoice_issued`,
  `staff_reopen_invoice`, `staff_cancel_invoice` e `staff_update_invoice_billing`
  (`can_access_finance()`). Vedi sotto;
- due funzioni pure chiamate dai trigger `SECURITY INVOKER` su `announcements` e `activities`.

Tutto il resto è interno e vive nello schema `internal`: code delle notifiche (`queue_*`),
`cron_*`, `call_edge_function`, manutenzione, helper dei trigger, il motore dei compensi
(`compute_compensation`), la numerazione (`next_receipt_number`, `next_member_number`), la regola
"solo soci" (`member_booking_status`). Lo chiamano cron, trigger e edge function, mai le app.

**Restano in `public`, chiuse ad anon e authenticated:** `queue_lesson_reminders`,
`queue_subscription_expiry`, `queue_entries_low`, `queue_re_engagement`, `queue_birthday` e
`process_recurring_announcements`. Le chiamano i job di pg_cron (`internal.cron_*`); l'edge function
`schedule-notifications` che le chiamava via PostgREST è stata tolta il 30/09/2026, quindi alla
prossima occasione possono passare in `internal` (i job vanno riscritti insieme).

**Note dello staff (30/09/2026).** `client_staff_notes` (una riga per scheda) si legge e si scrive
solo con `is_staff()`. `clients.notes` resta per compatibilità ma non si usa: un trigger sposta nella
tabella nuova quello che ci arriva e la lascia vuota, e il profilo non copia più le note (prima la
persona leggeva le note interne sulla propria scheda e sul proprio profilo).

**`social_connections.access_token`** (30/09/2026): nessun grant di lettura ad authenticated sulla
colonna. I token delle pagine Meta li usano solo le edge function del marketing, con la chiave di
sistema.

**Finanze (sessione 7).** `rendiconto_voci` si legge solo con `can_access_finance()` e non si scrive
dall'API (lo schema del rendiconto cambia con una migrazione). `account_transfers` e
`operator_compensation_settings` sono delle Finanze in lettura e scrittura. `compensation_payments` e
`compensation_entries` si leggono dalle Finanze ma si scrivono **solo con le funzioni** (congela,
riapri, paga, annulla), che tengono insieme compensi, pagamenti e uscite. Lo stesso vale per
`compensation_line_overrides` (02/11/2026): le modifiche al compenso di una singola lezione si leggono
dalle Finanze e si scrivono solo con `staff_save_compensation_override` e
`staff_delete_compensation_override`, che rifiutano le righe congelate o pagate; `preview_compensation_override`
non scrive. Tutte controllano `can_access_finance()` in testa. Su `expenses` il trigger
`internal.expenses_before_write` è `SECURITY INVOKER` di proposito: da `current_user` distingue l'API
(authenticated) dalle funzioni e dai trigger (postgres) e dalle edge function (service_role), e
all'API vieta di inserire, cambiare o cancellare le uscite automatiche (compensi, commissioni
Stripe, rimborsi ai volontari). La policy `expenses_delete_finance` permette al Tesoriere di
cancellare le uscite scritte a mano (prima solo l'admin).

**Chiusure con l'estratto conto (v0.3.20).** `bank_closings`, `bank_statement_lines` e
`bank_line_links` si leggono solo con `can_access_finance()` e si scrivono **solo con le funzioni**
(`finance_save_bank_closing`, `finance_delete_bank_closing`): periodi contigui e righe che tornano al
centesimo con i movimenti del registro. `bank_rules` (spese ricorrenti ricordate) è delle Finanze in
lettura e scrittura. I PDF stanno nel bucket privato `estratti-conto`, solo Finanze.

**Esterni e fatture da emettere (v0.3.24).** `external_participants` (motivo e dati per la fattura
di chi partecipa senza iscriversi) si legge con `is_staff()`, `commercial_invoices` con
`can_access_finance()`: nessuna policy di scrittura, si scrivono solo con le funzioni dello staff e con
i trigger `SECURITY DEFINER` su `transactions` e `receipts` (rete di sicurezza: gli incassi di attività
di chi non era sociə diventano commerciali e hanno la loro fattura da emettere). La regola «solo soci»
dello staff passa da `internal.staff_gate_response`, che lascia passare la deroga attiva; quella
dell'app (`member_gate_response`) non cambia. I clienti non leggono né l'una né l'altra tabella.

**Statistiche d'uso dell'app (v0.3.21).** Sono le prime tabelle nello schema `internal`
(`app_usage_counts`, `app_usage_seen`, `app_usage_salts`): RLS attivo, nessuna policy, nessun grant, e
senza `USAGE` sullo schema dall'API non esistono. Ci arrivano solo `record_app_usage` e
`staff_get_app_usage`. I contatori non hanno riferimenti a persone; le impronte per contare una volta
sola si cancellano a scadenza e restano fuori dai backup. Decisione dell'utente: solo totali.

**Calendario collegato (14/11/2026).** `internal.calendar_feeds` (un token per scheda cliente) sta nello
schema `internal`, con RLS attivo e nessun grant. Il token è in chiaro perché l'app deve poterlo
mostrare di nuovo; chi lo conosce vede le prenotazioni della persona (attività, orari, luoghi), per
questo `reset_my_calendar_feed` lo cambia e il vecchio smette subito di funzionare. Se la scheda perde
o cambia l'account, o viene archiviata, l'indirizzo si cancella (trigger `clients_drop_calendar_feed`).
L'edge function `calendar-feed` (senza JWT, come `unsubscribe-newsletter`) risponde 404 a ogni token
sconosciuto, senza dire perché.

**`site_rebuild_state`** (sessione 6) sta in `public` con RLS attivo, nessuna policy e nessun grant ad
anon e authenticated: la scrive il job `internal.cron_site_rebuild`, la aggiorna l'edge function
`site-rebuild` (service_role) con l'esito del build hook di Netlify, e ops-health la legge.

Per lo stesso motivo stanno in `public`, **solo per service_role**, le funzioni dei pagamenti online
che chiamano le edge function (sessione 5): `stripe_apply_payment_state` (l'unico punto che scrive un
pagamento nel registro), `stripe_checkout_expired`, `stripe_event_received`, `stripe_event_done`,
`stripe_register_checkout_attempt`, `receipt_claim_send` e `receipt_mark_sent`, e dalla v0.3.15
`stripe_apply_payout_state` (gli accrediti di Stripe sul conto). Nessun `GRANT` ad anon o
authenticated: il test pgTAP e `verify-access` controllano che restino chiuse.

### Scritture dirette dalle app

| Tabella | Chi scrive direttamente | Note |
|---|---|---|
| `profiles` | l'utente sul proprio profilo, lo staff su tutti | Il trigger `guard_profile_privileged_columns` blocca il cambio di `role` (solo admin) e di `email` (solo staff). L'email del profilo collega la scheda cliente. |
| `bookings`, `event_bookings` | solo staff | I clienti passano da `book_lesson`, `cancel_booking`, `book_event` e `cancel_event_booking`, che applicano capienza, scadenze e la regola "solo soci" (interruttore `members_only`). Dalla v0.3.6 `book_lesson` vuole sempre un abbonamento (`SUBSCRIPTION_REQUIRED`): senza, prenota solo lo staff con `staff_book_lesson`. |
| `clients`, `subscriptions`, `lessons`, … | solo staff | via policy `is_staff()` |
| dati personali del cliente (notifiche, preferenze, diario, pratica) | il cliente, solo le proprie righe | policy su `get_my_client_id()` |
| `waitlist` | solo staff | I clienti passano da `join_waitlist` e `leave_waitlist`: stato, posizione e offerte li decidono le funzioni. Due policy del 2024 (`waitlist_insert_own`, `waitlist_delete_own_or_staff`) erano rimaste attive accanto a queste: tolte nella sessione 8 (migrazione `20260924200000`). |

**Elenco esplicito (dalla sessione 8).** `access_model.test.sql` elenca tutte le policy di scrittura
per `authenticated` legate all'utente (`auth.uid()` o `get_my_client_id()`): diario, stato delle
pratiche, preferenze, letture e impostazioni delle notifiche, token dei dispositivi, feedback,
segnalazioni, profilo, `user_preferences` e i collegamenti social delle operatrici. Una policy nuova
di questo tipo fa fallire il test: se serve davvero, la si aggiunge all'elenco e a questa tabella.

## Regole per chi modifica lo schema

**Nuova funzione**
0. Decidi dove vive. Se la chiamano solo trigger, cron o altre funzioni, creala in **`internal`**.
   In `public` vanno solo quelle che un'app o un'edge function chiama attraverso l'API.
1. Nasce chiusa. Se un'app la deve chiamare, aggiungi il `GRANT EXECUTE ... TO authenticated` (o
   `anon`, solo per dati davvero pubblici) nella stessa migrazione.
2. Se è `SECURITY DEFINER`: controlla login e ruolo **in testa**, prima di leggere o scrivere, e
   imposta `SET search_path TO 'public'`.
3. Non considerare `auth.uid() IS NULL` una prova di "chiamata di sistema": anche anon non ha uid.
   Le funzioni di sistema semplicemente non vanno aperte ad anon.
4. Aggiorna l'elenco in `access_model.test.sql` e, se serve, questa pagina.

**Nuova tabella**
0. Il trigger di `updated_at` ora si scrive `EXECUTE FUNCTION "internal"."update_updated_at_column"()`.
1. `ALTER TABLE ... ENABLE ROW LEVEL SECURITY` e policy `TO authenticated`. **Sempre con `TO`:** una
   policy senza `TO` vale per il ruolo `public`, che comprende anon.
2. Niente policy `TO anon` o senza `TO` (cioè `public`), salvo dati pubblici del sito.
3. I grant ad `anon`/`authenticated` vanno scritti esplicitamente (per esempio
   `GRANT SELECT, INSERT, UPDATE, DELETE ON ... TO authenticated`); `service_role` e l'assenza di
   TRUNCATE/REFERENCES/TRIGGER/MAINTAIN arrivano dai default privileges.

**Nuova view**
- `WITH (security_invoker = true)`, così valgono le RLS delle tabelle sotto.
- Anche le view nascono chiuse: se un'app la legge, `GRANT SELECT ... TO authenticated` nella stessa
  migrazione. `access_model.test.sql` elenca le relazioni chiuse ad authenticated per scelta, e una
  view fuori elenco senza GRANT lo fa fallire (`subscriptions_with_remaining`, v0.3.12: dal 30/09 il
  gestionale la leggeva e riceveva `permission denied`).
- Le view pubbliche senza `security_invoker` sono ammesse solo se espongono esclusivamente colonne
  pubbliche (come `public_site_activities`).

### Edge function e Storage

- **`receipt-pdf`** (sessione 4) ridisegna il PDF di una ricevuta **con il token di chi chiede**, mai
  con la chiave di servizio: lo staff la legge da `receipts` (decidono le RLS); dalla sessione 10 chi
  non è staff riceve le proprie attraverso `get_my_receipt`, che risponde solo per gli incassi della
  propria scheda. Una policy sul proprio `client_id` non bastava: `receipts` non ha `client_id` e
  `transactions`, da cui si ricaverebbe, deve restare chiusa.
- **Pagamenti online (sessione 5, [STRIPE_SETUP.md](STRIPE_SETUP.md)):**
  - `stripe-webhook` gira **senza JWT** (`config.toml`): la sicurezza è la firma di Stripe,
    verificata sul corpo grezzo. Scrive solo attraverso `stripe_apply_payment_state`, dopo aver
    riletto il pagamento dall'API di Stripe: un evento inventato non basta a creare un incasso;
    dalla v0.3.15 anche gli accrediti sul conto, solo attraverso `stripe_apply_payout_state` e
    dopo averli riletti;
  - `stripe-reconcile` (v0.3.15): col token di chi è loggato, solo Finanze (`can_access_finance`);
    rilegge da Stripe accrediti e saldo e scrive gli accrediti con la chiave di servizio, attraverso
    la stessa `stripe_apply_payout_state`. I giroconti che toccano il conto Stripe non si scrivono né
    si cancellano dall'API (trigger `internal.account_transfers_before_write`, `AUTOMATIC_TRANSFER`);
  - `stripe-checkout`: la quota con il token di chi è loggato (`prepare_my_fee_payment` decide
    importo e permesso), le donazioni anche con la sola chiave anon, con un limite orario per
    impronta dell'IP; dalla sessione 9 abbonamenti, contributi degli eventi e "da saldare"
    dall'app, sempre col token della persona (`prepare_my_*`) e con un limite orario per persona;
  - `stripe-refund`: col token di chi chiede, passa da `staff_prepare_stripe_refund` (solo Finanze);
  - `member-application`: verifica il token della persona, poi (dal 30/09/2026) registra la domanda
    con `submit_member_application` usando la chiave di sistema e l'utente del token nel payload:
    solo così la funzione accetta canale, IP e dispositivo, presi dalla richiesta. Manda il PDF;
  - `send-receipt`: staff, e solo per ricevute che può leggere col proprio token.
- **`unsubscribe-newsletter`** gira **senza JWT** (`config.toml`, dal 30/09/2026: prima il gateway
  rispondeva 401 e nessunə riusciva a disiscriversi): la sicurezza è il token del link, derivato da
  email e `UNSUBSCRIBE_SECRET` (obbligatorio, nessun valore di ripiego nel codice).
- **`site-rebuild`** (sessione 6): accetta solo la chiave di servizio (la chiama il job
  `internal.cron_site_rebuild` via `call_edge_function`) e chiama il build hook di Netlify del sito,
  il cui indirizzo sta nel secret `NETLIFY_BUILD_HOOK_URL`, mai nel database né nel repo.
- **`delete-account`** (dalla sessione 11): legge l'utente dal token, poi con la chiave di servizio
  chiama `delete_account_data` (una transazione: prenotazioni future disdette, contenuti personali
  cancellati, scheda disattivata; libro soci, quote, ricevute e incassi restano) e cancella l'utente
  di Supabase Auth. Lo staff no.
- **`process-notification-queue`** (dalla sessione 11 anche le push Expo): accetta solo la chiave di
  servizio; `EXPO_ACCESS_TOKEN` facoltativo, `EXPO_PUSH_URL` solo per le prove in locale.
- **Bucket privati** (creati in produzione con gli script in `supabase/storage/`, non da
  migrazione: vedi sotto): `documenti-spese` per i documenti dei rimborsi ai volontari e delle
  uscite, leggibile e scrivibile solo con `can_access_finance()`; `bug-reports` per gli screenshot
  delle segnalazioni, ognunə nella propria cartella `<id utente>/`, lo staff tutto (dal 22/10/2026,
  prima gli admin; esisteva già, lo script del 29/09 lo descrive com'è). Il bucket `newsletter` (immagini,
  lettura pubblica, scrittura staff) è stato creato a mano prima di questo modello.

## Come si verifica

```bash
npm run db:start && npx supabase db reset   # DB locale dalle migrazioni
npm run test:db                              # pgTAP: elenco esplicito + comportamenti critici
npm run verify:access                        # via API: anon, cliente, operatrice, admin, service_role

# Produzione: solo chiave anon, nessun dato personale letto, nessun invio
SUPABASE_URL=https://tkioedsebdxqblgcctxv.supabase.co SUPABASE_ANON_KEY=<chiave anon> \
  node scripts/verify-access.mjs --prod
```

## Cose note, rimandate

- **Storage:** le policy di `storage.objects` esistono solo in produzione (create fuori dalle
  migrazioni) e in locale il servizio Storage è spento, anche se lo schema `storage` c'è. I bucket
  si creano in produzione con gli script idempotenti di `supabase/storage/` (un solo blocco `DO`,
  perché `supabase db query` esegue un'istruzione per volta), che si possono provare anche in locale
  con `--local`. Le ricevute non hanno bisogno di un bucket: il PDF si genera al momento.
- **`cron_*` in `internal`:** i job di pg_cron esistono solo in produzione, quindi la migrazione che
  li sposta riscrive i comandi dei job e fallisce se non ci riesce. Dopo ogni push che le tocca vanno
  guardati `cron.job` e `cron.job_run_details`.

## Chiuso il 2026-09-23 (sessione 3)

Il riordino strutturale che questa pagina elencava come rimandato è stato fatto: funzioni interne
nello schema `internal`, policy doppie di `lessons` accorpate (da quattro a tre), tutte le policy
scritte senza `TO` ora dichiarano il proprio ruolo, e `search_path` fisso su tutte le nuove
`SECURITY DEFINER`. Il test pgTAP verifica che `internal` resti irraggiungibile.
