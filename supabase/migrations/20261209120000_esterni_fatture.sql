-- Esterni e fatture da emettere (09/12/2026)
--
-- Richiesta dell'utente. Dall'08/12/2026 (migrazione 20261208120000) abbonamenti, lezioni ed eventi
-- a pagamento sono solo per sociə ammessə con la quota dell'anno versata. Chi non vuole iscriversi
-- ora può partecipare lo stesso, come **esterno**:
--   1. solo tramite lo staff dal gestionale, mai dall'app, con il motivo obbligatorio (perché non si
--      iscrive) e i dati completi per la fattura elettronica (Aruba/SDI) già prima della deroga;
--   2. al prezzo dei soci più l'IVA (`association_settings.commercial_vat_percent`, 22% finché
--      l'associazione non è iscritta al RUNTS, poi 0). Il prezzo lo calcola il gestionale con
--      `staff_get_external_pricing`;
--   3. l'incasso è un'entrata commerciale: niente ricevuta associativa, una riga in «Fatture da
--      emettere» (`commercial_invoices`). La fattura la fa a mano l'utente con Aruba, poi la segna
--      come emessa.
-- Rete di sicurezza: ogni incasso di abbonamento o evento di chi non era sociə alla data del
-- pagamento (dal 19/08/2026, inizio del registro) diventa commerciale da solo e finisce nella stessa
-- lista (regola del commercialista del 27/11/2026: conta il giorno, non l'ora).
--
-- Le funzioni dell'app (`book_lesson`, `book_event`, `prepare_my_*`, `lesson_booking_obstacle`,
-- `create_trial_booking`) non cambiano: gli esterni passano solo dallo staff. Le funzioni dello
-- staff cambiate sono copiate dall'ultima definizione (identica alla produzione il 09/12/2026,
-- impronta md5 del corpo) con il solo controllo dei soci modificato.
--
-- Nel rendiconto (Modello D) un incasso commerciale va nella sezione B: `internal.income_voce` dà
-- E-B3 (prestazioni e cessioni a terzi) al posto di E-A7, E-B1 per chi è sociə. Una voce scelta a
-- mano sulla riga vince sempre, come prima.
--
-- migration-lint:allow revoke — reason: le REVOKE riguardano solo le funzioni nuove di questa migrazione, che nascono chiuse.

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. L'IVA per gli esterni
-- ─────────────────────────────────────────────────────────────────────────────

ALTER TABLE "public"."association_settings"
    ADD COLUMN IF NOT EXISTS "commercial_vat_percent" numeric(5,2) DEFAULT 22 NOT NULL;

ALTER TABLE "public"."association_settings"
    ADD CONSTRAINT "association_settings_commercial_vat_percent_range"
    CHECK ("commercial_vat_percent" >= 0 AND "commercial_vat_percent" <= 100);

COMMENT ON COLUMN "public"."association_settings"."commercial_vat_percent" IS
    'IVA aggiunta al prezzo dei soci per gli esterni (entrate commerciali), in percentuale. 22 finché l''associazione non è iscritta al RUNTS; 0 dopo l''iscrizione (09/12/2026).';

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Esterni: chi partecipa senza iscriversi, con la deroga dello staff
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS "public"."external_participants" (
    "client_id"             "uuid"      NOT NULL,
    "reason"                "text"      NOT NULL,
    "billing_name"          "text"      NOT NULL,
    "billing_fiscal_code"   "text"      NOT NULL,
    "billing_street"        "text"      NOT NULL,
    "billing_zip"           "text"      NOT NULL,
    "billing_city"          "text"      NOT NULL,
    "billing_province"      "text"      NOT NULL,
    "billing_email"         "text",
    "starts_on"             "date"      DEFAULT "internal"."rome_today"() NOT NULL,
    "ends_on"               "date",
    "created_by"            "uuid",
    "created_at"            timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at"            timestamp with time zone DEFAULT "now"() NOT NULL,
    "revoked_at"            timestamp with time zone,
    "revoked_by"            "uuid",

    CONSTRAINT "external_participants_pkey" PRIMARY KEY ("client_id"),
    CONSTRAINT "external_participants_client_id_fkey"
        FOREIGN KEY ("client_id") REFERENCES "public"."clients"("id") ON DELETE CASCADE,
    CONSTRAINT "external_participants_reason_not_empty" CHECK (btrim("reason") <> ''),
    CONSTRAINT "external_participants_billing_not_empty"
        CHECK (btrim("billing_name") <> '' AND btrim("billing_street") <> '' AND btrim("billing_city") <> ''),
    CONSTRAINT "external_participants_fiscal_code_format"
        CHECK ("billing_fiscal_code" ~ '^([A-Z0-9]{16}|[0-9]{11})$'),
    CONSTRAINT "external_participants_zip_format" CHECK ("billing_zip" ~ '^[0-9]{5}$'),
    CONSTRAINT "external_participants_province_format" CHECK ("billing_province" ~ '^[A-Z]{2}$'),
    CONSTRAINT "external_participants_dates" CHECK ("ends_on" IS NULL OR "ends_on" >= "starts_on")
);

ALTER TABLE "public"."external_participants" OWNER TO "postgres";

COMMENT ON TABLE "public"."external_participants" IS
    'Esterni (09/12/2026): chi partecipa ad abbonamenti, lezioni ed eventi a pagamento senza iscriversi all''associazione. Deroga data dallo staff dal gestionale, con il motivo e i dati completi per la fattura. Pagano il prezzo dei soci più l''IVA (association_settings.commercial_vat_percent) e ogni loro incasso è un''entrata commerciale. Si scrive solo con staff_set_external_participant e staff_revoke_external_participant.';
COMMENT ON COLUMN "public"."external_participants"."reason" IS
    'Perché la persona non si iscrive (obbligatorio).';
COMMENT ON COLUMN "public"."external_participants"."billing_fiscal_code" IS
    'Codice fiscale (16 caratteri) o partita IVA (11 cifre), in maiuscolo.';
COMMENT ON COLUMN "public"."external_participants"."ends_on" IS
    'Ultimo giorno della deroga; NULL = finché non si revoca.';

CREATE OR REPLACE TRIGGER "external_participants_updated_at"
    BEFORE UPDATE ON "public"."external_participants"
    FOR EACH ROW EXECUTE FUNCTION "internal"."update_updated_at_column"();

ALTER TABLE "public"."external_participants" ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "external_participants_select_staff" ON "public"."external_participants";
CREATE POLICY "external_participants_select_staff" ON "public"."external_participants"
    FOR SELECT TO "authenticated" USING ("public"."is_staff"());

GRANT SELECT ON TABLE "public"."external_participants" TO "authenticated";

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Fatture da emettere: una riga per ogni incasso commerciale
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS "public"."commercial_invoices" (
    "id"                    "uuid"      DEFAULT "gen_random_uuid"() NOT NULL,
    "transaction_id"        "uuid"      NOT NULL,
    "client_id"             "uuid",
    "billing_name"          "text",
    "billing_fiscal_code"   "text",
    "billing_street"        "text",
    "billing_zip"           "text",
    "billing_city"          "text",
    "billing_province"      "text",
    "billing_email"         "text",
    "total_cents"           integer     NOT NULL,
    "vat_percent"           numeric(5,2) NOT NULL,
    "taxable_cents"         integer     NOT NULL,
    "vat_cents"             integer     NOT NULL,
    "status"                "text"      DEFAULT 'to_issue'::"text" NOT NULL,
    "invoice_number"        "text",
    "invoice_date"          "date",
    "issued_by"             "uuid",
    "issued_at"             timestamp with time zone,
    "cancel_reason"         "text",
    "note"                  "text",
    "created_at"            timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at"            timestamp with time zone DEFAULT "now"() NOT NULL,

    CONSTRAINT "commercial_invoices_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "commercial_invoices_transaction_id_key" UNIQUE ("transaction_id"),
    CONSTRAINT "commercial_invoices_transaction_id_fkey"
        FOREIGN KEY ("transaction_id") REFERENCES "public"."transactions"("id") ON DELETE RESTRICT,
    -- Come transactions.client_id: se la scheda si cancella, la fattura resta (con i suoi dati)
    CONSTRAINT "commercial_invoices_client_id_fkey"
        FOREIGN KEY ("client_id") REFERENCES "public"."clients"("id") ON DELETE SET NULL,
    CONSTRAINT "commercial_invoices_status_check"
        CHECK ("status" IN ('to_issue', 'issued', 'canceled')),
    CONSTRAINT "commercial_invoices_amounts"
        CHECK ("total_cents" > 0 AND "taxable_cents" >= 0 AND "vat_cents" >= 0
               AND "taxable_cents" + "vat_cents" = "total_cents"),
    CONSTRAINT "commercial_invoices_vat_percent_range"
        CHECK ("vat_percent" >= 0 AND "vat_percent" <= 100),
    CONSTRAINT "commercial_invoices_issued_has_number"
        CHECK ("status" <> 'issued' OR ("invoice_number" IS NOT NULL AND "invoice_date" IS NOT NULL)),
    CONSTRAINT "commercial_invoices_canceled_has_reason"
        CHECK ("status" <> 'canceled' OR "cancel_reason" IS NOT NULL),
    CONSTRAINT "commercial_invoices_fiscal_code_format"
        CHECK ("billing_fiscal_code" IS NULL OR "billing_fiscal_code" ~ '^([A-Z0-9]{16}|[0-9]{11})$'),
    CONSTRAINT "commercial_invoices_zip_format"
        CHECK ("billing_zip" IS NULL OR "billing_zip" ~ '^[0-9]{5}$'),
    CONSTRAINT "commercial_invoices_province_format"
        CHECK ("billing_province" IS NULL OR "billing_province" ~ '^[A-Z]{2}$')
);

ALTER TABLE "public"."commercial_invoices" OWNER TO "postgres";

COMMENT ON TABLE "public"."commercial_invoices" IS
    'Fatture da emettere (09/12/2026): una riga per ogni incasso commerciale pagato (esterni e rete di sicurezza sui non soci), con i dati di fatturazione copiati dalla scheda dell''esterno e l''IVA scorporata dal totale. La fattura la emette a mano l''associazione (Aruba), poi la segna come emessa. Si legge dalle Finanze, si scrive solo con le funzioni e con il trigger su transactions.';
COMMENT ON COLUMN "public"."commercial_invoices"."total_cents" IS
    'Importo incassato, IVA inclusa. taxable_cents = round(total × 100 / (100 + vat_percent)), vat_cents = total − taxable.';
COMMENT ON COLUMN "public"."commercial_invoices"."status" IS
    'to_issue (da emettere), issued (emessa: numero e data della fattura), canceled (annullata: motivo).';

CREATE INDEX IF NOT EXISTS "idx_commercial_invoices_status" ON "public"."commercial_invoices" ("status");
CREATE INDEX IF NOT EXISTS "idx_commercial_invoices_client" ON "public"."commercial_invoices" ("client_id")
    WHERE "client_id" IS NOT NULL;

CREATE OR REPLACE TRIGGER "commercial_invoices_updated_at"
    BEFORE UPDATE ON "public"."commercial_invoices"
    FOR EACH ROW EXECUTE FUNCTION "internal"."update_updated_at_column"();

ALTER TABLE "public"."commercial_invoices" ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "commercial_invoices_select_finance" ON "public"."commercial_invoices";
CREATE POLICY "commercial_invoices_select_finance" ON "public"."commercial_invoices"
    FOR SELECT TO "authenticated" USING ("public"."can_access_finance"());

GRANT SELECT ON TABLE "public"."commercial_invoices" TO "authenticated";

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. Helper interni
-- ─────────────────────────────────────────────────────────────────────────────

-- Sociə alla data: ammessə entro quel giorno e non ancora cessatə. Conta il giorno, non l'ora
-- (regola del commercialista del 27/11/2026). Stessa regola di `internal.client_is_member_on`, che
-- usano le Finanze: questa la chiama per averne una sola.
CREATE OR REPLACE FUNCTION "internal"."is_member_on"("p_client_id" "uuid", "p_date" "date")
    RETURNS boolean
    LANGUAGE "sql"
    STABLE
    SET "search_path" TO 'public'
    AS $$
    SELECT COALESCE("internal"."client_is_member_on"(p_client_id, p_date), false);
$$;

ALTER FUNCTION "internal"."is_member_on"("uuid", "date") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."is_member_on"("uuid", "date") FROM PUBLIC, "anon", "authenticated";
COMMENT ON FUNCTION "internal"."is_member_on"("uuid", "date") IS
    'Sociə alla data (riga di members con admitted_on <= data e ceased_on nullo o successivo). Conta il giorno, non l''ora (09/12/2026).';

-- La deroga è attiva quel giorno: non revocata, iniziata e non ancora finita.
CREATE OR REPLACE FUNCTION "internal"."external_active"("p_client_id" "uuid", "p_on" "date" DEFAULT "internal"."rome_today"())
    RETURNS boolean
    LANGUAGE "sql"
    STABLE
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.external_participants ep
         WHERE ep.client_id = p_client_id
           AND ep.revoked_at IS NULL
           AND ep.starts_on <= p_on
           AND (ep.ends_on IS NULL OR ep.ends_on >= p_on)
    );
$$;

ALTER FUNCTION "internal"."external_active"("uuid", "date") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."external_active"("uuid", "date") FROM PUBLIC, "anon", "authenticated";
COMMENT ON FUNCTION "internal"."external_active"("uuid", "date") IS
    'La deroga «esterno» della scheda è attiva quel giorno (09/12/2026).';

-- Il controllo dei soci per le funzioni dello staff: un esterno con la deroga attiva passa.
-- `p_on` è il giorno dell'attività (lezione, evento): la deroga deve valere oggi e quel giorno, così
-- «Fino al» non lascia prenotare oltre la sua data.
CREATE OR REPLACE FUNCTION "internal"."staff_gate_response"("p_client_id" "uuid", "p_on" "date" DEFAULT NULL)
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
BEGIN
    IF p_client_id IS NOT NULL AND "internal"."external_active"(p_client_id)
       AND (p_on IS NULL OR p_on <= "internal"."rome_today"()
            OR "internal"."external_active"(p_client_id, p_on)) THEN
        RETURN NULL;
    END IF;
    RETURN "internal"."member_gate_response"(p_client_id);
END;
$$;

ALTER FUNCTION "internal"."staff_gate_response"("uuid", "date") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."staff_gate_response"("uuid", "date") FROM PUBLIC, "anon", "authenticated";
COMMENT ON FUNCTION "internal"."staff_gate_response"("uuid", "date") IS
    'Come member_gate_response, ma NULL (passa) per chi ha la deroga «esterno» attiva oggi e, se dato, il giorno dell''attività. Solo per le funzioni dello staff (09/12/2026).';

-- Un incasso di attività di questa scheda passa dalla deroga: entrata commerciale.
CREATE OR REPLACE FUNCTION "internal"."payment_is_external"("p_client_id" "uuid")
    RETURNS boolean
    LANGUAGE "sql"
    STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
    SELECT p_client_id IS NOT NULL
       AND "internal"."external_active"(p_client_id)
       AND "internal"."member_booking_status"(p_client_id) <> 'ok';
$$;

ALTER FUNCTION "internal"."payment_is_external"("uuid") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."payment_is_external"("uuid") FROM PUBLIC, "anon", "authenticated";
COMMENT ON FUNCTION "internal"."payment_is_external"("uuid") IS
    'Deroga «esterno» attiva e persona non in regola come sociə: un suo incasso di attività è commerciale anche se nel libro soci (per esempio con la quota non versata) (09/12/2026).';

-- Dati di fatturazione: obbligatori, normalizzati e controllati. Restituisce `{ok: false, reason}`
-- oppure `{ok: true, name, fiscal_code, street, zip, city, province, email}`.
CREATE OR REPLACE FUNCTION "internal"."normalize_billing"(
    "p_name" "text",
    "p_fiscal_code" "text",
    "p_street" "text",
    "p_zip" "text",
    "p_city" "text",
    "p_province" "text",
    "p_email" "text"
) RETURNS "jsonb"
    LANGUAGE "plpgsql"
    IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_name      text := NULLIF(btrim(regexp_replace(COALESCE(p_name, ''), '\s+', ' ', 'g')), '');
    v_fiscal    text := NULLIF(upper(regexp_replace(COALESCE(p_fiscal_code, ''), '\s', '', 'g')), '');
    v_street    text := NULLIF(btrim(regexp_replace(COALESCE(p_street, ''), '\s+', ' ', 'g')), '');
    v_zip       text := NULLIF(btrim(COALESCE(p_zip, '')), '');
    v_city      text := NULLIF(btrim(regexp_replace(COALESCE(p_city, ''), '\s+', ' ', 'g')), '');
    v_province  text := NULLIF(upper(btrim(COALESCE(p_province, ''))), '');
    v_email     text := NULLIF(lower(btrim(COALESCE(p_email, ''))), '');
BEGIN
    IF v_name IS NULL OR v_fiscal IS NULL OR v_street IS NULL OR v_zip IS NULL
       OR v_city IS NULL OR v_province IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'BILLING_REQUIRED');
    END IF;
    -- Codice fiscale di una persona (16 caratteri) o partita IVA (11 cifre)
    IF v_fiscal !~ '^([A-Z0-9]{16}|[0-9]{11})$' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_FISCAL_CODE');
    END IF;
    IF v_zip !~ '^[0-9]{5}$' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_ZIP');
    END IF;
    IF v_province !~ '^[A-Z]{2}$' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_PROVINCE');
    END IF;
    IF v_email IS NOT NULL AND v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_EMAIL');
    END IF;
    RETURN jsonb_build_object(
        'ok', true, 'name', v_name, 'fiscal_code', v_fiscal, 'street', v_street, 'zip', v_zip,
        'city', v_city, 'province', v_province, 'email', v_email);
END;
$$;

ALTER FUNCTION "internal"."normalize_billing"("text", "text", "text", "text", "text", "text", "text") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."normalize_billing"("text", "text", "text", "text", "text", "text", "text") FROM PUBLIC, "anon", "authenticated";
COMMENT ON FUNCTION "internal"."normalize_billing"("text", "text", "text", "text", "text", "text", "text") IS
    'Controlla e normalizza i dati per la fattura (nome, codice fiscale o P.IVA, via, CAP, comune, provincia, email facoltativa). Errori: BILLING_REQUIRED, INVALID_FISCAL_CODE, INVALID_ZIP, INVALID_PROVINCE, INVALID_EMAIL (09/12/2026).';

-- La nota che avvisa di una ricevuta associativa già emessa per un incasso commerciale
CREATE OR REPLACE FUNCTION "internal"."commercial_receipt_note"("p_full_number" "text")
    RETURNS "text"
    LANGUAGE "sql"
    IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
    SELECT 'Per questo incasso è già stata emessa la ricevuta associativa n. ' || p_full_number
        || ': da sistemare col commercialista.';
$$;

ALTER FUNCTION "internal"."commercial_receipt_note"("text") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."commercial_receipt_note"("text") FROM PUBLIC, "anon", "authenticated";

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. La rete di sicurezza sugli incassi
-- ─────────────────────────────────────────────────────────────────────────────

-- Prima di scrivere: un abbonamento o un evento pagato da chi non era sociə alla data è
-- un'entrata commerciale (dal 19/08/2026, inizio del registro). Non toglie mai il segno.
CREATE OR REPLACE FUNCTION "internal"."transactions_mark_commercial"()
    RETURNS trigger
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_start date;
BEGIN
    -- Un'entrata commerciale resta tale: nemmeno una modifica diretta della riga toglie il segno
    IF TG_OP = 'UPDATE' AND OLD.is_commercial THEN
        NEW.is_commercial := true;
        RETURN NEW;
    END IF;

    IF NEW.is_commercial OR NEW.refund_of_id IS NOT NULL THEN
        RETURN NEW;
    END IF;

    IF NEW.kind = 'commercial' THEN
        NEW.is_commercial := true;
        RETURN NEW;
    END IF;

    IF NEW.kind NOT IN ('subscription', 'event') OR NEW.client_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT ledger_start_date INTO v_start FROM public.association_settings WHERE id = true;
    IF v_start IS NOT NULL AND NEW.occurred_on < v_start THEN
        RETURN NEW;
    END IF;

    IF NOT "internal"."is_member_on"(NEW.client_id, NEW.occurred_on) THEN
        NEW.is_commercial := true;
    END IF;
    RETURN NEW;
END;
$$;

ALTER FUNCTION "internal"."transactions_mark_commercial"() OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."transactions_mark_commercial"() FROM PUBLIC, "anon", "authenticated";

DROP TRIGGER IF EXISTS "transactions_mark_commercial" ON "public"."transactions";
CREATE TRIGGER "transactions_mark_commercial"
    BEFORE INSERT OR UPDATE OF "status", "client_id", "occurred_on", "kind", "is_commercial" ON "public"."transactions"
    FOR EACH ROW EXECUTE FUNCTION "internal"."transactions_mark_commercial"();

-- Il netto di un incasso: l'importo meno i rimborsi validi (come `internal.recompute_refund_status`,
-- che non conta solo quelli `void`).
CREATE OR REPLACE FUNCTION "internal"."transaction_net_cents"("p_transaction_id" "uuid")
    RETURNS integer
    LANGUAGE "sql"
    STABLE
    SET "search_path" TO 'public'
    AS $$
    SELECT t.amount_cents - COALESCE((
               SELECT SUM(-r.amount_cents)::integer FROM public.transactions r
                WHERE r.refund_of_id = t.id AND r.status <> 'void'), 0)
      FROM public.transactions t WHERE t.id = p_transaction_id;
$$;

ALTER FUNCTION "internal"."transaction_net_cents"("uuid") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."transaction_net_cents"("uuid") FROM PUBLIC, "anon", "authenticated";

-- Una fattura non ancora emessa segue i rimborsi: importo e IVA sul netto; rimborsato tutto, si
-- annulla («Incasso rimborsato»), e torna da emettere se il rimborso poi non riesce. Una fattura già
-- emessa non si tocca: la pagina mostra il rimborso e si sistema a mano (nota di credito).
CREATE OR REPLACE FUNCTION "internal"."sync_commercial_invoice"("p_transaction_id" "uuid")
    RETURNS void
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_inv     public.commercial_invoices%ROWTYPE;
    v_net     integer;
    v_taxable integer;
BEGIN
    SELECT * INTO v_inv FROM public.commercial_invoices WHERE transaction_id = p_transaction_id FOR UPDATE;
    IF NOT FOUND OR v_inv.status = 'issued' THEN
        RETURN;
    END IF;
    IF EXISTS (SELECT 1 FROM public.transactions WHERE id = p_transaction_id AND status = 'void') THEN
        RETURN;
    END IF;
    IF v_inv.status = 'canceled' AND v_inv.cancel_reason IS DISTINCT FROM 'Incasso rimborsato' THEN
        RETURN;
    END IF;

    v_net := COALESCE("internal"."transaction_net_cents"(p_transaction_id), 0);
    IF v_net <= 0 THEN
        IF v_inv.status = 'to_issue' THEN
            UPDATE public.commercial_invoices
               SET status = 'canceled', cancel_reason = 'Incasso rimborsato'
             WHERE id = v_inv.id;
        END IF;
        RETURN;
    END IF;

    v_taxable := round(v_net::numeric * 100 / (100 + v_inv.vat_percent))::integer;
    UPDATE public.commercial_invoices
       SET status = 'to_issue',
           cancel_reason = NULL,
           total_cents = v_net,
           taxable_cents = v_taxable,
           vat_cents = v_net - v_taxable
     WHERE id = v_inv.id
       AND (status <> 'to_issue' OR total_cents <> v_net);
END;
$$;

ALTER FUNCTION "internal"."sync_commercial_invoice"("uuid") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."sync_commercial_invoice"("uuid") FROM PUBLIC, "anon", "authenticated";

-- Dopo: un incasso commerciale pagato ha la sua fattura da emettere, sul netto dei rimborsi;
-- annullato, la fattura non ancora emessa si annulla; un rimborso (riga nuova o annullata) la
-- ricalcola. Una fattura già emessa non si tocca: si sistema a mano (nota di credito).
CREATE OR REPLACE FUNCTION "internal"."transactions_commercial_invoice"()
    RETURNS trigger
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_vat       numeric(5,2);
    v_taxable   integer;
    v_ep        public.external_participants%ROWTYPE;
    v_receipt   text;
    v_net       integer;
BEGIN
    IF NEW.refund_of_id IS NOT NULL THEN
        PERFORM "internal"."sync_commercial_invoice"(NEW.refund_of_id);
        RETURN NULL;
    END IF;

    IF NEW.status = 'void' THEN
        UPDATE public.commercial_invoices
           SET status = 'canceled', cancel_reason = 'Incasso annullato nel registro'
         WHERE transaction_id = NEW.id AND status = 'to_issue';
        RETURN NULL;
    END IF;

    IF NOT NEW.is_commercial THEN
        IF TG_OP = 'UPDATE' THEN
            IF OLD.is_commercial THEN
                UPDATE public.commercial_invoices
                   SET status = 'canceled', cancel_reason = 'L''incasso non è più un''entrata commerciale'
                 WHERE transaction_id = NEW.id AND status = 'to_issue';
            END IF;
        END IF;
        RETURN NULL;
    END IF;

    IF NEW.status NOT IN ('paid', 'partially_refunded', 'refunded') THEN
        RETURN NULL;
    END IF;
    IF EXISTS (SELECT 1 FROM public.commercial_invoices WHERE transaction_id = NEW.id) THEN
        PERFORM "internal"."sync_commercial_invoice"(NEW.id);
        RETURN NULL;
    END IF;

    -- Rimborsato tutto prima che la fattura nascesse: niente da fatturare
    v_net := COALESCE("internal"."transaction_net_cents"(NEW.id), NEW.amount_cents);
    IF v_net <= 0 THEN
        RETURN NULL;
    END IF;

    SELECT commercial_vat_percent INTO v_vat FROM public.association_settings WHERE id = true;
    v_vat := COALESCE(v_vat, 22);
    -- Il totale è IVA inclusa: si scorpora
    v_taxable := round(v_net::numeric * 100 / (100 + v_vat))::integer;

    SELECT * INTO v_ep FROM public.external_participants WHERE client_id = NEW.client_id;

    -- Una ricevuta associativa già emessa (prima della regola, o dal webhook di Stripe) va sistemata
    SELECT full_number INTO v_receipt
      FROM public.receipts WHERE transaction_id = NEW.id AND voided_at IS NULL
     ORDER BY created_at LIMIT 1;

    INSERT INTO public.commercial_invoices (
        transaction_id, client_id,
        billing_name, billing_fiscal_code, billing_street, billing_zip, billing_city,
        billing_province, billing_email,
        total_cents, vat_percent, taxable_cents, vat_cents, note
    ) VALUES (
        NEW.id, NEW.client_id,
        v_ep.billing_name, v_ep.billing_fiscal_code, v_ep.billing_street, v_ep.billing_zip,
        v_ep.billing_city, v_ep.billing_province, v_ep.billing_email,
        v_net, v_vat, v_taxable, v_net - v_taxable,
        CASE WHEN v_receipt IS NOT NULL THEN "internal"."commercial_receipt_note"(v_receipt) END
    )
    ON CONFLICT ("transaction_id") DO NOTHING;

    RETURN NULL;
END;
$$;

ALTER FUNCTION "internal"."transactions_commercial_invoice"() OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."transactions_commercial_invoice"() FROM PUBLIC, "anon", "authenticated";

DROP TRIGGER IF EXISTS "transactions_commercial_invoice" ON "public"."transactions";
CREATE TRIGGER "transactions_commercial_invoice"
    AFTER INSERT OR UPDATE OF "status", "is_commercial", "amount_cents" ON "public"."transactions"
    FOR EACH ROW EXECUTE FUNCTION "internal"."transactions_commercial_invoice"();

-- Il webhook di Stripe emette la ricevuta con questa funzione: su un'entrata commerciale non la
-- emette più (ci va la fattura). Il resto come nella 20260928120200.
CREATE OR REPLACE FUNCTION "internal"."stripe_issue_receipt"("p_transaction_id" "uuid", "p_causale" "text", "p_stripe_payment_id" "uuid")
    RETURNS void
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_receipt jsonb;
BEGIN
    IF EXISTS (SELECT 1 FROM public.transactions WHERE id = p_transaction_id AND is_commercial) THEN
        RETURN;
    END IF;
    v_receipt := "internal"."issue_receipt_core"(p_transaction_id, p_causale, NULL);
    IF COALESCE((v_receipt->>'ok')::boolean, false) = false
       AND COALESCE(v_receipt->>'reason', '') <> 'RECEIPT_ALREADY_ISSUED' THEN
        RAISE EXCEPTION 'Ricevuta non emessa per il pagamento %: %', p_stripe_payment_id, v_receipt->>'reason';
    END IF;
END;
$$;

-- Una ricevuta emessa comunque (prima di questa regola, o da issue_receipt_core chiamata
-- direttamente): la fattura da emettere lo dice.
CREATE OR REPLACE FUNCTION "internal"."receipts_note_commercial"()
    RETURNS trigger
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
BEGIN
    IF NEW.transaction_id IS NULL OR NEW.voided_at IS NOT NULL THEN
        RETURN NULL;
    END IF;
    UPDATE public.commercial_invoices
       SET note = concat_ws(E'\n', note, "internal"."commercial_receipt_note"(NEW.full_number))
     WHERE transaction_id = NEW.transaction_id AND status = 'to_issue';
    RETURN NULL;
END;
$$;

ALTER FUNCTION "internal"."receipts_note_commercial"() OWNER TO "postgres";
REVOKE ALL ON FUNCTION "internal"."receipts_note_commercial"() FROM PUBLIC, "anon", "authenticated";

DROP TRIGGER IF EXISTS "receipts_note_commercial" ON "public"."receipts";
CREATE TRIGGER "receipts_note_commercial"
    AFTER INSERT ON "public"."receipts"
    FOR EACH ROW EXECUTE FUNCTION "internal"."receipts_note_commercial"();

-- ─────────────────────────────────────────────────────────────────────────────
-- 6. Funzioni dello staff: l'esterno con la deroga passa
-- ─────────────────────────────────────────────────────────────────────────────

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
  -- Dal 09/12/2026 passa anche chi partecipa come esterno (deroga dello staff, entrata commerciale).
  IF "internal"."staff_gate_response"(p_client_id,
       (SELECT (l.starts_at AT TIME ZONE 'Europe/Rome')::date FROM public.lessons l WHERE l.id = p_lesson_id)) IS NOT NULL THEN
    RETURN "internal"."staff_gate_response"(p_client_id,
       (SELECT (l.starts_at AT TIME ZONE 'Europe/Rome')::date FROM public.lessons l WHERE l.id = p_lesson_id));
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
  -- Dal 09/12/2026 passa anche chi partecipa come esterno (deroga dello staff, entrata commerciale).
  IF COALESCE((SELECT e.price_cents FROM public.events e WHERE e.id = p_event_id), 0) > 0
     AND "internal"."staff_gate_response"(p_client_id,
           (SELECT (e.starts_at AT TIME ZONE 'Europe/Rome')::date FROM public.events e WHERE e.id = p_event_id)) IS NOT NULL THEN
    RETURN "internal"."staff_gate_response"(p_client_id,
           (SELECT (e.starts_at AT TIME ZONE 'Europe/Rome')::date FROM public.events e WHERE e.id = p_event_id));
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

    -- Dal 09/12/2026 la presenza si segna sempre, anche per chi non è sociə: segnarla non è un
    -- pagamento (decisione dell'utente). Il controllo dei soci sta su prenotazioni e incassi.

    UPDATE bookings SET status = p_status WHERE id = p_booking_id;

    RETURN jsonb_build_object('ok', true, 'reason', 'UPDATED', 'booking_id', p_booking_id);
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
    -- Dal 09/12/2026 passa anche chi partecipa come esterno (deroga dello staff, entrata commerciale).
    IF COALESCE(auth.role(), '') <> 'authenticated'
       OR NEW.client_id IS NULL OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    v_gate := "internal"."staff_gate_response"(NEW.client_id);
    IF v_gate IS NOT NULL THEN
        RAISE EXCEPTION '%', v_gate->>'reason'
            USING ERRCODE = 'P0001',
                  DETAIL = 'member_status=' || COALESCE(v_gate->>'member_status', ''),
                  HINT = 'Abbonamenti solo per sociə ammessə con la quota dell''anno versata.';
    END IF;
    RETURN NEW;
END;
$$;

-- staff_register_payment: con la deroga passa; un incasso commerciale non ha la ricevuta
-- associativa ma la sua fattura da emettere (`commercial`, `invoice_id` nella risposta).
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
    v_commercial    boolean;
    v_invoice_id    uuid;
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
    -- Dal 09/12/2026 passa anche chi partecipa come esterno (deroga dello staff): il suo incasso è
    -- un'entrata commerciale, come quello di chiunque non sia sociə alla data (trigger
    -- transactions_mark_commercial).
    IF v_kind IN ('subscription', 'event') THEN
        v_gate := "internal"."staff_gate_response"(v_client_id);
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
        COALESCE((p_payload->>'is_commercial')::boolean, false)
            OR (v_kind IN ('subscription', 'event') AND "internal"."payment_is_external"(v_client_id)),
        NULLIF(btrim(COALESCE(p_payload->>'description', '')), ''),
        NULLIF(btrim(COALESCE(p_payload->>'note', '')), ''),
        v_voce,
        auth.uid()
    )
    RETURNING id, is_commercial INTO v_tx_id, v_commercial;

    -- Se l'incasso è una quota associativa, la quota risulta pagata
    IF v_member_fee_id IS NOT NULL AND v_status = 'paid' THEN
        UPDATE public.member_fees
           SET status = 'paid', paid_at = COALESCE(paid_at, now()), transaction_id = v_tx_id
         WHERE id = v_member_fee_id;
    END IF;

    -- Un'entrata commerciale non ha la ricevuta associativa: la sua fattura da emettere l'ha creata
    -- il trigger transactions_commercial_invoice (se l'incasso è pagato)
    IF COALESCE((p_payload->>'issue_receipt')::boolean, false) AND v_status = 'paid' AND NOT v_commercial THEN
        v_receipt := public.issue_receipt(v_tx_id, NULLIF(btrim(COALESCE(p_payload->>'causale', '')), ''));
    END IF;

    IF v_commercial THEN
        SELECT id INTO v_invoice_id FROM public.commercial_invoices WHERE transaction_id = v_tx_id;
    END IF;

    RETURN jsonb_build_object('ok', true, 'reason', 'REGISTERED',
                              'transaction_id', v_tx_id, 'receipt', v_receipt,
                              'commercial', v_commercial, 'invoice_id', v_invoice_id);
END;
$$;

-- issue_receipt: un'entrata commerciale vuole la fattura, non la ricevuta associativa
CREATE OR REPLACE FUNCTION "public"."issue_receipt"("p_transaction_id" "uuid", "p_causale" "text" DEFAULT NULL)
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
BEGIN
    IF NOT public.is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    -- Dal 09/12/2026 un'entrata commerciale non ha la ricevuta associativa: va in «Fatture da emettere»
    IF EXISTS (SELECT 1 FROM public.transactions WHERE id = p_transaction_id AND is_commercial) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'COMMERCIAL_NEEDS_INVOICE');
    END IF;

    RETURN "internal"."issue_receipt_core"(p_transaction_id, p_causale, auth.uid());
END;
$$;

-- staff_get_member_statuses: in più `externals`, le deroghe attive oggi fra le schede chieste
CREATE OR REPLACE FUNCTION "public"."staff_get_member_statuses"("p_client_ids" "uuid"[])
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    STABLE
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_statuses jsonb;
    v_externals jsonb;
BEGIN
    IF NOT public.is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    SELECT COALESCE(jsonb_object_agg(ids.client_id, "internal"."member_booking_status"(ids.client_id)), '{}'::jsonb)
      INTO v_statuses
      FROM (SELECT DISTINCT unnest(p_client_ids) AS client_id) ids
     WHERE ids.client_id IS NOT NULL;

    -- Dal 09/12/2026: fra le schede chieste, chi ha oggi la deroga «esterno» (lo stato in `statuses`
    -- resta quello dei soci)
    SELECT COALESCE(jsonb_object_agg(ep.client_id, jsonb_build_object('reason', ep.reason, 'ends_on', ep.ends_on)), '{}'::jsonb)
      INTO v_externals
      FROM public.external_participants ep
     WHERE ep.client_id IN (SELECT unnest(p_client_ids))
       AND "internal"."external_active"(ep.client_id);

    RETURN jsonb_build_object(
        'ok', true,
        'externals', v_externals,
        'members_only', "internal"."members_only_enabled"(),
        'statuses', v_statuses
    );
END;
$$;

-- App: un «da saldare» commerciale si salda solo dallo staff. Con Stripe dall'app il webhook
-- emetterebbe la ricevuta associativa (issue_receipt_core) invece della fattura: prepare_my_settlement
-- e il ramo «da saldare» di prepare_my_event_payment rispondono COMMERCIAL_STAFF_ONLY, e
-- get_my_open_payments non lo elenca fra le cose da pagare.
CREATE OR REPLACE FUNCTION "public"."prepare_my_settlement"("p_transaction_id" "uuid")
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_client_id uuid;
    v_tx        public.transactions%ROWTYPE;
    v_title     text;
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

    SELECT * INTO v_tx FROM public.transactions WHERE id = p_transaction_id;
    IF NOT FOUND OR v_tx.client_id IS DISTINCT FROM v_client_id
       OR v_tx.refund_of_id IS NOT NULL OR v_tx.amount_cents <= 0 THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'TRANSACTION_NOT_FOUND');
    END IF;

    IF v_tx.status <> 'pending' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_PENDING', 'status', v_tx.status);
    END IF;

    IF v_tx.kind NOT IN ('subscription', 'event', 'membership_fee') THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_PAYABLE_ONLINE');
    END IF;

    -- Dal 09/12/2026 un'entrata commerciale si salda solo dallo staff: con Stripe dall'app
    -- nascerebbe la ricevuta associativa invece della fattura
    IF v_tx.is_commercial THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'COMMERCIAL_STAFF_ONLY');
    END IF;

    IF NOT "internal"."pending_still_payable"(v_tx.id) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NO_LONGER_DUE');
    END IF;

    v_title := "internal"."transaction_title"(v_tx.id);

    RETURN jsonb_build_object(
        'ok', true, 'kind', 'settlement',
        'client_id', v_client_id,
        'transaction_id', v_tx.id,
        'transaction_kind', v_tx.kind,
        'amount_cents', v_tx.amount_cents,
        'title', v_title,
        'email', "internal"."client_payment_email"(v_client_id));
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

    -- Dal 09/12/2026 un «da saldare» commerciale si salda solo dallo staff (vedi prepare_my_settlement)
    IF FOUND AND v_tx.is_commercial THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'COMMERCIAL_STAFF_ONLY');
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

CREATE OR REPLACE FUNCTION "public"."get_my_open_payments"()
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_client_id uuid;
    v_items     jsonb;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_AUTHENTICATED');
    END IF;

    v_client_id := public.get_my_client_id();
    IF v_client_id IS NULL THEN
        RETURN jsonb_build_object('ok', true, 'payments_enabled', "internal"."payments_enabled"(), 'items', '[]'::jsonb);
    END IF;

    SELECT COALESCE(jsonb_agg(item ORDER BY item->>'due_on', item->>'title'), '[]'::jsonb) INTO v_items
      FROM (
        -- "Da saldare" registrati in studio
        SELECT jsonb_build_object(
                   'type', 'settlement',
                   'transaction_id', t.id,
                   'kind', t.kind,
                   'amount_cents', t.amount_cents,
                   'title', "internal"."transaction_title"(t.id),
                   'due_on', t.occurred_on,
                   'subscription_id', t.subscription_id,
                   'event_booking_id', t.event_booking_id) AS item
          FROM public.transactions t
         WHERE t.client_id = v_client_id
           AND t.status = 'pending'
           AND t.refund_of_id IS NULL
           AND t.amount_cents > 0
           AND t.kind IN ('subscription', 'event', 'membership_fee')
           AND NOT t.is_commercial  -- dal 09/12/2026: le entrate commerciali le salda solo lo staff
           AND "internal"."pending_still_payable"(t.id)
        UNION ALL
        -- Iscrizioni a eventi con contributo senza nessun incasso (fatte dall'app)
        SELECT jsonb_build_object(
                   'type', 'event_booking',
                   'event_booking_id', eb.id,
                   'event_id', e.id,
                   'kind', 'event',
                   'amount_cents', e.price_cents,
                   'title', 'Contributo — ' || e.name,
                   'due_on', (e.starts_at AT TIME ZONE 'Europe/Rome')::date,
                   'starts_at', e.starts_at)
          FROM public.event_bookings eb
          JOIN public.events e ON e.id = eb.event_id
         WHERE eb.client_id = v_client_id
           AND e.deleted_at IS NULL
           AND COALESCE(e.price_cents, 0) > 0
           AND (eb.status = 'attended'
                OR (eb.status = 'booked' AND NOT "internal"."event_concluded"(e.starts_at, e.ends_at)))
           AND "internal"."event_in_ledger"(e.starts_at)
           AND NOT EXISTS (SELECT 1 FROM public.transactions t
                            WHERE t.event_booking_id = eb.id AND t.refund_of_id IS NULL AND t.status <> 'void')
      ) items;

    RETURN jsonb_build_object('ok', true, 'payments_enabled', "internal"."payments_enabled"(), 'items', v_items);
END;
$$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 7. Le RPC degli esterni (staff)
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "public"."staff_set_external_participant"(
    "p_client_id" "uuid",
    "p_reason" "text",
    "p_billing_name" "text",
    "p_billing_fiscal_code" "text",
    "p_billing_street" "text",
    "p_billing_zip" "text",
    "p_billing_city" "text",
    "p_billing_province" "text",
    "p_billing_email" "text" DEFAULT NULL,
    "p_ends_on" "date" DEFAULT NULL
) RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_today     date := "internal"."rome_today"();
    v_reason    text := NULLIF(btrim(COALESCE(p_reason, '')), '');
    v_billing   jsonb;
    v_row       public.external_participants%ROWTYPE;
BEGIN
    IF NOT public.is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.clients WHERE id = p_client_id AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'CLIENT_NOT_FOUND');
    END IF;

    -- Perché non si iscrive: obbligatorio
    IF v_reason IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'REASON_REQUIRED');
    END IF;

    -- I dati della fattura servono completi prima della deroga
    v_billing := "internal"."normalize_billing"(p_billing_name, p_billing_fiscal_code, p_billing_street,
                                                p_billing_zip, p_billing_city, p_billing_province,
                                                p_billing_email);
    IF NOT (v_billing->>'ok')::boolean THEN
        RETURN v_billing;
    END IF;

    IF p_ends_on IS NOT NULL AND p_ends_on < v_today THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVALID_END_DATE');
    END IF;

    -- Chi è già sociə in regola non ha bisogno della deroga
    IF "internal"."member_booking_status"(p_client_id) = 'ok' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_MEMBER');
    END IF;

    INSERT INTO public.external_participants AS ep (
        client_id, reason, billing_name, billing_fiscal_code, billing_street, billing_zip,
        billing_city, billing_province, billing_email, starts_on, ends_on, created_by
    ) VALUES (
        p_client_id, v_reason, v_billing->>'name', v_billing->>'fiscal_code', v_billing->>'street',
        v_billing->>'zip', v_billing->>'city', v_billing->>'province', v_billing->>'email',
        v_today, p_ends_on, auth.uid()
    )
    ON CONFLICT ("client_id") DO UPDATE
       SET reason              = EXCLUDED.reason,
           billing_name        = EXCLUDED.billing_name,
           billing_fiscal_code = EXCLUDED.billing_fiscal_code,
           billing_street      = EXCLUDED.billing_street,
           billing_zip         = EXCLUDED.billing_zip,
           billing_city        = EXCLUDED.billing_city,
           billing_province    = EXCLUDED.billing_province,
           billing_email       = EXCLUDED.billing_email,
           -- Una deroga revocata riparte da oggi
           starts_on           = CASE WHEN ep.revoked_at IS NOT NULL THEN EXCLUDED.starts_on
                                      ELSE ep.starts_on END,
           ends_on             = EXCLUDED.ends_on,
           revoked_at          = NULL,
           revoked_by          = NULL
    RETURNING * INTO v_row;

    RETURN jsonb_build_object(
        'ok', true, 'reason', 'SAVED',
        'client_id', v_row.client_id,
        'starts_on', v_row.starts_on,
        'ends_on', v_row.ends_on);
END;
$$;

ALTER FUNCTION "public"."staff_set_external_participant"("uuid", "text", "text", "text", "text", "text", "text", "text", "text", "date") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "public"."staff_set_external_participant"("uuid", "text", "text", "text", "text", "text", "text", "text", "text", "date") FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION "public"."staff_set_external_participant"("uuid", "text", "text", "text", "text", "text", "text", "text", "text", "date") TO "authenticated", "service_role";
COMMENT ON FUNCTION "public"."staff_set_external_participant"("uuid", "text", "text", "text", "text", "text", "text", "text", "text", "date") IS
    'Staff: dà (o aggiorna) la deroga «esterno» a una scheda, con il motivo e i dati completi per la fattura. Toglie una revoca. Risposte: SAVED, NOT_STAFF, CLIENT_NOT_FOUND, REASON_REQUIRED, BILLING_REQUIRED, INVALID_FISCAL_CODE, INVALID_ZIP, INVALID_PROVINCE, INVALID_EMAIL, INVALID_END_DATE, ALREADY_MEMBER (09/12/2026).';

CREATE OR REPLACE FUNCTION "public"."staff_revoke_external_participant"("p_client_id" "uuid")
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_row public.external_participants%ROWTYPE;
BEGIN
    IF NOT public.is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    SELECT * INTO v_row FROM public.external_participants WHERE client_id = p_client_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_EXTERNAL');
    END IF;
    IF v_row.revoked_at IS NOT NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_REVOKED');
    END IF;

    -- La riga resta: i dati della fattura servono agli incassi già fatti
    UPDATE public.external_participants
       SET revoked_at = now(), revoked_by = auth.uid()
     WHERE client_id = p_client_id;

    RETURN jsonb_build_object('ok', true, 'reason', 'REVOKED', 'client_id', p_client_id);
END;
$$;

ALTER FUNCTION "public"."staff_revoke_external_participant"("uuid") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "public"."staff_revoke_external_participant"("uuid") FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION "public"."staff_revoke_external_participant"("uuid") TO "authenticated", "service_role";
COMMENT ON FUNCTION "public"."staff_revoke_external_participant"("uuid") IS
    'Staff: toglie la deroga «esterno». Risposte: REVOKED, NOT_STAFF, NOT_EXTERNAL, ALREADY_REVOKED (09/12/2026).';

CREATE OR REPLACE FUNCTION "public"."staff_get_external_pricing"()
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    STABLE
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_vat numeric(5,2);
BEGIN
    IF NOT public.is_staff() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_STAFF');
    END IF;

    SELECT commercial_vat_percent INTO v_vat FROM public.association_settings WHERE id = true;

    RETURN jsonb_build_object('ok', true, 'vat_percent', COALESCE(v_vat, 22));
END;
$$;

ALTER FUNCTION "public"."staff_get_external_pricing"() OWNER TO "postgres";
REVOKE ALL ON FUNCTION "public"."staff_get_external_pricing"() FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION "public"."staff_get_external_pricing"() TO "authenticated", "service_role";
COMMENT ON FUNCTION "public"."staff_get_external_pricing"() IS
    'Staff: la percentuale di IVA da aggiungere al prezzo dei soci per gli esterni: {ok, vat_percent} (09/12/2026).';

-- ─────────────────────────────────────────────────────────────────────────────
-- 8. Le RPC delle fatture da emettere (Finanze)
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION "public"."staff_mark_invoice_issued"(
    "p_invoice_id" "uuid",
    "p_invoice_number" "text",
    "p_invoice_date" "date",
    "p_note" "text" DEFAULT NULL
) RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_inv       public.commercial_invoices%ROWTYPE;
    v_number    text := NULLIF(btrim(COALESCE(p_invoice_number, '')), '');
    v_note      text := NULLIF(btrim(COALESCE(p_note, '')), '');
BEGIN
    IF NOT public.can_access_finance() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_FINANCE');
    END IF;

    SELECT * INTO v_inv FROM public.commercial_invoices WHERE id = p_invoice_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVOICE_NOT_FOUND');
    END IF;
    IF v_inv.status = 'issued' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_ISSUED');
    END IF;
    IF v_inv.status = 'canceled' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVOICE_CANCELED');
    END IF;

    IF v_number IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NUMBER_REQUIRED');
    END IF;
    IF p_invoice_date IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'DATE_REQUIRED');
    END IF;

    -- La fattura elettronica vuole tutti i dati di chi la riceve
    IF v_inv.billing_name IS NULL OR v_inv.billing_fiscal_code IS NULL OR v_inv.billing_street IS NULL
       OR v_inv.billing_zip IS NULL OR v_inv.billing_city IS NULL OR v_inv.billing_province IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'BILLING_INCOMPLETE');
    END IF;

    -- Lo stesso numero non si usa due volte nello stesso anno
    IF EXISTS (SELECT 1 FROM public.commercial_invoices
                WHERE id <> v_inv.id AND status = 'issued'
                  AND lower(invoice_number) = lower(v_number)
                  AND extract(year FROM invoice_date) = extract(year FROM p_invoice_date)) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NUMBER_ALREADY_USED');
    END IF;

    UPDATE public.commercial_invoices
       SET status = 'issued',
           invoice_number = v_number,
           invoice_date = p_invoice_date,
           issued_by = auth.uid(),
           issued_at = now(),
           -- Il gestionale precompila la nota con quella che c'è: questa la sostituisce (NULL la lascia)
           note = CASE WHEN p_note IS NULL THEN note ELSE v_note END
     WHERE id = v_inv.id;

    RETURN jsonb_build_object('ok', true, 'reason', 'ISSUED', 'invoice_id', v_inv.id);
END;
$$;

ALTER FUNCTION "public"."staff_mark_invoice_issued"("uuid", "text", "date", "text") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "public"."staff_mark_invoice_issued"("uuid", "text", "date", "text") FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION "public"."staff_mark_invoice_issued"("uuid", "text", "date", "text") TO "authenticated", "service_role";
COMMENT ON FUNCTION "public"."staff_mark_invoice_issued"("uuid", "text", "date", "text") IS
    'Finanze: segna come emessa una fattura da emettere, con numero e data della fattura fatta con Aruba. Risposte: ISSUED, NOT_FINANCE, INVOICE_NOT_FOUND, ALREADY_ISSUED, INVOICE_CANCELED, NUMBER_REQUIRED, DATE_REQUIRED, BILLING_INCOMPLETE, NUMBER_ALREADY_USED (09/12/2026).';

CREATE OR REPLACE FUNCTION "public"."staff_reopen_invoice"("p_invoice_id" "uuid")
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_inv public.commercial_invoices%ROWTYPE;
BEGIN
    IF NOT public.can_access_finance() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_FINANCE');
    END IF;

    SELECT * INTO v_inv FROM public.commercial_invoices WHERE id = p_invoice_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVOICE_NOT_FOUND');
    END IF;
    IF v_inv.status = 'to_issue' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_ISSUED');
    END IF;
    -- Un incasso annullato non torna da fatturare
    IF EXISTS (SELECT 1 FROM public.transactions WHERE id = v_inv.transaction_id AND status = 'void') THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'TRANSACTION_VOID');
    END IF;

    UPDATE public.commercial_invoices
       SET status = 'to_issue',
           invoice_number = NULL,
           invoice_date = NULL,
           issued_by = NULL,
           issued_at = NULL,
           cancel_reason = NULL
     WHERE id = v_inv.id;
    -- I rimborsi arrivati dopo l'emissione: importo e IVA tornano sul netto
    PERFORM "internal"."sync_commercial_invoice"(v_inv.transaction_id);

    RETURN jsonb_build_object('ok', true, 'reason', 'REOPENED', 'invoice_id', v_inv.id);
END;
$$;

ALTER FUNCTION "public"."staff_reopen_invoice"("uuid") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "public"."staff_reopen_invoice"("uuid") FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION "public"."staff_reopen_invoice"("uuid") TO "authenticated", "service_role";
COMMENT ON FUNCTION "public"."staff_reopen_invoice"("uuid") IS
    'Finanze: rimette «da emettere» una fattura segnata come emessa o annullata per errore (toglie numero, data e motivo). Risposte: REOPENED, NOT_FINANCE, INVOICE_NOT_FOUND, NOT_ISSUED, TRANSACTION_VOID (09/12/2026).';

CREATE OR REPLACE FUNCTION "public"."staff_cancel_invoice"("p_invoice_id" "uuid", "p_reason" "text")
    RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_inv       public.commercial_invoices%ROWTYPE;
    v_reason    text := NULLIF(btrim(COALESCE(p_reason, '')), '');
BEGIN
    IF NOT public.can_access_finance() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_FINANCE');
    END IF;

    IF v_reason IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'REASON_REQUIRED');
    END IF;

    SELECT * INTO v_inv FROM public.commercial_invoices WHERE id = p_invoice_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVOICE_NOT_FOUND');
    END IF;
    -- Una fattura emessa non si annulla da qui: si riapre (era un errore) o si fa la nota di credito
    IF v_inv.status = 'issued' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_ISSUED');
    END IF;
    IF v_inv.status = 'canceled' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_CANCELED');
    END IF;

    UPDATE public.commercial_invoices
       SET status = 'canceled', cancel_reason = v_reason
     WHERE id = v_inv.id;

    RETURN jsonb_build_object('ok', true, 'reason', 'CANCELED', 'invoice_id', v_inv.id);
END;
$$;

ALTER FUNCTION "public"."staff_cancel_invoice"("uuid", "text") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "public"."staff_cancel_invoice"("uuid", "text") FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION "public"."staff_cancel_invoice"("uuid", "text") TO "authenticated", "service_role";
COMMENT ON FUNCTION "public"."staff_cancel_invoice"("uuid", "text") IS
    'Finanze: annulla una fattura da emettere, con il motivo. Risposte: CANCELED, NOT_FINANCE, REASON_REQUIRED, INVOICE_NOT_FOUND, ALREADY_ISSUED, ALREADY_CANCELED (09/12/2026).';

CREATE OR REPLACE FUNCTION "public"."staff_update_invoice_billing"(
    "p_invoice_id" "uuid",
    "p_billing_name" "text",
    "p_billing_fiscal_code" "text",
    "p_billing_street" "text",
    "p_billing_zip" "text",
    "p_billing_city" "text",
    "p_billing_province" "text",
    "p_billing_email" "text" DEFAULT NULL
) RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_inv       public.commercial_invoices%ROWTYPE;
    v_billing   jsonb;
BEGIN
    IF NOT public.can_access_finance() THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'NOT_FINANCE');
    END IF;

    SELECT * INTO v_inv FROM public.commercial_invoices WHERE id = p_invoice_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVOICE_NOT_FOUND');
    END IF;
    -- I dati di una fattura emessa sono quelli della fattura: si cambiano solo riaprendola
    IF v_inv.status = 'issued' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'ALREADY_ISSUED');
    END IF;
    IF v_inv.status = 'canceled' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'INVOICE_CANCELED');
    END IF;

    v_billing := "internal"."normalize_billing"(p_billing_name, p_billing_fiscal_code, p_billing_street,
                                                p_billing_zip, p_billing_city, p_billing_province,
                                                p_billing_email);
    IF NOT (v_billing->>'ok')::boolean THEN
        RETURN v_billing;
    END IF;

    UPDATE public.commercial_invoices
       SET billing_name        = v_billing->>'name',
           billing_fiscal_code = v_billing->>'fiscal_code',
           billing_street      = v_billing->>'street',
           billing_zip         = v_billing->>'zip',
           billing_city        = v_billing->>'city',
           billing_province    = v_billing->>'province',
           billing_email       = v_billing->>'email'
     WHERE id = v_inv.id;

    RETURN jsonb_build_object('ok', true, 'reason', 'SAVED', 'invoice_id', v_inv.id);
END;
$$;

ALTER FUNCTION "public"."staff_update_invoice_billing"("uuid", "text", "text", "text", "text", "text", "text", "text") OWNER TO "postgres";
REVOKE ALL ON FUNCTION "public"."staff_update_invoice_billing"("uuid", "text", "text", "text", "text", "text", "text", "text") FROM PUBLIC, "anon";
GRANT EXECUTE ON FUNCTION "public"."staff_update_invoice_billing"("uuid", "text", "text", "text", "text", "text", "text", "text") TO "authenticated", "service_role";
COMMENT ON FUNCTION "public"."staff_update_invoice_billing"("uuid", "text", "text", "text", "text", "text", "text", "text") IS
    'Finanze: completa o corregge i dati di fatturazione di una fattura da emettere. Risposte: SAVED, NOT_FINANCE, INVOICE_NOT_FOUND, ALREADY_ISSUED, INVOICE_CANCELED, BILLING_REQUIRED, INVALID_FISCAL_CODE, INVALID_ZIP, INVALID_PROVINCE, INVALID_EMAIL (09/12/2026).';

-- ─────────────────────────────────────────────────────────────────────────────
-- 9. Recupero degli incassi passati, per regola
-- ─────────────────────────────────────────────────────────────────────────────

-- Dall'inizio del registro (19/08/2026), gli abbonamenti e gli eventi pagati da chi non era sociə
-- alla data diventano entrate commerciali. Il trigger `transactions_commercial_invoice` crea la loro
-- fattura da emettere; se c'era già la ricevuta associativa, la nota lo dice. Al 09/12/2026 in
-- produzione erano 6 incassi, tutti con la ricevuta.
UPDATE public.transactions t
   SET is_commercial = true
 WHERE t.kind IN ('subscription', 'event')
   AND t.refund_of_id IS NULL
   AND t.client_id IS NOT NULL
   AND NOT t.is_commercial
   AND t.status IN ('paid', 'partially_refunded', 'refunded')
   AND t.occurred_on >= (SELECT s.ledger_start_date FROM public.association_settings s WHERE s.id = true)
   AND NOT "internal"."is_member_on"(t.client_id, t.occurred_on);
