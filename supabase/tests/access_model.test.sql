-- Test del modello di accesso (ACCESS_MODEL.md). Si lancia con `npm run test:db`.
--
-- Congela l'elenco esplicito di ciò che anon e authenticated possono fare: se una migrazione
-- apre una funzione, una tabella o una policy fuori elenco, questo test fallisce. Chi aggiunge
-- una funzione nuova da aprire aggiorna l'elenco qui e in ACCESS_MODEL.md, nella stessa PR.
--
-- Più alcuni comportamenti critici, simulando i ruoli come fa PostgREST (SET ROLE + claims JWT).

BEGIN;
SELECT plan(29);

-- ─────────────────────────────────────────────────────────────────────────────────────────────
-- 1. Elenco esplicito: funzioni
-- ─────────────────────────────────────────────────────────────────────────────────────────────

SELECT set_eq(
  $$ SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
     FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege('anon', p.oid, 'EXECUTE') $$,
  ARRAY[
    'can_access_finance()',
    'get_event_booking_count(p_event_id uuid)',
    'get_events_booking_counts(p_event_ids uuid[])',
    'get_my_client_id()',
    'is_admin()',
    'is_finance()',
    'is_staff()'
  ],
  'anon esegue solo gli helper delle policy e i conteggi pubblici degli eventi'
);

SELECT set_eq(
  $$ SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
     FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace
       AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
       AND NOT has_function_privilege('anon', p.oid, 'EXECUTE') $$,
  ARRAY[
    'assign_membership(p_client_id uuid, p_tier_id uuid, p_started_at date, p_price_cents integer, p_note text)',
    'book_event(p_event_id uuid)',
    'book_lesson(p_lesson_id uuid, p_subscription_id uuid)',
    'calculate_next_announcement_occurrence(p_frequency announcement_recurrence_frequency, p_day_of_week smallint, p_day_of_month smallint, p_time time without time zone, p_from_date timestamp with time zone)',
    'calculate_operator_compensation(p_month_start date, p_month_end date, p_operator_id uuid)',
    'cancel_booking(p_booking_id uuid)',
    'cancel_event_booking(p_booking_id uuid)',
    'cancel_membership(p_membership_id uuid)',
    'deactivate_device_token(p_token text)',
    'delete_campaign(campaign_id uuid)',
    'generate_slug_from_discipline(discipline_text text)',
    'get_journey_summary()',
    'get_journey_timeline(p_limit integer, p_offset integer)',
    'get_monthly_revenue_by_client(p_month_start date, p_month_end date)',
    'get_monthly_revenue_by_plan(p_month_start date, p_month_end date)',
    'get_my_membership()',
    'get_my_notifications(p_limit integer, p_offset integer)',
    'get_unread_notifications_count()',
    'mark_all_notifications_read()',
    'mark_notification_read(p_notification_log_id uuid, p_announcement_id uuid)',
    'promote_profile_to_operator(p_profile_id uuid)',
    'queue_new_event(p_event_id uuid, p_event_name text, p_event_date timestamp with time zone, p_send_push boolean, p_send_email boolean)',
    'staff_book_event(p_event_id uuid, p_client_id uuid)',
    'staff_book_lesson(p_lesson_id uuid, p_client_id uuid, p_subscription_id uuid)',
    'staff_cancel_booking(p_booking_id uuid)',
    'staff_cancel_event_booking(p_booking_id uuid)',
    'staff_get_user_email_status(p_user_id uuid)',
    'staff_update_booking_status(p_booking_id uuid, p_status booking_status)',
    'submit_feedback(p_kind feedback_kind, p_target_id uuid, p_rating smallint, p_comment text)',
    -- Sessione 3 (2026-09-23): soci, incassi, prove, lista d'attesa, compensi
    'book_trial_lesson(p_lesson_id uuid)',
    'calculate_compensation_v2(p_month_start date, p_month_end date, p_operator_id uuid)',
    'generate_recurring_expenses(p_month date)',
    'get_my_member_card()',
    'get_my_membership_status()',
    'issue_receipt(p_transaction_id uuid, p_causale text)',
    'join_waitlist(p_lesson_id uuid)',
    'leave_waitlist(p_lesson_id uuid)',
    'staff_book_trial(p_lesson_id uuid, p_client_id uuid)',
    'staff_create_client_and_book_trial(p_lesson_id uuid, p_first_name text, p_last_name text, p_phone text, p_email text)',
    'staff_create_member_application(p_client_id uuid, p_payload jsonb)',
    'staff_decide_member_applications(p_application_ids uuid[], p_approve boolean, p_resolution_date date, p_note text, p_rejection_reason text)',
    'staff_freeze_compensation(p_month_start date, p_month_end date, p_operator_id uuid)',
    'staff_refund_transaction(p_transaction_id uuid, p_amount_cents integer, p_reason text)',
    'staff_register_payment(p_payload jsonb)',
    'staff_set_member_fee(p_client_id uuid, p_year integer, p_status member_fee_status, p_amount_cents integer, p_note text)',
    'staff_unconvert_trial(p_trial_id uuid, p_reason text)',
    'submit_member_application(p_payload jsonb)',
    'void_receipt(p_receipt_id uuid, p_reason text)',
    -- Sessione 4 (2026-09-23): gestionale soci e incassi
    'staff_get_member_statuses(p_client_ids uuid[])',
    'staff_pay_member_fee(p_client_id uuid, p_year integer, p_amount_cents integer, p_method payment_method, p_occurred_on date, p_issue_receipt boolean, p_note text)',
    'staff_settle_transaction(p_transaction_id uuid, p_method payment_method, p_occurred_on date, p_issue_receipt boolean, p_causale text)',
    -- Sessione 5 (2026-09-24): pagamenti online. Le funzioni del webhook (`stripe_*`,
    -- `receipt_claim_send`, `receipt_mark_sent`) restano solo a service_role.
    'prepare_my_fee_payment(p_year integer)',
    'staff_prepare_stripe_refund(p_transaction_id uuid, p_amount_cents integer)',
    -- Sessione 6 (2026-09-24): lista d'attesa lato staff, questionario dopo la prova
    'staff_add_to_waitlist(p_lesson_id uuid, p_client_id uuid)',
    'staff_remove_from_waitlist(p_waitlist_id uuid)',
    'submit_trial_feedback(p_trial_id uuid, p_rating smallint, p_answers jsonb, p_comment text)',
    -- Sessione 7 (2026-09-24): Finanze. Tutte controllano can_access_finance() al loro interno.
    -- `confirm_expense` e `staff_pay_volunteer_reimbursement` hanno cambiato firma (data e metodo),
    -- `staff_mark_compensation_paid` è sostituita da `staff_pay_compensation`.
    'confirm_expense(p_expense_id uuid, p_amount_cents integer, p_expense_date date, p_payment_method payment_method)',
    'finance_account_balances(p_at date)',
    'finance_income_allocations(p_from date, p_to date)',
    'finance_income_lines(p_from date, p_to date)',
    'finance_set_opening_balances(p_cash_cents integer, p_bank_cents integer)',
    'preview_compensation(p_model_id uuid, p_duration_minutes integer, p_participants integer, p_revenue_cents bigint)',
    'preview_compensation_override(p_model_id uuid, p_duration_minutes integer, p_participants integer, p_revenue_cents bigint, p_costs jsonb, p_amount_cents bigint)',
    'staff_pay_compensation(p_operator_id uuid, p_month_start date, p_paid_on date, p_method payment_method, p_withholding_percent numeric, p_gross_cents bigint, p_note text)',
    'staff_pay_volunteer_reimbursement(p_reimbursement_id uuid, p_paid_on date, p_method payment_method)',
    'staff_save_compensation_model(p_payload jsonb)',
    'staff_undo_compensation_payment(p_payment_id uuid)',
    'staff_unfreeze_compensation(p_month_start date, p_operator_id uuid)',
    -- Sessione 9 (2026-09-28): acquisti dall'app. Ognuna lavora solo sulle righe di chi chiama
    -- (get_my_client_id); le tre `prepare_*` rispondono PAYMENTS_DISABLED con i pagamenti spenti.
    'get_my_open_payments()',
    'get_my_payment_status(p_payment_id uuid)',
    'prepare_my_event_payment(p_event_booking_id uuid)',
    'prepare_my_plan_purchase(p_plan_id uuid)',
    'prepare_my_settlement(p_transaction_id uuid)',
    -- Sessione 10 (2026-09-28): le proprie ricevute (elenco e dati del PDF), solo della propria scheda.
    'get_my_receipt(p_receipt_id uuid)',
    'get_my_receipts()',
    -- Sessione 11 (2026-09-29): i propri dati (profilo e scheda insieme), privacy e termini accettati.
    -- `delete_account_data` resta a service_role: la chiama l'edge function `delete-account`.
    'accept_my_legal_documents()',
    'update_my_profile(p_full_name text, p_phone text, p_birthday date)',
    -- Verifica del 30/09/2026 (v0.3.10): newsletter dall'app; piano con le attività in una
    -- transazione e lezioni archiviate con disdette e avviso (staff). Tolte le funzioni senza
    -- chiamanti e chiusa `queue_feedback_request` (solo service_role).
    'set_my_newsletter_subscription(p_subscribed boolean)',
    'staff_archive_lessons(p_lesson_ids uuid[], p_reason text)',
    'staff_save_plan(p_plan_id uuid, p_plan jsonb, p_activity_ids uuid[])',
    -- v0.3.17 (08/10/2026): il modello di compenso predefinito, solo Finanze (can_access_finance()).
    'staff_delete_compensation_override(p_operator_id uuid, p_lesson_id uuid, p_event_id uuid)',
    'staff_save_compensation_override(p_payload jsonb)',
    'staff_set_default_compensation_model(p_model_id uuid)',
    -- 22/10/2026: eliminare la scheda di un operatore, solo admin (is_admin()).
    'staff_delete_operator(p_operator_id uuid, p_dry_run boolean)',
    -- v0.3.20 (22/10/2026): chiusura con l'estratto conto, solo Finanze (can_access_finance()).
    'finance_delete_bank_closing(p_closing_id uuid)',
    'finance_save_bank_closing(p_payload jsonb)',
    -- v0.3.21 (03/11/2026): statistiche d'uso dell'app, solo totali. Registrano le persone con
    -- l'account (lo staff non si conta), leggono solo lo staff (is_staff()).
    'record_app_usage(p_hits jsonb)',
    'staff_get_app_usage(p_month date)',
    -- 14/11/2026: calendario collegato, ognunə solo il proprio indirizzo (get_my_client_id()).
    -- `calendar_feed_items` resta a service_role: la chiama l'edge function `calendar-feed`.
    'get_my_calendar_feed()',
    'reset_my_calendar_feed()',
    -- 25/11/2026: «Rendi amministratore» nella scheda cliente del gestionale (solo admin, is_admin()).
    'promote_profile_to_admin(p_profile_id uuid)',
    -- v0.3.24 (09/12/2026): esterni (deroga dello staff, is_staff()) e fatture da emettere (Finanze,
    -- can_access_finance()). Le tabelle si leggono con le policy e si scrivono solo con queste.
    'staff_cancel_invoice(p_invoice_id uuid, p_reason text)',
    'staff_get_external_pricing()',
    'staff_mark_invoice_issued(p_invoice_id uuid, p_invoice_number text, p_invoice_date date, p_note text)',
    'staff_reopen_invoice(p_invoice_id uuid)',
    'staff_revoke_external_participant(p_client_id uuid)',
    'staff_set_external_participant(p_client_id uuid, p_reason text, p_billing_name text, p_billing_fiscal_code text, p_billing_street text, p_billing_zip text, p_billing_city text, p_billing_province text, p_billing_email text, p_ends_on date)',
    'staff_update_invoice_billing(p_invoice_id uuid, p_billing_name text, p_billing_fiscal_code text, p_billing_street text, p_billing_zip text, p_billing_city text, p_billing_province text, p_billing_email text)'
  ],
  'authenticated esegue in più solo le RPC di clienti, staff e Finanze (con controlli interni)'
);

SELECT is_empty(
  $$ SELECT p.oid::regprocedure::text FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND NOT has_function_privilege('service_role', p.oid, 'EXECUTE') $$,
  'service_role (edge function) esegue tutte le funzioni di public'
);

-- ─────────────────────────────────────────────────────────────────────────────────────────────
-- 2. Elenco esplicito: tabelle, view e policy per anon
-- ─────────────────────────────────────────────────────────────────────────────────────────────

SELECT set_eq(
  $$ SELECT c.relname::text FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'v', 'm', 'p')
       AND has_table_privilege('anon', c.oid, 'SELECT') $$,
  ARRAY[
    'activities', 'events', 'feature_flags', 'lesson_occupancy', 'lessons',
    'pass_tier_benefits', 'pass_tiers', 'plan_activities', 'plans', 'promotions',
    'public_site_activities', 'public_site_events', 'public_site_operators',
    'public_site_pricing', 'public_site_schedule',
    -- Sessione 3: gruppi di attività e luoghi sono dati pubblici del sito
    'activity_groups', 'locations', 'public_site_groups', 'public_site_locations'
  ],
  'anon legge solo i dati pubblici del sito'
);

-- Chiuse anche col login, per scelta. Tutto il resto di public authenticated lo legge (decidono le
-- RLS). Le tabelle e le view nuove nascono chiuse (default privileges): una che serve alle app senza
-- il suo GRANT finiva qui, come `subscriptions_with_remaining` fino alla v0.3.12, e le pagine del
-- gestionale che la leggevano ricevevano `permission denied`.
SELECT set_eq(
  $$ SELECT c.relname::text FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'v', 'm', 'p')
       AND NOT has_table_privilege('authenticated', c.oid, 'SELECT') $$,
  ARRAY[
    'financial_monthly_summary', 'member_number_sequences', 'receipt_sequences',
    'site_rebuild_state', 'stripe_checkout_attempts', 'stripe_events',
    -- solo alcune colonne (il token di accesso resta fuori)
    'social_connections'
  ],
  'authenticated legge tutto public tranne l''elenco chiuso per scelta'
);

-- `operators` (dal 30/09/2026): anon legge solo le colonne pubbliche, non il rapporto con
-- l'associazione né il collegamento all'account.
SELECT set_eq(
  $$ SELECT a.attname::text FROM pg_attribute a
     WHERE a.attrelid = 'public.operators'::regclass AND a.attnum > 0 AND NOT a.attisdropped
       AND has_column_privilege('anon', a.attrelid, a.attnum, 'SELECT') $$,
  ARRAY['id', 'name', 'role', 'bio', 'disciplines', 'is_active', 'created_at', 'deleted_at',
        'image_url', 'display_order', 'is_visible_on_site'],
  'anon legge di operators solo le colonne pubbliche'
);

SELECT is_empty(
  $$ SELECT c.relname || ':' || p FROM pg_class c,
       unnest(ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']) p
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'v', 'm', 'p')
       AND has_table_privilege('anon', c.oid, p) $$,
  'anon non scrive nessuna tabella'
);

SELECT is_empty(
  $$ SELECT c.relname || ':' || p FROM pg_class c, unnest(ARRAY['TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']) p
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'v', 'm', 'p')
       AND has_table_privilege('authenticated', c.oid, p) $$,
  'authenticated non ha i privilegi che l''API non usa'
);

-- Prima della sessione 3 le policy pubbliche erano scritte senza `TO`, quindi valevano per il ruolo
-- `public` (che comprende anon) senza dirlo. Ora ciascuna dichiara il proprio pubblico: l'elenco
-- esplicito è più utile del divieto, perché dice esattamente cosa anon può leggere e da dove.
SELECT set_eq(
  $$ SELECT tablename || '.' || policyname FROM pg_policies
     WHERE schemaname = 'public' AND 'anon' = ANY (roles) $$,
  ARRAY[
    'activities.activities_select_public',
    'activity_groups.activity_groups_select_anon',
    'events.events_select_public_active',
    'feature_flags.feature_flags_select_all',
    'lessons.lessons_select_anon',
    'locations.locations_select_anon',
    'operators.operators_select_public_active',
    'pass_tier_benefits.pass_tier_benefits_select_all',
    'pass_tiers.pass_tiers_select_all',
    'plan_activities.plan_activities_select_public',
    'plans.plans_select_public_active',
    'promotions.promotions_select_public_active_now'
  ],
  'le policy che riguardano anon sono solo quelle dei dati pubblici del sito, e lo dichiarano'
);

SELECT is_empty(
  $$ SELECT tablename || '.' || policyname FROM pg_policies
     WHERE schemaname = 'public' AND 'public' = ANY (roles) $$,
  'nessuna policy senza TO: ognuna dichiara per quale ruolo vale'
);

-- Scritture dirette legate all'utente (sessione 8). Dove le regole contano (prenotazioni, lista
-- d'attesa, soci, incassi) si scrive solo con le funzioni; le tabelle qui sotto sono dati propri
-- senza regole da far rispettare. Due policy vecchie sulla lista d'attesa erano rimaste attive
-- accanto alle funzioni: con questo elenco una policy nuova di questo tipo non passa inosservata.
SELECT set_eq(
  $$ SELECT tablename || '.' || policyname FROM pg_policies
     WHERE schemaname = 'public' AND 'authenticated' = ANY (roles) AND cmd <> 'SELECT'
       AND (coalesce(qual, '') || ' ' || coalesce(with_check, '')) ~ '(auth\.uid\(\)|get_my_client_id\(\))' $$,
  ARRAY[
    'bug_reports.bug_reports_insert_authenticated',
    'device_tokens.device_tokens_delete_own',
    'device_tokens.device_tokens_insert_own',
    'device_tokens.device_tokens_update_own',
    'feedback.feedback_insert_own',
    'feedback.feedback_update_own',
    'journal_entries.journal_entries_delete_own',
    'journal_entries.journal_entries_insert_own',
    'journal_entries.journal_entries_update_own',
    'notification_preferences.notification_preferences_insert_own',
    'notification_preferences.notification_preferences_update_own',
    'notification_reads.notification_reads_delete_own',
    'notification_reads.notification_reads_insert_own',
    'notification_settings.notification_settings_insert_own',
    'notification_settings.notification_settings_update_own',
    'practice_user_state.practice_user_state_insert_own',
    'practice_user_state.practice_user_state_update_own',
    'profiles.profiles_update_own_or_staff',
    -- solo staff: collegamenti social della propria operatrice
    'social_connections.social_connections_own_delete',
    'social_connections.social_connections_own_update',
    'user_preferences.user_preferences_insert_own',
    'user_preferences.user_preferences_update_own'
  ],
  'le scritture dirette legate all''utente sono solo quelle dei dati propri, e la lista d''attesa non c''è'
);

SELECT is_empty(
  $$ SELECT c.relname::text FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
       AND NOT has_table_privilege('service_role', c.oid, 'SELECT, INSERT, UPDATE, DELETE') $$,
  'service_role (edge function) legge e scrive tutte le tabelle di public'
);

SELECT is_empty(
  $$ SELECT 1 FROM pg_class
     WHERE oid = 'public.financial_monthly_summary'::regclass
       AND (has_table_privilege('authenticated', oid, 'SELECT') OR has_table_privilege('anon', oid, 'SELECT')) $$,
  'la stima delle entrate non è leggibile da operatrici e clienti'
);

SELECT ok(
  NOT has_table_privilege('anon', 'public.site_rebuild_state', 'SELECT, INSERT, UPDATE, DELETE')
  AND NOT has_table_privilege('authenticated', 'public.site_rebuild_state', 'SELECT, INSERT, UPDATE, DELETE'),
  'lo stato della ricostruzione del sito lo vedono solo il job, l''edge function e ops-health'
);

-- ─────────────────────────────────────────────────────────────────────────────────────────────
-- 3. Funzioni e tabelle future nascono con i permessi giusti
-- ─────────────────────────────────────────────────────────────────────────────────────────────

CREATE FUNCTION public.__access_model_probe() RETURNS int LANGUAGE sql AS 'SELECT 1';
SELECT ok(
  NOT has_function_privilege('anon', 'public.__access_model_probe()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.__access_model_probe()', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.__access_model_probe()', 'EXECUTE'),
  'una funzione nuova in public non è eseguibile da anon e authenticated, sì da service_role'
);

CREATE TABLE public.__access_model_probe_t (id int);
SELECT ok(
  has_table_privilege('service_role', 'public.__access_model_probe_t', 'SELECT, INSERT, UPDATE, DELETE')
  AND NOT has_table_privilege('anon', 'public.__access_model_probe_t', 'TRUNCATE, REFERENCES, TRIGGER, MAINTAIN')
  AND NOT has_table_privilege('authenticated', 'public.__access_model_probe_t', 'TRUNCATE, REFERENCES, TRIGGER, MAINTAIN'),
  'una tabella nuova in public: service_role la usa, anon e authenticated non hanno privilegi inutili'
);

-- ─────────────────────────────────────────────────────────────────────────────────────────────
-- 4. Comportamenti critici, con i ruoli simulati come fa PostgREST
-- ─────────────────────────────────────────────────────────────────────────────────────────────

-- Tre utenti: la registrazione (trigger on_auth_user_created) crea profilo e scheda cliente.
INSERT INTO auth.users (id, email) VALUES
  ('11111111-1111-1111-1111-111111111111', 'am-cliente@example.test'),
  ('22222222-2222-2222-2222-222222222222', 'am-operatrice@example.test'),
  ('33333333-3333-3333-3333-333333333333', 'am-admin@example.test');
UPDATE public.profiles SET role = 'operator' WHERE id = '22222222-2222-2222-2222-222222222222';
UPDATE public.profiles SET role = 'admin' WHERE id = '33333333-3333-3333-3333-333333333333';

SELECT is(
  (SELECT count(*)::int FROM public.clients WHERE profile_id = '11111111-1111-1111-1111-111111111111'),
  1, 'la registrazione crea la scheda cliente'
);

-- anon
SET LOCAL ROLE anon;
SET LOCAL request.jwt.claims = '{"role": "anon"}';
SELECT throws_ok('SELECT count(*) FROM public.clients', '42501', NULL, 'anon: clients non leggibile');
-- Dalla sessione 3 `call_edge_function` non sta più in `public` ma nello schema `internal`, che
-- PostgREST non espone: per anon non è "vietata", è proprio inesistente. 42883 = undefined_function.
SELECT throws_ok($$ SELECT public.call_edge_function('noop', '{}'::jsonb) $$, '42883', NULL,
  'anon: call_edge_function non esiste più in public');

SELECT ok(
  NOT has_schema_privilege('anon', 'internal', 'USAGE')
  AND NOT has_schema_privilege('authenticated', 'internal', 'USAGE'),
  'anon e authenticated non hanno accesso allo schema internal'
);

SELECT throws_ok($$ SELECT internal.call_edge_function('noop', '{}'::jsonb) $$, '42501', NULL,
  'anon: nemmeno per nome completo si arriva allo schema internal');
SELECT throws_ok($$ SELECT * FROM public.get_monthly_revenue_by_client('1900-01-01', '1900-01-31') $$, '42501', NULL,
  'anon: Finanze non eseguibili');
RESET ROLE;

-- cliente
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub": "11111111-1111-1111-1111-111111111111", "role": "authenticated"}';
SELECT lives_ok($$ UPDATE public.profiles SET full_name = 'Cliente', phone = '333' WHERE id = auth.uid() $$,
  'cliente: modifica nome e telefono');
SELECT throws_ok($$ UPDATE public.profiles SET role = 'admin' WHERE id = auth.uid() $$, '42501', NULL,
  'cliente: non può darsi il ruolo admin');
SELECT throws_ok($$ UPDATE public.profiles SET email = 'altro@example.test' WHERE id = auth.uid() $$, '42501', NULL,
  'cliente: non può cambiare l''email del profilo (aggancio della scheda altrui)');
SELECT throws_ok($$ SELECT * FROM public.get_monthly_revenue_by_client('1900-01-01', '1900-01-31') $$, '42501', NULL,
  'cliente: Finanze rifiutate');
RESET ROLE;

-- operatrice
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub": "22222222-2222-2222-2222-222222222222", "role": "authenticated"}';
SELECT throws_ok($$ UPDATE public.profiles SET role = 'admin' WHERE id = auth.uid() $$, '42501', NULL,
  'operatrice: non può darsi il ruolo admin');
SELECT lives_ok($$ SELECT * FROM public.calculate_operator_compensation('1900-01-01', '1900-01-31', NULL) $$,
  'operatrice: Finanze aperte (dal 22/10/2026)');
RESET ROLE;

-- admin
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub": "33333333-3333-3333-3333-333333333333", "role": "authenticated"}';
SELECT lives_ok($$ SELECT * FROM public.get_monthly_revenue_by_plan('1900-01-01', '1900-01-31') $$,
  'admin: Finanze accessibili');
RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
