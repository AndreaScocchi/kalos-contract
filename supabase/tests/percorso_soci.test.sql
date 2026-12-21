-- Percorso dell'associazione (08/12/2026): domanda → ammissione → quota → attività.
-- Prima della delibera nessun pagamento; abbonamenti ed eventi a pagamento solo da sociə ammessə con
-- la quota dell'anno versata, anche dallo staff. Restano aperti a tuttə la prova gratuita e gli
-- eventi gratuiti. All'ammissione (o al rifiuto) parte la conferma alla persona.

BEGIN;
SELECT plan(26);

-- ── Persone ──────────────────────────────────────────────────────────────────
INSERT INTO auth.users (id, email, raw_user_meta_data, aud, role) VALUES
  ('1e000000-0000-0000-0000-000000000001', 'ps-nuova@test.kalos',   '{"full_name":"Nuova Percorso"}',   'authenticated', 'authenticated'),
  ('1e000000-0000-0000-0000-000000000002', 'ps-domanda@test.kalos', '{"full_name":"Domanda Percorso"}', 'authenticated', 'authenticated'),
  ('1e000000-0000-0000-0000-000000000003', 'ps-socia@test.kalos',   '{"full_name":"Socia Percorso"}',   'authenticated', 'authenticated'),
  ('1e000000-0000-0000-0000-000000000004', 'ps-morosa@test.kalos',  '{"full_name":"Morosa Percorso"}',  'authenticated', 'authenticated'),
  ('1e000000-0000-0000-0000-000000000005', 'ps-ope@test.kalos',     '{"full_name":"Operatrice Percorso"}', 'authenticated', 'authenticated');
UPDATE public.profiles SET role = 'operator' WHERE id = '1e000000-0000-0000-0000-000000000005';

UPDATE public.feature_flags SET enabled = true WHERE key IN ('members_only', 'trial_for_non_members', 'payments');
INSERT INTO public.feature_flags (key, enabled) VALUES ('stripe_test_ledger', true)
ON CONFLICT (key) DO UPDATE SET enabled = true;

CREATE TEMP TABLE ps AS
SELECT (SELECT id FROM public.clients WHERE email = 'ps-nuova@test.kalos')   AS nuova,
       (SELECT id FROM public.clients WHERE email = 'ps-domanda@test.kalos') AS domanda,
       (SELECT id FROM public.clients WHERE email = 'ps-socia@test.kalos')   AS socia,
       (SELECT id FROM public.clients WHERE email = 'ps-morosa@test.kalos')  AS morosa,
       EXTRACT(YEAR FROM internal.rome_today())::int AS yr;
GRANT SELECT ON ps TO authenticated;

UPDATE public.association_years SET fee_cents = 2500, is_open = true WHERE year = (SELECT yr FROM ps);

-- Due sociə ammessə: una con la quota dell'anno versata, una no
INSERT INTO public.members (client_id, member_number, admitted_on, resolution_date)
SELECT socia,  'PS-0001', internal.rome_today() - 30, internal.rome_today() - 30 FROM ps
UNION ALL
SELECT morosa, 'PS-0002', internal.rome_today() - 30, internal.rome_today() - 30 FROM ps;
INSERT INTO public.member_fees (client_id, year, amount_cents, status, paid_at)
SELECT socia, yr, 2500, 'paid', now() FROM ps;

-- ── Offerta ──────────────────────────────────────────────────────────────────
INSERT INTO public.activities (id, name, discipline, duration_minutes, trial_enabled) VALUES
  ('2e000000-0000-0000-0000-000000000001', 'PS Yoga', 'ps_yoga', 60, true);
INSERT INTO public.plans (id, name, price_cents, entries, validity_days, discount_percent, sold_in_app) VALUES
  ('4e000000-0000-0000-0000-000000000001', 'PS Carnet', 8000, 10, 90, 0, true);
INSERT INTO public.lessons (id, activity_id, starts_at, ends_at, capacity) VALUES
  ('5e000000-0000-0000-0000-000000000001', '2e000000-0000-0000-0000-000000000001',
   now() + interval '5 days', now() + interval '5 days 1 hour', 10);
INSERT INTO public.events (id, name, starts_at, ends_at, price_cents, capacity) VALUES
  ('6e000000-0000-0000-0000-000000000001', 'PS Laboratorio', now() + interval '7 days', now() + interval '7 days 2 hours', 1500, NULL),
  ('6e000000-0000-0000-0000-000000000002', 'PS Chiacchiere', now() + interval '8 days', now() + interval '8 days 2 hours', 0, NULL);

-- ═════════════════════════════════════════════════════════════════════════════
-- 1. Chi non è sociə: eventi gratuiti e prova sì, il resto no
-- ═════════════════════════════════════════════════════════════════════════════

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000001","role":"authenticated"}';

SELECT is(public.book_event('6e000000-0000-0000-0000-000000000002')->>'reason', 'BOOKED',
  'un evento gratuito è aperto anche a chi non è sociə');
SELECT is(public.book_event('6e000000-0000-0000-0000-000000000001')->>'reason', 'NOT_A_MEMBER',
  'un evento a pagamento no');
SELECT is(public.prepare_my_plan_purchase('4e000000-0000-0000-0000-000000000001')->>'reason', 'NOT_A_MEMBER',
  'un abbonamento no');
SELECT is(public.book_trial_lesson('5e000000-0000-0000-0000-000000000001')->>'reason', 'BOOKED',
  'la prova gratuita sì');
SELECT is(public.prepare_my_fee_payment((SELECT yr FROM ps))->>'reason', 'NO_APPLICATION',
  'la quota senza domanda no');
RESET ROLE;

-- Un'iscrizione a un evento a pagamento fatta prima della regola non si paga lo stesso
INSERT INTO public.event_bookings (event_id, client_id, status)
SELECT '6e000000-0000-0000-0000-000000000001', nuova, 'booked' FROM ps;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT is(public.prepare_my_event_payment(
    (SELECT id FROM public.event_bookings WHERE event_id = '6e000000-0000-0000-0000-000000000001'
        AND client_id = (SELECT nuova FROM ps)))->>'reason',
  'NOT_A_MEMBER', 'un evento a pagamento prenotato prima della regola non si paga da non sociə');
RESET ROLE;

-- ═════════════════════════════════════════════════════════════════════════════
-- 2. Lo staff: stesso blocco, nessuna eccezione; la presenza alla prova si segna
-- ═════════════════════════════════════════════════════════════════════════════

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000005","role":"authenticated"}';

SELECT is(public.staff_update_booking_status(
    (SELECT id FROM public.bookings WHERE lesson_id = '5e000000-0000-0000-0000-000000000001'
        AND client_id = (SELECT nuova FROM ps) AND is_trial), 'attended')->>'ok',
  'true', 'la presenza alla prova si segna anche per chi non è sociə');
SELECT is(public.staff_book_event('6e000000-0000-0000-0000-000000000001', (SELECT morosa FROM ps))->>'reason',
  'MEMBERSHIP_FEE_DUE', 'lo staff non iscrive a un evento a pagamento chi non ha versato la quota');
SELECT is(public.staff_book_event('6e000000-0000-0000-0000-000000000002', (SELECT morosa FROM ps))->>'reason',
  'BOOKED', 'a un evento gratuito sì');
SELECT is(public.staff_book_lesson('5e000000-0000-0000-0000-000000000001', (SELECT nuova FROM ps))->>'reason',
  'NOT_A_MEMBER', 'lo staff non prenota una lezione a chi non è sociə');
SELECT is(public.staff_register_payment(jsonb_build_object(
    'client_id', (SELECT nuova FROM ps), 'kind', 'subscription', 'amount_cents', 8000,
    'method', 'cash', 'status', 'pending'))->>'reason',
  'NOT_A_MEMBER', 'lo staff non incassa un abbonamento da chi non è sociə, neanche «da saldare»');
SELECT is(public.staff_register_payment(jsonb_build_object(
    'client_id', (SELECT morosa FROM ps), 'kind', 'event', 'amount_cents', 1500, 'method', 'cash'))->>'reason',
  'MEMBERSHIP_FEE_DUE', '…né un evento da chi non ha versato la quota');
SELECT throws_ok(
  $$ INSERT INTO public.subscriptions (plan_id, client_id, status, started_at, expires_at)
     SELECT '4e000000-0000-0000-0000-000000000001', nuova, 'active', CURRENT_DATE, CURRENT_DATE + 90 FROM ps $$,
  'P0001', 'NOT_A_MEMBER',
  'il gestionale non crea un abbonamento a chi non è sociə');
SELECT lives_ok(
  $$ INSERT INTO public.subscriptions (plan_id, client_id, status, started_at, expires_at)
     SELECT '4e000000-0000-0000-0000-000000000001', socia, 'active', CURRENT_DATE, CURRENT_DATE + 90 FROM ps $$,
  'a una socia in regola sì');
RESET ROLE;

-- ═════════════════════════════════════════════════════════════════════════════
-- 3. Domanda → ammissione → quota → attività
-- ═════════════════════════════════════════════════════════════════════════════

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT is(public.submit_member_application(jsonb_build_object(
    'first_name', 'Domanda', 'last_name', 'Percorso', 'birth_date', '1990-01-01', 'fiscal_code', 'PRCDND90A01F356B',
    'birth_place', 'Monfalcone', 'birth_province', 'GO', 'address_street', 'Via Roma 1',
    'address_zip', '34074', 'address_city', 'Monfalcone', 'address_province', 'GO',
    'email', 'ps-domanda@test.kalos', 'phone', '3330000000',
    'accepted_statute', true, 'accepted_privacy', true))->>'reason',
  'SUBMITTED', 'la domanda si invia');
SELECT is(public.prepare_my_fee_payment((SELECT yr FROM ps))->>'reason', 'PENDING_ADMISSION',
  'con la domanda in attesa la quota non si paga');
SELECT is(public.book_event('6e000000-0000-0000-0000-000000000001')->>'reason', 'PENDING_ADMISSION',
  'né un evento a pagamento');
SELECT is(public.get_my_membership_status()->>'member_gate', 'pending_admission',
  'l''app legge dal database che la domanda aspetta la delibera');
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000005","role":"authenticated"}';
SELECT is(public.staff_decide_member_applications(
    ARRAY(SELECT id FROM public.member_applications WHERE client_id = (SELECT domanda FROM ps)),
    true, CURRENT_DATE)->>'reason',
  'APPROVED', 'il Consiglio Direttivo ammette');
RESET ROLE;

SELECT is(
  (SELECT count(*)::int FROM public.notification_queue
    WHERE client_id = (SELECT domanda FROM ps) AND category = 'member_application_decided'
      AND body LIKE '%versare la quota associativa%'),
  1, 'all''ammissione parte la conferma, con l''invito a versare la quota');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT is((public.prepare_my_fee_payment((SELECT yr FROM ps))->>'amount_cents')::int, 2500,
  'ammessa: ora la quota si paga');
SELECT is(public.prepare_my_plan_purchase('4e000000-0000-0000-0000-000000000001')->>'reason', 'MEMBERSHIP_FEE_DUE',
  'ma un abbonamento solo dopo la quota');
RESET ROLE;

UPDATE public.member_fees SET status = 'paid', paid_at = now()
 WHERE client_id = (SELECT domanda FROM ps) AND year = (SELECT yr FROM ps);

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT is(public.prepare_my_plan_purchase('4e000000-0000-0000-0000-000000000001')->>'ok', 'true',
  'quota versata: l''abbonamento si compra');
RESET ROLE;

-- ═════════════════════════════════════════════════════════════════════════════
-- 4. Il rifiuto motivato arriva alla persona
-- ═════════════════════════════════════════════════════════════════════════════

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT is(public.submit_member_application(jsonb_build_object(
    'first_name', 'Nuova', 'last_name', 'Percorso', 'birth_date', '1991-01-01', 'fiscal_code', 'PRCNVU91A41F356X',
    'birth_place', 'Monfalcone', 'birth_province', 'GO', 'address_street', 'Via Roma 1',
    'address_zip', '34074', 'address_city', 'Monfalcone', 'address_province', 'GO',
    'email', 'ps-nuova@test.kalos', 'phone', '3330000000',
    'accepted_statute', true, 'accepted_privacy', true))->>'reason',
  'SUBMITTED', 'anche chi ha fatto la prova presenta la domanda');
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"1e000000-0000-0000-0000-000000000005","role":"authenticated"}';
SELECT is(public.staff_decide_member_applications(
    ARRAY(SELECT id FROM public.member_applications WHERE client_id = (SELECT nuova FROM ps)),
    false, CURRENT_DATE, NULL, 'Dati incompleti')->>'reason',
  'REJECTED', 'il Consiglio Direttivo respinge, con il motivo');
RESET ROLE;

SELECT is(
  (SELECT count(*)::int FROM public.notification_queue
    WHERE client_id = (SELECT nuova FROM ps) AND category = 'member_application_decided'
      AND body LIKE '%Motivo: Dati incompleti%'),
  1, 'il rifiuto parte con il motivo, come vuole lo statuto');

SELECT * FROM finish();
ROLLBACK;
