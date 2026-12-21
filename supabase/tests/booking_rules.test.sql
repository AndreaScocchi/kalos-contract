-- Regole di prenotazione: abbonamento obbligatorio, capienza, scadenza, ingressi residui e regola
-- "solo soci".
-- Sono le regole che, se si rompono, fanno entrare qualcunə a una lezione piena o tengono fuori
-- unə sociə in regola. Si lancia con `npm run test:db`.

BEGIN;
SELECT plan(14);

-- ── Dati di prova ────────────────────────────────────────────────────────────
-- Il trigger su auth.users crea profilo e scheda cliente.
INSERT INTO auth.users (id, email, raw_user_meta_data, aud, role) VALUES
  ('10000000-0000-0000-0000-000000000001', 'cliente1@test.kalos', '{"full_name":"Cliente Uno"}', 'authenticated', 'authenticated'),
  ('10000000-0000-0000-0000-000000000002', 'cliente2@test.kalos', '{"full_name":"Cliente Due"}', 'authenticated', 'authenticated'),
  ('10000000-0000-0000-0000-000000000003', 'operatrice@test.kalos', '{"full_name":"Operatrice"}', 'authenticated', 'authenticated');
UPDATE public.profiles SET role = 'operator' WHERE id = '10000000-0000-0000-0000-000000000003';

INSERT INTO public.activities (id, name, discipline, duration_minutes)
VALUES ('20000000-0000-0000-0000-000000000001', 'Test Yoga', 'test_yoga', 60);

INSERT INTO public.lessons (id, activity_id, starts_at, ends_at, capacity, booking_deadline_minutes) VALUES
  ('30000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001',
   now() + interval '3 days', now() + interval '3 days 1 hour', 1, 30),
  -- lezione che comincia fra 10 minuti: la scadenza di 30 minuti è già passata
  ('30000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001',
   now() + interval '10 minutes', now() + interval '70 minutes', 10, 30);

INSERT INTO public.plans (id, name, price_cents, entries, validity_days)
VALUES ('40000000-0000-0000-0000-000000000001', 'Test 1 ingresso', 1000, 1, 30);
INSERT INTO public.plan_activities (plan_id, activity_id)
VALUES ('40000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001');

-- Un carnet da 10 ingressi per ciascunə: dalla sessione 8 senza abbonamento non si prenota.
INSERT INTO public.plans (id, name, price_cents, entries, validity_days)
VALUES ('40000000-0000-0000-0000-000000000002', 'Test 10 ingressi', 8000, 10, 90);
INSERT INTO public.plan_activities (plan_id, activity_id)
VALUES ('40000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001');
INSERT INTO public.subscriptions (id, client_id, plan_id, started_at, expires_at)
SELECT '50000000-0000-0000-0000-000000000002', c.id, '40000000-0000-0000-0000-000000000002',
       CURRENT_DATE, CURRENT_DATE + 90
  FROM public.clients c WHERE c.email = 'cliente1@test.kalos';
INSERT INTO public.subscriptions (id, client_id, plan_id, started_at, expires_at)
SELECT '50000000-0000-0000-0000-000000000003', c.id, '40000000-0000-0000-0000-000000000002',
       CURRENT_DATE, CURRENT_DATE + 90
  FROM public.clients c WHERE c.email = 'cliente2@test.kalos';

-- ── Capienza e scadenza (interruttore "solo soci" spento) ────────────────────
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"10000000-0000-0000-0000-000000000001","role":"authenticated"}';

SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000001', NULL))->>'reason', 'SUBSCRIPTION_REQUIRED',
  'senza abbonamento unə cliente non prenota'
);

SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000002'))->>'reason', 'BOOKED',
  'con interruttore spento e un abbonamento valido si prenota come prima'
);

SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000002'))->>'reason', 'ALREADY_BOOKED',
  'non ci si prenota due volte alla stessa lezione'
);

SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000002', '50000000-0000-0000-0000-000000000002'))->>'reason', 'BOOKING_DEADLINE_PASSED',
  'oltre la scadenza non si prenota più'
);
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"10000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000003'))->>'reason', 'FULL',
  'a capienza esaurita la prenotazione viene rifiutata'
);
RESET ROLE;

-- ── Ingressi residui ─────────────────────────────────────────────────────────
INSERT INTO public.subscriptions (id, client_id, plan_id, started_at, expires_at)
SELECT '50000000-0000-0000-0000-000000000001', c.id, '40000000-0000-0000-0000-000000000001',
       CURRENT_DATE, CURRENT_DATE + 30
  FROM public.clients c WHERE c.email = 'cliente2@test.kalos';

INSERT INTO public.lessons (id, activity_id, starts_at, ends_at, capacity) VALUES
  ('30000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000001',
   now() + interval '4 days', now() + interval '4 days 1 hour', 10),
  ('30000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000001',
   now() + interval '5 days', now() + interval '5 days 1 hour', 10);

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"10000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000003', '50000000-0000-0000-0000-000000000001'))->>'reason',
  'BOOKED', 'l''unico ingresso dell''abbonamento si usa'
);
-- Consumato l'ultimo ingresso, un trigger porta l'abbonamento a "completato": il rifiuto arriva
-- quindi come abbonamento non più attivo, non come ingressi finiti. La garanzia che conta è che non
-- si prenoti oltre gli ingressi pagati, e vale in entrambi i casi.
SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000004', '50000000-0000-0000-0000-000000000001'))->>'ok',
  'false', 'finiti gli ingressi non si prenota più con quell''abbonamento'
);
RESET ROLE;

-- ── Regola "solo soci" ───────────────────────────────────────────────────────
UPDATE public.feature_flags SET enabled = true WHERE key = 'members_only';
UPDATE public.association_years SET fee_cents = 2500 WHERE year = EXTRACT(YEAR FROM CURRENT_DATE)::integer;

INSERT INTO public.lessons (id, activity_id, starts_at, ends_at, capacity)
VALUES ('30000000-0000-0000-0000-000000000005', '20000000-0000-0000-0000-000000000001',
        now() + interval '6 days', now() + interval '6 days 1 hour', 10);

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"10000000-0000-0000-0000-000000000001","role":"authenticated"}';

SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000005', NULL))->>'reason', 'NOT_A_MEMBER',
  'con la regola accesa, chi non ha fatto domanda non prenota'
);

SELECT is(
  (public.submit_member_application(jsonb_build_object(
    'first_name', 'Cliente', 'last_name', 'Uno', 'birth_date', '1990-01-01', 'fiscal_code', 'NOUCNT90A01F356P',
    'birth_place', 'Monfalcone', 'birth_province', 'GO', 'address_street', 'Via Roma 1',
    'address_zip', '34074', 'address_city', 'Monfalcone', 'address_province', 'GO',
    'email', 'uno@test.kalos', 'phone', '3330000000',
    'accepted_statute', 'true', 'accepted_privacy', 'true')))->>'reason',
  'SUBMITTED', 'la domanda di ammissione si invia'
);

-- Percorso dell'associazione (08/12/2026): domanda → ammissione → quota → attività
SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000005', '50000000-0000-0000-0000-000000000002'))->>'reason',
  'PENDING_ADMISSION', 'domanda inviata ma non ancora deliberata: non si prenota'
);
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"10000000-0000-0000-0000-000000000003","role":"authenticated"}';
SELECT is(
  (public.staff_decide_member_applications(
     ARRAY(SELECT id FROM public.member_applications WHERE status = 'pending'),
     true, CURRENT_DATE))->>'reason',
  'APPROVED', 'il Consiglio Direttivo delibera l''ammissione'
);
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"10000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000005', '50000000-0000-0000-0000-000000000002'))->>'reason',
  'MEMBERSHIP_FEE_DUE', 'ammessə ma senza la quota dell''anno: ancora no'
);
RESET ROLE;

UPDATE public.member_fees SET status = 'paid', paid_at = now()
 WHERE client_id = (SELECT id FROM public.clients WHERE email = 'cliente1@test.kalos');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"10000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT is(
  (public.book_lesson('30000000-0000-0000-0000-000000000005', '50000000-0000-0000-0000-000000000002'))->>'reason', 'BOOKED',
  'ammessə e con la quota versata: si prenota'
);
RESET ROLE;

SELECT is(
  (SELECT status::text FROM public.subscriptions WHERE id = '50000000-0000-0000-0000-000000000001'),
  'completed', 'l''abbonamento con zero ingressi residui risulta completato'
);

SELECT * FROM finish();
ROLLBACK;
