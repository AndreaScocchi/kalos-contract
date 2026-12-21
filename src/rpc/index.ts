import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database, Json } from '../types/database';

/**
 * Risultato della chiamata RPC book_lesson
 */
export type BookLessonResult = {
  ok: boolean;
  /**
   * Dalla v0.3.6: 'SUBSCRIPTION_REQUIRED' se unə cliente prova a prenotare senza abbonamento
   * (senza abbonamento prenota solo lo staff, con `staff_book_lesson`).
   * Dalla v0.3.7: 'OUTSIDE_SUBSCRIPTION_WINDOW' se l'abbonamento parte dal primo ingresso e questa
   * lezione, più vicina, lascerebbe fuori una prenotazione già fatta (vedi `valid_until`).
   */
  reason?: string;
  booking_id?: string | number;
  /** Con 'OUTSIDE_SUBSCRIPTION_WINDOW': la scadenza che avrebbe l'abbonamento e l'ultima prenotazione. */
  valid_until?: string;
  last_entry_on?: string;
  /**
   * Dalla v0.3.3: con reason = 'FULL', true se la lezione ha ancora posti ma sono tenuti per chi è
   * in lista d'attesa e ha ricevuto l'offerta (fino a `offer_expires_at`).
   */
  waitlist_offer?: boolean;
  offer_expires_at?: string;
};

/**
 * Risultato della chiamata RPC cancel_booking
 */
export type CancelBookingResult = {
  ok: boolean;
  reason?: string;
};

/**
 * Parametri per bookLesson
 */
export type BookLessonParams = {
  lessonId: string;
  subscriptionId?: string;
};

/**
 * Parametri per cancelBooking
 */
export type CancelBookingParams = {
  bookingId: string;
};

/**
 * Risultato della chiamata RPC book_event
 */
export type BookEventResult = {
  ok: boolean;
  reason?: string;
  booking_id?: string | number;
};

/**
 * Risultato della chiamata RPC cancel_event_booking
 */
export type CancelEventBookingResult = {
  ok: boolean;
  reason?: string;
};

/**
 * Parametri per bookEvent
 */
export type BookEventParams = {
  eventId: string;
};

/**
 * Parametri per cancelEventBooking
 */
export type CancelEventBookingParams = {
  bookingId: string;
};

/**
 * Parametri per staffBookEvent
 */
export type StaffBookEventParams = {
  eventId: string;
  clientId: string;
};

/**
 * Parametri per staffCancelEventBooking
 */
export type StaffCancelEventBookingParams = {
  bookingId: string;
};

/**
 * Helper per gestire errori dalle chiamate RPC
 */
/**
 * Errore di una chiamata RPC (dalla v0.3.10). Il messaggio resta quello di prima
 * (`RPC <nome> failed: …`), in più porta il codice di PostgREST o di Postgres (`code`, per esempio
 * `42501` permesso negato, `PGRST301` sessione scaduta, `PGRST202` funzione inesistente), così le app
 * possono distinguere un problema di rete da una sessione scaduta o da un permesso mancante.
 */
export class RpcError extends Error {
  readonly rpcName: string;
  readonly code: string | null;
  readonly details: string | null;
  readonly hint: string | null;

  constructor(rpcName: string, message: string, error: any) {
    super(message);
    this.name = 'RpcError';
    this.rpcName = rpcName;
    this.code = typeof error?.code === 'string' ? error.code : null;
    this.details = typeof error?.details === 'string' ? error.details : null;
    this.hint = typeof error?.hint === 'string' ? error.hint : null;
  }
}

function handleRpcError(error: any, rpcName: string): never {
  if (error?.message) {
    throw new RpcError(rpcName, `RPC ${rpcName} failed: ${error.message}`, error);
  }
  if (error?.details) {
    throw new RpcError(rpcName, `RPC ${rpcName} failed: ${error.details}`, error);
  }
  if (error?.hint) {
    throw new RpcError(rpcName, `RPC ${rpcName} failed: ${error.hint}`, error);
  }
  throw new RpcError(rpcName, `RPC ${rpcName} failed with unknown error: ${JSON.stringify(error)}`, error);
}

/**
 * Wrapper tipizzato per la RPC book_lesson.
 * Prenota una lezione con l'abbonamento indicato. Dalla v0.3.6 l'abbonamento è obbligatorio per i
 * clienti: senza, la risposta è `{ ok: false, reason: 'SUBSCRIPTION_REQUIRED' }`.
 * 
 * @param client - Il client Supabase autenticato
 * @param params - Parametri per la prenotazione
 * @returns Promise<BookLessonResult> con ok, reason opzionale, e booking_id se successo
 * @throws Error se la chiamata RPC fallisce
 */
export async function bookLesson(
  client: SupabaseClient<Database>,
  params: BookLessonParams
): Promise<BookLessonResult> {
  const { lessonId, subscriptionId } = params;

  const { data, error } = await client.rpc('book_lesson', {
    p_lesson_id: lessonId,
    p_subscription_id: subscriptionId,
  });

  if (error) {
    handleRpcError(error, 'book_lesson');
  }

  // Assumiamo che la RPC ritorni un oggetto con ok, reason?, booking_id?
  // Se ritorna un array o altro formato, il consumer dovrà adattare i types
  return data as BookLessonResult;
}

/**
 * Wrapper tipizzato per la RPC cancel_booking.
 * Cancella una prenotazione usando l'ID della prenotazione.
 * 
 * @param client - Il client Supabase autenticato
 * @param params - Parametri per la cancellazione
 * @returns Promise<CancelBookingResult> con ok e reason opzionale
 * @throws Error se la chiamata RPC fallisce
 */
export async function cancelBooking(
  client: SupabaseClient<Database>,
  params: CancelBookingParams
): Promise<CancelBookingResult> {
  const { bookingId } = params;

  // Validazione: assicuriamoci che bookingId sia una stringa non vuota
  if (!bookingId || typeof bookingId !== 'string') {
    throw new Error('cancelBooking: bookingId must be a non-empty string');
  }

  // Chiamata RPC con tipo esplicito dal Database
  const { data, error } = await client.rpc('cancel_booking', {
    p_booking_id: bookingId,
  } as Database['public']['Functions']['cancel_booking']['Args']);

  if (error) {
    handleRpcError(error, 'cancel_booking');
  }

  // Assumiamo che la RPC ritorni un oggetto con ok, reason?
  return data as CancelBookingResult;
}

/**
 * Wrapper tipizzato per la RPC book_event.
 * Prenota un evento usando l'ID dell'evento.
 * 
 * @param client - Il client Supabase autenticato
 * @param params - Parametri per la prenotazione
 * @returns Promise<BookEventResult> con ok, reason opzionale, e booking_id se successo
 * @throws Error se la chiamata RPC fallisce
 */
export async function bookEvent(
  client: SupabaseClient<Database>,
  params: BookEventParams
): Promise<BookEventResult> {
  const { eventId } = params;

  const { data, error } = await client.rpc('book_event', {
    p_event_id: eventId,
  });

  if (error) {
    handleRpcError(error, 'book_event');
  }

  return data as BookEventResult;
}

/**
 * Wrapper tipizzato per la RPC cancel_event_booking.
 * Cancella una prenotazione evento usando l'ID della prenotazione.
 * 
 * @param client - Il client Supabase autenticato
 * @param params - Parametri per la cancellazione
 * @returns Promise<CancelEventBookingResult> con ok e reason opzionale
 * @throws Error se la chiamata RPC fallisce
 */
export async function cancelEventBooking(
  client: SupabaseClient<Database>,
  params: CancelEventBookingParams
): Promise<CancelEventBookingResult> {
  const { bookingId } = params;

  if (!bookingId || typeof bookingId !== 'string') {
    throw new Error('cancelEventBooking: bookingId must be a non-empty string');
  }

  const { data, error } = await client.rpc('cancel_event_booking', {
    p_booking_id: bookingId,
  } as Database['public']['Functions']['cancel_event_booking']['Args']);

  if (error) {
    handleRpcError(error, 'cancel_event_booking');
  }

  return data as CancelEventBookingResult;
}

/**
 * Wrapper tipizzato per la RPC staff_book_event.
 * Prenota un evento per un cliente (staff only).
 * 
 * @param client - Il client Supabase autenticato (deve essere staff)
 * @param params - Parametri per la prenotazione
 * @returns Promise<BookEventResult> con ok, reason opzionale, e booking_id se successo
 * @throws Error se la chiamata RPC fallisce
 */
export async function staffBookEvent(
  client: SupabaseClient<Database>,
  params: StaffBookEventParams
): Promise<BookEventResult> {
  const { eventId, clientId } = params;

  const { data, error } = await client.rpc('staff_book_event', {
    p_event_id: eventId,
    p_client_id: clientId,
  });

  if (error) {
    handleRpcError(error, 'staff_book_event');
  }

  return data as BookEventResult;
}

/**
 * Wrapper tipizzato per la RPC staff_cancel_event_booking.
 * Cancella una prenotazione evento (staff only).
 * 
 * @param client - Il client Supabase autenticato (deve essere staff)
 * @param params - Parametri per la cancellazione
 * @returns Promise<CancelEventBookingResult> con ok e reason opzionale
 * @throws Error se la chiamata RPC fallisce
 */
export async function staffCancelEventBooking(
  client: SupabaseClient<Database>,
  params: StaffCancelEventBookingParams
): Promise<CancelEventBookingResult> {
  const { bookingId } = params;

  if (!bookingId || typeof bookingId !== 'string') {
    throw new Error('staffCancelEventBooking: bookingId must be a non-empty string');
  }

  const { data, error } = await client.rpc('staff_cancel_event_booking', {
    p_booking_id: bookingId,
  } as Database['public']['Functions']['staff_cancel_event_booking']['Args']);

  if (error) {
    handleRpcError(error, 'staff_cancel_event_booking');
  }

  return data as CancelEventBookingResult;
}

/**
 * Tipo di feedback (Fase 5 nuova app): momento/oggetto a cui si riferisce.
 */
export type FeedbackKind = 'practice' | 'lesson' | 'onboarding' | 'event';

/**
 * Parametri per submitFeedback.
 * `targetId` è obbligatorio per tutti i kind tranne `onboarding`.
 */
export type SubmitFeedbackParams = {
  kind: FeedbackKind;
  targetId?: string;
  rating?: number;
  comment?: string;
};

/**
 * Risultato della RPC submit_feedback.
 */
export type SubmitFeedbackResult = {
  ok: boolean;
  reason?: string;
  feedback_id?: string;
};

/**
 * Parametri per queueFeedbackRequest (raccolta automatica).
 */
export type QueueFeedbackRequestParams = {
  clientId: string;
  kind: FeedbackKind;
  targetId?: string;
  scheduledFor?: string;
};

/**
 * Risultato della RPC queue_feedback_request.
 */
export type QueueFeedbackRequestResult = {
  ok: boolean;
  reason?: string;
  notification_id?: string;
};

/**
 * Wrapper tipizzato per la RPC submit_feedback.
 * Invia (o aggiorna) un feedback dell'utente autenticato: voto 1–5 e/o commento.
 * Valida lato DB che l'azione su cui si dà feedback sia avvenuta (pratica completata,
 * lezione attended, evento prenotato). Upsert: un feedback per target.
 *
 * @param client - Il client Supabase autenticato
 * @param params - kind, targetId (tranne onboarding), rating?, comment?
 * @returns Promise<SubmitFeedbackResult> con ok, reason opzionale, feedback_id se successo
 * @throws Error se la chiamata RPC fallisce
 */
export async function submitFeedback(
  client: SupabaseClient<Database>,
  params: SubmitFeedbackParams
): Promise<SubmitFeedbackResult> {
  const { kind, targetId, rating, comment } = params;

  const { data, error } = await client.rpc('submit_feedback', {
    p_kind: kind,
    p_target_id: targetId,
    p_rating: rating,
    p_comment: comment,
  });

  if (error) {
    handleRpcError(error, 'submit_feedback');
  }

  return data as SubmitFeedbackResult;
}

/**
 * Wrapper tipizzato per la RPC queue_feedback_request.
 * Accoda una richiesta di feedback (notifica `feedback_request`) per un cliente.
 * Pensata per automazioni e staff; rispetta le preferenze di canale.
 *
 * @param client - Il client Supabase autenticato (staff/service o il cliente stesso)
 * @param params - clientId, kind, targetId?, scheduledFor?
 * @returns Promise<QueueFeedbackRequestResult> con ok, reason opzionale, notification_id se successo
 * @throws Error se la chiamata RPC fallisce
 */
export async function queueFeedbackRequest(
  client: SupabaseClient<Database>,
  params: QueueFeedbackRequestParams
): Promise<QueueFeedbackRequestResult> {
  const { clientId, kind, targetId, scheduledFor } = params;

  const { data, error } = await client.rpc('queue_feedback_request', {
    p_client_id: clientId,
    p_kind: kind,
    p_target_id: targetId,
    p_scheduled_for: scheduledFor,
  });

  if (error) {
    handleRpcError(error, 'queue_feedback_request');
  }

  return data as QueueFeedbackRequestResult;
}

// ─────────────────────────────────────────────────────────────────────────────
// Kalòs Community Pass (tesseramento) — Fase 6 (item B)
// ─────────────────────────────────────────────────────────────────────────────

/**
 * Tipo di vantaggio del Pass (allineato all'enum DB pass_benefit_type).
 */
export type PassBenefitType =
  | 'subscription_discount'
  | 'event_discount'
  | 'community_access'
  | 'priority_booking'
  | 'other';

/**
 * Vantaggio del Pass come restituito da get_my_membership.
 */
export type MembershipBenefit = {
  benefit_type: PassBenefitType;
  value_percent: number | null;
  value_int: number | null;
  label: string | null;
  description: string | null;
};

/**
 * Risultato della RPC get_my_membership: stato del Pass dell'utente autenticato.
 * `has_pass` è true solo se la membership è attiva e non scaduta.
 */
export type GetMyMembershipResult = {
  ok: boolean;
  reason?: string;
  has_pass?: boolean;
  membership?: {
    id: string;
    status: 'active' | 'expired' | 'cancelled';
    started_at: string;
    expires_at: string;
  };
  tier?: {
    id: string;
    name: string;
    description: string | null;
    price_cents: number;
    currency: string;
    validity_days: number;
  };
  benefits?: MembershipBenefit[];
};

/**
 * Parametri per assignMembership (staff).
 */
export type AssignMembershipParams = {
  clientId: string;
  tierId: string;
  /** Data di attivazione (default: oggi lato DB). */
  startedAt?: string;
  /** Prezzo effettivamente pagato in centesimi (default: prezzo del tier). */
  priceCents?: number;
  note?: string;
};

/**
 * Risultato della RPC assign_membership.
 */
export type AssignMembershipResult = {
  ok: boolean;
  reason?: string;
  membership_id?: string;
  expires_at?: string;
};

/**
 * Risultato generico delle RPC di gestione del Pass con solo esito.
 */
export type PassActionResult = {
  ok: boolean;
  reason?: string;
};

/**
 * Wrapper tipizzato per la RPC get_my_membership.
 * Ritorna stato del Community Pass dell'utente autenticato: has_pass (attivo e non scaduto),
 * membership, tier e vantaggi.
 *
 * @param client - Il client Supabase autenticato
 * @returns Promise<GetMyMembershipResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function getMyMembership(
  client: SupabaseClient<Database>
): Promise<GetMyMembershipResult> {
  const { data, error } = await client.rpc('get_my_membership');

  if (error) {
    handleRpcError(error, 'get_my_membership');
  }

  return data as GetMyMembershipResult;
}

/**
 * Wrapper tipizzato per la RPC assign_membership (staff).
 * Assegna il Community Pass a un cliente, calcola la scadenza dal tier e chiude
 * l'eventuale Pass attivo precedente. Usato dal gestionale (assegnazione manuale).
 *
 * @param client - Il client Supabase autenticato (staff)
 * @param params - clientId, tierId, startedAt?, priceCents?, note?
 * @returns Promise<AssignMembershipResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function assignMembership(
  client: SupabaseClient<Database>,
  params: AssignMembershipParams
): Promise<AssignMembershipResult> {
  const { clientId, tierId, startedAt, priceCents, note } = params;

  const { data, error } = await client.rpc('assign_membership', {
    p_client_id: clientId,
    p_tier_id: tierId,
    p_started_at: startedAt,
    p_price_cents: priceCents,
    p_note: note,
  });

  if (error) {
    handleRpcError(error, 'assign_membership');
  }

  return data as AssignMembershipResult;
}

/**
 * Wrapper tipizzato per la RPC cancel_membership (staff).
 * Annulla un Community Pass.
 *
 * @param client - Il client Supabase autenticato (staff)
 * @param membershipId - id della membership da annullare
 * @returns Promise<PassActionResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function cancelMembership(
  client: SupabaseClient<Database>,
  membershipId: string
): Promise<PassActionResult> {
  const { data, error } = await client.rpc('cancel_membership', {
    p_membership_id: membershipId,
  });

  if (error) {
    handleRpcError(error, 'cancel_membership');
  }

  return data as PassActionResult;
}


// ───────────────────────────────────────────────────────────────────────────
// Soci, prove e lista d'attesa (contract v0.3.0, sessione 3 del piano APS)
// ───────────────────────────────────────────────────────────────────────────

/**
 * Stato di una persona rispetto all'iscrizione all'associazione.
 * - `none`               nessuna domanda inviata
 * - `pending_admission`  domanda inviata, in attesa della delibera del Consiglio Direttivo
 * - `active`             sociə a tutti gli effetti
 * - `ceased`             non più sociə
 * - `rejected`           domanda respinta
 */
export type MembershipStatus =
  | 'none'
  | 'pending_admission'
  | 'active'
  | 'ceased'
  | 'rejected';

/** Stato della quota associativa dell'anno in corso. */
export type MemberFeeStatus = 'none' | 'due' | 'paid' | 'waived' | 'refunded';

/**
 * Cosa può fare la persona, deciso dal database (`internal.member_booking_status`). Dal 08/12/2026
 * il percorso è domanda → ammissione → quota → attività:
 * - `ok`                 sociə ammessə con la quota dell'anno versata (o esonerata): prenota e paga
 * - `fee_due_grace`      sociə ammessə, quota dell'anno da versare: può pagare solo la quota
 * - `fee_overdue`        sociə ammessə, quota non versata oltre il termine (decadenza)
 * - `pending_admission`  domanda in attesa della delibera: nessun pagamento
 * - `no_application`, `ceased`
 * - `fee_unpaid`         non esce più dal 08/12/2026 (era: domanda senza quota)
 */
export type MemberGate =
  | 'ok'
  | 'fee_due_grace'
  | 'fee_overdue'
  | 'pending_admission'
  | 'no_application'
  | 'ceased'
  | 'fee_unpaid';

/**
 * Dati della domanda di ammissione. I campi del genitore servono solo per i minorenni. Dal 21/12/2026 il
 * database li vuole tutti (`MISSING_REQUIRED_FIELDS`, `GUARDIAN_REQUIRED`, `INVALID_FISCAL_CODE`, con i
 * campi in `fields`); `fiscalCode` può mancare solo a chi abita all'estero (`addressProvince` «EE»).
 */
export type SubmitMemberApplicationParams = {
  year?: number;
  firstName: string;
  lastName: string;
  birthDate: string;
  fiscalCode?: string;
  birthPlace?: string;
  birthProvince?: string;
  addressStreet?: string;
  addressCity?: string;
  addressZip?: string;
  addressProvince?: string;
  email?: string;
  phone?: string;
  /** Deve essere true: senza accettazione la domanda viene rifiutata. */
  acceptedStatute: boolean;
  /** Deve essere true: senza accettazione la domanda viene rifiutata. */
  acceptedPrivacy: boolean;
  imageRelease?: boolean;
  healthDeclaration?: boolean;
  guardianFullName?: string;
  guardianFiscalCode?: string;
  guardianRelationship?: string;
  guardianEmail?: string;
  guardianPhone?: string;
  guardianConsent?: boolean;
  channel?: 'app' | 'site';
  userAgent?: string;
};

export type SubmitMemberApplicationResult = {
  ok: boolean;
  reason?: string;
  /** I campi mancanti o sbagliati, quando la domanda non è completa. */
  fields?: string[];
  application_id?: string;
  client_id?: string;
  year?: number;
  fee_cents?: number | null;
};

export type GetMyMembershipStatusResult = {
  ok: boolean;
  reason?: string;
  status?: MembershipStatus;
  year?: number;
  member_number?: string | null;
  admitted_on?: string | null;
  application_id?: string | null;
  application_status?: string | null;
  fee_status?: MemberFeeStatus;
  fee_cents?: number | null;
  /** Dal 08/12/2026: cosa può fare, deciso dal database */
  member_gate?: MemberGate;
  /** Dal 08/12/2026: se la regola «solo soci» è accesa */
  members_only?: boolean;
};

export type GetMyMemberCardResult = {
  ok: boolean;
  reason?: string;
  member_number?: string;
  full_name?: string;
  status?: string;
  admitted_on?: string;
  year?: number;
  fee_status?: MemberFeeStatus;
  /** Contenuto del codice QR della tessera. */
  card_token?: string;
};

export type TrialBookingResult = {
  ok: boolean;
  reason?: string;
  booking_id?: string;
  trial_id?: string;
  member_status?: string;
  /** Come per BookLessonResult: posto tenuto per un'offerta della lista d'attesa. */
  waitlist_offer?: boolean;
  offer_expires_at?: string;
  /** Solo staff_create_client_and_book_trial: la scheda usata, e se è nata ora. */
  client_id?: string | null;
  client_created?: boolean;
};

export type WaitlistResult = {
  ok: boolean;
  reason?: string;
  waitlist_id?: string;
  position?: number;
};

/**
 * Wrapper tipizzato per la RPC submit_member_application.
 * Invia la propria domanda di ammissione a sociə: registra i dati, le accettazioni di statuto e
 * privacy con data e ora, e apre la quota dell'anno. Se manca la scheda cliente, la crea.
 *
 * @param client - Il client Supabase autenticato
 * @param params - Dati della domanda
 * @returns Promise<SubmitMemberApplicationResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function submitMemberApplication(
  client: SupabaseClient<Database>,
  params: SubmitMemberApplicationParams
): Promise<SubmitMemberApplicationResult> {
  const payload: Record<string, unknown> = {
    year: params.year,
    first_name: params.firstName,
    last_name: params.lastName,
    birth_date: params.birthDate,
    fiscal_code: params.fiscalCode,
    birth_place: params.birthPlace,
    birth_province: params.birthProvince,
    address_street: params.addressStreet,
    address_city: params.addressCity,
    address_zip: params.addressZip,
    address_province: params.addressProvince,
    email: params.email,
    phone: params.phone,
    accepted_statute: params.acceptedStatute ? 'true' : 'false',
    accepted_privacy: params.acceptedPrivacy ? 'true' : 'false',
    image_release: params.imageRelease === undefined ? undefined : String(params.imageRelease),
    health_declaration:
      params.healthDeclaration === undefined ? undefined : String(params.healthDeclaration),
    guardian_full_name: params.guardianFullName,
    guardian_fiscal_code: params.guardianFiscalCode,
    guardian_relationship: params.guardianRelationship,
    guardian_email: params.guardianEmail,
    guardian_phone: params.guardianPhone,
    guardian_consent: params.guardianConsent ? 'true' : undefined,
    channel: params.channel,
    user_agent: params.userAgent,
  };

  // L'indirizzo IP lo registra il database, non il client: un valore mandato da qui
  // sarebbe quello che il dispositivo dichiara, non quello da cui la richiesta arriva davvero.
  for (const key of Object.keys(payload)) {
    if (payload[key] === undefined) delete payload[key];
  }

  const { data, error } = await client.rpc('submit_member_application', {
    p_payload: payload as never,
  });

  if (error) {
    handleRpcError(error, 'submit_member_application');
  }

  return data as SubmitMemberApplicationResult;
}

/**
 * Wrapper tipizzato per la RPC get_my_membership_status.
 * Stato della propria iscrizione e della quota dell'anno in corso.
 *
 * @param client - Il client Supabase autenticato
 * @returns Promise<GetMyMembershipStatusResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function getMyMembershipStatus(
  client: SupabaseClient<Database>
): Promise<GetMyMembershipStatusResult> {
  const { data, error } = await client.rpc('get_my_membership_status');

  if (error) {
    handleRpcError(error, 'get_my_membership_status');
  }

  return data as GetMyMembershipStatusResult;
}

/**
 * Wrapper tipizzato per la RPC get_my_member_card.
 * Tessera digitale: numero di sociə, nome, anno, stato della quota e contenuto del codice QR.
 *
 * @param client - Il client Supabase autenticato
 * @returns Promise<GetMyMemberCardResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function getMyMemberCard(
  client: SupabaseClient<Database>
): Promise<GetMyMemberCardResult> {
  const { data, error } = await client.rpc('get_my_member_card');

  if (error) {
    handleRpcError(error, 'get_my_member_card');
  }

  return data as GetMyMemberCardResult;
}

/**
 * Motivi per cui la propria quota non si può pagare online adesso.
 * - `PAYMENTS_DISABLED`   pagamenti online spenti (interruttore `payments`)
 * - `NO_APPLICATION`      né sociə né domanda di ammissione in corso
 * - `PENDING_ADMISSION`   domanda in attesa della delibera: la quota si paga dopo l'ammissione (08/12/2026)
 * - `YEAR_NOT_OPEN`       l'anno associativo non accetta quote
 * - `FEE_AMOUNT_NOT_SET`  il Consiglio Direttivo non ha ancora deliberato l'importo
 * - `NOTHING_TO_PAY`      quota deliberata a zero
 * - `FEE_ALREADY_PAID`, `FEE_WAIVED`
 */
export type PrepareMyFeePaymentReason =
  | 'NOT_AUTHENTICATED'
  | 'PAYMENTS_DISABLED'
  | 'NO_APPLICATION'
  | 'PENDING_ADMISSION'
  | 'YEAR_NOT_OPEN'
  | 'FEE_AMOUNT_NOT_SET'
  | 'NOTHING_TO_PAY'
  | 'FEE_ALREADY_PAID'
  | 'FEE_WAIVED';

export type PrepareMyFeePaymentResult = {
  ok: boolean;
  reason?: PrepareMyFeePaymentReason;
  member_fee_id?: string;
  client_id?: string;
  year?: number;
  /** Importo deciso dal database (A8), mai da chi paga. */
  amount_cents?: number;
  email?: string | null;
};

/**
 * Wrapper tipizzato per la RPC prepare_my_fee_payment.
 * Controlla se la propria quota dell'anno si può pagare online e con quale importo. Il checkout vero
 * lo apre l'edge function `stripe-checkout`, che chiama questa stessa funzione: qui serve alle
 * interfacce per sapere in anticipo se mostrare il pulsante.
 *
 * @param client - Il client Supabase autenticato
 * @param year - Anno della quota; di default quello in corso
 * @returns Promise<PrepareMyFeePaymentResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function prepareMyFeePayment(
  client: SupabaseClient<Database>,
  year?: number
): Promise<PrepareMyFeePaymentResult> {
  const { data, error } = await client.rpc('prepare_my_fee_payment', year ? { p_year: year } : {});

  if (error) {
    handleRpcError(error, 'prepare_my_fee_payment');
  }

  return data as PrepareMyFeePaymentResult;
}

/**
 * Wrapper tipizzato per la RPC book_trial_lesson.
 * Prenota la propria lezione di prova. Una per attività; occupa un posto come le altre prenotazioni
 * e non richiede un abbonamento.
 *
 * @param client - Il client Supabase autenticato
 * @param lessonId - id della lezione
 * @returns Promise<TrialBookingResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function bookTrialLesson(
  client: SupabaseClient<Database>,
  lessonId: string
): Promise<TrialBookingResult> {
  const { data, error } = await client.rpc('book_trial_lesson', {
    p_lesson_id: lessonId,
  });

  if (error) {
    handleRpcError(error, 'book_trial_lesson');
  }

  return data as TrialBookingResult;
}

/**
 * Wrapper tipizzato per la RPC join_waitlist.
 * Si mette in lista d'attesa per una lezione piena. Quando si libera un posto arriva una notifica
 * e si hanno due ore per prenotare.
 *
 * @param client - Il client Supabase autenticato
 * @param lessonId - id della lezione
 * @returns Promise<WaitlistResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function joinWaitlist(
  client: SupabaseClient<Database>,
  lessonId: string
): Promise<WaitlistResult> {
  const { data, error } = await client.rpc('join_waitlist', {
    p_lesson_id: lessonId,
  });

  if (error) {
    handleRpcError(error, 'join_waitlist');
  }

  return data as WaitlistResult;
}

/**
 * Wrapper tipizzato per la RPC leave_waitlist.
 * Esce dalla lista d'attesa; se aveva un'offerta in corso, passa a chi viene dopo.
 *
 * @param client - Il client Supabase autenticato
 * @param lessonId - id della lezione
 * @returns Promise<WaitlistResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function leaveWaitlist(
  client: SupabaseClient<Database>,
  lessonId: string
): Promise<WaitlistResult> {
  const { data, error } = await client.rpc('leave_waitlist', {
    p_lesson_id: lessonId,
  });

  if (error) {
    handleRpcError(error, 'leave_waitlist');
  }

  return data as WaitlistResult;
}

/**
 * Risposte chiuse del questionario dopo la prova: le chiavi sono quelle di
 * `TRIAL_FEEDBACK_QUESTIONS` (src/labels.ts), i valori una delle loro opzioni.
 */
export type TrialFeedbackAnswers = Partial<Record<'accoglienza' | 'livello' | 'continuare', string>>;

export type SubmitTrialFeedbackParams = {
  trialId: string;
  /** Voto 1-5, obbligatorio. */
  rating: number;
  answers?: TrialFeedbackAnswers;
  comment?: string;
};

export type SubmitTrialFeedbackResult = {
  ok: boolean;
  /** NOT_ELIGIBLE (prova non ancora fatta), INVALID_RATING, INVALID_ANSWERS, TRIAL_NOT_FOUND… */
  reason?: string;
  feedback_id?: string;
};

/**
 * Wrapper tipizzato per la RPC submit_trial_feedback (dalla v0.3.3).
 * Il questionario dopo la lezione di prova (F6): solo per una prova fatta; reinviarlo lo corregge.
 *
 * @param client - Il client Supabase autenticato
 * @param params - Prova, voto, risposte chiuse e commento
 * @returns Promise<SubmitTrialFeedbackResult>
 * @throws Error se la chiamata RPC fallisce
 */
export async function submitTrialFeedback(
  client: SupabaseClient<Database>,
  params: SubmitTrialFeedbackParams
): Promise<SubmitTrialFeedbackResult> {
  const { data, error } = await client.rpc('submit_trial_feedback', {
    p_trial_id: params.trialId,
    p_rating: params.rating,
    p_answers: params.answers ?? {},
    p_comment: params.comment,
  });

  if (error) {
    handleRpcError(error, 'submit_trial_feedback');
  }

  return data as SubmitTrialFeedbackResult;
}

// ─────────────────────────────────────────────────────────────────────────────
// Acquisti dall'app (v0.3.7, sessione 9)
// ─────────────────────────────────────────────────────────────────────────────
//
// Il pagamento vero lo apre l'edge function `stripe-checkout` (scopi `subscription`, `event`,
// `settlement`, con `client: 'app'`), che chiama queste stesse funzioni: qui servono alle interfacce
// per sapere in anticipo cosa mostrare. Gli importi li decide sempre il database.

/** Codici comuni ai tre `prepare_my_*`. */
export type PreparePurchaseReason =
  | 'NOT_AUTHENTICATED'
  | 'PAYMENTS_DISABLED'
  | 'CLIENT_NOT_FOUND'
  | 'NOT_A_MEMBER'
  | 'MEMBERSHIP_FEE_DUE'
  /** Domanda in attesa della delibera del Consiglio Direttivo (08/12/2026) */
  | 'PENDING_ADMISSION'
  | 'PLAN_NOT_FOUND'
  | 'PLAN_NOT_SOLD_IN_APP'
  | 'BOOKING_NOT_FOUND'
  | 'EVENT_NOT_FOUND'
  | 'BOOKING_CANCELED'
  | 'EVENT_CONCLUDED'
  | 'ALREADY_PAID'
  | 'NOTHING_TO_PAY'
  | 'TRANSACTION_NOT_FOUND'
  | 'NOT_PENDING'
  | 'NOT_PAYABLE_ONLINE'
  /** Il «da saldare» è superato: pagato per un'altra strada, iscrizione disdetta, abbonamento cancellato */
  | 'NO_LONGER_DUE'
  /** Entrata commerciale (09/12/2026): si salda solo dallo staff, che fa la fattura. Prepare settlement ed evento. */
  | 'COMMERCIAL_STAFF_ONLY';

/** Fotografia del piano che viaggia col pagamento: se il piano cambia mentre si paga, vale questa. */
export type PlanSnapshot = {
  plan_id: string;
  name: string;
  /** NULL = illimitato */
  entries: number | null;
  validity_days: number;
  price_cents: number;
  discount_percent: number | null;
  activity_ids: string[];
};

export type PrepareMyPlanPurchaseResult = {
  ok: boolean;
  reason?: PreparePurchaseReason;
  member_status?: string;
  client_id?: string;
  /** Prezzo con lo sconto del piano, come nel gestionale. */
  amount_cents?: number;
  email?: string | null;
  plan?: PlanSnapshot;
};

export type PrepareMyEventPaymentResult = {
  ok: boolean;
  reason?: PreparePurchaseReason;
  /** `settlement` se lo staff l'ha registrata come "da saldare": si salda quella riga. */
  kind?: 'event_booking' | 'settlement';
  client_id?: string;
  event_booking_id?: string;
  event_id?: string;
  transaction_id?: string;
  amount_cents?: number;
  title?: string;
  starts_at?: string;
  email?: string | null;
};

export type PrepareMySettlementResult = {
  ok: boolean;
  reason?: PreparePurchaseReason;
  status?: string;
  kind?: 'settlement';
  client_id?: string;
  transaction_id?: string;
  transaction_kind?: 'subscription' | 'event' | 'membership_fee';
  amount_cents?: number;
  title?: string;
  email?: string | null;
};

/** Una cosa da pagare: un "da saldare" registrato in studio o il contributo di un evento. */
export type OpenPaymentItem = {
  type: 'settlement' | 'event_booking';
  kind: 'subscription' | 'event' | 'membership_fee';
  amount_cents: number;
  title: string;
  /** Giorno (YYYY-MM-DD): del "da saldare" o dell'evento. */
  due_on: string;
  transaction_id?: string;
  subscription_id?: string | null;
  event_booking_id?: string | null;
  event_id?: string;
  starts_at?: string;
};

export type GetMyOpenPaymentsResult = {
  ok: boolean;
  reason?: 'NOT_AUTHENTICATED';
  payments_enabled?: boolean;
  items?: OpenPaymentItem[];
};

export type GetMyPaymentStatusResult = {
  ok: boolean;
  reason?: 'NOT_AUTHENTICATED' | 'PAYMENT_NOT_FOUND';
  status?: 'created' | 'processing' | 'succeeded' | 'failed' | 'canceled' | 'refunded' | 'partially_refunded';
  purpose?: 'membership_fee' | 'subscription' | 'event' | 'donation' | 'other';
  kind?: 'new_subscription' | 'event_booking' | 'settlement' | 'membership_fee' | string;
  amount_cents?: number;
  title?: string | null;
  /** Il pagamento è entrato nel registro (incasso, ricevuta, abbonamento o iscrizione). */
  recorded?: boolean;
  /** Arrivato quando non serviva più (iscrizione disdetta, già pagato): lo studio lo restituisce. */
  is_duplicate?: boolean;
  subscription_id?: string | null;
  event_booking_id?: string | null;
  year?: string | null;
  receipt_number?: string | null;
  receipt_sent_at?: string | null;
  failure_message?: string | null;
};

/**
 * Wrapper tipizzato per la RPC prepare_my_plan_purchase (dalla v0.3.7).
 * Si può comprare questo piano dall'app? Pagamenti accesi, piano "in vendita nell'app", regola
 * "solo soci".
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function prepareMyPlanPurchase(
  client: SupabaseClient<Database>,
  planId: string
): Promise<PrepareMyPlanPurchaseResult> {
  const { data, error } = await client.rpc('prepare_my_plan_purchase', { p_plan_id: planId });
  if (error) {
    handleRpcError(error, 'prepare_my_plan_purchase');
  }
  return data as PrepareMyPlanPurchaseResult;
}

/**
 * Wrapper tipizzato per la RPC prepare_my_event_payment (dalla v0.3.7).
 * Si può pagare dall'app il contributo di questa propria iscrizione a un evento?
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function prepareMyEventPayment(
  client: SupabaseClient<Database>,
  eventBookingId: string
): Promise<PrepareMyEventPaymentResult> {
  const { data, error } = await client.rpc('prepare_my_event_payment', { p_event_booking_id: eventBookingId });
  if (error) {
    handleRpcError(error, 'prepare_my_event_payment');
  }
  return data as PrepareMyEventPaymentResult;
}

/**
 * Wrapper tipizzato per la RPC prepare_my_settlement (dalla v0.3.7).
 * Si può saldare dall'app questo proprio "da saldare"?
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function prepareMySettlement(
  client: SupabaseClient<Database>,
  transactionId: string
): Promise<PrepareMySettlementResult> {
  const { data, error } = await client.rpc('prepare_my_settlement', { p_transaction_id: transactionId });
  if (error) {
    handleRpcError(error, 'prepare_my_settlement');
  }
  return data as PrepareMySettlementResult;
}

/**
 * Wrapper tipizzato per la RPC get_my_open_payments (dalla v0.3.7).
 * Cosa c'è da pagare: i "da saldare" e i contributi degli eventi senza incasso.
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function getMyOpenPayments(
  client: SupabaseClient<Database>
): Promise<GetMyOpenPaymentsResult> {
  const { data, error } = await client.rpc('get_my_open_payments');
  if (error) {
    handleRpcError(error, 'get_my_open_payments');
  }
  return data as GetMyOpenPaymentsResult;
}

/**
 * Wrapper tipizzato per la RPC get_my_payment_status (dalla v0.3.7).
 * Com'è andato un proprio pagamento online: per la pagina di ritorno da Stripe.
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function getMyPaymentStatus(
  client: SupabaseClient<Database>,
  paymentId: string
): Promise<GetMyPaymentStatusResult> {
  const { data, error } = await client.rpc('get_my_payment_status', { p_payment_id: paymentId });
  if (error) {
    handleRpcError(error, 'get_my_payment_status');
  }
  return data as GetMyPaymentStatusResult;
}


// ───────────────────────────────────────────────────────────────────────────
// Profilo dell'app: ricevute e percorso (contract v0.3.8, sessione 10)
// ───────────────────────────────────────────────────────────────────────────

/** Una propria ricevuta, per l'elenco dell'app (dalla v0.3.8). */
export type MyReceipt = {
  id: string;
  /** `AAAA/NNNN`. */
  full_number: string;
  year: number;
  number: number;
  issued_at: string;
  /** Giorno dell'incasso (`date`). */
  occurred_on: string;
  causale: string;
  amount_cents: number;
  kind: Database['public']['Enums']['transaction_kind'];
  method: Database['public']['Enums']['payment_method'];
  source: Database['public']['Enums']['transaction_source'];
  transaction_status: Database['public']['Enums']['transaction_status'];
  /** Ricevuta annullata dallo staff: resta nell'elenco, segnata. */
  voided_at: string | null;
  sent_at: string | null;
};

export type GetMyReceiptsResult = {
  ok: boolean;
  reason?: string;
  /** Dalla più recente; vuoto per chi non ha una scheda. */
  items?: MyReceipt[];
};

/**
 * Wrapper tipizzato per la RPC get_my_receipts (dalla v0.3.8).
 * Le ricevute degli incassi della propria scheda. Il PDF si scarica con l'edge function
 * `receipt-pdf` (`{ receipt_id }`), che per chi non è staff legge con `get_my_receipt`.
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function getMyReceipts(client: SupabaseClient<Database>): Promise<GetMyReceiptsResult> {
  const { data, error } = await client.rpc('get_my_receipts');
  if (error) {
    handleRpcError(error, 'get_my_receipts');
  }
  return data as GetMyReceiptsResult;
}

/** Punti Kalòs: 1 punto = 1 minuto (pratiche, lezioni partecipate, eventi ×2, prima nota del giorno 10). */
export type JourneySummaryResult = {
  ok: boolean;
  reason?: string;
  total_points?: number;
  mix?: { home: number; studio: number; events: number };
  /** Il primo giorno con dei punti (non l'ammissione fra i soci). */
  member_since?: string | null;
  /** Settimana in corso, da 'Lun' a 'Dom' (ora italiana). */
  weekly?: { label: string; value: number }[];
  /** Ultime 4 settimane, dalla più vecchia; etichetta 'G/M' del lunedì. */
  monthly?: { label: string; value: number }[];
};

export type JourneyTimelineKind = 'practice' | 'lesson' | 'event' | 'journal';

export type JourneyTimelineItem = {
  kind: JourneyTimelineKind;
  occurred_at: string;
  title: string;
  /** Per le note del diario: l'inizio del testo (120 caratteri). */
  subtitle: string | null;
  /** NULL per le note dopo la prima del giorno. */
  points: number | null;
  discipline: string | null;
};

export type JourneyTimelineResult = {
  ok: boolean;
  reason?: string;
  items?: JourneyTimelineItem[];
  has_more?: boolean;
};

/**
 * Wrapper tipizzato per la RPC get_journey_summary: Punti Kalòs, mix casa/studio/eventi, settimana e
 * ultime quattro settimane. Calcolati dal database, niente registro.
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function getJourneySummary(client: SupabaseClient<Database>): Promise<JourneySummaryResult> {
  const { data, error } = await client.rpc('get_journey_summary');
  if (error) {
    handleRpcError(error, 'get_journey_summary');
  }
  return data as unknown as JourneySummaryResult;
}

/**
 * Wrapper tipizzato per la RPC get_journey_timeline: il cammino, dal più recente, a pagine
 * (`limit` da 1 a 100, `offset` da 0).
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function getJourneyTimeline(
  client: SupabaseClient<Database>,
  params: { limit?: number; offset?: number } = {}
): Promise<JourneyTimelineResult> {
  const { data, error } = await client.rpc('get_journey_timeline', {
    p_limit: params.limit ?? 30,
    p_offset: params.offset ?? 0,
  });
  if (error) {
    handleRpcError(error, 'get_journey_timeline');
  }
  return data as unknown as JourneyTimelineResult;
}

// ── Sessione 11 (v0.3.9): notifiche, i propri dati, privacy e termini ─────────────────────────

/** Una voce del centro notifiche: una notifica personale (`push`, anche se arrivata per email) o un annuncio. */
export type MyNotification = {
  id: string;
  type: 'push' | 'announcement';
  category: string;
  title: string;
  body: string;
  /** Solo per gli annunci. */
  image_url: string | null;
  sent_at: string;
  is_read: boolean;
  /** Percorso dell'app da aprire (`/lesson/<id>`, `/subscriptions`, `/announcement/<id>`…); NULL se non c'è. */
  path: string | null;
  /** Vecchia rotta `kalos://` della KMP (archiviata); per gli annunci è il loro link. */
  route: string | null;
};

export type GetMyNotificationsResult = {
  ok: boolean;
  reason?: string;
  items?: MyNotification[];
  has_more?: boolean;
};

/**
 * Wrapper tipizzato per la RPC get_my_notifications: le notifiche personali degli ultimi 30 giorni e
 * gli annunci in corso, dalla più recente, a pagine. `path` dalla v0.3.9.
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function getMyNotifications(
  client: SupabaseClient<Database>,
  params: { limit?: number; offset?: number } = {}
): Promise<GetMyNotificationsResult> {
  const { data, error } = await client.rpc('get_my_notifications', {
    p_limit: params.limit ?? 30,
    p_offset: params.offset ?? 0,
  });
  if (error) {
    handleRpcError(error, 'get_my_notifications');
  }
  return data as unknown as GetMyNotificationsResult;
}

export type UpdateMyProfileResult = {
  ok: boolean;
  reason?: 'NOT_AUTHENTICATED' | 'INVALID_NAME' | 'INVALID_PHONE' | 'INVALID_BIRTHDAY';
};

/**
 * Wrapper tipizzato per la RPC update_my_profile (dalla v0.3.9): nome, telefono e compleanno sul
 * profilo e sulla scheda cliente insieme. `phone` e `birthday` NULL li tolgono.
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function updateMyProfile(
  client: SupabaseClient<Database>,
  params: { fullName: string; phone: string | null; birthday: string | null }
): Promise<UpdateMyProfileResult> {
  const { data, error } = await client.rpc('update_my_profile', {
    p_full_name: params.fullName,
    p_phone: params.phone as string,
    p_birthday: params.birthday as string,
  });
  if (error) {
    handleRpcError(error, 'update_my_profile');
  }
  return data as unknown as UpdateMyProfileResult;
}

export type AcceptMyLegalDocumentsResult = {
  ok: boolean;
  reason?: 'NOT_AUTHENTICATED' | 'PROFILE_NOT_FOUND';
  accepted_at?: string;
};

/**
 * Wrapper tipizzato per la RPC accept_my_legal_documents (dalla v0.3.9): privacy e termini in vigore
 * accettati adesso, con l'ora del server.
 *
 * @throws Error se la chiamata RPC fallisce
 */
export async function acceptMyLegalDocuments(client: SupabaseClient<Database>): Promise<AcceptMyLegalDocumentsResult> {
  const { data, error } = await client.rpc('accept_my_legal_documents');
  if (error) {
    handleRpcError(error, 'accept_my_legal_documents');
  }
  return data as unknown as AcceptMyLegalDocumentsResult;
}

export type SetMyNewsletterSubscriptionResult = {
  ok: boolean;
  reason?: 'CLIENT_NOT_FOUND' | 'INVALID_VALUE';
  subscribed?: boolean;
};

/**
 * Wrapper tipizzato per la RPC set_my_newsletter_subscription (dalla v0.3.10): la persona accende o
 * spegne la newsletter dalla propria app.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function setMyNewsletterSubscription(
  client: SupabaseClient<Database>,
  subscribed: boolean
): Promise<SetMyNewsletterSubscriptionResult> {
  const { data, error } = await client.rpc('set_my_newsletter_subscription', { p_subscribed: subscribed });
  if (error) {
    handleRpcError(error, 'set_my_newsletter_subscription');
  }
  return data as unknown as SetMyNewsletterSubscriptionResult;
}

export type StaffSavePlanInput = {
  name: string;
  discipline?: string | null;
  price_cents: number;
  currency?: string;
  /** NULL = ingressi illimitati */
  entries: number | null;
  validity_days: number;
  description?: string | null;
  is_active?: boolean;
  discount_percent?: number | null;
  sold_in_app?: boolean;
};

export type StaffSavePlanResult = {
  ok: boolean;
  reason?: 'NOT_STAFF' | 'ACTIVITIES_REQUIRED' | 'NAME_REQUIRED' | 'INVALID_PRICE' | 'INVALID_VALIDITY' | 'INVALID_ENTRIES' | 'PLAN_NOT_FOUND';
  plan_id?: string;
};

/**
 * Wrapper tipizzato per la RPC staff_save_plan (dalla v0.3.10): crea (`planId` null) o modifica un
 * piano con le sue attività in una transazione sola. Serve almeno un'attività: un piano senza
 * attività varrebbe per tutte.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffSavePlan(
  client: SupabaseClient<Database>,
  params: { planId: string | null; plan: StaffSavePlanInput; activityIds: string[] }
): Promise<StaffSavePlanResult> {
  const { data, error } = await client.rpc('staff_save_plan', {
    p_plan_id: params.planId as string,
    p_plan: params.plan as unknown as Json,
    p_activity_ids: params.activityIds,
  });
  if (error) {
    handleRpcError(error, 'staff_save_plan');
  }
  return data as unknown as StaffSavePlanResult;
}

export type StaffArchiveLessonsResult = {
  ok: boolean;
  reason?: 'NOT_STAFF';
  /** Lezioni archiviate */
  archived?: number;
  /** Prenotazioni disdette (ingresso restituito, avviso «Lezione annullata») */
  canceled_bookings?: number;
  /** Lezioni già iniziate con prenotazioni o presenze: non archiviate */
  skipped?: string[];
};

/**
 * Wrapper tipizzato per la RPC staff_archive_lessons (dalla v0.3.10): archivia lezioni. Per quelle
 * future chiude la lista d'attesa, disdice le prenotazioni restituendo l'ingresso e avvisa chi era
 * prenotatə; quelle già iniziate con prenotazioni o presenze le salta.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffArchiveLessons(
  client: SupabaseClient<Database>,
  params: { lessonIds: string[]; reason?: string | null }
): Promise<StaffArchiveLessonsResult> {
  const { data, error } = await client.rpc('staff_archive_lessons', {
    p_lesson_ids: params.lessonIds,
    p_reason: (params.reason ?? null) as string,
  });
  if (error) {
    handleRpcError(error, 'staff_archive_lessons');
  }
  return data as unknown as StaffArchiveLessonsResult;
}

/** Quello che è stato aperto nell'app. Il database tiene solo i totali, mai chi (dalla v0.3.21). */
export type AppUsageHit =
  | { metric: 'open' }
  | { metric: 'page'; page: string; target_id?: string }
  | { metric: 'practice_start' | 'practice_complete' | 'practice_audio'; target_id: string }
  | { metric: 'practice_step'; target_id: string; step: number };

/**
 * Wrapper tipizzato per la RPC record_app_usage (dalla v0.3.21): al massimo 30 voci per chiamata, le
 * altre si ignorano. Lo staff non si conta.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function recordAppUsage(client: SupabaseClient<Database>, hits: AppUsageHit[]): Promise<void> {
  const { error } = await client.rpc('record_app_usage', { p_hits: hits as unknown as Json });
  if (error) {
    handleRpcError(error, 'record_app_usage');
  }
}

export type AppUsageTotals = {
  /** Ognuna contata una volta nel mese */
  people: number;
  opens: number;
};

export type AppUsageDay = { day: string; people: number; opens: number };

export type AppUsagePage = { page: string; views: number; people: number };

export type AppUsageEvent = {
  id: string;
  name: string;
  starts_at: string;
  views: number;
  people: number;
  /** Iscrizioni del mese, anche quelle inserite dallo staff */
  bookings: number;
};

export type AppUsageActivity = {
  id: string;
  name: string;
  card_views: number;
  card_people: number;
  /** Chi ha aperto una lezione di questa attività */
  lesson_views: number;
  lesson_people: number;
  /** Prenotazioni del mese, anche quelle inserite dallo staff, senza le lezioni individuali */
  bookings: number;
};

export type AppUsagePractice = {
  id: string;
  title: string;
  card_people: number;
  card_views: number;
  start_people: number;
  start_views: number;
  audio_people: number;
  audio_views: number;
  complete_people: number;
  complete_views: number;
  steps_count: number;
  /** Quante persone arrivano a ogni passaggio (da 0) */
  steps: { step: number; people: number }[];
};

export type StaffGetAppUsageResult = {
  ok: boolean;
  reason?: 'NOT_STAFF';
  /** Primo giorno del mese */
  month?: string;
  /** Il primo giorno con dei numeri: prima non si contava */
  first_period?: string | null;
  totals?: AppUsageTotals;
  previous?: AppUsageTotals;
  days?: AppUsageDay[];
  pages?: AppUsagePage[];
  events?: AppUsageEvent[];
  activities?: AppUsageActivity[];
  practices?: AppUsagePractice[];
};

/**
 * Wrapper tipizzato per la RPC staff_get_app_usage (dalla v0.3.21): le statistiche d'uso dell'app di
 * un mese, solo totali. Senza mese, quello in corso.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffGetAppUsage(
  client: SupabaseClient<Database>,
  month?: string
): Promise<StaffGetAppUsageResult> {
  const { data, error } = await client.rpc('staff_get_app_usage', month ? { p_month: month } : {});
  if (error) {
    handleRpcError(error, 'staff_get_app_usage');
  }
  return data as unknown as StaffGetAppUsageResult;
}

export type MyCalendarFeedResult = {
  ok: boolean;
  reason?: 'NOT_AUTHENTICATED' | 'CLIENT_NOT_FOUND';
  /** 64 cifre esadecimali: l'indirizzo è `<SUPABASE_URL>/functions/v1/calendar-feed/<token>.ics` */
  token?: string;
};

/**
 * Wrapper tipizzato per la RPC get_my_calendar_feed (14/11/2026): il token del calendario collegato
 * della propria scheda, creato la prima volta.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function getMyCalendarFeed(client: SupabaseClient<Database>): Promise<MyCalendarFeedResult> {
  const { data, error } = await client.rpc('get_my_calendar_feed');
  if (error) {
    handleRpcError(error, 'get_my_calendar_feed');
  }
  return data as unknown as MyCalendarFeedResult;
}

/**
 * Wrapper tipizzato per la RPC reset_my_calendar_feed (14/11/2026): un token nuovo; i calendari
 * collegati col vecchio smettono di aggiornarsi.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function resetMyCalendarFeed(client: SupabaseClient<Database>): Promise<MyCalendarFeedResult> {
  const { data, error } = await client.rpc('reset_my_calendar_feed');
  if (error) {
    handleRpcError(error, 'reset_my_calendar_feed');
  }
  return data as unknown as MyCalendarFeedResult;
}

// ─────────────────────────────────────────────────────────────────────────────
// Esterni e fatture da emettere (09/12/2026, v0.3.24)
// ─────────────────────────────────────────────────────────────────────────────

/** Una deroga «esterno» attiva oggi (risposta di `staff_get_member_statuses`). */
export type ExternalParticipantSummary = {
  /** Perché la persona non si iscrive */
  reason: string;
  /** Ultimo giorno della deroga (YYYY-MM-DD); null = finché non si revoca */
  ends_on: string | null;
};

export type StaffGetMemberStatusesResult = {
  ok: boolean;
  reason?: 'NOT_STAFF';
  /** Dalla v0.3.24: fra le schede chieste, solo chi ha oggi la deroga «esterno» */
  externals?: Record<string, ExternalParticipantSummary>;
  members_only?: boolean;
  /** Per scheda, lo stato di iscrizione (`internal.member_booking_status`) */
  statuses?: Record<string, MemberGate>;
};

/**
 * Wrapper tipizzato per la RPC staff_get_member_statuses: lo stato di iscrizione di più schede e, dalla
 * v0.3.24, le deroghe «esterno» attive oggi. Solo staff.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffGetMemberStatuses(
  client: SupabaseClient<Database>,
  clientIds: string[]
): Promise<StaffGetMemberStatusesResult> {
  const { data, error } = await client.rpc('staff_get_member_statuses', { p_client_ids: clientIds });
  if (error) {
    handleRpcError(error, 'staff_get_member_statuses');
  }
  return data as unknown as StaffGetMemberStatusesResult;
}

/** Dati per la fattura elettronica: tutti obbligatori tranne l'email. */
export type BillingDetails = {
  name: string;
  /** Codice fiscale (16 caratteri) o partita IVA (11 cifre); il database lo mette in maiuscolo */
  fiscalCode: string;
  /** Via e numero civico */
  street: string;
  /** CAP, 5 cifre */
  zip: string;
  /** Comune */
  city: string;
  /** Sigla della provincia, 2 lettere */
  province: string;
  email?: string | null;
};

/** Errori dei dati di fatturazione, comuni alle due funzioni che li scrivono. */
export type BillingErrorReason =
  | 'BILLING_REQUIRED'
  | 'INVALID_FISCAL_CODE'
  | 'INVALID_ZIP'
  | 'INVALID_PROVINCE'
  | 'INVALID_EMAIL';

export type StaffSetExternalParticipantResult = {
  ok: boolean;
  reason:
    | 'SAVED'
    | 'NOT_STAFF'
    | 'CLIENT_NOT_FOUND'
    | 'REASON_REQUIRED'
    | BillingErrorReason
    | 'INVALID_END_DATE'
    | 'ALREADY_MEMBER';
  client_id?: string;
  /** Primo giorno della deroga (YYYY-MM-DD) */
  starts_on?: string;
  ends_on?: string | null;
};

/**
 * Wrapper tipizzato per la RPC staff_set_external_participant (v0.3.24): la deroga «esterno» per chi
 * partecipa senza iscriversi, solo dallo staff. Motivo e dati della fattura obbligatori; chi è già
 * sociə in regola risponde `ALREADY_MEMBER`. Rifarla aggiorna i dati e toglie una revoca.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffSetExternalParticipant(
  client: SupabaseClient<Database>,
  params: { clientId: string; reason: string; billing: BillingDetails; endsOn?: string | null }
): Promise<StaffSetExternalParticipantResult> {
  const { data, error } = await client.rpc('staff_set_external_participant', {
    p_client_id: params.clientId,
    p_reason: params.reason,
    p_billing_name: params.billing.name,
    p_billing_fiscal_code: params.billing.fiscalCode,
    p_billing_street: params.billing.street,
    p_billing_zip: params.billing.zip,
    p_billing_city: params.billing.city,
    p_billing_province: params.billing.province,
    p_billing_email: (params.billing.email ?? null) as string,
    p_ends_on: (params.endsOn ?? null) as string,
  });
  if (error) {
    handleRpcError(error, 'staff_set_external_participant');
  }
  return data as unknown as StaffSetExternalParticipantResult;
}

export type StaffRevokeExternalParticipantResult = {
  ok: boolean;
  reason: 'REVOKED' | 'NOT_STAFF' | 'NOT_EXTERNAL' | 'ALREADY_REVOKED';
  client_id?: string;
};

/**
 * Wrapper tipizzato per la RPC staff_revoke_external_participant (v0.3.24): toglie la deroga
 * «esterno». La riga resta, con i dati della fattura.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffRevokeExternalParticipant(
  client: SupabaseClient<Database>,
  clientId: string
): Promise<StaffRevokeExternalParticipantResult> {
  const { data, error } = await client.rpc('staff_revoke_external_participant', { p_client_id: clientId });
  if (error) {
    handleRpcError(error, 'staff_revoke_external_participant');
  }
  return data as unknown as StaffRevokeExternalParticipantResult;
}

export type StaffGetExternalPricingResult = {
  ok: boolean;
  reason?: 'NOT_STAFF';
  /** IVA da aggiungere al prezzo dei soci, in percentuale (22 fino al RUNTS, poi 0) */
  vat_percent?: number;
};

/**
 * Wrapper tipizzato per la RPC staff_get_external_pricing (v0.3.24): la percentuale di IVA per gli
 * esterni. Prezzo esterno = prezzo dei soci × (100 + vat_percent) / 100, arrotondato al centesimo.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffGetExternalPricing(
  client: SupabaseClient<Database>
): Promise<StaffGetExternalPricingResult> {
  const { data, error } = await client.rpc('staff_get_external_pricing');
  if (error) {
    handleRpcError(error, 'staff_get_external_pricing');
  }
  return data as unknown as StaffGetExternalPricingResult;
}

/** Stato di una fattura da emettere (`commercial_invoices.status`). */
export type CommercialInvoiceStatus = 'to_issue' | 'issued' | 'canceled';

export type StaffMarkInvoiceIssuedResult = {
  ok: boolean;
  reason:
    | 'ISSUED'
    | 'NOT_FINANCE'
    | 'INVOICE_NOT_FOUND'
    | 'ALREADY_ISSUED'
    | 'INVOICE_CANCELED'
    | 'NUMBER_REQUIRED'
    | 'DATE_REQUIRED'
    | 'BILLING_INCOMPLETE'
    | 'NUMBER_ALREADY_USED';
  invoice_id?: string;
};

/**
 * Wrapper tipizzato per la RPC staff_mark_invoice_issued (v0.3.24): la fattura fatta con Aruba è
 * emessa, con numero e data. Servono tutti i dati di fatturazione (`BILLING_INCOMPLETE`); la nota si
 * aggiunge a quella che c'è.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffMarkInvoiceIssued(
  client: SupabaseClient<Database>,
  params: { invoiceId: string; invoiceNumber: string; invoiceDate: string; note?: string | null }
): Promise<StaffMarkInvoiceIssuedResult> {
  const { data, error } = await client.rpc('staff_mark_invoice_issued', {
    p_invoice_id: params.invoiceId,
    p_invoice_number: params.invoiceNumber,
    p_invoice_date: params.invoiceDate,
    p_note: (params.note ?? null) as string,
  });
  if (error) {
    handleRpcError(error, 'staff_mark_invoice_issued');
  }
  return data as unknown as StaffMarkInvoiceIssuedResult;
}

export type StaffReopenInvoiceResult = {
  ok: boolean;
  reason: 'REOPENED' | 'NOT_FINANCE' | 'INVOICE_NOT_FOUND' | 'NOT_ISSUED' | 'TRANSACTION_VOID';
  invoice_id?: string;
};

/**
 * Wrapper tipizzato per la RPC staff_reopen_invoice (v0.3.24): una fattura segnata come emessa o
 * annullata per errore torna «da emettere».
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffReopenInvoice(
  client: SupabaseClient<Database>,
  invoiceId: string
): Promise<StaffReopenInvoiceResult> {
  const { data, error } = await client.rpc('staff_reopen_invoice', { p_invoice_id: invoiceId });
  if (error) {
    handleRpcError(error, 'staff_reopen_invoice');
  }
  return data as unknown as StaffReopenInvoiceResult;
}

export type StaffCancelInvoiceResult = {
  ok: boolean;
  reason:
    | 'CANCELED'
    | 'NOT_FINANCE'
    | 'REASON_REQUIRED'
    | 'INVOICE_NOT_FOUND'
    | 'ALREADY_ISSUED'
    | 'ALREADY_CANCELED';
  invoice_id?: string;
};

/**
 * Wrapper tipizzato per la RPC staff_cancel_invoice (v0.3.24): una fattura da emettere non si emette,
 * con il motivo. Una fattura già emessa non si annulla da qui (`ALREADY_ISSUED`).
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffCancelInvoice(
  client: SupabaseClient<Database>,
  params: { invoiceId: string; reason: string }
): Promise<StaffCancelInvoiceResult> {
  const { data, error } = await client.rpc('staff_cancel_invoice', {
    p_invoice_id: params.invoiceId,
    p_reason: params.reason,
  });
  if (error) {
    handleRpcError(error, 'staff_cancel_invoice');
  }
  return data as unknown as StaffCancelInvoiceResult;
}

export type StaffUpdateInvoiceBillingResult = {
  ok: boolean;
  reason:
    | 'SAVED'
    | 'NOT_FINANCE'
    | 'INVOICE_NOT_FOUND'
    | 'ALREADY_ISSUED'
    | 'INVOICE_CANCELED'
    | BillingErrorReason;
  invoice_id?: string;
};

/**
 * Wrapper tipizzato per la RPC staff_update_invoice_billing (v0.3.24): completa o corregge i dati di
 * fatturazione di una fattura ancora da emettere.
 *
 * @throws RpcError se la chiamata RPC fallisce
 */
export async function staffUpdateInvoiceBilling(
  client: SupabaseClient<Database>,
  params: { invoiceId: string; billing: BillingDetails }
): Promise<StaffUpdateInvoiceBillingResult> {
  const { data, error } = await client.rpc('staff_update_invoice_billing', {
    p_invoice_id: params.invoiceId,
    p_billing_name: params.billing.name,
    p_billing_fiscal_code: params.billing.fiscalCode,
    p_billing_street: params.billing.street,
    p_billing_zip: params.billing.zip,
    p_billing_city: params.billing.city,
    p_billing_province: params.billing.province,
    p_billing_email: (params.billing.email ?? null) as string,
  });
  if (error) {
    handleRpcError(error, 'staff_update_invoice_billing');
  }
  return data as unknown as StaffUpdateInvoiceBillingResult;
}
