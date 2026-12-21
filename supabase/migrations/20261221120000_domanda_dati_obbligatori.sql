-- Domanda di ammissione: dati obbligatori (21/12/2026)
--
-- Richiesta dell'utente: nel libro soci mancano codice fiscale, nascita, indirizzo o contatti di
-- alcune persone. Venivano dalle domande su carta inserite dal gestionale, tolte l'08/12/2026; sito e
-- app chiedono già questi dati, ma il database accettava anche una domanda con solo nome, cognome e
-- data di nascita. Ora il controllo sta qui e vale per ogni strada:
--   1. nome, cognome, data, luogo e provincia di nascita, residenza completa, email e telefono sono
--      obbligatori; per chi ha meno di 18 anni anche i dati del genitore;
--   2. il codice fiscale è obbligatorio, con una sola eccezione: chi abita all'estero (provincia
--      «EE») e non ne ha uno italiano;
--   3. il codice fiscale, quando c'è, deve essere giusto: forma, carattere di controllo e, per chi fa
--      la domanda, corrispondenza con la data di nascita.
-- Le domande già registrate non cambiano: il controllo è sulle domande nuove, non sulla tabella.
--
-- `submit_member_application` e `staff_create_member_application` sono copiate dall'ultima definizione
-- (20260930100100, identica alla produzione il 21/12/2026, impronta md5 del corpo) con il solo
-- controllo dei dati modificato.
--
-- migration-lint:allow revoke — reason: le REVOKE riguardano solo le due funzioni interne nuove, che nascono chiuse.

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Il codice fiscale di una persona
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "internal"."is_valid_fiscal_code"("p_code" "text", "p_birth_date" "date" DEFAULT NULL)
    RETURNS boolean
    LANGUAGE "plpgsql"
    IMMUTABLE
    SET "search_path" TO ''
    AS $$
DECLARE
    -- Valori dei caratteri in posizione dispari, da A (o 0) a Z (o 9 per le cifre)
    c_odd   constant integer[] := ARRAY[1,0,5,7,9,13,15,17,19,21,2,4,18,20,11,3,6,8,12,14,16,10,22,25,24,23];
    v_code  text := upper(btrim(COALESCE(p_code, '')));
    v_sum   integer := 0;
    v_value integer;
    v_day   integer;
BEGIN
    -- Anche con omocodia: le cifre possono diventare lettere (0-9 → LMNPQRSTUV)
    IF v_code !~ '^[A-Z]{6}[0-9LMNPQRSTUV]{2}[ABCDEHLMPRST][0-9LMNPQRSTUV]{2}[A-Z][0-9LMNPQRSTUV]{3}[A-Z]$' THEN
        RETURN false;
    END IF;

    FOR i IN 1..15 LOOP
        v_value := ascii(substr(v_code, i, 1));
        v_value := v_value - CASE WHEN v_value >= 65 THEN 65 ELSE 48 END;
        v_sum := v_sum + CASE WHEN i % 2 = 1 THEN c_odd[v_value + 1] ELSE v_value END;
    END LOOP;
    IF chr(65 + v_sum % 26) <> substr(v_code, 16, 1) THEN
        RETURN false;
    END IF;

    IF p_birth_date IS NOT NULL THEN
        -- Per le donne il giorno è aumentato di 40
        v_day := translate(substr(v_code, 10, 2), 'LMNPQRSTUV', '0123456789')::integer;
        IF translate(substr(v_code, 7, 2), 'LMNPQRSTUV', '0123456789') <> to_char(p_birth_date, 'YY')
           OR strpos('ABCDEHLMPRST', substr(v_code, 9, 1)) <> EXTRACT(MONTH FROM p_birth_date)::integer
           OR EXTRACT(DAY FROM p_birth_date)::integer NOT IN (v_day, v_day - 40) THEN
            RETURN false;
        END IF;
    END IF;

    RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION "internal"."is_valid_fiscal_code"("text", "date") FROM PUBLIC, "anon", "authenticated";
COMMENT ON FUNCTION "internal"."is_valid_fiscal_code"("text", "date") IS
    'Codice fiscale di persona fisica: forma (anche con omocodia), carattere di controllo e, se si dà la data di nascita, corrispondenza con quella (21/12/2026).';

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Cosa manca in una domanda di ammissione
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "internal"."member_application_problem"("p_payload" "jsonb")
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    STABLE
    SET "search_path" TO ''
    AS $$
DECLARE
    v_required text[] := ARRAY['first_name', 'last_name', 'birth_date', 'birth_place', 'birth_province',
                               'address_street', 'address_city', 'address_zip', 'address_province',
                               'email', 'phone'];
    v_guardian text[] := ARRAY['guardian_full_name', 'guardian_relationship', 'guardian_email', 'guardian_phone'];
    v_abroad   boolean := upper(btrim(COALESCE(p_payload->>'address_province', ''))) = 'EE';
    v_missing  text[];
    v_birth    date;
BEGIN
    IF NOT v_abroad THEN
        v_required := v_required || 'fiscal_code'::text;
        v_guardian := v_guardian || 'guardian_fiscal_code'::text;
    END IF;

    SELECT array_agg(f ORDER BY n) INTO v_missing
      FROM unnest(v_required) WITH ORDINALITY AS t(f, n)
     WHERE btrim(COALESCE(p_payload->>f, '')) = '';
    IF v_missing IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'MISSING_REQUIRED_FIELDS', 'fields', to_jsonb(v_missing));
    END IF;

    v_birth := (p_payload->>'birth_date')::date;
    IF btrim(COALESCE(p_payload->>'fiscal_code', '')) <> ''
       AND NOT "internal"."is_valid_fiscal_code"(p_payload->>'fiscal_code', v_birth) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_FISCAL_CODE', 'fields', jsonb_build_array('fiscal_code'));
    END IF;

    IF v_birth > ("internal"."rome_today"() - INTERVAL '18 years') THEN
        SELECT array_agg(f ORDER BY n) INTO v_missing
          FROM unnest(v_guardian) WITH ORDINALITY AS t(f, n)
         WHERE btrim(COALESCE(p_payload->>f, '')) = '';
        IF v_missing IS NOT NULL THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'GUARDIAN_REQUIRED', 'fields', to_jsonb(v_missing));
        END IF;
        IF btrim(COALESCE(p_payload->>'guardian_fiscal_code', '')) <> ''
           AND NOT "internal"."is_valid_fiscal_code"(p_payload->>'guardian_fiscal_code') THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_FISCAL_CODE', 'fields', jsonb_build_array('guardian_fiscal_code'));
        END IF;
    END IF;

    RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION "internal"."member_application_problem"("jsonb") FROM PUBLIC, "anon", "authenticated";
COMMENT ON FUNCTION "internal"."member_application_problem"("jsonb") IS
    'Dati obbligatori della domanda di ammissione. NULL se è completa, altrimenti la risposta da dare: MISSING_REQUIRED_FIELDS, GUARDIAN_REQUIRED o INVALID_FISCAL_CODE, con i campi in `fields` (21/12/2026).';

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Le due funzioni che registrano una domanda
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.submit_member_application(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_trusted           boolean := (auth.role() = 'service_role');
    v_profile_id        uuid;
    v_client_id         uuid;
    v_year              integer := COALESCE((p_payload->>'year')::integer, EXTRACT(YEAR FROM "internal"."rome_today"())::integer);
    v_year_row          public.association_years%ROWTYPE;
    v_birth_date        date;
    v_is_minor          boolean;
    v_full_name         text;
    v_application_id    uuid;
    v_problem           jsonb;
BEGIN
    -- Chi fa la domanda: con la chiave di sistema (edge function member-application, che ha già
    -- verificato il token) l'utente arriva nel payload; altrimenti è chi chiama.
    IF v_trusted THEN
        v_profile_id := NULLIF(p_payload->>'user_id', '')::uuid;
    ELSE
        v_profile_id := auth.uid();
    END IF;

    IF v_profile_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_AUTHENTICATED');
    END IF;

    SELECT * INTO v_year_row FROM public.association_years WHERE year = v_year;
    IF NOT FOUND OR v_year_row.is_open = false THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'YEAR_NOT_OPEN');
    END IF;

    -- Dati completi per il libro soci (21/12/2026)
    v_problem := "internal"."member_application_problem"(p_payload);
    IF v_problem IS NOT NULL THEN
        RETURN v_problem;
    END IF;

    IF (p_payload->>'accepted_statute') IS DISTINCT FROM 'true'
       OR (p_payload->>'accepted_privacy') IS DISTINCT FROM 'true' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ACCEPTANCE_REQUIRED');
    END IF;

    v_birth_date := (p_payload->>'birth_date')::date;
    v_is_minor := v_birth_date > ("internal"."rome_today"() - INTERVAL '18 years');

    IF v_is_minor AND (
        COALESCE(btrim(p_payload->>'guardian_full_name'), '') = ''
        OR (p_payload->>'guardian_consent') IS DISTINCT FROM 'true'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'GUARDIAN_REQUIRED');
    END IF;

    v_full_name := btrim(p_payload->>'first_name') || ' ' || btrim(p_payload->>'last_name');

    -- Scheda cliente: la propria, oppure una nuova collegata al profilo
    SELECT c.id INTO v_client_id
      FROM public.clients c
     WHERE c.profile_id = v_profile_id
     ORDER BY c.created_at DESC NULLS LAST
     LIMIT 1;
    IF v_client_id IS NULL THEN
        INSERT INTO public.clients (full_name, email, phone, profile_id)
        SELECT v_full_name,
               COALESCE(NULLIF(btrim(p_payload->>'email'), ''), p.email),
               NULLIF(btrim(p_payload->>'phone'), ''),
               v_profile_id
        FROM public.profiles p WHERE p.id = v_profile_id
        RETURNING id INTO v_client_id;
    END IF;

    IF v_client_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.member_applications
        WHERE client_id = v_client_id AND year = v_year AND status = 'pending'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'APPLICATION_ALREADY_PENDING');
    END IF;

    IF EXISTS (SELECT 1 FROM public.members WHERE client_id = v_client_id AND status = 'active') THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_MEMBER');
    END IF;

    INSERT INTO public.member_applications (
        client_id, profile_id, year, channel, status,
        first_name, last_name, fiscal_code, birth_date, birth_place, birth_province,
        address_street, address_city, address_zip, address_province, email, phone,
        minor_at_submission, guardian_full_name, guardian_fiscal_code, guardian_relationship,
        guardian_email, guardian_phone, guardian_consent_at,
        accepted_statute_at, accepted_privacy_at, image_release, health_declaration,
        submitted_ip, submitted_user_agent
    )
    VALUES (
        v_client_id, v_profile_id, v_year,
        -- Canale, IP e dispositivo documentano l'accettazione (A7): valgono solo se li scrive
        -- l'edge function; chiamata direttamente, la domanda è «app» senza IP né dispositivo.
        CASE WHEN v_trusted AND p_payload->>'channel' IN ('app', 'site')
             THEN (p_payload->>'channel')::public.member_application_channel
             ELSE 'app'::public.member_application_channel END,
        'pending',
        btrim(p_payload->>'first_name'), btrim(p_payload->>'last_name'),
        NULLIF(btrim(upper(COALESCE(p_payload->>'fiscal_code', ''))), ''),
        v_birth_date,
        NULLIF(btrim(p_payload->>'birth_place'), ''), NULLIF(btrim(p_payload->>'birth_province'), ''),
        NULLIF(btrim(p_payload->>'address_street'), ''), NULLIF(btrim(p_payload->>'address_city'), ''),
        NULLIF(btrim(p_payload->>'address_zip'), ''), NULLIF(btrim(p_payload->>'address_province'), ''),
        NULLIF(btrim(p_payload->>'email'), ''), NULLIF(btrim(p_payload->>'phone'), ''),
        v_is_minor,
        NULLIF(btrim(p_payload->>'guardian_full_name'), ''),
        NULLIF(btrim(upper(COALESCE(p_payload->>'guardian_fiscal_code', ''))), ''),
        NULLIF(btrim(p_payload->>'guardian_relationship'), ''),
        NULLIF(btrim(p_payload->>'guardian_email'), ''),
        NULLIF(btrim(p_payload->>'guardian_phone'), ''),
        CASE WHEN v_is_minor THEN now() ELSE NULL END,
        now(), now(),
        CASE WHEN (p_payload->>'image_release') IS NULL THEN NULL
             ELSE (p_payload->>'image_release') = 'true' END,
        CASE WHEN (p_payload->>'health_declaration') IS NULL THEN NULL
             ELSE (p_payload->>'health_declaration') = 'true' END,
        CASE WHEN v_trusted THEN NULLIF(p_payload->>'ip', '')::inet END,
        CASE WHEN v_trusted THEN left(NULLIF(p_payload->>'user_agent', ''), 500) END
    )
    RETURNING id INTO v_application_id;

    -- La quota dell'anno diventa dovuta
    INSERT INTO public.member_fees (client_id, year, amount_cents, status)
    VALUES (v_client_id, v_year, v_year_row.fee_cents, 'due')
    ON CONFLICT (client_id, year) DO NOTHING;

    RETURN jsonb_build_object(
        'ok', true,
        'reason', 'SUBMITTED',
        'application_id', v_application_id,
        'client_id', v_client_id,
        'year', v_year,
        'fee_cents', v_year_row.fee_cents
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.staff_create_member_application(p_client_id uuid, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_year              integer := COALESCE((p_payload->>'year')::integer, EXTRACT(YEAR FROM "internal"."rome_today"())::integer);
    v_year_row          public.association_years%ROWTYPE;
    v_birth_date        date;
    v_is_minor          boolean;
    v_application_id    uuid;
    v_client_id         uuid := p_client_id;
    v_email             text := NULLIF(btrim(p_payload->>'email'), '');
    v_existing          uuid;
    v_problem           jsonb;
BEGIN
    IF NOT public.is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    IF v_client_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.clients WHERE id = v_client_id AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
    END IF;

    SELECT * INTO v_year_row FROM public.association_years WHERE year = v_year;
    IF NOT FOUND OR v_year_row.is_open = false THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'YEAR_NOT_OPEN');
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.member_applications
        WHERE client_id = v_client_id AND year = v_year AND status = 'pending'
    ) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'APPLICATION_ALREADY_PENDING');
    END IF;

    -- Gli stessi dati obbligatori della domanda online (21/12/2026)
    v_problem := "internal"."member_application_problem"(p_payload);
    IF v_problem IS NOT NULL THEN
        RETURN v_problem;
    END IF;
    v_birth_date := (p_payload->>'birth_date')::date;
    v_is_minor := v_birth_date > ("internal"."rome_today"() - INTERVAL '18 years');

    -- Persona nuova: la scheda nasce qui, dopo tutti i controlli e nella stessa transazione della
    -- domanda (prima la creava il gestionale e restava anche se la domanda veniva rifiutata).
    IF v_client_id IS NULL THEN
        IF v_email IS NOT NULL THEN
            SELECT id INTO v_existing FROM public.clients WHERE lower(email) = lower(v_email) LIMIT 1;
            IF v_existing IS NOT NULL THEN
                RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_EMAIL_EXISTS', 'client_id', v_existing);
            END IF;
        END IF;
        INSERT INTO public.clients (full_name, email, phone, birthday, is_active)
        VALUES (btrim(p_payload->>'first_name') || ' ' || btrim(p_payload->>'last_name'),
                v_email, NULLIF(btrim(p_payload->>'phone'), ''), v_birth_date, true)
        RETURNING id INTO v_client_id;
    END IF;

    INSERT INTO public.member_applications (
        client_id, year, channel, status,
        first_name, last_name, fiscal_code, birth_date, birth_place, birth_province,
        address_street, address_city, address_zip, address_province, email, phone,
        minor_at_submission, guardian_full_name, guardian_fiscal_code, guardian_relationship,
        guardian_email, guardian_phone, guardian_consent_at,
        accepted_statute_at, accepted_privacy_at, image_release, health_declaration,
        submitted_at
    )
    VALUES (
        v_client_id, v_year, 'paper', 'pending',
        btrim(p_payload->>'first_name'), btrim(p_payload->>'last_name'),
        NULLIF(btrim(upper(COALESCE(p_payload->>'fiscal_code', ''))), ''),
        v_birth_date,
        NULLIF(btrim(p_payload->>'birth_place'), ''), NULLIF(btrim(p_payload->>'birth_province'), ''),
        NULLIF(btrim(p_payload->>'address_street'), ''), NULLIF(btrim(p_payload->>'address_city'), ''),
        NULLIF(btrim(p_payload->>'address_zip'), ''), NULLIF(btrim(p_payload->>'address_province'), ''),
        NULLIF(btrim(p_payload->>'email'), ''), NULLIF(btrim(p_payload->>'phone'), ''),
        v_is_minor,
        NULLIF(btrim(p_payload->>'guardian_full_name'), ''),
        NULLIF(btrim(upper(COALESCE(p_payload->>'guardian_fiscal_code', ''))), ''),
        NULLIF(btrim(p_payload->>'guardian_relationship'), ''),
        NULLIF(btrim(p_payload->>'guardian_email'), ''),
        NULLIF(btrim(p_payload->>'guardian_phone'), ''),
        CASE WHEN v_is_minor THEN COALESCE((p_payload->>'guardian_consent_at')::timestamptz, now()) ELSE NULL END,
        COALESCE((p_payload->>'accepted_statute_at')::timestamptz, now()),
        COALESCE((p_payload->>'accepted_privacy_at')::timestamptz, now()),
        CASE WHEN (p_payload->>'image_release') IS NULL THEN NULL
             ELSE (p_payload->>'image_release') = 'true' END,
        CASE WHEN (p_payload->>'health_declaration') IS NULL THEN NULL
             ELSE (p_payload->>'health_declaration') = 'true' END,
        COALESCE((p_payload->>'submitted_at')::timestamptz, now())
    )
    RETURNING id INTO v_application_id;

    INSERT INTO public.member_fees (client_id, year, amount_cents, status, created_by)
    VALUES (v_client_id, v_year, v_year_row.fee_cents, 'due', auth.uid())
    ON CONFLICT (client_id, year) DO NOTHING;

    RETURN jsonb_build_object('ok', true, 'reason', 'CREATED', 'application_id', v_application_id, 'client_id', v_client_id);
END;
$function$;
