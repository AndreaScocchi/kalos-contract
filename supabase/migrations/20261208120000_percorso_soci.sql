-- Percorso dell'associazione: domanda → ammissione → quota → attività (08/12/2026)
--
-- Richiesta dell'utente, dopo le indicazioni del commercialista del 27/11/2026: un pagamento di chi
-- non è sociə, o fatto prima del verbale di ammissione, è un'entrata commerciale. Da oggi:
--   1. la domanda di ammissione si fa solo online (sito o app);
--   2. il Consiglio Direttivo delibera e scrive il verbale; all'ammissione la persona riceve la
--      conferma (push o email) con la possibilità di pagare la quota;
--   3. la quota si paga solo da sociə ammessə (prima: anche con la domanda in attesa);
--   4. abbonamenti, lezioni ed eventi a pagamento solo da sociə ammessə con la quota dell'anno
--      versata. Niente più «puoi già prenotare prima della delibera» né «quota da pagare entro il
--      termine»: senza quota dell'anno non si prenota.
-- Restano aperti a tuttə le prove gratuite (interruttore `trial_for_non_members`) e gli eventi
-- gratuiti. Il blocco vale anche per lo staff, senza eccezioni (decisione dell'utente).
--
-- I punti 3 (quota dopo l'ammissione) e 2 (conferma) valgono subito. Il punto 4 segue
-- l'interruttore `members_only`, che si accende dopo la pubblicazione di app, sito e gestionale.
--
-- Stati di `internal.member_booking_status` (stessi valori di prima, `fee_unpaid` non esce più):
--   ok                 sociə ammessə, quota dell'anno versata o esonerata → prenota
--   fee_due_grace      sociə ammessə, quota dell'anno da versare (entro il termine) → paga la quota
--   fee_overdue        sociə ammessə, quota non versata oltre il termine (decadenza, art. 5)
--   pending_admission  domanda in attesa della delibera → nessun pagamento
--   no_application, ceased
--
-- Tutte le funzioni cambiate sono copiate dall'ultima definizione (identica alla produzione l'08/12)
-- con il solo controllo dei soci modificato.
--
-- migration-lint:allow revoke — reason: le REVOKE riguardano solo le funzioni nuove di questa migrazione, che nascono chiuse.

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Stato di iscrizione e motivo del rifiuto
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "internal"."member_booking_status"(p_client_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
    v_today     date := "internal"."rome_today"();
    v_year      integer := extract(year FROM v_today)::integer;
    v_member    public.members%ROWTYPE;
    v_fee       public.member_fees%ROWTYPE;
    v_year_row  public.association_years%ROWTYPE;
    v_has_app   boolean;
BEGIN
    IF p_client_id IS NULL THEN
        RETURN 'no_application';
    END IF;

    SELECT * INTO v_member FROM public.members WHERE client_id = p_client_id;
    SELECT * INTO v_fee FROM public.member_fees WHERE client_id = p_client_id AND year = v_year;
    SELECT * INTO v_year_row FROM public.association_years WHERE year = v_year;

    SELECT EXISTS (
        SELECT 1 FROM public.member_applications
         WHERE client_id = p_client_id AND status = 'pending'
    ) INTO v_has_app;

    IF v_member.id IS NOT NULL AND v_member.status = 'ceased' AND NOT v_has_app THEN
        RETURN 'ceased';
    END IF;

    IF v_member.id IS NOT NULL AND v_member.status <> 'ceased' THEN
        IF v_fee.id IS NOT NULL AND v_fee.status IN ('paid', 'waived') THEN
            RETURN 'ok';
        END IF;
        -- Non ancora pagata: resta sociə fino alla decadenza dell'anno (art. 5, A8), ma dal
        -- 08/12/2026 non prenota finché non versa la quota. Una quota senza importo deliberato
        -- non si può pagare, quindi non scade.
        IF v_year_row.fee_due_date IS NULL
           OR v_year_row.fee_cents IS NULL
           OR v_today <= v_year_row.fee_due_date THEN
            RETURN 'fee_due_grace';
        END IF;
        RETURN 'fee_overdue';
    END IF;

    -- Non ancora sociə (o cessatə con una domanda nuova). Dal 08/12/2026 la quota si paga solo dopo
    -- l'ammissione: con la domanda aperta lo stato è sempre «in attesa della delibera».
    IF NOT v_has_app THEN
        RETURN 'no_application';
    END IF;

    RETURN 'pending_admission';
END;
$$;

CREATE OR REPLACE FUNCTION "internal"."member_gate_reason"(p_status text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$
    -- Il motivo che app, sito e gestionale mostrano a chi non può prenotare o pagare un'attività
    SELECT CASE
        WHEN p_status = 'ok' THEN NULL
        WHEN p_status IN ('fee_due_grace', 'fee_overdue', 'fee_unpaid') THEN 'MEMBERSHIP_FEE_DUE'
        WHEN p_status = 'pending_admission' THEN 'PENDING_ADMISSION'
        ELSE 'NOT_A_MEMBER'
    END;
$$;

REVOKE ALL ON FUNCTION "internal"."member_gate_reason"(text) FROM PUBLIC, "anon", "authenticated";

COMMENT ON FUNCTION "internal"."member_gate_reason"(text) IS
    'Motivo del blocco per uno stato di member_booking_status: NULL se ok, altrimenti MEMBERSHIP_FEE_DUE, PENDING_ADMISSION o NOT_A_MEMBER (08/12/2026).';

CREATE OR REPLACE FUNCTION "internal"."member_gate_response"("p_client_id" "uuid")
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_gate text;
BEGIN
    IF NOT "internal"."members_only_enabled"() THEN
        RETURN NULL;
    END IF;
    -- Dal 08/12/2026 passa solo chi è sociə ammessə con la quota dell'anno versata
    v_gate := "internal"."member_booking_status"(p_client_id);
    IF v_gate = 'ok' THEN
        RETURN NULL;
    END IF;
    RETURN jsonb_build_object(
        'ok', false,
        'reason', "internal"."member_gate_reason"(v_gate),
        'member_status', v_gate);
END;
$$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Lezioni, prove, eventi e presenze
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "internal"."lesson_booking_obstacle"(p_client_id uuid, p_lesson_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
    v_lesson public.lessons%ROWTYPE;
    v_day date;
    v_gate text;
    v_trial_open boolean;
    v_trial_available boolean;
BEGIN
    SELECT * INTO v_lesson FROM public.lessons WHERE id = p_lesson_id;
    IF NOT FOUND THEN
        RETURN 'LESSON_NOT_FOUND';
    END IF;
    v_day := (v_lesson.starts_at AT TIME ZONE 'Europe/Rome')::date;

    -- La prova: attività con la prova, lezione di gruppo, nessuna prova già fatta per l'attività.
    v_trial_available := NOT v_lesson.is_individual
        AND EXISTS (SELECT 1 FROM public.activities a
                     WHERE a.id = v_lesson.activity_id AND a.deleted_at IS NULL AND a.trial_enabled)
        AND NOT EXISTS (SELECT 1 FROM public.trials t
                         WHERE t.client_id = p_client_id AND t.activity_id = v_lesson.activity_id
                           AND t.status <> 'canceled');

    IF "internal"."members_only_enabled"() THEN
        v_gate := "internal"."member_booking_status"(p_client_id);
        IF v_gate <> 'ok' THEN
            SELECT COALESCE(enabled, false) INTO v_trial_open FROM public.feature_flags WHERE key = 'trial_for_non_members';
            IF NOT (COALESCE(v_trial_open, false) AND v_trial_available) THEN
                RETURN "internal"."member_gate_reason"(v_gate);
            END IF;
        END IF;
    END IF;

    IF v_trial_available THEN
        RETURN NULL;
    END IF;

    -- Un abbonamento valido quel giorno, che copre l'attività e ha ancora ingressi.
    IF EXISTS (
        SELECT 1
          FROM public.subscriptions s
          JOIN public.plans p ON p.id = s.plan_id
         WHERE s.client_id = p_client_id
           AND s.status = 'active'
           AND s.deleted_at IS NULL
           AND v_day BETWEEN s.started_at::date AND s.expires_at::date
           AND "internal"."subscription_covers_activity"(s.id, v_lesson.activity_id)
           AND (COALESCE(s.custom_entries, p.entries) IS NULL
                OR COALESCE(s.custom_entries, p.entries)
                   - COALESCE((SELECT sum(-su.delta) FROM public.subscription_usages su
                                WHERE su.subscription_id = s.id), 0) > 0)
    ) THEN
        RETURN NULL;
    END IF;

    RETURN 'SUBSCRIPTION_REQUIRED';
END;
$$;

CREATE OR REPLACE FUNCTION "internal"."create_trial_booking"(
    "p_lesson_id" "uuid",
    "p_client_id" "uuid",
    "p_created_by" "uuid",
    "p_skip_deadline" boolean DEFAULT false
) RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_lesson            public.lessons%ROWTYPE;
    v_activity          public.activities%ROWTYPE;
    v_booked_count      integer;
    v_booking_id        uuid;
    v_trial_id          uuid;
    v_canceled_trial_id uuid;
    v_is_member         boolean;
    v_member_gate       text;
    v_trial_open_to_all boolean;
BEGIN
    SELECT * INTO v_lesson FROM public.lessons WHERE id = p_lesson_id FOR UPDATE;
    IF NOT FOUND OR v_lesson.deleted_at IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'LESSON_NOT_FOUND');
    END IF;

    IF v_lesson.is_individual THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'TRIAL_NOT_AVAILABLE');
    END IF;

    SELECT * INTO v_activity FROM public.activities WHERE id = v_lesson.activity_id;
    IF NOT FOUND OR v_activity.deleted_at IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'LESSON_NOT_FOUND');
    END IF;

    IF v_activity.trial_enabled = false THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'TRIAL_NOT_AVAILABLE');
    END IF;

    v_member_gate := "internal"."member_booking_status"(p_client_id);
    v_is_member := v_member_gate IN ('ok', 'fee_due_grace');

    -- Con "solo soci" acceso, la prova resta riservata ai soci finché non si accende l'eccezione
    IF "internal"."members_only_enabled"() THEN
        SELECT COALESCE(enabled, false) INTO v_trial_open_to_all
          FROM public.feature_flags WHERE key = 'trial_for_non_members';

        IF NOT COALESCE(v_trial_open_to_all, false) AND v_member_gate <> 'ok' THEN
            RETURN jsonb_build_object(
                'ok', false,
                'reason', "internal"."member_gate_reason"(v_member_gate),
                'member_status', v_member_gate);
        END IF;
    END IF;

    -- Una prova per attività (F3). Una prova disdetta non è stata fatta: si può riprenotare.
    IF EXISTS (SELECT 1 FROM public.trials
                WHERE client_id = p_client_id AND activity_id = v_activity.id
                  AND status <> 'canceled') THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'TRIAL_ALREADY_USED');
    END IF;

    IF NOT p_skip_deadline
       AND now() > v_lesson.starts_at - make_interval(mins => COALESCE(v_lesson.booking_deadline_minutes, 30)) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'BOOKING_DEADLINE_PASSED');
    END IF;

    IF EXISTS (SELECT 1 FROM public.bookings
                WHERE lesson_id = p_lesson_id AND client_id = p_client_id AND status = 'booked') THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;

    -- La prova occupa un posto come le altre prenotazioni (F3), e rispetta le offerte in corso
    SELECT count(*) INTO v_booked_count
      FROM public.bookings WHERE lesson_id = p_lesson_id AND status = 'booked';
    IF v_booked_count + "internal"."waitlist_seats_held"(p_lesson_id, p_client_id) >= v_lesson.capacity THEN
        RETURN "internal"."full_response"(p_lesson_id, p_client_id, v_booked_count, v_lesson.capacity);
    END IF;

    INSERT INTO public.bookings (lesson_id, client_id, subscription_id, status, is_trial)
    VALUES (p_lesson_id, p_client_id, NULL, 'booked', true)
    ON CONFLICT (lesson_id, client_id) WHERE status = 'booked' AND client_id IS NOT NULL
    DO NOTHING
    RETURNING id INTO v_booking_id;

    IF v_booking_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;

    SELECT id INTO v_canceled_trial_id
      FROM public.trials
     WHERE client_id = p_client_id AND activity_id = v_activity.id AND status = 'canceled'
     FOR UPDATE;

    IF v_canceled_trial_id IS NOT NULL THEN
        UPDATE public.trials
           SET lesson_id = p_lesson_id,
               booking_id = v_booking_id,
               status = 'booked',
               booked_at = now(),
               was_member_at_booking = v_is_member,
               created_by = p_created_by
         WHERE id = v_canceled_trial_id
        RETURNING id INTO v_trial_id;
    ELSE
        INSERT INTO public.trials (client_id, activity_id, lesson_id, booking_id,
                                   was_member_at_booking, created_by)
        VALUES (p_client_id, v_activity.id, p_lesson_id, v_booking_id, v_is_member, p_created_by)
        RETURNING id INTO v_trial_id;
    END IF;

    RETURN jsonb_build_object('ok', true, 'reason', 'BOOKED',
                              'booking_id', v_booking_id, 'trial_id', v_trial_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.book_lesson(p_lesson_id uuid, p_subscription_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_member_gate text;
  v_my_client_id uuid;
  v_booking_id uuid;
  v_lesson lessons%ROWTYPE;
  v_sub subscriptions%ROWTYPE;
  v_plan plans%ROWTYPE;
  v_activity_id uuid;
  v_starts_at timestamptz;
  v_capacity integer;
  v_is_individual boolean;
  v_assigned_client_id uuid;
  v_total_entries integer;
  v_used_entries integer;
  v_remaining_entries integer;
  v_booked_count integer;
  v_has_plan_activities boolean;
  v_window jsonb;
BEGIN
  -- Auth check
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'NOT_AUTHENTICATED');
  END IF;

  v_my_client_id := public.get_my_client_id();
  IF v_my_client_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
  END IF;

  -- Una scheda archiviata dallo staff non prenota più dall'app.
  IF "internal"."client_is_archived"(v_my_client_id) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
  END IF;

  -- Percorso dell'associazione (08/12/2026): domanda → ammissione → quota → attività. Con
  -- l'interruttore acceso prenota solo chi è sociə ammessə con la quota dell'anno versata.
  -- Le prove gratuite passano da book_trial_lesson / staff_book_trial.
  IF "internal"."member_gate_response"(v_my_client_id) IS NOT NULL THEN
    RETURN "internal"."member_gate_response"(v_my_client_id);
  END IF;

  -- Lock the lesson row to prevent race conditions on capacity check
  SELECT * INTO v_lesson
  FROM public.lessons
  WHERE id = p_lesson_id
  FOR UPDATE;

  IF NOT FOUND OR v_lesson.deleted_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'LESSON_NOT_FOUND');
  END IF;

  v_activity_id := v_lesson.activity_id;
  v_starts_at := v_lesson.starts_at;
  v_capacity := v_lesson.capacity;
  v_is_individual := v_lesson.is_individual;
  v_assigned_client_id := v_lesson.assigned_client_id;

  -- Verify activity not deleted
  IF v_activity_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.activities WHERE id = v_activity_id AND deleted_at IS NOT NULL
  ) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'LESSON_NOT_FOUND');
  END IF;

  -- Dalla sessione 8: unə cliente prenota sempre con un abbonamento. Il controllo prima stava solo
  -- nell'interfaccia della webapp. Senza abbonamento prenota solo lo staff (staff_book_lesson,
  -- con l'incasso da saldare); le prove passano da book_trial_lesson.
  IF p_subscription_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'SUBSCRIPTION_REQUIRED');
  END IF;

  -- Validate subscription. Bloccata (dopo la lezione, come nel trigger del primo ingresso): due
  -- prenotazioni in contemporanea sullo stesso abbonamento non superano insieme ingressi e finestra.
  SELECT * INTO v_sub
  FROM public.subscriptions
  WHERE id = p_subscription_id
    AND client_id = v_my_client_id
    AND status = 'active'
    AND deleted_at IS NULL
    AND (v_starts_at AT TIME ZONE 'Europe/Rome')::date BETWEEN started_at::date AND expires_at::date
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'SUBSCRIPTION_NOT_FOUND_OR_INACTIVE');
  END IF;

  -- Il piano può essere archiviato: gli abbonamenti già venduti restano validi (sessione 9)
  SELECT * INTO v_plan FROM public.plans WHERE id = v_sub.plan_id;

  -- Validate discipline coverage
  SELECT EXISTS(
    SELECT 1 FROM public.plan_activities pa WHERE pa.plan_id = v_sub.plan_id
  ) INTO v_has_plan_activities;

  IF v_has_plan_activities THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.plan_activities pa
      WHERE pa.plan_id = v_sub.plan_id AND pa.activity_id = v_activity_id
    ) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'SUBSCRIPTION_DISCIPLINE_MISMATCH');
    END IF;
  END IF;

  -- Remaining entries check
  v_total_entries := COALESCE(v_sub.custom_entries, v_plan.entries);
  IF v_total_entries IS NOT NULL THEN
    SELECT COALESCE(SUM(delta), 0) INTO v_used_entries
    FROM public.subscription_usages WHERE subscription_id = v_sub.id;
    v_remaining_entries := v_total_entries + v_used_entries;
    IF v_remaining_entries <= 0 THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'NO_ENTRIES_LEFT');
    END IF;
  END IF;

  -- D5: una lezione prima del primo ingresso accorcia la scadenza; le prenotazioni già fatte devono
  -- restarci dentro
  v_window := "internal"."first_entry_window_problem"(v_sub.id, (v_starts_at AT TIME ZONE 'Europe/Rome')::date);
  IF v_window IS NOT NULL THEN
    RETURN v_window;
  END IF;

  -- Individual lesson: honor assigned client
  IF v_is_individual = true THEN
    IF v_assigned_client_id IS NULL OR v_my_client_id IS DISTINCT FROM v_assigned_client_id THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'LESSON_NOT_FOUND');
    END IF;

    -- Check existing booking first
    IF EXISTS (
      SELECT 1 FROM public.bookings
      WHERE lesson_id = p_lesson_id AND client_id = v_my_client_id AND status = 'booked'
    ) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;

    -- Insert with ON CONFLICT for race condition safety
    INSERT INTO public.bookings (lesson_id, client_id, subscription_id, status)
    VALUES (p_lesson_id, v_my_client_id, p_subscription_id, 'booked')
    ON CONFLICT (lesson_id, client_id) WHERE status = 'booked' AND client_id IS NOT NULL
    DO NOTHING
    RETURNING id INTO v_booking_id;

    IF v_booking_id IS NULL THEN
      -- Race condition: another request inserted just before us
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;

  ELSE
    -- Public lesson: check deadline
    IF now() > v_starts_at - make_interval(mins => COALESCE(v_lesson.booking_deadline_minutes, 30)) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'BOOKING_DEADLINE_PASSED');
    END IF;

    -- Check already booked first
    IF EXISTS (
      SELECT 1 FROM public.bookings
      WHERE lesson_id = p_lesson_id AND client_id = v_my_client_id AND status = 'booked'
    ) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;

    -- Capacity check (lesson is locked with FOR UPDATE, so this is atomic).
    -- Un posto offerto a chi è in lista d'attesa è occupato, tranne per chi l'ha ricevuto.
    SELECT count(*) INTO v_booked_count
    FROM public.bookings
    WHERE lesson_id = p_lesson_id AND status = 'booked';

    IF v_booked_count + "internal"."waitlist_seats_held"(p_lesson_id, v_my_client_id) >= v_capacity THEN
      RETURN "internal"."full_response"(p_lesson_id, v_my_client_id, v_booked_count, v_capacity);
    END IF;

    -- Insert with ON CONFLICT for race condition safety (double booking prevention)
    INSERT INTO public.bookings (lesson_id, client_id, subscription_id, status)
    VALUES (p_lesson_id, v_my_client_id, p_subscription_id, 'booked')
    ON CONFLICT (lesson_id, client_id) WHERE status = 'booked' AND client_id IS NOT NULL
    DO NOTHING
    RETURNING id INTO v_booking_id;

    IF v_booking_id IS NULL THEN
      -- Race condition: user already has a booking
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;
  END IF;

  -- Usage accounting: track ALL subscriptions (including unlimited)
  INSERT INTO public.subscription_usages (subscription_id, booking_id, delta, reason)
  VALUES (p_subscription_id, v_booking_id, -1, 'BOOK');

  RETURN jsonb_build_object('ok', true, 'reason', 'BOOKED', 'booking_id', v_booking_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.staff_book_lesson(p_lesson_id uuid, p_client_id uuid, p_subscription_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_member_gate text;
  v_staff_id uuid := auth.uid();
  v_client clients%rowtype;
  v_capacity integer;
  v_starts_at timestamptz;
  v_booking_deadline_minutes integer;
  v_is_individual boolean;
  v_assigned_client_id uuid;
  v_booked_count integer;
  v_booking_id uuid;
  v_total_entries integer;
  v_used_entries integer;
  v_remaining_entries integer;
  v_reactivate_booking uuid;
  v_sub subscriptions%rowtype;
  v_plan plans%rowtype;
  v_activity_id uuid;
  v_has_plan_activities boolean;
  v_window jsonb;
BEGIN
  -- Staff check
  IF NOT public.is_staff() THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
  END IF;

  -- Validate client
  SELECT * INTO v_client
  FROM public.clients
  WHERE id = p_client_id AND deleted_at IS NULL;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
  END IF;

  -- Percorso dell'associazione (08/12/2026): domanda → ammissione → quota → attività. Con
  -- l'interruttore acceso prenota solo chi è sociə ammessə con la quota dell'anno versata.
  -- Le prove gratuite passano da book_trial_lesson / staff_book_trial.
  IF "internal"."member_gate_response"(p_client_id) IS NOT NULL THEN
    RETURN "internal"."member_gate_response"(p_client_id);
  END IF;

  -- Lock lesson and get activity_id
  SELECT l.capacity, l.starts_at, l.booking_deadline_minutes, l.is_individual, l.assigned_client_id, l.activity_id
  INTO v_capacity, v_starts_at, v_booking_deadline_minutes, v_is_individual, v_assigned_client_id, v_activity_id
  FROM public.lessons l
  WHERE l.id = p_lesson_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'LESSON_NOT_FOUND');
  END IF;

  -- Individual lesson checks
  IF v_is_individual THEN
    IF v_assigned_client_id IS NULL THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'LESSON_NOT_ASSIGNED');
    END IF;
    IF v_assigned_client_id != p_client_id THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_ASSIGNED');
    END IF;
  END IF;

  -- Check if already booked
  IF EXISTS (
    SELECT 1 FROM public.bookings
    WHERE lesson_id = p_lesson_id AND client_id = p_client_id AND status = 'booked'
  ) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
  END IF;

  -- Existing canceled booking to reactivate
  SELECT id INTO v_reactivate_booking
  FROM public.bookings
  WHERE lesson_id = p_lesson_id
    AND client_id = p_client_id
    AND status = 'canceled'
  LIMIT 1;

  -- Capacity for public lessons. Un posto offerto a chi è in lista d'attesa è occupato.
  IF NOT v_is_individual THEN
    SELECT COUNT(*) INTO v_booked_count
    FROM public.bookings
    WHERE lesson_id = p_lesson_id
      AND status = 'booked';
    IF v_booked_count + "internal"."waitlist_seats_held"(p_lesson_id, p_client_id) >= v_capacity THEN
      RETURN "internal"."full_response"(p_lesson_id, p_client_id, v_booked_count, v_capacity);
    END IF;
  END IF;

  -- Validate subscription if provided: valid on lesson date
  IF p_subscription_id IS NOT NULL THEN
    SELECT * INTO v_sub
    FROM public.subscriptions
    WHERE id = p_subscription_id
      AND client_id = p_client_id
      AND status = 'active'
      AND deleted_at IS NULL
      AND (v_starts_at AT TIME ZONE 'Europe/Rome')::date BETWEEN started_at::date AND expires_at::date
    FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'SUBSCRIPTION_NOT_FOUND_OR_INACTIVE');
    END IF;

    SELECT * INTO v_plan FROM public.plans WHERE id = v_sub.plan_id;

    -- Validate discipline coverage
    SELECT EXISTS(
      SELECT 1 FROM public.plan_activities pa WHERE pa.plan_id = v_sub.plan_id
    ) INTO v_has_plan_activities;

    IF v_has_plan_activities THEN
      IF NOT EXISTS (
        SELECT 1 FROM public.plan_activities pa
        WHERE pa.plan_id = v_sub.plan_id
          AND pa.activity_id = v_activity_id
      ) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'SUBSCRIPTION_DISCIPLINE_MISMATCH');
      END IF;
    END IF;

    v_total_entries := COALESCE(v_sub.custom_entries, v_plan.entries);
    IF v_total_entries IS NOT NULL THEN
      SELECT COALESCE(SUM(delta), 0) INTO v_used_entries
      FROM public.subscription_usages
      WHERE subscription_id = v_sub.id;
      v_remaining_entries := v_total_entries + v_used_entries;
      IF v_remaining_entries <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NO_ENTRIES_LEFT');
      END IF;
    END IF;

    -- D5 (sessione 9): come in book_lesson
    v_window := "internal"."first_entry_window_problem"(v_sub.id, (v_starts_at AT TIME ZONE 'Europe/Rome')::date);
    IF v_window IS NOT NULL THEN
      RETURN v_window;
    END IF;
  END IF;

  -- Create or reactivate booking
  IF v_reactivate_booking IS NOT NULL THEN
    UPDATE public.bookings
    SET status = 'booked',
        created_at = now(),
        subscription_id = p_subscription_id,
        is_trial = false
    WHERE id = v_reactivate_booking;
    v_booking_id := v_reactivate_booking;
  ELSE
    -- Insert with ON CONFLICT for race condition safety
    INSERT INTO public.bookings (lesson_id, client_id, subscription_id, status)
    VALUES (p_lesson_id, p_client_id, p_subscription_id, 'booked')
    ON CONFLICT (lesson_id, client_id) WHERE status = 'booked' AND client_id IS NOT NULL
    DO NOTHING
    RETURNING id INTO v_booking_id;

    IF v_booking_id IS NULL THEN
      -- Race condition: another request inserted just before us
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;
  END IF;

  -- Usage accounting: track ALL subscriptions (including unlimited)
  IF p_subscription_id IS NOT NULL THEN
    -- For reactivation: clean up old usage records first
    IF v_reactivate_booking IS NOT NULL THEN
      -- Delete the cancel restore (+1) if exists
      DELETE FROM public.subscription_usages
      WHERE booking_id = v_reactivate_booking AND delta = +1;

      -- Delete the old booking usage (-1) - required for unique constraint
      -- and to ensure correct subscription_id
      DELETE FROM public.subscription_usages
      WHERE booking_id = v_reactivate_booking AND delta = -1;
    END IF;

    -- Always create new usage record with current subscription
    INSERT INTO public.subscription_usages (subscription_id, booking_id, delta, reason)
    VALUES (p_subscription_id, v_booking_id, -1, 'BOOK');
  END IF;

  RETURN jsonb_build_object('ok', true, 'reason', 'BOOKED', 'booking_id', v_booking_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.book_event(p_event_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_member_gate text;
  v_user_id uuid := auth.uid();
  v_my_client_id uuid;
  v_event public.events%ROWTYPE;
  v_booked_count integer;
  v_booking_id uuid;
  v_reactivate_booking_id uuid;
BEGIN
  IF v_user_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'NOT_AUTHENTICATED');
  END IF;

  v_my_client_id := public.get_my_client_id();

  -- Una scheda archiviata dallo staff non prenota più dall'app.
  IF v_my_client_id IS NOT NULL AND "internal"."client_is_archived"(v_my_client_id) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
  END IF;

  -- Percorso dell'associazione (08/12/2026): gli eventi gratuiti sono aperti a tuttə; per quelli
  -- a pagamento serve essere sociə ammessə con la quota dell'anno versata.
  IF COALESCE((SELECT e.price_cents FROM public.events e WHERE e.id = p_event_id), 0) > 0
     AND "internal"."member_gate_response"(v_my_client_id) IS NOT NULL THEN
    RETURN "internal"."member_gate_response"(v_my_client_id);
  END IF;

  -- Lock event row per prevenire race conditions
  SELECT * INTO v_event FROM public.events WHERE id = p_event_id FOR UPDATE;

  IF NOT FOUND OR v_event.deleted_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'EVENT_NOT_FOUND');
  END IF;

  IF v_event.is_active IS NOT TRUE THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'EVENT_NOT_ACTIVE');
  END IF;

  -- Sessione 9: a un evento finito non ci si iscrive più
  IF "internal"."event_concluded"(v_event.starts_at, v_event.ends_at) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'EVENT_CONCLUDED');
  END IF;

  -- Verifica che non sia già prenotato
  -- client_id è la fonte di verità: se l'utente ha un client_id, controlla solo quello
  IF v_my_client_id IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM public.event_bookings
      WHERE event_id = p_event_id AND client_id = v_my_client_id AND status = 'booked'
    ) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;
  ELSE
    IF EXISTS (
      SELECT 1 FROM public.event_bookings
      WHERE event_id = p_event_id AND user_id = v_user_id AND client_id IS NULL AND status = 'booked'
    ) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;
  END IF;

  -- Cerca se esiste una prenotazione cancellata da riattivare
  IF v_my_client_id IS NOT NULL THEN
    SELECT id INTO v_reactivate_booking_id
    FROM public.event_bookings
    WHERE event_id = p_event_id AND client_id = v_my_client_id AND status = 'canceled'
    LIMIT 1
    FOR UPDATE;
  ELSE
    SELECT id INTO v_reactivate_booking_id
    FROM public.event_bookings
    WHERE event_id = p_event_id AND user_id = v_user_id AND client_id IS NULL AND status = 'canceled'
    LIMIT 1
    FOR UPDATE;
  END IF;

  -- Capienza (se impostata), sempre: anche riattivando, il posto disdetto può essere stato preso
  -- da un'altra persona nel frattempo (sessione 9; prima la riattivazione saltava il controllo)
  IF v_event.capacity IS NOT NULL THEN
    SELECT count(*) INTO v_booked_count
    FROM public.event_bookings
    WHERE event_id = p_event_id
      AND status IN ('booked', 'attended', 'no_show');

    IF v_booked_count >= v_event.capacity THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'FULL');
    END IF;
  END IF;

  -- Riattiva prenotazione esistente o crea nuova
  -- client_id è la fonte di verità: se disponibile, usare SEMPRE client_id (user_id = NULL)
  IF v_reactivate_booking_id IS NOT NULL THEN
    UPDATE public.event_bookings
    SET status = 'booked',
        created_at = now()
    WHERE id = v_reactivate_booking_id;
    v_booking_id := v_reactivate_booking_id;
  ELSE
    INSERT INTO public.event_bookings (event_id, user_id, client_id, status)
    VALUES (
      p_event_id,
      CASE WHEN v_my_client_id IS NOT NULL THEN NULL ELSE v_user_id END,
      v_my_client_id,
      'booked'
    )
    RETURNING id INTO v_booking_id;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'reason', 'BOOKED',
    'booking_id', v_booking_id
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.staff_book_event(p_event_id uuid, p_client_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_member_gate text;
  v_staff_id uuid := auth.uid();
  v_capacity integer;
  v_starts_at timestamptz;
  v_now timestamptz := now();
  v_booked_count integer;
  v_booking_id uuid;
  v_event_deleted_at timestamptz;
  v_client_deleted_at timestamptz;
  v_reactivate_booking_id uuid;
  v_client_profile_id uuid;
BEGIN
  -- Check if user is staff
  IF NOT public.is_staff() THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'UNAUTHORIZED');
  END IF;

  -- Lock event row
  SELECT 
    capacity, 
    starts_at, 
    deleted_at
  INTO 
    v_capacity, 
    v_starts_at, 
    v_event_deleted_at
  FROM public.events
  WHERE id = p_event_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'EVENT_NOT_FOUND');
  END IF;

  -- Verifica soft delete evento
  IF v_event_deleted_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'EVENT_NOT_FOUND');
  END IF;

  -- Verifica che l'evento sia attivo
  IF NOT EXISTS (
    SELECT 1 FROM public.events 
    WHERE id = p_event_id AND is_active = true
  ) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'EVENT_NOT_ACTIVE');
  END IF;

  -- Verifica che il cliente esista e non sia soft-deleted
  SELECT deleted_at, profile_id
  INTO v_client_deleted_at, v_client_profile_id
  FROM public.clients
  WHERE id = p_client_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
  END IF;

  IF v_client_deleted_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
  END IF;

  -- Percorso dell'associazione (08/12/2026): gli eventi gratuiti sono aperti a tuttə; per quelli
  -- a pagamento serve essere sociə ammessə con la quota dell'anno versata.
  IF COALESCE((SELECT e.price_cents FROM public.events e WHERE e.id = p_event_id), 0) > 0
     AND "internal"."member_gate_response"(p_client_id) IS NOT NULL THEN
    RETURN "internal"."member_gate_response"(p_client_id);
  END IF;

  -- Verifica che non sia già prenotato dal cliente (solo prenotazioni attive)
  -- Se il cliente ha un account, controlla sia client_id che user_id (profile_id)
  IF v_client_profile_id IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM public.event_bookings
      WHERE event_id = p_event_id
        AND (
          client_id = p_client_id OR
          user_id = v_client_profile_id
        )
        AND status = 'booked'
    ) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;
  ELSE
    IF EXISTS (
      SELECT 1 FROM public.event_bookings
      WHERE event_id = p_event_id
        AND client_id = p_client_id
        AND status = 'booked'
    ) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_BOOKED');
    END IF;
  END IF;

  -- Cerca se esiste una prenotazione cancellata da riattivare
  -- Se il cliente ha un account, controlla sia client_id che user_id (profile_id)
  IF v_client_profile_id IS NOT NULL THEN
    SELECT id
    INTO v_reactivate_booking_id
    FROM public.event_bookings
    WHERE event_id = p_event_id
      AND (
        client_id = p_client_id OR
        user_id = v_client_profile_id
      )
      AND status = 'canceled'
    FOR UPDATE
    LIMIT 1;
  ELSE
    SELECT id
    INTO v_reactivate_booking_id
    FROM public.event_bookings
    WHERE event_id = p_event_id
      AND client_id = p_client_id
      AND status = 'canceled'
    FOR UPDATE
    LIMIT 1;
  END IF;

  -- Verifica capacità (se impostata)
  -- Se stiamo riattivando, la capacità è già stata "liberata" quando è stata cancellata
  -- quindi non dobbiamo verificare di nuovo. Se creiamo una nuova prenotazione, verifichiamo.
  IF v_reactivate_booking_id IS NULL AND v_capacity IS NOT NULL THEN
    SELECT count(*) INTO v_booked_count
    FROM public.event_bookings
    WHERE event_id = p_event_id
      AND status IN ('booked', 'attended', 'no_show');

    IF v_booked_count >= v_capacity THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'FULL');
    END IF;
  END IF;

  -- Riattiva prenotazione esistente o crea nuova
  IF v_reactivate_booking_id IS NOT NULL THEN
    -- Riattiva prenotazione cancellata
    -- Mantiene il client_id o user_id originale dalla prenotazione cancellata
    UPDATE public.event_bookings
    SET status = 'booked',
        created_at = now()
    WHERE id = v_reactivate_booking_id;
    v_booking_id := v_reactivate_booking_id;
  ELSE
    -- Crea nuova prenotazione con client_id
    INSERT INTO public.event_bookings (event_id, user_id, client_id, status)
    VALUES (p_event_id, NULL, p_client_id, 'booked')
    RETURNING id INTO v_booking_id;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'reason', 'BOOKED',
    'booking_id', v_booking_id
  );
END;
$function$;

CREATE OR REPLACE FUNCTION "public"."staff_update_booking_status"(p_booking_id uuid, p_status "public"."booking_status")
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
    v_member_gate text;
    v_booking bookings%ROWTYPE;
BEGIN
    IF NOT is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    SELECT * INTO v_booking FROM bookings WHERE id = p_booking_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'BOOKING_NOT_FOUND');
    END IF;

    IF p_status NOT IN ('booked', 'attended', 'no_show', 'canceled') THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_STATUS');
    END IF;

    -- Una prenotazione disdetta ha già restituito l'ingresso e liberato il posto: per rimetterla si
    -- prenota di nuovo (controllo dei posti e dell'abbonamento), non si cambia lo stato.
    IF v_booking.status = 'canceled' AND p_status <> 'canceled' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'BOOKING_CANCELED');
    END IF;

    -- La prova gratuita è aperta a chi non è sociə: la sua presenza si segna sempre (08/12/2026)
    IF p_status = 'attended' AND "internal"."members_only_enabled"()
       AND NOT COALESCE(v_booking.is_trial, false) THEN
        v_member_gate := "internal"."member_booking_status"(v_booking.client_id);
        IF v_member_gate NOT IN ('ok', 'fee_due_grace') THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'MEMBERSHIP_NOT_APPROVED', 'member_status', v_member_gate);
        END IF;
    END IF;

    UPDATE bookings SET status = p_status WHERE id = p_booking_id;

    RETURN jsonb_build_object('ok', true, 'reason', 'UPDATED', 'booking_id', p_booking_id);
END;
$$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Quota solo dopo l'ammissione; incassi di attività solo da sociə in regola
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "public"."prepare_my_fee_payment"("p_year" integer DEFAULT NULL)
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_client_id uuid;
    v_year      integer := COALESCE(p_year, EXTRACT(YEAR FROM (now() AT TIME ZONE 'Europe/Rome'))::integer);
    v_year_row  public.association_years%ROWTYPE;
    v_fee       public.member_fees%ROWTYPE;
    v_app       public.member_applications%ROWTYPE;
    v_member    public.members%ROWTYPE;
    v_email     text;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_AUTHENTICATED');
    END IF;

    IF NOT "internal"."payments_enabled"() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'PAYMENTS_DISABLED');
    END IF;

    v_client_id := public.get_my_client_id();
    IF v_client_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NO_APPLICATION');
    END IF;

    SELECT * INTO v_year_row FROM public.association_years WHERE year = v_year;
    IF NOT FOUND OR v_year_row.is_open = false THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'YEAR_NOT_OPEN');
    END IF;

    -- Dal 08/12/2026 la quota la paga solo chi è sociə ammessə: prima della delibera del Consiglio
    -- Direttivo nessun pagamento (sarebbe un'entrata commerciale).
    SELECT * INTO v_member FROM public.members WHERE client_id = v_client_id;
    SELECT * INTO v_app FROM public.member_applications
     WHERE client_id = v_client_id AND status IN ('pending', 'approved')
     ORDER BY submitted_at DESC LIMIT 1;

    IF NOT (v_member.id IS NOT NULL AND v_member.status = 'active') THEN
        IF v_app.id IS NOT NULL AND v_app.status = 'pending' THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'PENDING_ADMISSION');
        END IF;
        RETURN jsonb_build_object('ok', false, 'reason', 'NO_APPLICATION');
    END IF;

    -- L'importo lo delibera il Consiglio Direttivo (A8): finché non c'è, online non si paga
    IF v_year_row.fee_cents IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'FEE_AMOUNT_NOT_SET', 'year', v_year);
    END IF;
    IF v_year_row.fee_cents = 0 THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOTHING_TO_PAY', 'year', v_year);
    END IF;

    SELECT * INTO v_fee FROM public.member_fees
     WHERE client_id = v_client_id AND year = v_year
       FOR UPDATE;

    IF FOUND THEN
        IF v_fee.status = 'paid' THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'FEE_ALREADY_PAID', 'year', v_year);
        END IF;
        IF v_fee.status = 'waived' THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'FEE_WAIVED', 'year', v_year);
        END IF;
        -- `due`, oppure `refunded` (domanda respinta e poi ripresentata): l'importo è quello deliberato
        UPDATE public.member_fees SET amount_cents = v_year_row.fee_cents
         WHERE id = v_fee.id AND amount_cents IS DISTINCT FROM v_year_row.fee_cents;
    ELSE
        INSERT INTO public.member_fees (client_id, year, amount_cents, status)
        VALUES (v_client_id, v_year, v_year_row.fee_cents, 'due')
        RETURNING * INTO v_fee;
    END IF;

    SELECT COALESCE(NULLIF(btrim(v_app.email), ''), NULLIF(btrim(c.email), ''), p.email)
      INTO v_email
      FROM public.clients c
      LEFT JOIN public.profiles p ON p.id = auth.uid()
     WHERE c.id = v_client_id;

    RETURN jsonb_build_object(
        'ok', true,
        'member_fee_id', v_fee.id,
        'client_id', v_client_id,
        'year', v_year,
        'amount_cents', v_year_row.fee_cents,
        'email', v_email
    );
END;
$$;

CREATE OR REPLACE FUNCTION "public"."staff_pay_member_fee"(
    "p_client_id" "uuid",
    "p_year" integer,
    "p_amount_cents" integer DEFAULT NULL,
    "p_method" "public"."payment_method" DEFAULT 'cash'::"public"."payment_method",
    "p_occurred_on" "date" DEFAULT NULL,
    "p_issue_receipt" boolean DEFAULT true,
    "p_note" "text" DEFAULT NULL
) RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_year_row  public.association_years%ROWTYPE;
    v_fee       public.member_fees%ROWTYPE;
    v_amount    integer;
    v_payment   jsonb;
BEGIN
    IF NOT public.is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.clients WHERE id = p_client_id AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
    END IF;

    -- Dal 08/12/2026 la quota si incassa solo da sociə ammessə, anche dallo staff
    IF NOT EXISTS (SELECT 1 FROM public.members WHERE client_id = p_client_id AND status = 'active') THEN
        RETURN jsonb_build_object('ok', false, 'reason',
            CASE WHEN EXISTS (SELECT 1 FROM public.member_applications
                               WHERE client_id = p_client_id AND status = 'pending')
                 THEN 'PENDING_ADMISSION' ELSE 'NOT_A_MEMBER' END);
    END IF;

    SELECT * INTO v_year_row FROM public.association_years WHERE year = p_year;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'YEAR_NOT_FOUND');
    END IF;
    IF v_year_row.is_open = false THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'YEAR_NOT_OPEN');
    END IF;

    -- L'importo lo delibera il Consiglio Direttivo (A8). Finché è NULL si può comunque incassare
    -- indicandolo a mano, ma non si inventa.
    v_amount := COALESCE(p_amount_cents, v_year_row.fee_cents);
    IF v_amount IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'FEE_AMOUNT_NOT_SET');
    END IF;
    IF v_amount <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_AMOUNT');
    END IF;

    SELECT * INTO v_fee FROM public.member_fees
     WHERE client_id = p_client_id AND year = p_year
       FOR UPDATE;

    IF FOUND THEN
        IF v_fee.status = 'paid' THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'FEE_ALREADY_PAID', 'fee_id', v_fee.id);
        END IF;
        IF v_fee.status = 'waived' THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'FEE_WAIVED', 'fee_id', v_fee.id);
        END IF;
        -- `due`, oppure `refunded` (domanda respinta e poi ripresentata): si paga di nuovo
        UPDATE public.member_fees
           SET amount_cents = v_amount,
               note = COALESCE(NULLIF(btrim(COALESCE(p_note, '')), ''), note)
         WHERE id = v_fee.id;
    ELSE
        INSERT INTO public.member_fees (client_id, year, amount_cents, status, note, created_by)
        VALUES (p_client_id, p_year, v_amount, 'due',
                NULLIF(btrim(COALESCE(p_note, '')), ''), auth.uid())
        RETURNING * INTO v_fee;
    END IF;

    -- Stesso gesto di ogni altro incasso: `staff_register_payment` segna la quota come pagata e
    -- collega la transazione. Tutto nella stessa transazione del database: o riesce tutto o niente.
    v_payment := public.staff_register_payment(jsonb_build_object(
        'client_id', p_client_id,
        'kind', 'membership_fee',
        'amount_cents', v_amount,
        'method', p_method,
        'source', 'studio',
        'status', 'paid',
        'occurred_on', COALESCE(p_occurred_on, CURRENT_DATE),
        'member_fee_id', v_fee.id,
        'description', 'Quota associativa ' || p_year::text,
        'note', p_note,
        'issue_receipt', p_issue_receipt,
        'causale', 'Quota associativa ' || p_year::text
    ));

    IF COALESCE((v_payment->>'ok')::boolean, false) = false THEN
        RAISE EXCEPTION 'staff_register_payment ha rifiutato la quota: %', v_payment->>'reason';
    END IF;

    RETURN jsonb_build_object(
        'ok', true, 'reason', 'PAID',
        'fee_id', v_fee.id,
        'amount_cents', v_amount,
        'transaction_id', v_payment->>'transaction_id',
        'receipt', v_payment->'receipt'
    );
END;
$$;

CREATE OR REPLACE FUNCTION "public"."staff_register_payment"("p_payload" "jsonb")
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_tx_id         uuid;
    v_kind          public.transaction_kind;
    v_status        public.transaction_status;
    v_client_id     uuid := NULLIF(p_payload->>'client_id', '')::uuid;
    v_member_fee_id uuid := NULLIF(p_payload->>'member_fee_id', '')::uuid;
    v_amount        integer := (p_payload->>'amount_cents')::integer;
    v_voce          text := NULLIF(btrim(COALESCE(p_payload->>'rendiconto_voce', '')), '');
    v_receipt       jsonb := NULL;
    v_gate          jsonb;
BEGIN
    IF NOT public.is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    IF v_amount IS NULL OR v_amount <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_AMOUNT');
    END IF;

    IF v_voce IS NOT NULL THEN
        IF NOT public.can_access_finance() THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'NOT_FINANCE');
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.rendiconto_voci WHERE code = v_voce AND kind = 'entrata') THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_VOCE');
        END IF;
    END IF;

    v_kind   := COALESCE(NULLIF(p_payload->>'kind', ''), 'other')::public.transaction_kind;
    v_status := COALESCE(NULLIF(p_payload->>'status', ''), 'paid')::public.transaction_status;

    -- Percorso dell'associazione (08/12/2026): abbonamenti ed eventi si incassano solo da sociə
    -- ammessə con la quota dell'anno versata, anche dallo staff e anche «da saldare».
    IF v_kind IN ('subscription', 'event') THEN
        v_gate := "internal"."member_gate_response"(v_client_id);
        IF v_gate IS NOT NULL THEN
            RETURN v_gate;
        END IF;
    END IF;

    INSERT INTO public.transactions (
        client_id, kind, amount_cents, method, source, status, occurred_on,
        subscription_id, event_booking_id, member_fee_id, booking_id,
        is_commercial, description, note, rendiconto_voce, created_by
    ) VALUES (
        v_client_id, v_kind, v_amount,
        COALESCE(NULLIF(p_payload->>'method', ''), 'cash')::public.payment_method,
        COALESCE(NULLIF(p_payload->>'source', ''), 'studio')::public.transaction_source,
        v_status,
        COALESCE((p_payload->>'occurred_on')::date, CURRENT_DATE),
        NULLIF(p_payload->>'subscription_id', '')::uuid,
        NULLIF(p_payload->>'event_booking_id', '')::uuid,
        v_member_fee_id,
        NULLIF(p_payload->>'booking_id', '')::uuid,
        COALESCE((p_payload->>'is_commercial')::boolean, false),
        NULLIF(btrim(COALESCE(p_payload->>'description', '')), ''),
        NULLIF(btrim(COALESCE(p_payload->>'note', '')), ''),
        v_voce,
        auth.uid()
    )
    RETURNING id INTO v_tx_id;

    -- Se l'incasso è una quota associativa, la quota risulta pagata
    IF v_member_fee_id IS NOT NULL AND v_status = 'paid' THEN
        UPDATE public.member_fees
           SET status = 'paid', paid_at = COALESCE(paid_at, now()), transaction_id = v_tx_id
         WHERE id = v_member_fee_id;
    END IF;

    IF COALESCE((p_payload->>'issue_receipt')::boolean, false) AND v_status = 'paid' THEN
        v_receipt := public.issue_receipt(v_tx_id, NULLIF(btrim(COALESCE(p_payload->>'causale', '')), ''));
    END IF;

    RETURN jsonb_build_object('ok', true, 'reason', 'REGISTERED',
                              'transaction_id', v_tx_id, 'receipt', v_receipt);
END;
$$;

CREATE OR REPLACE FUNCTION "public"."prepare_my_event_payment"("p_event_booking_id" "uuid")
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_client_id uuid;
    v_eb        public.event_bookings%ROWTYPE;
    v_event     public.events%ROWTYPE;
    v_tx        public.transactions%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_AUTHENTICATED');
    END IF;

    IF NOT "internal"."payments_enabled"() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'PAYMENTS_DISABLED');
    END IF;

    v_client_id := public.get_my_client_id();
    IF v_client_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
    END IF;

    SELECT * INTO v_eb FROM public.event_bookings WHERE id = p_event_booking_id;
    IF NOT FOUND OR v_eb.client_id IS DISTINCT FROM v_client_id THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'BOOKING_NOT_FOUND');
    END IF;

    SELECT * INTO v_event FROM public.events WHERE id = v_eb.event_id;
    IF NOT FOUND OR v_event.deleted_at IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'EVENT_NOT_FOUND');
    END IF;

    IF v_eb.status = 'canceled' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'BOOKING_CANCELED');
    END IF;

    -- Dopo l'evento si paga solo se c'eri; una prenotazione mai segnata non resta un debito per sempre
    IF "internal"."event_concluded"(v_event.starts_at, v_event.ends_at) AND v_eb.status <> 'attended' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'EVENT_CONCLUDED');
    END IF;

    -- Gli eventi della gestione precedente non hanno incassi nel registro: niente da chiedere
    IF NOT "internal"."event_in_ledger"(v_event.starts_at) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOTHING_TO_PAY');
    END IF;

    IF "internal"."event_booking_paid"(v_eb.id) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_PAID');
    END IF;

    SELECT * INTO v_tx
      FROM public.transactions
     WHERE event_booking_id = v_eb.id AND refund_of_id IS NULL AND status = 'pending'
     ORDER BY created_at
     LIMIT 1;

    IF FOUND AND NOT "internal"."pending_still_payable"(v_tx.id) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NO_LONGER_DUE');
    END IF;

    IF FOUND THEN
        -- Registrata in studio come "da saldare": si salda quella riga, con il suo importo
        RETURN jsonb_build_object(
            'ok', true, 'kind', 'settlement',
            'client_id', v_client_id,
            'transaction_id', v_tx.id,
            'event_booking_id', v_eb.id,
            'amount_cents', v_tx.amount_cents,
            'title', 'Contributo — ' || v_event.name,
            'email', "internal"."client_payment_email"(v_client_id));
    END IF;

    IF COALESCE(v_event.price_cents, 0) <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOTHING_TO_PAY');
    END IF;

    -- Percorso dell'associazione (08/12/2026): un evento a pagamento si paga solo da sociə ammessə
    -- con la quota dell'anno versata, anche se l'iscrizione è di prima della regola
    IF "internal"."member_gate_response"(v_client_id) IS NOT NULL THEN
        RETURN "internal"."member_gate_response"(v_client_id);
    END IF;

    RETURN jsonb_build_object(
        'ok', true, 'kind', 'event_booking',
        'client_id', v_client_id,
        'event_booking_id', v_eb.id,
        'event_id', v_event.id,
        'amount_cents', v_event.price_cents,
        'title', 'Contributo — ' || v_event.name,
        'starts_at', v_event.starts_at,
        'email', "internal"."client_payment_email"(v_client_id));
END;
$$;

CREATE OR REPLACE FUNCTION "internal"."subscriptions_member_gate"()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
    v_gate jsonb;
BEGIN
    -- Il gestionale crea gli abbonamenti scrivendo nella tabella: il controllo dei soci sta qui.
    -- Solo le scritture dall'API con un utente (staff): il webhook di Stripe gira come service_role
    -- dopo un acquisto già controllato da prepare_my_plan_purchase.
    IF COALESCE(auth.role(), '') <> 'authenticated'
       OR NEW.client_id IS NULL OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    v_gate := "internal"."member_gate_response"(NEW.client_id);
    IF v_gate IS NOT NULL THEN
        RAISE EXCEPTION '%', v_gate->>'reason'
            USING ERRCODE = 'P0001',
                  DETAIL = 'member_status=' || COALESCE(v_gate->>'member_status', ''),
                  HINT = 'Abbonamenti solo per sociə ammessə con la quota dell''anno versata.';
    END IF;
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION "internal"."subscriptions_member_gate"() FROM PUBLIC, "anon", "authenticated";

CREATE TRIGGER "subscriptions_member_gate"
    BEFORE INSERT ON "public"."subscriptions"
    FOR EACH ROW EXECUTE FUNCTION "internal"."subscriptions_member_gate"();

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. Conferma della delibera alla persona (categoria esistente, finora mai accodata)
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "internal"."queue_member_application_decided"()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
    v_channel public.notification_channel;
    v_year    integer := EXTRACT(YEAR FROM "internal"."rome_today"())::integer;
    v_title   text;
    v_body    text;
BEGIN
    IF OLD.status IS NOT DISTINCT FROM NEW.status OR OLD.status <> 'pending'
       OR NEW.status NOT IN ('approved', 'rejected') OR NEW.client_id IS NULL THEN
        RETURN NEW;
    END IF;

    v_channel := "internal"."get_notification_channel"(NEW.client_id, 'member_application_decided');
    IF v_channel IS NULL THEN
        RETURN NEW;
    END IF;

    IF NEW.status = 'approved' THEN
        v_title := 'Benvenutə in Studio Kalòs!';
        v_body  := 'Il Consiglio Direttivo ha accolto la tua domanda di ammissione. Ora puoi versare la '
                || 'quota associativa ' || v_year::text || ' dall''app: da quel momento ti iscrivi alle '
                || 'attività e agli eventi.';
    ELSE
        -- Lo statuto (art. 4) vuole il rifiuto motivato e comunicato
        v_title := 'La tua domanda di ammissione';
        v_body  := 'Il Consiglio Direttivo non ha accolto la tua domanda di ammissione'
                || COALESCE('. Motivo: ' || NULLIF(btrim(NEW.rejection_reason), ''), '')
                || '. Per qualsiasi domanda scrivici: trovi i contatti nell''app.';
    END IF;

    INSERT INTO public.notification_queue (client_id, category, channel, title, body, data, scheduled_for)
    VALUES (NEW.client_id, 'member_application_decided', v_channel, v_title, v_body,
            jsonb_build_object('application_id', NEW.id, 'decision', NEW.status::text), now());

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION "internal"."queue_member_application_decided"() FROM PUBLIC, "anon", "authenticated";

CREATE TRIGGER "member_applications_queue_decided"
    AFTER UPDATE OF "status" ON "public"."member_applications"
    FOR EACH ROW EXECUTE FUNCTION "internal"."queue_member_application_decided"();

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. Lo stato che leggono app e sito: anno in ora italiana, più il cancello del database
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "public"."get_my_membership_status"() RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_client_id uuid;
    v_year      integer := EXTRACT(YEAR FROM "internal"."rome_today"())::integer;
    v_member    public.members%ROWTYPE;
    v_fee       public.member_fees%ROWTYPE;
    v_app       public.member_applications%ROWTYPE;
    v_status    text;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_AUTHENTICATED');
    END IF;

    v_client_id := public.get_my_client_id();
    IF v_client_id IS NULL THEN
        RETURN jsonb_build_object('ok', true, 'status', 'none', 'year', v_year);
    END IF;

    SELECT * INTO v_member FROM public.members WHERE client_id = v_client_id;
    SELECT * INTO v_fee    FROM public.member_fees WHERE client_id = v_client_id AND year = v_year;
    SELECT * INTO v_app    FROM public.member_applications
     WHERE client_id = v_client_id ORDER BY submitted_at DESC LIMIT 1;

    v_status := CASE
        WHEN v_member.id IS NOT NULL AND v_member.status = 'active' THEN 'active'
        WHEN v_member.id IS NOT NULL AND v_member.status = 'ceased' THEN 'ceased'
        WHEN v_app.id IS NOT NULL AND v_app.status = 'pending' THEN 'pending_admission'
        WHEN v_app.id IS NOT NULL AND v_app.status = 'rejected' THEN 'rejected'
        ELSE 'none'
    END;

    RETURN jsonb_build_object(
        'ok', true,
        'status', v_status,
        'year', v_year,
        'member_number', v_member.member_number,
        'admitted_on', v_member.admitted_on,
        'application_id', v_app.id,
        'application_status', v_app.status,
        'fee_status', COALESCE(v_fee.status::text, 'none'),
        'fee_cents', v_fee.amount_cents,
        -- Dal 08/12/2026: cosa può fare (stesso stato del database) e se la regola è accesa
        'member_gate', "internal"."member_booking_status"(v_client_id),
        'members_only', "internal"."members_only_enabled"()
    );
END;
$$;
