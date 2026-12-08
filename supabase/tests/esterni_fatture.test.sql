-- Esterni e fatture da emettere (09/12/2026): chi non vuole iscriversi partecipa lo stesso, solo
-- tramite lo staff, con il motivo e i dati della fattura; il suo incasso è un'entrata commerciale,
-- senza ricevuta associativa e con la sua fattura da emettere (IVA scorporata). L'app resta chiusa
-- a chi non è sociə. Rete di sicurezza: ogni incasso di attività di chi non era sociə alla data
-- diventa commerciale da solo. La presenza si segna sempre.

BEGIN;
SELECT plan(69);

-- ── Persone ──────────────────────────────────────────────────────────────────
INSERT INTO auth.users (id, email, raw_user_meta_data, aud, role) VALUES
  ('1f000000-0000-0000-0000-000000000001', 'ef-esterna@test.kalos', '{"full_name":"Esterna Fatture"}', 'authenticated', 'authenticated'),
  ('1f000000-0000-0000-0000-000000000002', 'ef-terza@test.kalos',   '{"full_name":"Terza Fatture"}',   'authenticated', 'authenticated'),
  ('1f000000-0000-0000-0000-000000000003', 'ef-socia@test.kalos',   '{"full_name":"Socia Fatture"}',   'authenticated', 'authenticated'),
  ('1f000000-0000-0000-0000-000000000005', 'ef-ope@test.kalos',     '{"full_name":"Operatrice Fatture"}', 'authenticated', 'authenticated');
UPDATE public.profiles SET role = 'operator' WHERE id = '1f000000-0000-0000-0000-000000000005';

UPDATE public.feature_flags SET enabled = true WHERE key IN ('members_only', 'payments');

CREATE TEMP TABLE ef AS
SELECT (SELECT id FROM public.clients WHERE email = 'ef-esterna@test.kalos') AS esterna,
       (SELECT id FROM public.clients WHERE email = 'ef-terza@test.kalos')   AS terza,
       (SELECT id FROM public.clients WHERE email = 'ef-socia@test.kalos')   AS socia,
       EXTRACT(YEAR FROM internal.rome_today())::int AS yr;
GRANT SELECT ON ef TO authenticated;

-- Una socia in regola: ammessa, quota dell'anno versata
INSERT INTO public.association_years (year, fee_cents) SELECT yr, 2500 FROM ef ON CONFLICT (year) DO NOTHING;
INSERT INTO public.members (client_id, member_number, admitted_on, resolution_date)
SELECT socia, 'EF-0001', internal.rome_today() - 30, internal.rome_today() - 30 FROM ef;
INSERT INTO public.member_fees (client_id, year, amount_cents, status, paid_at)
SELECT socia, yr, 2500, 'paid', now() FROM ef;

-- ── Offerta ──────────────────────────────────────────────────────────────────
INSERT INTO public.activities (id, name, discipline, duration_minutes) VALUES
  ('2f000000-0000-0000-0000-000000000001', 'EF Yoga', 'ef_yoga', 60);
-- Un piano senza attività vale per tutte
INSERT INTO public.plans (id, name, price_cents, entries, validity_days, discount_percent) VALUES
  ('4f000000-0000-0000-0000-000000000001', 'EF Carnet', 1500, 10, 90, 0);
INSERT INTO public.lessons (id, activity_id, starts_at, ends_at, capacity) VALUES
  ('5f000000-0000-0000-0000-000000000001', '2f000000-0000-0000-0000-000000000001',
   now() + interval '5 days', now() + interval '5 days 1 hour', 10);
INSERT INTO public.events (id, name, starts_at, ends_at, price_cents, capacity) VALUES
  ('6f000000-0000-0000-0000-000000000001', 'EF Laboratorio', now() + interval '7 days', now() + interval '7 days 2 hours', 1830, NULL);

-- ═════════════════════════════════════════════════════════════════════════════
-- 1. La deroga: motivo e dati della fattura obbligatori, solo staff
-- ═════════════════════════════════════════════════════════════════════════════

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT is(public.staff_set_external_participant((SELECT esterna FROM ef), 'Non vuole iscriversi',
    'Esterna Fatture', 'RSSMRA80A01H501U', 'Via Roma 1', '34077', 'Ronchi dei Legionari', 'GO')->>'reason',
  'NOT_STAFF', 'la deroga non se la dà la persona dall''app');
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000005","role":"authenticated"}';

SELECT is(public.staff_set_external_participant((SELECT esterna FROM ef), '   ',
    'Esterna Fatture', 'RSSMRA80A01H501U', 'Via Roma 1', '34077', 'Ronchi dei Legionari', 'GO')->>'reason',
  'REASON_REQUIRED', 'senza il motivo la deroga non si dà');
SELECT is(public.staff_set_external_participant((SELECT esterna FROM ef), 'Non vuole iscriversi',
    'Esterna Fatture', 'RSSMRA80A01H501U', '', '34077', 'Ronchi dei Legionari', 'GO')->>'reason',
  'BILLING_REQUIRED', 'servono tutti i dati della fattura (qui manca la via)');
SELECT is(public.staff_set_external_participant((SELECT esterna FROM ef), 'Non vuole iscriversi',
    'Esterna Fatture', 'RSSMRA80', 'Via Roma 1', '34077', 'Ronchi dei Legionari', 'GO')->>'reason',
  'INVALID_FISCAL_CODE', 'un codice fiscale incompleto no');
SELECT is(public.staff_set_external_participant((SELECT esterna FROM ef), 'Non vuole iscriversi',
    'Esterna Fatture', 'RSSMRA80A01H501U', 'Via Roma 1', '3407', 'Ronchi dei Legionari', 'GO')->>'reason',
  'INVALID_ZIP', 'il CAP ha 5 cifre');
SELECT is(public.staff_set_external_participant((SELECT esterna FROM ef), 'Non vuole iscriversi',
    'Esterna Fatture', 'RSSMRA80A01H501U', 'Via Roma 1', '34077', 'Ronchi dei Legionari', 'Gorizia')->>'reason',
  'INVALID_PROVINCE', 'la provincia è la sigla di 2 lettere');
SELECT is(public.staff_set_external_participant((SELECT socia FROM ef), 'Prova',
    'Socia Fatture', 'RSSMRA80A01H501U', 'Via Roma 1', '34077', 'Ronchi dei Legionari', 'GO')->>'reason',
  'ALREADY_MEMBER', 'chi è già sociə in regola non ha bisogno della deroga');

-- ═════════════════════════════════════════════════════════════════════════════
-- 2. Senza deroga lo staff è bloccato; con la deroga passa
-- ═════════════════════════════════════════════════════════════════════════════

SELECT is(public.staff_book_lesson('5f000000-0000-0000-0000-000000000001', (SELECT esterna FROM ef))->>'reason',
  'NOT_A_MEMBER', 'senza deroga lo staff non prenota una lezione a chi non è sociə');
SELECT is(public.staff_book_event('6f000000-0000-0000-0000-000000000001', (SELECT esterna FROM ef))->>'reason',
  'NOT_A_MEMBER', '…né un evento a pagamento');
SELECT is(public.staff_register_payment(jsonb_build_object(
    'client_id', (SELECT esterna FROM ef), 'kind', 'subscription', 'amount_cents', 1830, 'method', 'cash'))->>'reason',
  'NOT_A_MEMBER', '…né incassa un abbonamento');
SELECT throws_ok(
  $$ INSERT INTO public.subscriptions (id, plan_id, client_id, status, started_at, expires_at)
     SELECT '7f000000-0000-0000-0000-000000000001', '4f000000-0000-0000-0000-000000000001', esterna, 'active',
            CURRENT_DATE, CURRENT_DATE + 90 FROM ef $$,
  'P0001', 'NOT_A_MEMBER', '…né crea un abbonamento dal gestionale');

SELECT is(public.staff_set_external_participant((SELECT esterna FROM ef), 'Non vuole iscriversi',
    '  Esterna   Fatture ', 'rssmra80a01h501u', 'Via Roma 1', '34077', 'Ronchi dei Legionari', 'go',
    'Esterna@Example.test')->>'reason',
  'SAVED', 'con motivo e dati completi la deroga si dà');
RESET ROLE;

SELECT is(
  (SELECT concat_ws('|', billing_name, billing_fiscal_code, billing_province, billing_email, starts_on = internal.rome_today(),
                    ends_on IS NULL, revoked_at IS NULL)
     FROM public.external_participants WHERE client_id = (SELECT esterna FROM ef)),
  'Esterna Fatture|RSSMRA80A01H501U|GO|esterna@example.test|t|t|t',
  'i dati si salvano normalizzati: spazi, maiuscole, email in minuscolo');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000005","role":"authenticated"}';

SELECT is(
  public.staff_get_member_statuses(ARRAY[(SELECT esterna FROM ef), (SELECT socia FROM ef)])
    #>> ARRAY['externals', (SELECT esterna FROM ef)::text, 'reason'],
  'Non vuole iscriversi', 'il gestionale legge la deroga attiva, con il motivo');
SELECT is(
  public.staff_get_member_statuses(ARRAY[(SELECT esterna FROM ef), (SELECT socia FROM ef)])
    #>> ARRAY['statuses', (SELECT esterna FROM ef)::text],
  'no_application', 'lo stato dei soci resta com''era');
SELECT ok(
  NOT (public.staff_get_member_statuses(ARRAY[(SELECT esterna FROM ef), (SELECT socia FROM ef)])->'externals'
       ? (SELECT socia FROM ef)::text),
  'fra gli esterni solo chi ha la deroga');

SELECT lives_ok(
  $$ INSERT INTO public.subscriptions (id, plan_id, client_id, status, started_at, expires_at)
     SELECT '7f000000-0000-0000-0000-000000000001', '4f000000-0000-0000-0000-000000000001', esterna, 'active',
            CURRENT_DATE, CURRENT_DATE + 90 FROM ef $$,
  'con la deroga il gestionale crea l''abbonamento');
SELECT is(public.staff_book_lesson('5f000000-0000-0000-0000-000000000001', (SELECT esterna FROM ef),
    '7f000000-0000-0000-0000-000000000001')->>'reason',
  'BOOKED', 'lo staff la prenota alla lezione');
SELECT is(public.staff_book_event('6f000000-0000-0000-0000-000000000001', (SELECT esterna FROM ef))->>'reason',
  'BOOKED', 'e all''evento a pagamento');

-- ═════════════════════════════════════════════════════════════════════════════
-- 3. L'incasso dell'esterna: commerciale, senza ricevuta, con la fattura da emettere
-- ═════════════════════════════════════════════════════════════════════════════

SELECT set_config('ef.pay', public.staff_register_payment(jsonb_build_object(
    'client_id', (SELECT esterna FROM ef), 'kind', 'subscription', 'amount_cents', 1830, 'method', 'cash',
    'subscription_id', '7f000000-0000-0000-0000-000000000001', 'issue_receipt', true))::text, true);

SELECT is(
  (SELECT concat_ws('|', p->>'ok', p->>'commercial', p->>'receipt' IS NULL, p->>'invoice_id' IS NOT NULL)
     FROM (SELECT current_setting('ef.pay')::jsonb AS p) x),
  'true|true|t|t', 'lo staff incassa: entrata commerciale, niente ricevuta, l''id della fattura da emettere');
SELECT is(
  (SELECT count(*)::int FROM public.receipts
    WHERE transaction_id = (current_setting('ef.pay')::jsonb->>'transaction_id')::uuid),
  0, 'nessuna ricevuta associativa');
SELECT is(
  (SELECT concat_ws('|', status, total_cents, vat_percent, taxable_cents, vat_cents, billing_name, billing_fiscal_code,
                    billing_street, billing_zip, billing_city, billing_province, client_id = (SELECT esterna FROM ef))
     FROM public.commercial_invoices
    WHERE id = (current_setting('ef.pay')::jsonb->>'invoice_id')::uuid),
  'to_issue|1830|22.00|1500|330|Esterna Fatture|RSSMRA80A01H501U|Via Roma 1|34077|Ronchi dei Legionari|GO|t',
  'la fattura da emettere: 18,30 € = 15,00 € di imponibile + 3,30 € di IVA, con i dati dell''esterna');
SELECT is(public.issue_receipt((current_setting('ef.pay')::jsonb->>'transaction_id')::uuid)->>'reason',
  'COMMERCIAL_NEEDS_INVOICE', 'la ricevuta associativa non si emette neanche a mano');
SELECT is(public.staff_get_external_pricing()->>'vat_percent', '22.00',
  'il gestionale legge l''IVA da aggiungere al prezzo dei soci');
RESET ROLE;

-- ═════════════════════════════════════════════════════════════════════════════
-- 4. L'app resta chiusa all'esterna
-- ═════════════════════════════════════════════════════════════════════════════

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT is(public.book_lesson('5f000000-0000-0000-0000-000000000001', '7f000000-0000-0000-0000-000000000001')->>'reason',
  'NOT_A_MEMBER', 'dall''app l''esterna non prenota, neanche con l''abbonamento');
SELECT is(public.prepare_my_event_payment(
    (SELECT id FROM public.event_bookings WHERE event_id = '6f000000-0000-0000-0000-000000000001'
        AND client_id = (SELECT esterna FROM ef)))->>'reason',
  'NOT_A_MEMBER', '…né paga l''evento');
SELECT is((SELECT count(*)::int FROM public.external_participants), 0, 'le deroghe non le legge nessun cliente');
SELECT is((SELECT count(*)::int FROM public.commercial_invoices), 0, 'le fatture da emettere neppure');
RESET ROLE;

-- ═════════════════════════════════════════════════════════════════════════════
-- 5. La presenza si segna sempre; la rete di sicurezza sugli incassi
-- ═════════════════════════════════════════════════════════════════════════════

INSERT INTO public.bookings (id, lesson_id, client_id, status)
SELECT '8f000000-0000-0000-0000-000000000001', '5f000000-0000-0000-0000-000000000001', terza, 'booked' FROM ef;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000005","role":"authenticated"}';
SELECT is(public.staff_update_booking_status('8f000000-0000-0000-0000-000000000001', 'attended')->>'ok',
  'true', 'la presenza di chi non è sociə si segna: non è un pagamento');
RESET ROLE;

-- Un incasso di un evento di chi non è sociə, scritto senza passare dalle funzioni dello staff
INSERT INTO public.transactions (id, client_id, kind, amount_cents, method, source, status, occurred_on)
SELECT '9f000000-0000-0000-0000-000000000001', terza, 'event', 2000, 'cash', 'studio', 'paid', CURRENT_DATE FROM ef;
SELECT is(
  (SELECT concat_ws('|', t.is_commercial, i.status, i.billing_name IS NULL, i.taxable_cents, i.vat_cents)
     FROM public.transactions t JOIN public.commercial_invoices i ON i.transaction_id = t.id
    WHERE t.id = '9f000000-0000-0000-0000-000000000001'),
  't|to_issue|t|1639|361',
  'rete di sicurezza: l''incasso di chi non era sociə diventa commerciale, con la sua fattura (dati da completare)');

INSERT INTO public.transactions (id, client_id, kind, amount_cents, method, source, status, occurred_on)
SELECT '9f000000-0000-0000-0000-000000000002', socia, 'subscription', 1500, 'cash', 'studio', 'paid', CURRENT_DATE FROM ef;
SELECT is(
  (SELECT t.is_commercial::text || '|' || (SELECT count(*) FROM public.commercial_invoices i WHERE i.transaction_id = t.id)
     FROM public.transactions t WHERE t.id = '9f000000-0000-0000-0000-000000000002'),
  'false|0', 'quello di una socia resta istituzionale');

-- Un «da saldare» di chi non è sociə: commerciale subito, la fattura arriva col pagamento
INSERT INTO public.transactions (id, client_id, kind, amount_cents, method, source, status, occurred_on)
SELECT '9f000000-0000-0000-0000-000000000003', terza, 'subscription', 1220, 'cash', 'studio', 'pending', CURRENT_DATE FROM ef;
SELECT is(
  (SELECT t.is_commercial::text || '|' || (SELECT count(*) FROM public.commercial_invoices i WHERE i.transaction_id = t.id)
     FROM public.transactions t WHERE t.id = '9f000000-0000-0000-0000-000000000003'),
  'true|0', 'un «da saldare» di chi non è sociə è già commerciale, ma senza fattura finché non è pagato');

-- …e dall'app non si salda: con Stripe nascerebbe la ricevuta associativa invece della fattura
INSERT INTO public.event_bookings (id, event_id, client_id, status)
SELECT 'af000000-0000-0000-0000-000000000001', '6f000000-0000-0000-0000-000000000001', terza, 'booked' FROM ef;
INSERT INTO public.transactions (id, client_id, kind, amount_cents, method, source, status, occurred_on, event_booking_id)
SELECT '9f000000-0000-0000-0000-000000000004', terza, 'event', 1830, 'cash', 'studio', 'pending', CURRENT_DATE,
       'af000000-0000-0000-0000-000000000001' FROM ef;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT is(public.prepare_my_settlement('9f000000-0000-0000-0000-000000000003')->>'reason',
  'COMMERCIAL_STAFF_ONLY', 'un «da saldare» commerciale non si salda dall''app');
SELECT is(public.prepare_my_event_payment('af000000-0000-0000-0000-000000000001')->>'reason',
  'COMMERCIAL_STAFF_ONLY', '…neanche passando dal pagamento dell''evento');
SELECT is(jsonb_array_length(public.get_my_open_payments()->'items'), 0,
  '…e l''app non lo elenca fra le cose da pagare');
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000005","role":"authenticated"}';
SELECT is(public.staff_settle_transaction('9f000000-0000-0000-0000-000000000003', 'cash'::public.payment_method,
    CURRENT_DATE, true) #>> '{receipt,reason}',
  'COMMERCIAL_NEEDS_INVOICE', 'saldandolo lo staff non emette la ricevuta associativa');
SELECT is(
  (SELECT concat_ws('|', status, taxable_cents, vat_cents) FROM public.commercial_invoices
    WHERE transaction_id = '9f000000-0000-0000-0000-000000000003'),
  'to_issue|1000|220', '…e nasce la fattura da emettere');
SELECT is(
  (SELECT voce FROM public.finance_income_lines(CURRENT_DATE - 1, CURRENT_DATE + 1)
    WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
  'E-B3', 'nel rendiconto un incasso commerciale da terzi va in B3, non in A7');
RESET ROLE;

-- Una ricevuta emessa dopo (come fa il webhook di Stripe) finisce nella nota della fattura
SELECT internal.issue_receipt_core('9f000000-0000-0000-0000-000000000003', NULL, NULL);
SELECT ok(
  (SELECT note FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000003')
    LIKE '%ricevuta associativa n.%commercialista%',
  'una ricevuta associativa emessa per un incasso commerciale è segnalata nella fattura');

-- ═════════════════════════════════════════════════════════════════════════════
-- 6. Fatture: dati, emessa, riaperta, annullata
-- ═════════════════════════════════════════════════════════════════════════════

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT is(public.staff_mark_invoice_issued(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
    '1', CURRENT_DATE)->>'reason',
  'NOT_FINANCE', 'unə cliente non segna fatture');
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000005","role":"authenticated"}';
SELECT is(public.staff_mark_invoice_issued(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
    'FPR 1/26', CURRENT_DATE)->>'reason',
  'BILLING_INCOMPLETE', 'senza i dati di chi la riceve la fattura non risulta emessa');
SELECT is(public.staff_update_invoice_billing(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
    'Terza Fatture', '01292700315', 'Via Verdi 2', '34074', 'Monfalcone', 'go')->>'reason',
  'SAVED', 'le Finanze completano i dati (anche con una partita IVA)');
SELECT is(public.staff_mark_invoice_issued(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
    '  ', CURRENT_DATE)->>'reason',
  'NUMBER_REQUIRED', 'serve il numero della fattura');
SELECT is(public.staff_mark_invoice_issued(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
    'FPR 1/26', CURRENT_DATE, 'Fatta con Aruba')->>'reason',
  'ISSUED', 'la fattura è emessa');
SELECT is(
  (SELECT concat_ws('|', status, invoice_number, invoice_date = CURRENT_DATE, issued_by IS NOT NULL, note)
     FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
  'issued|FPR 1/26|t|t|Fatta con Aruba', 'con numero, data, chi l''ha segnata e la nota');
SELECT is(public.staff_update_invoice_billing(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
    'Altro Nome', '01292700315', 'Via Verdi 2', '34074', 'Monfalcone', 'GO')->>'reason',
  'ALREADY_ISSUED', 'i dati di una fattura emessa non si cambiano');
SELECT is(public.staff_mark_invoice_issued((current_setting('ef.pay')::jsonb->>'invoice_id')::uuid,
    'fpr 1/26', CURRENT_DATE)->>'reason',
  'NUMBER_ALREADY_USED', 'lo stesso numero non si usa due volte nello stesso anno');
SELECT is(public.staff_reopen_invoice(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'))->>'reason',
  'REOPENED', 'una fattura segnata per errore si riapre');
SELECT is(
  (SELECT concat_ws('|', status, invoice_number IS NULL, invoice_date IS NULL)
     FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
  'to_issue|t|t', '…e torna da emettere, senza numero né data');
SELECT is(public.staff_cancel_invoice(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'), '')->>'reason',
  'REASON_REQUIRED', 'per annullarla serve il motivo');
SELECT is(public.staff_cancel_invoice(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000001'),
    'Incasso registrato due volte')->>'reason',
  'CANCELED', 'con il motivo si annulla');
RESET ROLE;

-- L'incasso dell'esterna annullato nel registro: la fattura non ancora emessa si annulla da sola
UPDATE public.transactions SET status = 'void'
 WHERE id = (current_setting('ef.pay')::jsonb->>'transaction_id')::uuid;
SELECT is(
  (SELECT status || '|' || cancel_reason FROM public.commercial_invoices
    WHERE id = (current_setting('ef.pay')::jsonb->>'invoice_id')::uuid),
  'canceled|Incasso annullato nel registro', 'un incasso annullato porta via la sua fattura da emettere');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000005","role":"authenticated"}';
SELECT is(public.staff_reopen_invoice((current_setting('ef.pay')::jsonb->>'invoice_id')::uuid)->>'reason',
  'TRANSACTION_VOID', 'e non si riapre');

-- ═════════════════════════════════════════════════════════════════════════════
-- 7. La revoca
-- ═════════════════════════════════════════════════════════════════════════════

SELECT is(public.staff_revoke_external_participant((SELECT esterna FROM ef))->>'reason',
  'REVOKED', 'lo staff toglie la deroga');
SELECT is(public.staff_book_lesson('5f000000-0000-0000-0000-000000000001', (SELECT esterna FROM ef),
    '7f000000-0000-0000-0000-000000000001')->>'reason',
  'NOT_A_MEMBER', 'senza deroga è di nuovo bloccata');
SELECT is(
  public.staff_get_member_statuses(ARRAY[(SELECT esterna FROM ef)])->'externals',
  '{}'::jsonb, 'e non è più fra gli esterni');
RESET ROLE;

-- ═════════════════════════════════════════════════════════════════════════════
-- 8. Dopo la revisione: segno fisso, rimborsi, webhook, nota, «Fino al»
-- ═════════════════════════════════════════════════════════════════════════════

-- Il segno commerciale non si toglie neanche scrivendo la riga
UPDATE public.transactions SET is_commercial = false WHERE id = '9f000000-0000-0000-0000-000000000001';
SELECT is((SELECT is_commercial FROM public.transactions WHERE id = '9f000000-0000-0000-0000-000000000001'),
  true, 'un''entrata commerciale resta tale anche con una modifica diretta');

-- I rimborsi: la fattura da emettere segue il netto
INSERT INTO public.transactions (id, client_id, kind, amount_cents, method, source, status, occurred_on)
SELECT '9f000000-0000-0000-0000-000000000005', terza, 'event', 2440, 'cash', 'studio', 'paid', CURRENT_DATE FROM ef;
SELECT is(
  (SELECT concat_ws('|', status, total_cents, taxable_cents, vat_cents) FROM public.commercial_invoices
    WHERE transaction_id = '9f000000-0000-0000-0000-000000000005'),
  'to_issue|2440|2000|440', 'la fattura nasce sull''incasso intero');

SELECT internal.refund_transaction_core('9f000000-0000-0000-0000-000000000005', 1220, 'Prova', NULL, CURRENT_DATE);
SELECT is(
  (SELECT concat_ws('|', status, total_cents, taxable_cents, vat_cents) FROM public.commercial_invoices
    WHERE transaction_id = '9f000000-0000-0000-0000-000000000005'),
  'to_issue|1220|1000|220', 'un rimborso parziale porta la fattura sul netto');

SELECT internal.refund_transaction_core('9f000000-0000-0000-0000-000000000005', 700, 'Prova', NULL, CURRENT_DATE);
SELECT is(
  (SELECT concat_ws('|', status, total_cents, taxable_cents, vat_cents) FROM public.commercial_invoices
    WHERE transaction_id = '9f000000-0000-0000-0000-000000000005'),
  'to_issue|520|426|94', '…anche il secondo, che non cambia lo stato dell''incasso');

SELECT internal.refund_transaction_core('9f000000-0000-0000-0000-000000000005', 520, 'Prova', NULL, CURRENT_DATE);
SELECT is(
  (SELECT concat_ws('|', status, cancel_reason) FROM public.commercial_invoices
    WHERE transaction_id = '9f000000-0000-0000-0000-000000000005'),
  'canceled|Incasso rimborsato', 'rimborsato tutto, la fattura da emettere si annulla');

UPDATE public.transactions SET status = 'void'
 WHERE refund_of_id = '9f000000-0000-0000-0000-000000000005' AND amount_cents = -520;
SELECT is(
  (SELECT concat_ws('|', status, total_cents) FROM public.commercial_invoices
    WHERE transaction_id = '9f000000-0000-0000-0000-000000000005'),
  'to_issue|520', 'un rimborso annullato la rimette da emettere');

-- Il webhook di Stripe non emette la ricevuta associativa su un'entrata commerciale
SELECT internal.stripe_issue_receipt('9f000000-0000-0000-0000-000000000005', NULL, NULL);
SELECT is((SELECT count(*)::int FROM public.receipts WHERE transaction_id = '9f000000-0000-0000-0000-000000000005'),
  0, 'il webhook non emette la ricevuta associativa per un''entrata commerciale');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1f000000-0000-0000-0000-000000000005","role":"authenticated"}';

-- La nota scritta all'emissione sostituisce quella precompilata (non si ripete)
SELECT is(public.staff_update_invoice_billing(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000003'),
    'Terza Fatture', '01292700315', 'Via Verdi 2', '34074', 'Monfalcone', 'GO')->>'reason',
  'SAVED', 'dati completati');
SELECT is(public.staff_mark_invoice_issued(
    (SELECT id FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000003'),
    'FPR 2/26', CURRENT_DATE, 'Nota rivista')->>'reason',
  'ISSUED', 'emessa con la nota rivista');
SELECT is((SELECT note FROM public.commercial_invoices WHERE transaction_id = '9f000000-0000-0000-0000-000000000003'),
  'Nota rivista', 'la nota è quella scritta all''emissione, senza ripetere la precedente');

-- «Fino al»: la deroga deve valere anche il giorno della lezione o dell'evento
SELECT is(public.staff_set_external_participant((SELECT terza FROM ef), 'Solo per questa settimana',
    'Terza Fatture', '01292700315', 'Via Verdi 2', '34074', 'Monfalcone', 'GO', NULL,
    internal.rome_today() + 2)->>'reason',
  'SAVED', 'una deroga fino a dopodomani');
SELECT is(public.staff_book_lesson('5f000000-0000-0000-0000-000000000001', (SELECT terza FROM ef))->>'reason',
  'NOT_A_MEMBER', 'non lascia prenotare una lezione dopo la sua fine');
SELECT is(public.staff_book_event('6f000000-0000-0000-0000-000000000001', (SELECT terza FROM ef))->>'reason',
  'NOT_A_MEMBER', '…né un evento a pagamento');
RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
