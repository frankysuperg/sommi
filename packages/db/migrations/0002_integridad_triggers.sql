-- 0002 · Integridad: triggers, inmutabilidad y validaciones diferidas
-- Alineado con docs/03 §5 y §6. Todas las funciones de trigger viven en `app`
-- y se ejecutan como app_definer (BYPASSRLS) salvo las que inspeccionan
-- current_user. EXECUTE queda revocado de PUBLIC.

BEGIN;

-- ---------------------------------------------------------------------------
-- Utilidades generales
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

CREATE FUNCTION app.reject_update_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  RAISE EXCEPTION 'La tabla % es append-only; no se permite %', TG_TABLE_NAME, TG_OP
    USING ERRCODE = '55000';
END;
$$;

CREATE FUNCTION app.is_active_owner(p_tenant_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM memberships m
    JOIN users u ON u.id = m.user_id
    WHERE m.tenant_id = p_tenant_id
      AND m.user_id = p_user_id
      AND m.role = 'dueno'
      AND m.is_active
      AND u.is_active
  );
$$;

CREATE FUNCTION app.user_belongs_to_tenant(p_user_id uuid, p_tenant_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM memberships m
    JOIN users u ON u.id = m.user_id
    WHERE m.tenant_id = p_tenant_id
      AND m.user_id = p_user_id
      AND m.is_active
      AND u.is_active
  );
$$;

CREATE FUNCTION app.user_is_owner_of_any_tenant(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM memberships m
    JOIN users u ON u.id = m.user_id
    WHERE m.user_id = p_user_id
      AND m.role = 'dueno'
      AND m.is_active
      AND u.is_active
  );
$$;

-- ---------------------------------------------------------------------------
-- Requisitos legales de publicación y pago en línea (tenants)
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.assert_tenant_publish_requirements(p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant tenants%ROWTYPE;
  v_missing text[] := ARRAY[]::text[];
BEGIN
  SELECT * INTO v_tenant FROM tenants WHERE id = p_tenant_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El negocio % no existe', p_tenant_id USING ERRCODE = '23503';
  END IF;

  IF NOT v_tenant.is_published AND NOT v_tenant.online_payment_enabled THEN
    RETURN;
  END IF;

  IF v_tenant.legal_name IS NULL OR length(btrim(v_tenant.legal_name)) = 0 THEN
    v_missing := array_append(v_missing, 'legal_name');
  END IF;
  IF v_tenant.rfc IS NULL OR length(btrim(v_tenant.rfc)) = 0 THEN
    v_missing := array_append(v_missing, 'rfc');
  END IF;
  IF v_tenant.address_text IS NULL OR length(btrim(v_tenant.address_text)) = 0 THEN
    v_missing := array_append(v_missing, 'address_text');
  END IF;
  IF v_tenant.phone IS NULL OR length(btrim(v_tenant.phone)) = 0 THEN
    v_missing := array_append(v_missing, 'phone');
  END IF;
  IF v_tenant.contact_email IS NULL OR length(btrim(v_tenant.contact_email::text)) = 0 THEN
    v_missing := array_append(v_missing, 'contact_email');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM privacy_notice_versions p
    WHERE p.tenant_id = p_tenant_id AND p.is_current
      AND length(btrim(p.summary_md)) > 0 AND length(btrim(p.body_md)) > 0
  ) THEN
    v_missing := array_append(v_missing, 'aviso_privacidad_vigente');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM terms_versions t
    WHERE t.tenant_id = p_tenant_id AND t.is_current
      AND length(btrim(t.body_md)) > 0
  ) THEN
    v_missing := array_append(v_missing, 'terminos_vigentes');
  END IF;

  IF v_tenant.online_payment_enabled AND NOT EXISTS (
    SELECT 1 FROM payment_accounts pa
    WHERE pa.tenant_id = p_tenant_id AND pa.status = 'conectada'
  ) THEN
    v_missing := array_append(v_missing, 'cuenta_pago_conectada');
  END IF;

  IF array_length(v_missing, 1) IS NOT NULL THEN
    RAISE EXCEPTION 'El negocio % no cumple los requisitos para publicar o cobrar en línea: %',
      p_tenant_id, array_to_string(v_missing, ', ')
      USING ERRCODE = '23514';
  END IF;
END;
$$;

CREATE FUNCTION app.tenants_publish_check()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant_id uuid;
BEGIN
  IF TG_TABLE_NAME = 'tenants' THEN
    v_tenant_id := NEW.id;
  ELSE
    IF TG_OP = 'DELETE' THEN
      v_tenant_id := OLD.tenant_id;
    ELSIF TG_OP = 'INSERT' THEN
      v_tenant_id := NEW.tenant_id;
    ELSE
      v_tenant_id := COALESCE(NEW.tenant_id, OLD.tenant_id);
    END IF;
    IF TG_OP = 'UPDATE' AND OLD.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
      PERFORM app.assert_tenant_publish_requirements(OLD.tenant_id);
    END IF;
    -- Un cambio en un documento o cuenta solo importa si el negocio ya está
    -- publicado o cobra en línea.
    IF NOT EXISTS (
      SELECT 1 FROM tenants t
      WHERE t.id = v_tenant_id AND (t.is_published OR t.online_payment_enabled)
    ) THEN
      RETURN NULL;
    END IF;
  END IF;
  PERFORM app.assert_tenant_publish_requirements(v_tenant_id);
  RETURN NULL;
END;
$$;

-- Identidad legal y dueño activo al publicar avisos y términos.
CREATE FUNCTION app.privacy_notice_legal_identity_check()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant tenants%ROWTYPE;
BEGIN
  IF NOT app.is_active_owner(NEW.tenant_id, NEW.created_by_user_id) THEN
    RAISE EXCEPTION 'Solo un dueño activo del negocio puede publicar el aviso de privacidad'
      USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_tenant FROM tenants WHERE id = NEW.tenant_id;
  IF v_tenant.id IS NULL THEN
    RAISE EXCEPTION 'El negocio % no existe', NEW.tenant_id USING ERRCODE = '23503';
  END IF;
  IF v_tenant.legal_name IS NULL OR length(btrim(v_tenant.legal_name)) = 0
     OR v_tenant.rfc IS NULL OR length(btrim(v_tenant.rfc)) = 0
     OR v_tenant.address_text IS NULL OR length(btrim(v_tenant.address_text)) = 0
     OR v_tenant.phone IS NULL OR length(btrim(v_tenant.phone)) = 0
     OR v_tenant.contact_email IS NULL OR length(btrim(v_tenant.contact_email::text)) = 0
  THEN
    RAISE EXCEPTION 'La identidad legal del responsable está incompleta (legal_name, rfc, address_text, phone, contact_email)'
      USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION app.terms_versions_owner_check()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF NOT app.is_active_owner(NEW.tenant_id, NEW.created_by_user_id) THEN
    RAISE EXCEPTION 'Solo un dueño activo del negocio puede publicar los términos y condiciones'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

-- Versiones inmutables: solo se permite marcar la versión vigente como no vigente.
CREATE FUNCTION app.versioned_document_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Las versiones publicadas de % no se pueden borrar', TG_TABLE_NAME
      USING ERRCODE = '55000';
  END IF;

  IF NOT OLD.is_current OR NEW.is_current THEN
    RAISE EXCEPTION 'Solo se permite marcar una versión vigente como no vigente en %', TG_TABLE_NAME
      USING ERRCODE = '55000';
  END IF;

  IF TG_TABLE_NAME = 'privacy_notice_versions' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.version IS DISTINCT FROM OLD.version
       OR NEW.summary_md IS DISTINCT FROM OLD.summary_md
       OR NEW.body_md IS DISTINCT FROM OLD.body_md
       OR NEW.published_at IS DISTINCT FROM OLD.published_at
       OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id
    THEN
      RAISE EXCEPTION 'Las versiones publicadas del aviso de privacidad son inmutables'
        USING ERRCODE = '55000';
    END IF;
  ELSIF TG_TABLE_NAME = 'terms_versions' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.version IS DISTINCT FROM OLD.version
       OR NEW.body_md IS DISTINCT FROM OLD.body_md
       OR NEW.published_at IS DISTINCT FROM OLD.published_at
       OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id
    THEN
      RAISE EXCEPTION 'Las versiones publicadas de los términos son inmutables'
        USING ERRCODE = '55000';
    END IF;
  ELSIF TG_TABLE_NAME = 'platform_documents' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.doc_type IS DISTINCT FROM OLD.doc_type
       OR NEW.version IS DISTINCT FROM OLD.version
       OR NEW.title IS DISTINCT FROM OLD.title
       OR NEW.body_md IS DISTINCT FROM OLD.body_md
       OR NEW.published_at IS DISTINCT FROM OLD.published_at
       OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
    THEN
      RAISE EXCEPTION 'Las versiones publicadas de documentos de plataforma son inmutables'
        USING ERRCODE = '55000';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- Al menos un dueño activo por negocio tras cambios en membresías.
CREATE FUNCTION app.memberships_owner_check()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant_id uuid;
  v_tenant_ids uuid[] := ARRAY[]::uuid[];
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    v_tenant_ids := array_append(v_tenant_ids, NEW.tenant_id);
  END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    v_tenant_ids := array_append(v_tenant_ids, OLD.tenant_id);
  END IF;

  FOREACH v_tenant_id IN ARRAY v_tenant_ids
  LOOP
    IF v_tenant_id IS NULL THEN
      CONTINUE;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM memberships m
      WHERE m.tenant_id = v_tenant_id AND m.role = 'dueno' AND m.is_active
    ) THEN
      -- Excepción de retención: un negocio dado de baja hace 12 meses o más
      -- ya fue anonimizado y no conserva usuarios activos.
      IF EXISTS (
        SELECT 1 FROM tenants t
        WHERE t.id = v_tenant_id
          AND t.terminated_at IS NOT NULL
          AND t.terminated_at <= now() - interval '12 months'
      ) THEN
        CONTINUE;
      END IF;
      RAISE EXCEPTION 'El negocio % no puede quedar sin al menos un dueño activo', v_tenant_id
        USING ERRCODE = '23514';
    END IF;
  END LOOP;
  RETURN NULL;
END;
$$;

-- ---------------------------------------------------------------------------
-- Citas: consentimientos, máquina de estados y reprogramación
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.appointments_payment_consent_check()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_any boolean;
  v_all boolean;
BEGIN
  v_any := NEW.payment_policy_version IS NOT NULL
    OR NEW.payment_terms_accepted_at IS NOT NULL
    OR NEW.payment_terms_ip IS NOT NULL
    OR NEW.financial_consent_at IS NOT NULL
    OR NEW.financial_consent_ip IS NOT NULL;
  v_all := NEW.payment_policy_version IS NOT NULL
    AND NEW.payment_terms_accepted_at IS NOT NULL
    AND NEW.payment_terms_ip IS NOT NULL
    AND NEW.financial_consent_at IS NOT NULL
    AND NEW.financial_consent_ip IS NOT NULL;

  IF v_any AND NOT v_all THEN
    RAISE EXCEPTION 'Los campos de condiciones de pago y consentimiento financiero deben estar todos presentes o todos vacíos'
      USING ERRCODE = '23514';
  END IF;

  IF NEW.status = 'pendiente_pago' AND NOT v_all THEN
    RAISE EXCEPTION 'Una cita pendiente de pago exige condiciones de pago y consentimiento financiero expreso'
      USING ERRCODE = '23514';
  END IF;

  IF NEW.origin = 'manual' AND v_any THEN
    RAISE EXCEPTION 'Las citas manuales no capturan condiciones de pago en línea ni consentimiento financiero'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE FUNCTION app.appointments_transition_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant tenants%ROWTYPE;
BEGIN
  SELECT * INTO v_tenant FROM tenants WHERE id = NEW.tenant_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El negocio % no existe', NEW.tenant_id USING ERRCODE = '23503';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.status NOT IN ('pendiente_pago', 'pendiente', 'confirmada') THEN
      RAISE EXCEPTION 'Una cita nueva solo puede nacer pendiente de pago, pendiente o confirmada'
        USING ERRCODE = '23514';
    END IF;

    IF NEW.origin = 'en_linea' THEN
      IF v_tenant.online_payment_enabled THEN
        IF NEW.status <> 'pendiente_pago' THEN
          RAISE EXCEPTION 'Con pago en línea activo, una cita en línea debe nacer pendiente de pago'
            USING ERRCODE = '23514';
        END IF;
      ELSIF v_tenant.manual_approval THEN
        IF NEW.status <> 'pendiente' THEN
          RAISE EXCEPTION 'Con aprobación manual, una cita en línea debe nacer pendiente'
            USING ERRCODE = '23514';
        END IF;
      ELSE
        IF NEW.status <> 'confirmada' THEN
          RAISE EXCEPTION 'Una cita en línea sin pago ni aprobación manual debe nacer confirmada'
            USING ERRCODE = '23514';
        END IF;
      END IF;
    ELSE
      IF NEW.status = 'pendiente_pago' THEN
        RAISE EXCEPTION 'Una cita manual no puede estar pendiente de pago'
          USING ERRCODE = '23514';
      END IF;
    END IF;

    IF NEW.status = 'pendiente_pago' THEN
      IF NOT v_tenant.online_payment_enabled THEN
        RAISE EXCEPTION 'El negocio no tiene el pago en línea activo'
          USING ERRCODE = '23514';
      END IF;
      IF NEW.hold_expires_at IS DISTINCT FROM (now() + make_interval(mins => v_tenant.payment_hold_minutes)) THEN
        RAISE EXCEPTION 'hold_expires_at debe ser igual a now() + payment_hold_minutes (%)', v_tenant.payment_hold_minutes
          USING ERRCODE = '23514';
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  -- UPDATE: columnas inmutables de identidad, snapshots y consentimientos.
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.client_id IS DISTINCT FROM OLD.client_id
     OR NEW.professional_id IS DISTINCT FROM OLD.professional_id
     OR NEW.service_id IS DISTINCT FROM OLD.service_id
     OR NEW.origin IS DISTINCT FROM OLD.origin
     OR NEW.service_name IS DISTINCT FROM OLD.service_name
     OR NEW.duration_minutes IS DISTINCT FROM OLD.duration_minutes
     OR NEW.list_price_cents IS DISTINCT FROM OLD.list_price_cents
     OR NEW.supplies_cost_cents IS DISTINCT FROM OLD.supplies_cost_cents
     OR NEW.privacy_notice_version IS DISTINCT FROM OLD.privacy_notice_version
     OR NEW.consent_at IS DISTINCT FROM OLD.consent_at
     OR NEW.consent_ip IS DISTINCT FROM OLD.consent_ip
     OR NEW.terms_version IS DISTINCT FROM OLD.terms_version
     OR NEW.terms_accepted_at IS DISTINCT FROM OLD.terms_accepted_at
     OR NEW.terms_ip IS DISTINCT FROM OLD.terms_ip
     OR NEW.payment_policy_version IS DISTINCT FROM OLD.payment_policy_version
     OR NEW.payment_terms_accepted_at IS DISTINCT FROM OLD.payment_terms_accepted_at
     OR NEW.payment_terms_ip IS DISTINCT FROM OLD.payment_terms_ip
     OR NEW.financial_consent_at IS DISTINCT FROM OLD.financial_consent_at
     OR NEW.financial_consent_ip IS DISTINCT FROM OLD.financial_consent_ip
     OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'No se pueden modificar la identidad, los snapshots ni los consentimientos de una cita existente'
      USING ERRCODE = '55000';
  END IF;

  IF OLD.manage_token_hash IS NOT NULL AND (
    NEW.manage_token_hash IS DISTINCT FROM OLD.manage_token_hash
    OR (
      NEW.manage_token_expires_at IS DISTINCT FROM OLD.manage_token_expires_at
      AND NOT (
        NEW.starts_at IS DISTINCT FROM OLD.starts_at
        AND NEW.manage_token_expires_at = NEW.ends_at + interval '30 days'
      )
    )
  ) THEN
    RAISE EXCEPTION 'El token de gestión no puede modificarse una vez asignado (solo su vigencia al reprogramar)'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    -- Transiciones válidas
    IF OLD.status = 'pendiente_pago' AND NEW.status = 'confirmada' THEN
      IF NEW.hold_expires_at IS NOT NULL OR NEW.confirmed_at IS NULL THEN
        RAISE EXCEPTION 'Al confirmar una cita pendiente de pago se limpia hold_expires_at y se fija confirmed_at'
          USING ERRCODE = '23514';
      END IF;
    ELSIF OLD.status = 'pendiente_pago' AND NEW.status = 'cancelada' THEN
      NULL;
    ELSIF OLD.status = 'pendiente' AND NEW.status IN ('confirmada', 'cancelada') THEN
      NULL;
    ELSIF OLD.status = 'confirmada' AND NEW.status = 'completada' THEN
      NULL;
    ELSIF OLD.status = 'confirmada' AND NEW.status = 'cancelada' THEN
      NULL;
    ELSIF OLD.status = 'confirmada' AND NEW.status = 'no_show' THEN
      IF now() < OLD.starts_at THEN
        RAISE EXCEPTION 'No se puede marcar inasistencia antes del inicio de la cita'
          USING ERRCODE = '23514';
      END IF;
    ELSIF OLD.status = 'cancelada' AND NEW.status = 'confirmada'
          AND OLD.cancellation_reason_code = 'pago_no_completado' THEN
      IF NEW.hold_expires_at IS NOT NULL OR NEW.confirmed_at IS NULL THEN
        RAISE EXCEPTION 'La aprobación tardía debe fijar confirmed_at y limpiar hold_expires_at'
          USING ERRCODE = '23514';
      END IF;
    ELSE
      RAISE EXCEPTION 'Transición de cita inválida: % -> %', OLD.status, NEW.status
        USING ERRCODE = '23514';
    END IF;

  ELSE
    -- Mismo estado: solo se permite reprogramar (starts_at/ends_at) en pendiente o confirmada
    IF NEW.starts_at IS DISTINCT FROM OLD.starts_at
       OR NEW.ends_at IS DISTINCT FROM OLD.ends_at THEN
      IF OLD.status NOT IN ('pendiente', 'confirmada') THEN
        RAISE EXCEPTION 'Solo se puede reprogramar una cita pendiente o confirmada'
          USING ERRCODE = '23514';
      END IF;
    END IF;

    IF NEW.confirmed_at IS DISTINCT FROM OLD.confirmed_at
       OR NEW.completed_at IS DISTINCT FROM OLD.completed_at
       OR NEW.cancelled_at IS DISTINCT FROM OLD.cancelled_at
       OR NEW.cancelled_by_user_id IS DISTINCT FROM OLD.cancelled_by_user_id
       OR NEW.cancellation_actor IS DISTINCT FROM OLD.cancellation_actor
       OR NEW.cancellation_reason_code IS DISTINCT FROM OLD.cancellation_reason_code
       OR NEW.cancellation_reason IS DISTINCT FROM OLD.cancellation_reason
       OR NEW.no_show_at IS DISTINCT FROM OLD.no_show_at
       OR NEW.hold_expires_at IS DISTINCT FROM OLD.hold_expires_at
    THEN
      RAISE EXCEPTION 'Los campos de estado de la cita solo cambian junto con una transición de estado'
        USING ERRCODE = '55000';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- Sesiones de checkout y pagos
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.checkout_sessions_transition_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.status <> 'creada' THEN
      RAISE EXCEPTION 'Una sesión de checkout nace en estado creada'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Las sesiones de checkout no se eliminan; son historial'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.appointment_id IS DISTINCT FROM OLD.appointment_id
     OR NEW.provider IS DISTINCT FROM OLD.provider
     OR NEW.provider_preference_id IS DISTINCT FROM OLD.provider_preference_id
     OR NEW.amount_cents IS DISTINCT FROM OLD.amount_cents
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
     OR NEW.expires_at IS DISTINCT FROM OLD.expires_at
  THEN
    RAISE EXCEPTION 'Los datos de una sesión de checkout son inmutables'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    -- 'aprobada' es terminal. Una aprobación tardía del proveedor puede
    -- llegar cuando la sesión ya se había marcado rechazada, abandonada o
    -- expirada; en ese caso pasa a 'aprobada' para poder registrar el pago.
    IF NEW.status = 'aprobada' THEN
      IF OLD.status = 'aprobada' THEN
        RAISE EXCEPTION 'La sesión de checkout ya está aprobada' USING ERRCODE = '23514';
      END IF;
    ELSIF NOT (
      OLD.status = 'creada' AND NEW.status IN ('rechazada', 'abandonada', 'expirada')
    ) THEN
      RAISE EXCEPTION 'Transición de checkout inválida: % -> %', OLD.status, NEW.status
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE FUNCTION app.checkout_session_amount_check()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_appt appointments%ROWTYPE;
BEGIN
  SELECT * INTO v_appt FROM appointments
  WHERE tenant_id = NEW.tenant_id AND id = NEW.appointment_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La cita % no existe en el negocio %', NEW.appointment_id, NEW.tenant_id
      USING ERRCODE = '23503';
  END IF;
  IF NEW.amount_cents <> v_appt.list_price_cents THEN
    RAISE EXCEPTION 'El monto de la sesión de checkout (%) debe ser igual al precio congelado de la cita (%)',
      NEW.amount_cents, v_appt.list_price_cents
      USING ERRCODE = '23514';
  END IF;
  IF NEW.status = 'creada' AND NEW.expires_at IS DISTINCT FROM v_appt.hold_expires_at THEN
    RAISE EXCEPTION 'expires_at de la sesión de checkout debe ser igual a hold_expires_at de la cita'
      USING ERRCODE = '23514';
  END IF;
  RETURN NULL;
END;
$$;

CREATE FUNCTION app.payments_transition_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_session checkout_sessions%ROWTYPE;
BEGIN
  SELECT * INTO v_session FROM checkout_sessions
  WHERE tenant_id = NEW.tenant_id AND id = NEW.checkout_session_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La sesión de checkout % no existe', NEW.checkout_session_id
      USING ERRCODE = '23503';
  END IF;
  IF v_session.appointment_id <> NEW.appointment_id THEN
    RAISE EXCEPTION 'La sesión de checkout no corresponde a la cita del pago'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.status NOT IN ('pendiente', 'reembolso_pendiente') THEN
      RAISE EXCEPTION 'Un pago solo puede insertarse pendiente o directamente en reembolso_pendiente'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.status = 'reembolso_pendiente' THEN
      IF NEW.transaction_id IS NOT NULL THEN
        RAISE EXCEPTION 'El alta directa en reembolso_pendiente no lleva transacción'
          USING ERRCODE = '23514';
      END IF;
    ELSE
      IF NEW.approved_at IS NOT NULL OR NEW.processing_fee_cents IS NOT NULL
         OR NEW.card_brand IS NOT NULL OR NEW.card_last4 IS NOT NULL
         OR NEW.transaction_id IS NOT NULL THEN
        RAISE EXCEPTION 'Un pago pendiente no puede tener datos de aprobación'
          USING ERRCODE = '23514';
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  -- UPDATE
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.appointment_id IS DISTINCT FROM OLD.appointment_id
     OR NEW.payment_account_id IS DISTINCT FROM OLD.payment_account_id
     OR NEW.checkout_session_id IS DISTINCT FROM OLD.checkout_session_id
     OR NEW.provider IS DISTINCT FROM OLD.provider
     OR NEW.provider_payment_id IS DISTINCT FROM OLD.provider_payment_id
     OR NEW.amount_cents IS DISTINCT FROM OLD.amount_cents
     OR NEW.currency IS DISTINCT FROM OLD.currency
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Los datos base del pago son inmutables'
      USING ERRCODE = '55000';
  END IF;

  IF OLD.approved_at IS NOT NULL AND NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
    RAISE EXCEPTION 'approved_at no puede modificarse una vez fijado'
      USING ERRCODE = '55000';
  END IF;
  IF OLD.processing_fee_cents IS NOT NULL AND NEW.processing_fee_cents IS DISTINCT FROM OLD.processing_fee_cents THEN
    RAISE EXCEPTION 'processing_fee_cents no puede modificarse una vez fijado'
      USING ERRCODE = '55000';
  END IF;
  IF OLD.card_brand IS NOT NULL AND NEW.card_brand IS DISTINCT FROM OLD.card_brand THEN
    RAISE EXCEPTION 'card_brand no puede modificarse una vez fijado'
      USING ERRCODE = '55000';
  END IF;
  IF OLD.card_last4 IS NOT NULL AND NEW.card_last4 IS DISTINCT FROM OLD.card_last4 THEN
    RAISE EXCEPTION 'card_last4 no puede modificarse una vez fijado'
      USING ERRCODE = '55000';
  END IF;
  IF OLD.transaction_id IS NOT NULL AND NEW.transaction_id IS DISTINCT FROM OLD.transaction_id THEN
    RAISE EXCEPTION 'transaction_id no puede modificarse una vez fijado'
      USING ERRCODE = '55000';
  END IF;
  IF OLD.rejected_at IS NOT NULL AND NEW.rejected_at IS DISTINCT FROM OLD.rejected_at THEN
    RAISE EXCEPTION 'rejected_at no puede modificarse'
      USING ERRCODE = '55000';
  END IF;
  IF OLD.refunded_at IS NOT NULL AND NEW.refunded_at IS DISTINCT FROM OLD.refunded_at THEN
    RAISE EXCEPTION 'refunded_at no puede modificarse'
      USING ERRCODE = '55000';
  END IF;
  IF OLD.chargeback_at IS NOT NULL AND NEW.chargeback_at IS DISTINCT FROM OLD.chargeback_at THEN
    RAISE EXCEPTION 'chargeback_at no puede modificarse'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.status = OLD.status THEN
    -- Sin transición: solo se permite fijar/actualizar metadatos de conciliación
    -- o de reintento propios del mismo estado, nunca datos de aprobación.
    IF OLD.status IN ('rechazado', 'reembolsado', 'contracargo') THEN
      RAISE EXCEPTION 'El pago en estado % es terminal', OLD.status
        USING ERRCODE = '23514';
    END IF;
    IF OLD.status = 'pendiente' AND (
      NEW.approved_at IS NOT NULL OR NEW.processing_fee_cents IS NOT NULL
      OR NEW.card_brand IS NOT NULL OR NEW.card_last4 IS NOT NULL
      OR NEW.transaction_id IS NOT NULL OR NEW.rejected_at IS NOT NULL
    ) THEN
      RAISE EXCEPTION 'Un pago pendiente no puede tener datos de aprobación o rechazo sin cambiar de estado'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.refunded_at IS NOT NULL OR NEW.chargeback_at IS NOT NULL THEN
      RAISE EXCEPTION 'No se puede fijar refunded_at o chargeback_at sin la transición correspondiente'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  -- Transiciones permitidas
  IF OLD.status = 'pendiente' AND NEW.status = 'aprobado' THEN
    IF NEW.approved_at IS NULL OR NEW.processing_fee_cents IS NULL OR NEW.transaction_id IS NULL THEN
      RAISE EXCEPTION 'La aprobación exige approved_at, processing_fee_cents y transaction_id'
        USING ERRCODE = '23514';
    END IF;
  ELSIF OLD.status = 'pendiente' AND NEW.status = 'rechazado' THEN
    IF NEW.approved_at IS NOT NULL OR NEW.processing_fee_cents IS NOT NULL
       OR NEW.transaction_id IS NOT NULL OR NEW.card_brand IS NOT NULL
       OR NEW.card_last4 IS NOT NULL OR NEW.rejected_at IS NULL THEN
      RAISE EXCEPTION 'Un rechazo no puede llevar datos de aprobación'
        USING ERRCODE = '23514';
    END IF;
  ELSIF OLD.status = 'pendiente' AND NEW.status = 'reembolso_pendiente' THEN
    -- Un pago que primero se registró pendiente y luego se aprueba cuando la
    -- cita ya no puede reconfirmarse (aprobación tardía sin horario o cobro
    -- duplicado) pasa directo a reembolso_pendiente sin transacción.
    IF NEW.approved_at IS NULL OR NEW.processing_fee_cents IS NULL
       OR NEW.transaction_id IS NOT NULL OR NEW.rejected_at IS NOT NULL
       OR NEW.refunded_at IS NOT NULL OR NEW.chargeback_at IS NOT NULL THEN
      RAISE EXCEPTION 'El paso de pendiente a reembolso_pendiente exige approved_at y comisión, sin transacción'
        USING ERRCODE = '23514';
    END IF;
  ELSIF OLD.status = 'aprobado' AND NEW.status IN ('reembolso_pendiente', 'reembolsado', 'contracargo') THEN
    IF NEW.status = 'reembolsado' AND NEW.refunded_at IS NULL THEN
      RAISE EXCEPTION 'El paso a reembolsado exige refunded_at'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.status = 'contracargo' AND NEW.chargeback_at IS NULL THEN
      RAISE EXCEPTION 'El paso a contracargo exige chargeback_at'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.status = 'reembolso_pendiente' AND NEW.refunded_at IS NOT NULL THEN
      RAISE EXCEPTION 'reembolso_pendiente no puede llevar refunded_at'
        USING ERRCODE = '23514';
    END IF;
  ELSIF OLD.status = 'reembolso_pendiente' AND NEW.status IN ('reembolsado', 'contracargo') THEN
    IF NEW.status = 'reembolsado' AND NEW.refunded_at IS NULL THEN
      RAISE EXCEPTION 'El paso a reembolsado exige refunded_at'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.status = 'contracargo' AND NEW.chargeback_at IS NULL THEN
      RAISE EXCEPTION 'El paso a contracargo exige chargeback_at'
        USING ERRCODE = '23514';
    END IF;
  ELSE
    RAISE EXCEPTION 'Transición de pago inválida: % -> %', OLD.status, NEW.status
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- Validaciones diferidas de coherencia
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.assert_payment_refund_amount(p_refund_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_refund payment_refunds%ROWTYPE;
  v_payment payments%ROWTYPE;
BEGIN
  SELECT * INTO v_refund FROM payment_refunds WHERE id = p_refund_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El reembolso % no existe', p_refund_id USING ERRCODE = '23503';
  END IF;
  SELECT * INTO v_payment FROM payments
  WHERE tenant_id = v_refund.tenant_id AND id = v_refund.payment_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El pago % del reembolso no existe', v_refund.payment_id USING ERRCODE = '23503';
  END IF;
  IF v_refund.amount_cents <> v_payment.amount_cents THEN
    RAISE EXCEPTION 'El reembolso debe ser por el 100 %% del pago (% <> %)',
      v_refund.amount_cents, v_payment.amount_cents USING ERRCODE = '23514';
  END IF;
  IF v_payment.status NOT IN ('aprobado', 'reembolso_pendiente', 'reembolsado') THEN
    RAISE EXCEPTION 'No se puede reembolsar un pago en estado %', v_payment.status
      USING ERRCODE = '23514';
  END IF;
END;
$$;

CREATE FUNCTION app.payment_refunds_amount_deferred()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Los reembolsos no se eliminan' USING ERRCODE = '55000';
  END IF;
  PERFORM app.assert_payment_refund_amount(NEW.id);
  RETURN NULL;
END;
$$;

CREATE FUNCTION app.assert_payment_without_transaction(p_payment_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_payment payments%ROWTYPE;
  v_refund payment_refunds%ROWTYPE;
  v_appt appointments%ROWTYPE;
BEGIN
  SELECT * INTO v_payment FROM payments WHERE id = p_payment_id;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  IF v_payment.transaction_id IS NOT NULL THEN
    RETURN;
  END IF;

  IF v_payment.status IN ('reembolso_pendiente', 'reembolsado') THEN
    SELECT * INTO v_refund FROM payment_refunds
    WHERE tenant_id = v_payment.tenant_id AND payment_id = v_payment.id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Un pago % sin transacción exige un reembolso vigente', v_payment.status
        USING ERRCODE = '23514';
    END IF;
    IF v_refund.amount_cents <> v_payment.amount_cents
       OR (v_payment.status = 'reembolsado' AND v_refund.status <> 'completado') THEN
      RAISE EXCEPTION 'El reembolso del pago sin transacción debe ser vigente y por el 100 %%'
        USING ERRCODE = '23514';
    END IF;
    IF v_refund.reason = 'aprobacion_tardia' THEN
      SELECT * INTO v_appt FROM appointments
      WHERE tenant_id = v_payment.tenant_id AND id = v_payment.appointment_id;
      IF v_appt.status IN ('pendiente_pago', 'pendiente', 'confirmada') THEN
        RAISE EXCEPTION 'La aprobación tardía sin transacción exige que la cita ya no esté activa'
          USING ERRCODE = '23514';
      END IF;
    END IF;
  END IF;
END;
$$;

CREATE FUNCTION app.payments_without_transaction_deferred()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RETURN NULL;
  END IF;
  PERFORM app.assert_payment_without_transaction(NEW.id);
  RETURN NULL;
END;
$$;

CREATE FUNCTION app.assert_payment_approved_checkout(p_payment_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_payment payments%ROWTYPE;
  v_session checkout_sessions%ROWTYPE;
BEGIN
  SELECT * INTO v_payment FROM payments WHERE id = p_payment_id;
  IF NOT FOUND THEN
    RETURN;
  END IF;
  IF v_payment.status NOT IN ('aprobado', 'reembolso_pendiente', 'reembolsado', 'contracargo') THEN
    RETURN;
  END IF;
  SELECT * INTO v_session FROM checkout_sessions
  WHERE tenant_id = v_payment.tenant_id AND id = v_payment.checkout_session_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La sesión de checkout del pago % no existe', p_payment_id
      USING ERRCODE = '23503';
  END IF;
  IF v_session.status <> 'aprobada' THEN
    RAISE EXCEPTION 'Un pago aprobado exige una sesión de checkout aprobada (actual: %)', v_session.status
      USING ERRCODE = '23514';
  END IF;
  IF v_session.appointment_id <> v_payment.appointment_id THEN
    RAISE EXCEPTION 'La sesión de checkout aprobada no corresponde a la cita del pago'
      USING ERRCODE = '23514';
  END IF;
END;
$$;

CREATE FUNCTION app.payments_approved_checkout_deferred()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RETURN NULL;
  END IF;
  PERFORM app.assert_payment_approved_checkout(NEW.id);
  RETURN NULL;
END;
$$;

CREATE FUNCTION app.assert_transaction_online_payment(p_tx_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tx transactions%ROWTYPE;
  v_count integer;
  v_payment payments%ROWTYPE;
BEGIN
  SELECT * INTO v_tx FROM transactions WHERE id = p_tx_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La transacción % no existe', p_tx_id USING ERRCODE = '23503';
  END IF;

  SELECT count(*) INTO v_count FROM payments
  WHERE tenant_id = v_tx.tenant_id AND transaction_id = v_tx.id;

  IF v_tx.payment_method = 'pago_en_linea' THEN
    IF v_tx.type <> 'servicio' THEN
      RAISE EXCEPTION 'Una transacción de pago en línea debe ser de tipo servicio'
        USING ERRCODE = '23514';
    END IF;
    IF v_count <> 1 THEN
      RAISE EXCEPTION 'Una transacción de pago en línea debe tener exactamente un pago asociado (tiene %)', v_count
        USING ERRCODE = '23514';
    END IF;
    SELECT * INTO v_payment FROM payments
    WHERE tenant_id = v_tx.tenant_id AND transaction_id = v_tx.id;
    IF v_payment.status NOT IN ('aprobado', 'reembolso_pendiente', 'reembolsado', 'contracargo') THEN
      RAISE EXCEPTION 'El pago asociado a una transacción en línea está en estado inválido: %', v_payment.status
        USING ERRCODE = '23514';
    END IF;
    IF v_payment.appointment_id IS DISTINCT FROM v_tx.appointment_id THEN
      RAISE EXCEPTION 'El pago y la transacción en línea deben referirse a la misma cita'
        USING ERRCODE = '23514';
    END IF;
    IF v_tx.charged_at IS DISTINCT FROM v_payment.approved_at THEN
      RAISE EXCEPTION 'charged_at de la transacción en línea debe ser igual a payments.approved_at'
        USING ERRCODE = '23514';
    END IF;
    IF v_tx.charged_amount_cents <> v_payment.amount_cents THEN
      RAISE EXCEPTION 'charged_amount_cents de la transacción en línea debe ser igual a payments.amount_cents'
        USING ERRCODE = '23514';
    END IF;
  ELSE
    IF v_count <> 0 THEN
      RAISE EXCEPTION 'Una transacción con método % no puede estar referenciada por un pago en línea',
        v_tx.payment_method USING ERRCODE = '23514';
    END IF;
  END IF;
END;
$$;

CREATE FUNCTION app.transactions_online_payment_deferred()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_TABLE_NAME = 'transactions' THEN
    IF TG_OP = 'DELETE' THEN
      RETURN NULL;
    END IF;
    PERFORM app.assert_transaction_online_payment(NEW.id);
  ELSE
    IF TG_OP = 'DELETE' THEN
      RETURN NULL;
    END IF;
    IF NEW.transaction_id IS NOT NULL THEN
      PERFORM app.assert_transaction_online_payment(NEW.transaction_id);
    END IF;
    IF TG_OP = 'UPDATE' AND OLD.transaction_id IS NOT NULL
       AND OLD.transaction_id IS DISTINCT FROM NEW.transaction_id THEN
      PERFORM app.assert_transaction_online_payment(OLD.transaction_id);
    END IF;
  END IF;
  RETURN NULL;
END;
$$;

CREATE FUNCTION app.assert_transaction_lines(p_tx_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tx transactions%ROWTYPE;
  v_lines integer;
  v_service_lines integer;
  v_concept_lines integer;
  v_list bigint;
  v_discount bigint;
  v_charged bigint;
  v_supplies bigint;
  v_commission bigint;
BEGIN
  SELECT * INTO v_tx FROM transactions WHERE id = p_tx_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La transacción % no existe', p_tx_id USING ERRCODE = '23503';
  END IF;

  SELECT
    count(*),
    count(*) FILTER (WHERE line_type = 'servicio'),
    count(*) FILTER (WHERE line_type = 'concepto'),
    coalesce(sum(quantity::bigint * unit_list_price_cents), 0),
    coalesce(sum(discount_cents), 0),
    coalesce(sum(charged_amount_cents), 0),
    coalesce(sum(supplies_cost_cents), 0),
    coalesce(sum(commission_cents), 0)
  INTO v_lines, v_service_lines, v_concept_lines, v_list, v_discount,
       v_charged, v_supplies, v_commission
  FROM transaction_lines
  WHERE tenant_id = v_tx.tenant_id AND transaction_id = v_tx.id;

  IF v_tx.type = 'servicio' THEN
    IF v_lines <> 1 OR v_service_lines <> 1 OR v_concept_lines <> 0 THEN
      RAISE EXCEPTION 'Una transacción de servicio debe tener exactamente una línea de servicio'
        USING ERRCODE = '23514';
    END IF;
  ELSE
    IF v_lines < 1 OR v_concept_lines <> v_lines OR v_service_lines <> 0 THEN
      RAISE EXCEPTION 'Una venta directa debe tener al menos una línea de concepto'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF v_list <> v_tx.list_amount_cents
     OR v_discount <> v_tx.discount_cents
     OR v_charged <> v_tx.charged_amount_cents
     OR v_supplies <> v_tx.supplies_cost_cents
     OR v_commission <> v_tx.commission_cents THEN
    RAISE EXCEPTION 'La suma de las líneas no coincide con los totales de la transacción %', p_tx_id
      USING ERRCODE = '23514';
  END IF;
END;
$$;

CREATE FUNCTION app.transaction_lines_sum_check()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_TABLE_NAME = 'transactions' THEN
    IF TG_OP = 'DELETE' THEN
      RETURN NULL;
    END IF;
    PERFORM app.assert_transaction_lines(NEW.id);
  ELSE
    IF TG_OP = 'DELETE' THEN
      -- No se permite borrar líneas (trigger de inmutabilidad); por si acaso.
      RAISE EXCEPTION 'Las líneas de transacción no se eliminan' USING ERRCODE = '55000';
    END IF;
    PERFORM app.assert_transaction_lines(NEW.transaction_id);
  END IF;
  RETURN NULL;
END;
$$;

-- ---------------------------------------------------------------------------
-- Inmutabilidad de transacciones, gastos, etc.
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.transactions_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Las transacciones no se eliminan; se cancelan' USING ERRCODE = '55000';
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.type IS DISTINCT FROM OLD.type
     OR NEW.appointment_id IS DISTINCT FROM OLD.appointment_id
     OR NEW.client_id IS DISTINCT FROM OLD.client_id
     OR NEW.professional_id IS DISTINCT FROM OLD.professional_id
     OR NEW.payment_method IS DISTINCT FROM OLD.payment_method
     OR NEW.charged_at IS DISTINCT FROM OLD.charged_at
     OR NEW.list_amount_cents IS DISTINCT FROM OLD.list_amount_cents
     OR NEW.discount_cents IS DISTINCT FROM OLD.discount_cents
     OR NEW.charged_amount_cents IS DISTINCT FROM OLD.charged_amount_cents
     OR NEW.supplies_cost_cents IS DISTINCT FROM OLD.supplies_cost_cents
     OR NEW.commission_cents IS DISTINCT FROM OLD.commission_cents
     OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Los datos de identidad, montos y snapshots de una transacción son inmutables'
      USING ERRCODE = '55000';
  END IF;

  IF OLD.status = 'cancelada' THEN
    RAISE EXCEPTION 'Una transacción cancelada no se puede modificar ni reactivar'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NEW.status <> 'cancelada' THEN
      RAISE EXCEPTION 'Transición de transacción inválida: % -> %', OLD.status, NEW.status
        USING ERRCODE = '23514';
    END IF;
    IF NEW.tip_cents IS DISTINCT FROM OLD.tip_cents THEN
      RAISE EXCEPTION 'No se puede cambiar la propina al cancelar una transacción'
        USING ERRCODE = '55000';
    END IF;
    IF NEW.cancelled_at IS NULL OR NEW.cancellation_actor IS NULL
       OR NEW.cancellation_reason_code IS NULL THEN
      RAISE EXCEPTION 'La cancelación exige fecha, actor y motivo'
        USING ERRCODE = '23514';
    END IF;
  ELSE
    -- Sin cambio de estado: solo se permite incrementar la propina en una transacción activa.
    IF NEW.tip_cents < OLD.tip_cents THEN
      RAISE EXCEPTION 'La propina no puede reducirse'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.tip_cents IS DISTINCT FROM OLD.tip_cents
       AND current_user NOT IN ('app_definer', 'app_migrator', 'postgres') THEN
      RAISE EXCEPTION 'La propina solo puede incrementarse mediante register_tip'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.cancelled_at IS DISTINCT FROM OLD.cancelled_at
       OR NEW.cancelled_by_user_id IS DISTINCT FROM OLD.cancelled_by_user_id
       OR NEW.cancellation_actor IS DISTINCT FROM OLD.cancellation_actor
       OR NEW.cancellation_reason_code IS DISTINCT FROM OLD.cancellation_reason_code
       OR NEW.cancellation_reason IS DISTINCT FROM OLD.cancellation_reason THEN
      RAISE EXCEPTION 'Los campos de cancelación solo se fijan al cancelar una transacción activa'
        USING ERRCODE = '55000';
    END IF;
    IF NEW.status = 'cancelada' THEN
      RAISE EXCEPTION 'Una transacción cancelada no se puede modificar'
        USING ERRCODE = '55000';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE FUNCTION app.transaction_lines_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  RAISE EXCEPTION 'Las líneas de transacción son inmutables; no se permite %', TG_OP
    USING ERRCODE = '55000';
END;
$$;

CREATE FUNCTION app.expenses_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Los gastos no se eliminan; se cancelan' USING ERRCODE = '55000';
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.category IS DISTINCT FROM OLD.category
     OR NEW.expense_date IS DISTINCT FROM OLD.expense_date
     OR NEW.amount_cents IS DISTINCT FROM OLD.amount_cents
     OR NEW.description IS DISTINCT FROM OLD.description
     OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Los datos de un gasto son inmutables; se cancela y se captura de nuevo'
      USING ERRCODE = '55000';
  END IF;

  IF OLD.status = 'cancelado' THEN
    RAISE EXCEPTION 'Un gasto cancelado no se puede modificar'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NEW.status <> 'cancelado' THEN
      RAISE EXCEPTION 'Transición de gasto inválida: % -> %', OLD.status, NEW.status
        USING ERRCODE = '23514';
    END IF;
    IF NEW.cancelled_at IS NULL OR NEW.cancelled_by_user_id IS NULL
       OR NEW.cancellation_reason IS NULL THEN
      RAISE EXCEPTION 'La cancelación del gasto exige fecha, usuario y motivo'
        USING ERRCODE = '23514';
    END IF;
  ELSE
    IF NEW.cancelled_at IS DISTINCT FROM OLD.cancelled_at
       OR NEW.cancelled_by_user_id IS DISTINCT FROM OLD.cancelled_by_user_id
       OR NEW.cancellation_reason IS DISTINCT FROM OLD.cancellation_reason THEN
      RAISE EXCEPTION 'Los campos de cancelación del gasto solo se fijan al cancelar'
        USING ERRCODE = '55000';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- Reembolsos: máquina de estados e inmutabilidad
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.payment_refunds_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Los reembolsos no se eliminan' USING ERRCODE = '55000';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.status <> 'pendiente' THEN
      RAISE EXCEPTION 'Un reembolso nace en estado pendiente'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.provider_refund_id IS NOT NULL OR NEW.completed_at IS NOT NULL OR NEW.attempts <> 0 THEN
      RAISE EXCEPTION 'Un reembolso nuevo no puede tener proveedor, fecha de completado ni intentos'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF OLD.status = 'completado' THEN
    RAISE EXCEPTION 'Un reembolso completado es terminal y no se modifica'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.payment_id IS DISTINCT FROM OLD.payment_id
     OR NEW.amount_cents IS DISTINCT FROM OLD.amount_cents
     OR NEW.reason IS DISTINCT FROM OLD.reason
     OR NEW.requested_by_user_id IS DISTINCT FROM OLD.requested_by_user_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Los datos base de un reembolso son inmutables'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.attempts < OLD.attempts THEN
    RAISE EXCEPTION 'Los intentos de reembolso no pueden disminuir'
      USING ERRCODE = '23514';
  END IF;

  IF OLD.provider_refund_id IS NOT NULL AND NEW.provider_refund_id IS DISTINCT FROM OLD.provider_refund_id THEN
    RAISE EXCEPTION 'provider_refund_id no puede modificarse una vez fijado'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NOT (
      (OLD.status = 'pendiente' AND NEW.status IN ('procesando', 'fallido'))
      OR (OLD.status = 'procesando' AND NEW.status IN ('completado', 'fallido'))
      OR (OLD.status = 'fallido' AND NEW.status IN ('pendiente', 'procesando'))
    ) THEN
      RAISE EXCEPTION 'Transición de reembolso inválida: % -> %', OLD.status, NEW.status
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW.status = 'completado' AND (NEW.completed_at IS NULL OR NEW.provider_refund_id IS NULL) THEN
    RAISE EXCEPTION 'Un reembolso completado exige completed_at y provider_refund_id'
      USING ERRCODE = '23514';
  END IF;
  IF NEW.status <> 'completado' AND NEW.completed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Solo un reembolso completado lleva completed_at'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- Otras protecciones
-- ---------------------------------------------------------------------------

-- Debe ser SECURITY INVOKER (propietario app_migrator) para distinguir al rol
-- que ejecuta la sentencia; las funciones SECURITY DEFINER corren como app_definer.
CREATE FUNCTION app.users_protect_columns()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.is_platform_operator
       AND current_user NOT IN ('app_definer', 'app_migrator', 'postgres') THEN
      RAISE EXCEPTION 'is_platform_operator no puede ser establecido por el rol de aplicación'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'id y created_at de un usuario son inmutables' USING ERRCODE = '55000';
  END IF;
  IF NEW.is_platform_operator IS DISTINCT FROM OLD.is_platform_operator
     AND current_user NOT IN ('app_definer', 'app_migrator', 'postgres') THEN
    RAISE EXCEPTION 'is_platform_operator no puede ser modificado por el rol de aplicación'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION app.expenses_future_date_check()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_timezone text;
  v_local_date date;
BEGIN
  SELECT timezone INTO v_timezone FROM tenants WHERE id = NEW.tenant_id;
  IF v_timezone IS NULL THEN
    RAISE EXCEPTION 'El negocio % no existe', NEW.tenant_id USING ERRCODE = '23503';
  END IF;
  v_local_date := (now() AT TIME ZONE v_timezone)::date;
  IF NEW.expense_date > v_local_date THEN
    RAISE EXCEPTION 'La fecha del gasto (%) no puede ser futura respecto del día local del negocio (%)',
      NEW.expense_date, v_local_date USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

-- SECURITY INVOKER para poder validar al dueño cuando el panel actualiza directo.
CREATE FUNCTION app.clients_anonymization_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Los datos base del cliente son inmutables' USING ERRCODE = '55000';
  END IF;

  IF OLD.is_anonymized THEN
    IF NEW.is_anonymized IS DISTINCT FROM OLD.is_anonymized
       OR NEW.name IS DISTINCT FROM OLD.name
       OR NEW.phone_raw IS DISTINCT FROM OLD.phone_raw
       OR NEW.phone_normalized IS DISTINCT FROM OLD.phone_normalized
       OR NEW.email IS DISTINCT FROM OLD.email
       OR NEW.anonymized_at IS DISTINCT FROM OLD.anonymized_at
    THEN
      RAISE EXCEPTION 'Un cliente anonimizado no puede modificarse ni reactivarse'
        USING ERRCODE = '55000';
    END IF;
  ELSIF NEW.is_anonymized AND NOT OLD.is_anonymized THEN
    IF current_user NOT IN ('app_definer', 'app_migrator', 'postgres')
       AND NOT app.is_active_owner(NEW.tenant_id, app.current_user_id()) THEN
      RAISE EXCEPTION 'Solo el dueño activo del negocio o un proceso autorizado puede anonimizar clientes'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION app.payment_account_secrets_tenant_check()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant_id uuid;
BEGIN
  SELECT tenant_id INTO v_tenant_id FROM payment_accounts WHERE id = NEW.payment_account_id;
  IF v_tenant_id IS NULL THEN
    RAISE EXCEPTION 'La cuenta de pago % no existe', NEW.payment_account_id
      USING ERRCODE = '23503';
  END IF;
  IF v_tenant_id <> NEW.tenant_id THEN
    RAISE EXCEPTION 'tenant_id de las credenciales no coincide con la cuenta de pago'
      USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION app.payment_accounts_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.status <> 'conectada' THEN
      RAISE EXCEPTION 'Una cuenta de pago nace conectada'
        USING ERRCODE = '23514';
    END IF;
    IF NOT app.is_active_owner(NEW.tenant_id, NEW.connected_by_user_id) THEN
      RAISE EXCEPTION 'Solo un dueño activo puede conectar la cuenta de pago'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.provider IS DISTINCT FROM OLD.provider
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Los datos base de la cuenta de pago son inmutables'
      USING ERRCODE = '55000';
  END IF;

  IF OLD.status = 'conectada' AND NEW.status = 'conectada' THEN
    IF NEW.provider_user_id IS DISTINCT FROM OLD.provider_user_id
       OR NEW.provider_nickname IS DISTINCT FROM OLD.provider_nickname
       OR NEW.connected_at IS DISTINCT FROM OLD.connected_at
       OR NEW.connected_by_user_id IS DISTINCT FROM OLD.connected_by_user_id
       OR NEW.disconnected_at IS NOT NULL OR NEW.disconnected_by_user_id IS NOT NULL
    THEN
      RAISE EXCEPTION 'Una cuenta conectada no puede cambiar sus datos de conexión sin desconectarse'
        USING ERRCODE = '55000';
    END IF;
  ELSIF OLD.status = 'conectada' AND NEW.status = 'desconectada' THEN
    IF NEW.provider_user_id IS DISTINCT FROM OLD.provider_user_id
       OR NEW.provider_nickname IS DISTINCT FROM OLD.provider_nickname
       OR NEW.connected_at IS DISTINCT FROM OLD.connected_at
       OR NEW.connected_by_user_id IS DISTINCT FROM OLD.connected_by_user_id THEN
      RAISE EXCEPTION 'Al desconectar se conservan los datos de conexión de la cuenta de pago'
        USING ERRCODE = '55000';
    END IF;
    IF NOT app.is_active_owner(NEW.tenant_id, NEW.disconnected_by_user_id) THEN
      RAISE EXCEPTION 'Solo un dueño activo puede desconectar la cuenta de pago'
        USING ERRCODE = '42501';
    END IF;
  ELSIF OLD.status = 'desconectada' AND NEW.status = 'conectada' THEN
    IF NOT app.is_active_owner(NEW.tenant_id, NEW.connected_by_user_id) THEN
      RAISE EXCEPTION 'Solo un dueño activo puede reconectar la cuenta de pago'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.connected_at IS NULL OR NEW.disconnected_at IS NOT NULL
       OR NEW.disconnected_by_user_id IS NOT NULL THEN
      RAISE EXCEPTION 'La reconexión debe fijar connected_at y limpiar los campos de desconexión'
        USING ERRCODE = '23514';
    END IF;
  ELSIF OLD.status = 'desconectada' AND NEW.status = 'desconectada' THEN
    IF NEW.provider_user_id IS DISTINCT FROM OLD.provider_user_id
       OR NEW.provider_nickname IS DISTINCT FROM OLD.provider_nickname
       OR NEW.connected_at IS DISTINCT FROM OLD.connected_at
       OR NEW.connected_by_user_id IS DISTINCT FROM OLD.connected_by_user_id
       OR NEW.disconnected_at IS DISTINCT FROM OLD.disconnected_at
       OR NEW.disconnected_by_user_id IS DISTINCT FROM OLD.disconnected_by_user_id
    THEN
      RAISE EXCEPTION 'Los datos de conexión/desconexión son inmutables'
        USING ERRCODE = '55000';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE FUNCTION app.oauth_states_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.state_hash IS DISTINCT FROM OLD.state_hash
     OR NEW.expires_at IS DISTINCT FROM OLD.expires_at
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Los datos del estado OAuth son inmutables'
      USING ERRCODE = '55000';
  END IF;
  IF OLD.consumed_at IS NOT NULL AND NEW.consumed_at IS DISTINCT FROM OLD.consumed_at THEN
    RAISE EXCEPTION 'Un estado OAuth solo puede consumirse una vez'
      USING ERRCODE = '55000';
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION app.email_outbox_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.status <> 'pendiente' THEN
      RAISE EXCEPTION 'Un correo nuevo nace pendiente'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.attempts <> 0 OR NEW.sent_at IS NOT NULL OR NEW.provider_message_id IS NOT NULL THEN
      RAISE EXCEPTION 'Un correo nuevo no puede tener intentos, fecha de envío ni id del proveedor'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.appointment_id IS DISTINCT FROM OLD.appointment_id
     OR NEW.template IS DISTINCT FROM OLD.template
     OR NEW.idempotency_key IS DISTINCT FROM OLD.idempotency_key
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Los datos base del correo en cola son inmutables'
      USING ERRCODE = '55000';
  END IF;

  IF NEW.recipient_email IS DISTINCT FROM OLD.recipient_email
     AND NOT (NEW.status = 'suprimido' AND NEW.recipient_email = 'eliminado@invalid') THEN
    RAISE EXCEPTION 'El destinatario solo puede sustituirse por eliminado@invalid al suprimir el correo'
      USING ERRCODE = '23514';
  END IF;

  IF OLD.status IN ('enviado', 'suprimido') THEN
    RAISE EXCEPTION 'Un correo en estado % es terminal', OLD.status
      USING ERRCODE = '55000';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NOT (
      (OLD.status = 'pendiente' AND NEW.status IN ('enviando', 'fallido', 'suprimido'))
      OR (OLD.status = 'enviando' AND NEW.status IN ('enviado', 'fallido', 'suprimido'))
      OR (OLD.status = 'fallido' AND NEW.status IN ('enviando', 'suprimido'))
    ) THEN
      RAISE EXCEPTION 'Transición de correo inválida: % -> %', OLD.status, NEW.status
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW.attempts < OLD.attempts THEN
    RAISE EXCEPTION 'Los intentos de envío no pueden disminuir'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------

-- updated_at
CREATE TRIGGER trg_tenants_updated_at BEFORE UPDATE ON tenants
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_users_updated_at BEFORE UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_services_updated_at BEFORE UPDATE ON services
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_professionals_updated_at BEFORE UPDATE ON professionals
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_memberships_updated_at BEFORE UPDATE ON memberships
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_professional_schedules_updated_at BEFORE UPDATE ON professional_schedules
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_clients_updated_at BEFORE UPDATE ON clients
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_appointments_updated_at BEFORE UPDATE ON appointments
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_transactions_updated_at BEFORE UPDATE ON transactions
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_expenses_updated_at BEFORE UPDATE ON expenses
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_payment_accounts_updated_at BEFORE UPDATE ON payment_accounts
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_payment_account_secrets_updated_at BEFORE UPDATE ON payment_account_secrets
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_payments_updated_at BEFORE UPDATE ON payments
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_payment_refunds_updated_at BEFORE UPDATE ON payment_refunds
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_platform_documents_updated_at BEFORE UPDATE ON platform_documents
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_security_incidents_updated_at BEFORE UPDATE ON security_incidents
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();
CREATE TRIGGER trg_arco_requests_updated_at BEFORE UPDATE ON arco_requests
  FOR EACH ROW EXECUTE FUNCTION app.touch_updated_at();

-- Validaciones legales diferidas
CREATE CONSTRAINT TRIGGER trg_tenants_publish_check
  AFTER INSERT OR UPDATE ON tenants
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.tenants_publish_check();

CREATE CONSTRAINT TRIGGER trg_privacy_notice_versions_tenant_check
  AFTER INSERT OR UPDATE OR DELETE ON privacy_notice_versions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.tenants_publish_check();

CREATE CONSTRAINT TRIGGER trg_terms_versions_tenant_check
  AFTER INSERT OR UPDATE OR DELETE ON terms_versions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.tenants_publish_check();

CREATE CONSTRAINT TRIGGER trg_payment_accounts_tenant_check
  AFTER INSERT OR UPDATE OR DELETE ON payment_accounts
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.tenants_publish_check();

-- Al menos un dueño activo
CREATE CONSTRAINT TRIGGER trg_memberships_owner_check
  AFTER INSERT OR UPDATE OR DELETE ON memberships
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.memberships_owner_check();

-- Citas
CREATE TRIGGER trg_appointments_payment_consent_check
  BEFORE INSERT OR UPDATE ON appointments
  FOR EACH ROW EXECUTE FUNCTION app.appointments_payment_consent_check();
CREATE TRIGGER trg_appointments_transition_guard
  BEFORE INSERT OR UPDATE ON appointments
  FOR EACH ROW EXECUTE FUNCTION app.appointments_transition_guard();

-- Checkout
CREATE TRIGGER trg_checkout_sessions_transition_guard
  BEFORE INSERT OR UPDATE OR DELETE ON checkout_sessions
  FOR EACH ROW EXECUTE FUNCTION app.checkout_sessions_transition_guard();
CREATE CONSTRAINT TRIGGER trg_checkout_session_amount_check
  AFTER INSERT OR UPDATE ON checkout_sessions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.checkout_session_amount_check();

-- Pagos
CREATE TRIGGER trg_payments_transition_guard
  BEFORE INSERT OR UPDATE ON payments
  FOR EACH ROW EXECUTE FUNCTION app.payments_transition_guard();
CREATE CONSTRAINT TRIGGER trg_payments_approved_checkout_check
  AFTER INSERT OR UPDATE ON payments
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.payments_approved_checkout_deferred();
CREATE CONSTRAINT TRIGGER trg_payments_refund_without_transaction_check
  AFTER INSERT OR UPDATE ON payments
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.payments_without_transaction_deferred();

-- Reembolsos
CREATE TRIGGER trg_payment_refunds_guard
  BEFORE INSERT OR UPDATE OR DELETE ON payment_refunds
  FOR EACH ROW EXECUTE FUNCTION app.payment_refunds_guard();
CREATE CONSTRAINT TRIGGER trg_payment_refunds_amount_check
  AFTER INSERT OR UPDATE OF amount_cents ON payment_refunds
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.payment_refunds_amount_deferred();

-- Coherencia en línea
CREATE CONSTRAINT TRIGGER trg_transactions_online_payment_check
  AFTER INSERT OR UPDATE ON transactions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.transactions_online_payment_deferred();
CREATE CONSTRAINT TRIGGER trg_payments_transactions_online_payment_check
  AFTER INSERT OR UPDATE ON payments
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.transactions_online_payment_deferred();

-- Suma de líneas
CREATE CONSTRAINT TRIGGER trg_transactions_lines_sum_check
  AFTER INSERT OR UPDATE ON transactions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.transaction_lines_sum_check();
CREATE CONSTRAINT TRIGGER trg_transaction_lines_sum_check
  AFTER INSERT OR UPDATE ON transaction_lines
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION app.transaction_lines_sum_check();

-- Inmutabilidad
CREATE TRIGGER trg_transactions_immutable
  BEFORE UPDATE OR DELETE ON transactions
  FOR EACH ROW EXECUTE FUNCTION app.transactions_immutable();
CREATE TRIGGER trg_transaction_lines_immutable
  BEFORE UPDATE OR DELETE ON transaction_lines
  FOR EACH ROW EXECUTE FUNCTION app.transaction_lines_immutable();
CREATE TRIGGER trg_expenses_immutable
  BEFORE UPDATE OR DELETE ON expenses
  FOR EACH ROW EXECUTE FUNCTION app.expenses_immutable();
CREATE TRIGGER trg_expenses_future_date_check
  BEFORE INSERT OR UPDATE OF expense_date, tenant_id ON expenses
  FOR EACH ROW EXECUTE FUNCTION app.expenses_future_date_check();
CREATE TRIGGER trg_appointment_status_history_append_only
  BEFORE UPDATE OR DELETE ON appointment_status_history
  FOR EACH ROW EXECUTE FUNCTION app.reject_update_delete();
CREATE TRIGGER trg_audit_logs_append_only
  BEFORE UPDATE OR DELETE ON audit_logs
  FOR EACH ROW EXECUTE FUNCTION app.reject_update_delete();
CREATE TRIGGER trg_privacy_notice_versions_immutable
  BEFORE UPDATE OR DELETE ON privacy_notice_versions
  FOR EACH ROW EXECUTE FUNCTION app.versioned_document_immutable();
CREATE TRIGGER trg_terms_versions_immutable
  BEFORE UPDATE OR DELETE ON terms_versions
  FOR EACH ROW EXECUTE FUNCTION app.versioned_document_immutable();
CREATE TRIGGER trg_platform_documents_immutable
  BEFORE UPDATE OR DELETE ON platform_documents
  FOR EACH ROW EXECUTE FUNCTION app.versioned_document_immutable();

CREATE TRIGGER trg_privacy_notice_legal_identity_check
  BEFORE INSERT ON privacy_notice_versions
  FOR EACH ROW EXECUTE FUNCTION app.privacy_notice_legal_identity_check();
CREATE TRIGGER trg_terms_versions_owner_check
  BEFORE INSERT ON terms_versions
  FOR EACH ROW EXECUTE FUNCTION app.terms_versions_owner_check();

-- Otras protecciones
CREATE TRIGGER trg_users_protect_columns
  BEFORE INSERT OR UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION app.users_protect_columns();
CREATE TRIGGER trg_clients_anonymization_guard
  BEFORE UPDATE ON clients
  FOR EACH ROW EXECUTE FUNCTION app.clients_anonymization_guard();
CREATE TRIGGER trg_payment_account_secrets_tenant_check
  BEFORE INSERT OR UPDATE ON payment_account_secrets
  FOR EACH ROW EXECUTE FUNCTION app.payment_account_secrets_tenant_check();
CREATE TRIGGER trg_payment_accounts_guard
  BEFORE INSERT OR UPDATE ON payment_accounts
  FOR EACH ROW EXECUTE FUNCTION app.payment_accounts_guard();
CREATE TRIGGER trg_oauth_states_guard
  BEFORE UPDATE ON oauth_states
  FOR EACH ROW EXECUTE FUNCTION app.oauth_states_guard();
CREATE TRIGGER trg_email_outbox_guard
  BEFORE INSERT OR UPDATE ON email_outbox
  FOR EACH ROW EXECUTE FUNCTION app.email_outbox_guard();

-- ---------------------------------------------------------------------------
-- Propiedad de funciones SECURITY DEFINER y permisos de ejecución
-- ---------------------------------------------------------------------------

-- app.users_protect_columns y app.clients_anonymization_guard se quedan como
-- SECURITY INVOKER (propiedad de app_migrator). El resto pasa a app_definer.
GRANT CREATE ON SCHEMA app TO app_definer;
GRANT CREATE ON SCHEMA public TO app_definer;

DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'app'
      AND p.prosecdef
      AND p.proowner = (SELECT oid FROM pg_roles WHERE rolname = 'app_migrator')
  LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO app_definer', r.sig);
  END LOOP;
END;
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA app FROM PUBLIC;

-- Helpers que se usan en políticas/consultas o desde triggers SECURITY INVOKER.
GRANT EXECUTE ON FUNCTION app.is_active_owner(uuid, uuid) TO app_runtime, app_worker;
GRANT EXECUTE ON FUNCTION app.user_belongs_to_tenant(uuid, uuid) TO app_runtime, app_worker;

COMMIT;
