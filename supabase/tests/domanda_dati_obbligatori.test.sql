-- Domanda di ammissione: dati obbligatori (21/12/2026). Senza i dati del libro soci la domanda non si
-- registra, né online né dallo staff; il codice fiscale deve essere giusto e può mancare solo a chi
-- abita all'estero.

BEGIN;
SELECT plan(24);

INSERT INTO auth.users (id, email, raw_user_meta_data, aud, role) VALUES
  ('21000000-0000-0000-0000-000000000001', 'dd-giulia@test.kalos', '{"full_name":"Giulia Prova"}', 'authenticated', 'authenticated'),
  ('21000000-0000-0000-0000-000000000002', 'dd-ope@test.kalos',    '{"full_name":"Operatrice Dati"}', 'authenticated', 'authenticated');
UPDATE public.profiles SET role = 'operator' WHERE id = '21000000-0000-0000-0000-000000000002';

CREATE TEMP TABLE dd AS SELECT
  EXTRACT(YEAR FROM internal.rome_today())::int AS yr,
  jsonb_build_object(
    'first_name', 'Giulia', 'last_name', 'Prova', 'birth_date', '1990-04-02', 'fiscal_code', 'prvglu90d42f356z',
    'birth_place', 'Monfalcone', 'birth_province', 'GO', 'address_street', 'Via Roma 1', 'address_zip', '34074',
    'address_city', 'Monfalcone', 'address_province', 'GO', 'email', 'dd-giulia@test.kalos', 'phone', '3330000000',
    'accepted_statute', true, 'accepted_privacy', true) AS ok,
  jsonb_build_object(
    'guardian_full_name', 'Mamma Prova', 'guardian_fiscal_code', 'PRVMMM80A41F356Y', 'guardian_relationship', 'madre',
    'guardian_email', 'mamma@test.kalos', 'guardian_phone', '3331112222', 'guardian_consent', true) AS genitore;
GRANT SELECT ON dd TO authenticated;
UPDATE public.association_years SET is_open = true WHERE year = (SELECT yr FROM dd);

-- ── Il codice fiscale ────────────────────────────────────────────────────────
SELECT ok(internal.is_valid_fiscal_code('PRVGLU90D42F356Z', '1990-04-02'), 'codice giusto, con il giorno delle donne (+40)');
SELECT ok(internal.is_valid_fiscal_code('TRNBRN90A01F356X', '1990-01-01'), 'codice giusto di un uomo');
SELECT ok(internal.is_valid_fiscal_code(' prvglu9ld42f356k ', '1990-04-02'), 'vale anche con omocodia, minuscole e spazi');
SELECT ok(NOT internal.is_valid_fiscal_code('PRVGLU90D42F356X'), 'il carattere di controllo sbagliato si scopre');
SELECT ok(NOT internal.is_valid_fiscal_code('PRVGUL90D42F356Z'), 'due lettere scambiate anche');
SELECT ok(NOT internal.is_valid_fiscal_code('PRVGLU9OD42F356Z'), 'e la lettera O al posto dello zero');
SELECT ok(NOT internal.is_valid_fiscal_code('PRVGLU90D42F356Z', '1990-02-04'), 'deve corrispondere alla data di nascita');
SELECT ok(NOT internal.is_valid_fiscal_code('01292700315') AND NOT internal.is_valid_fiscal_code('') AND NOT internal.is_valid_fiscal_code(NULL),
  'una partita IVA o niente non sono il codice di una persona');

-- ── Cosa manca ───────────────────────────────────────────────────────────────
SELECT is((SELECT internal.member_application_problem(ok) FROM dd), NULL, 'una domanda completa va bene');
SELECT is((SELECT count(*)::int FROM dd, unnest(ARRAY['first_name', 'last_name', 'fiscal_code', 'birth_date', 'birth_place',
      'birth_province', 'address_street', 'address_zip', 'address_city', 'address_province', 'email', 'phone']) AS f
    WHERE internal.member_application_problem(ok - f) ->> 'reason' = 'MISSING_REQUIRED_FIELDS'
      AND internal.member_application_problem(ok || jsonb_build_object(f, '  ')) -> 'fields' ? f),
  12, 'ognuno dei dodici dati è obbligatorio, e gli spazi non bastano');
SELECT is((SELECT internal.member_application_problem((ok - 'fiscal_code') || '{"address_province":"EE","address_zip":"1061MJ"}') FROM dd),
  NULL, 'chi abita all''estero può non avere il codice fiscale');
SELECT is((SELECT internal.member_application_problem(ok || '{"address_province":"EE","fiscal_code":"PRVGLU90D42F356X"}') ->> 'reason' FROM dd),
  'INVALID_FISCAL_CODE', '…ma se lo scrive deve essere giusto');

-- ── Chi ha meno di 18 anni ───────────────────────────────────────────────────
SELECT is((SELECT internal.member_application_problem((ok - 'fiscal_code') || jsonb_build_object('address_province', 'EE',
    'birth_date', internal.rome_today() - 3650)) ->> 'reason' FROM dd),
  'GUARDIAN_REQUIRED', 'per una persona minorenne servono i dati del genitore');
SELECT is((SELECT internal.member_application_problem((ok - 'fiscal_code') || jsonb_build_object('address_province', 'EE',
    'birth_date', internal.rome_today() - 3650) || (genitore - 'guardian_phone')) -> 'fields' FROM dd),
  '["guardian_phone"]'::jsonb, '…tutti');
SELECT is((SELECT internal.member_application_problem((ok - 'fiscal_code') || jsonb_build_object('address_province', 'EE',
    'birth_date', internal.rome_today() - 3650) || genitore || '{"guardian_fiscal_code":"PRVMMM80A41F356X"}') -> 'fields' FROM dd),
  '["guardian_fiscal_code"]'::jsonb, '…col codice fiscale giusto');
SELECT is((SELECT internal.member_application_problem((ok - 'fiscal_code') || jsonb_build_object('address_province', 'EE',
    'birth_date', internal.rome_today() - 3650) || genitore) FROM dd), NULL, '…e poi la domanda va');

-- ── Le funzioni ──────────────────────────────────────────────────────────────
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"21000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT is((SELECT public.submit_member_application(ok - 'fiscal_code') ->> 'reason' FROM dd),
  'MISSING_REQUIRED_FIELDS', 'online: senza codice fiscale la domanda non si registra');
SELECT is((SELECT public.submit_member_application(ok || '{"birth_date":"1990-04-03"}') ->> 'reason' FROM dd),
  'INVALID_FISCAL_CODE', '…né con una data di nascita che non torna');
SELECT is((SELECT public.submit_member_application(ok - 'accepted_statute') ->> 'reason' FROM dd),
  'ACCEPTANCE_REQUIRED', '…né senza accettare lo statuto');
RESET ROLE;
SELECT is((SELECT count(*)::int FROM public.member_applications a JOIN public.clients c ON c.id = a.client_id
    WHERE c.email = 'dd-giulia@test.kalos'), 0, 'dei tentativi rifiutati non resta niente');
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"21000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT is((SELECT public.submit_member_application(ok) ->> 'reason' FROM dd), 'SUBMITTED', 'completa, si registra');

SET LOCAL request.jwt.claims = '{"sub":"21000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT is((SELECT public.staff_create_member_application(NULL, (ok - 'phone') || '{"email":"dd-carta@test.kalos"}') -> 'fields' FROM dd),
  '["phone"]'::jsonb, 'anche allo staff servono tutti i dati');
SELECT is((SELECT public.staff_create_member_application(NULL, ok || '{"email":"dd-carta@test.kalos"}') ->> 'reason' FROM dd),
  'CREATED', '…e con tutti i dati la domanda si inserisce');
RESET ROLE;
SELECT is((SELECT fiscal_code FROM public.member_applications WHERE email = 'dd-carta@test.kalos'), 'PRVGLU90D42F356Z',
  'il codice fiscale resta in maiuscolo');

SELECT * FROM finish();
ROLLBACK;
