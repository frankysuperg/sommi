-- 0003 · Contexto de sesión, RLS, privilegios y funciones SECURITY DEFINER
-- Alineado con docs/03 §9, docs/05 (flujos 1 a 11) y docs/06 §5.
-- Todas las funciones de este archivo se crean como app_migrator y al final se
-- transfieren a app_definer (BYPASSRLS) salvo los helpers de contexto, para que
-- puedan operar sobre tablas con RLS forzada. EXECUTE se concede solo a los
-- roles previstos; nunca a PUBLIC.

BEGIN;

-- ---------------------------------------------------------------------------
-- 9.1 Contexto de sesión (helpers previos a las políticas)
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.current_tenant_id()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public
AS $$
DECLARE
  v text;
BEGIN
  v := nullif(btrim(current_setting('app.tenant_id', true)), '');
  IF v IS NULL THEN
    RETURN NULL;
  END IF;
  RETURN v::uuid;
EXCEPTION WHEN invalid_text_representation THEN
  RETURN NULL;
END;
$$;

CREATE FUNCTION app.current_user_id()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public
AS $$
DECLARE
  v text;
BEGIN
  v := nullif(btrim(current_setting('app.user_id', true)), '');
  IF v IS NULL THEN
    RETURN NULL;
  END IF;
  RETURN v::uuid;
EXCEPTION WHEN invalid_text_representation THEN
  RETURN NULL;
END;
$$;

CREATE FUNCTION app.is_platform_operator()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = pg_catalog, public
AS $$
  SELECT coalesce(
    lower(btrim(current_setting('app.is_platform_operator', true)))
      IN ('on', 'true', '1', 'yes'),
    false
  );
$$;

CREATE FUNCTION app.is_tenant_member(p_tenant_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT p_tenant_id IS NOT NULL AND p_user_id IS NOT NULL AND EXISTS (
    SELECT 1
    FROM memberships m
    JOIN users u ON u.id = m.user_id
    WHERE m.tenant_id = p_tenant_id
      AND m.user_id = p_user_id
      AND m.is_active
      AND u.is_active
  );
$$;

CREATE FUNCTION app.is_active_platform_operator(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT p_user_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM users u
    WHERE u.id = p_user_id AND u.is_platform_operator AND u.is_active
  );
$$;

-- ---------------------------------------------------------------------------
-- Utilidades internas
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.normalize_phone(p_phone text)
RETURNS char(10)
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
DECLARE
  v text;
BEGIN
  v := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  IF length(v) = 13 AND left(v, 3) = '521' THEN
    v := right(v, 10);
  ELSIF length(v) = 12 AND left(v, 2) = '52' THEN
    v := right(v, 10);
  END IF;
  IF length(v) <> 10 THEN
    RAISE EXCEPTION 'El teléfono debe contener 10 dígitos (México)'
      USING ERRCODE = '23514';
  END IF;
  RETURN v::char(10);
END;
$$;

-- Sanea old_values/new_values de auditoría: elimina PII, tokens, secretos y
-- payloads de correo de forma recursiva.
CREATE FUNCTION app.sanitize_audit_json(p_value jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_key text;
  v_elem jsonb;
  v_result jsonb;
  v_sensitive constant text[] := ARRAY[
    'email', 'correo', 'correo_electronico', 'recipient_email',
    'phone', 'telefono', 'phone_raw', 'phone_normalized',
    'name', 'full_name', 'client_name', 'razon_social',
    'payload', 'token', 'manage_token', 'manage_token_hash',
    'access_token', 'refresh_token', 'access_token_enc', 'refresh_token_enc',
    'token_hash', 'state_hash', 'password', 'password_hash',
    'secret', 'authorization', 'card_number', 'cvv', 'pan',
    'description', 'summary', 'resolution_summary', 'last_error'
  ];
BEGIN
  IF p_value IS NULL THEN
    RETURN NULL;
  END IF;
  IF jsonb_typeof(p_value) = 'object' THEN
    v_result := '{}'::jsonb;
    FOR v_key, v_elem IN SELECT key, value FROM jsonb_each(p_value) LOOP
      IF lower(v_key) = ANY (v_sensitive) THEN
        CONTINUE;
      END IF;
      v_result := jsonb_set(
        v_result,
        ARRAY[v_key],
        coalesce(app.sanitize_audit_json(v_elem), 'null'::jsonb),
        true
      );
    END LOOP;
    RETURN v_result;
  ELSIF jsonb_typeof(p_value) = 'array' THEN
    SELECT coalesce(jsonb_agg(app.sanitize_audit_json(elem)), '[]'::jsonb)
      INTO v_result
      FROM jsonb_array_elements(p_value) AS elem;
    RETURN v_result;
  END IF;
  RETURN p_value;
END;
$$;

-- Rechaza payloads de correo con claves que sugieran tokens, contraseñas,
-- credenciales o datos de tarjeta.
CREATE FUNCTION app.jsonb_has_forbidden_email_key(p_value jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_key text;
  v_elem jsonb;
  v_k text;
BEGIN
  IF p_value IS NULL THEN
    RETURN false;
  END IF;
  IF jsonb_typeof(p_value) = 'object' THEN
    FOR v_key, v_elem IN SELECT key, value FROM jsonb_each(p_value) LOOP
      v_k := lower(v_key);
      IF v_k LIKE '%token%' OR v_k LIKE '%password%' OR v_k LIKE '%contrasena%'
         OR v_k LIKE '%secret%' OR v_k LIKE '%authorization%'
         OR v_k LIKE '%cvv%' OR v_k LIKE '%card%' OR v_k LIKE '%tarjeta%'
         OR v_k IN ('pan', 'payload', 'credenciales', 'access_key', 'api_key')
         OR app.jsonb_has_forbidden_email_key(v_elem)
      THEN
        RETURN true;
      END IF;
    END LOOP;
    RETURN false;
  ELSIF jsonb_typeof(p_value) = 'array' THEN
    FOR v_elem IN SELECT value FROM jsonb_array_elements(p_value) LOOP
      IF app.jsonb_has_forbidden_email_key(v_elem) THEN
        RETURN true;
      END IF;
    END LOOP;
    RETURN false;
  END IF;
  RETURN false;
END;
$$;

-- Verifica que el negocio tenga identidad legal completa, aviso vigente y
-- términos vigentes (requisito para publicar, cobrar en línea y conectar MP).
CREATE FUNCTION app.assert_tenant_legal_complete(p_tenant_id uuid)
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

  IF array_length(v_missing, 1) IS NOT NULL THEN
    RAISE EXCEPTION 'El negocio % no cumple los requisitos legales: %',
      p_tenant_id, array_to_string(v_missing, ', ')
      USING ERRCODE = '23514';
  END IF;
END;
$$;

CREATE FUNCTION app.write_audit_log(
  p_tenant_id uuid,
  p_actor_type actor_type,
  p_actor_user_id uuid,
  p_action text,
  p_entity_type text,
  p_entity_id uuid DEFAULT NULL,
  p_old_values jsonb DEFAULT NULL,
  p_new_values jsonb DEFAULT NULL,
  p_reason text DEFAULT NULL,
  p_ip inet DEFAULT NULL
) RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_id bigint;
BEGIN
  INSERT INTO audit_logs (
    tenant_id, actor_type, actor_user_id, action, entity_type, entity_id,
    old_values, new_values, reason, ip
  ) VALUES (
    p_tenant_id, p_actor_type, p_actor_user_id, p_action, p_entity_type, p_entity_id,
    app.sanitize_audit_json(p_old_values), app.sanitize_audit_json(p_new_values),
    left(p_reason, 500), p_ip
  )
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE FUNCTION app.require_platform_operator()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF NOT app.is_platform_operator()
     OR NOT app.is_active_platform_operator(app.current_user_id()) THEN
    RAISE EXCEPTION 'Se requiere un operador de plataforma activo'
      USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION app.reject_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  RAISE EXCEPTION 'La tabla % no permite borrado físico', TG_TABLE_NAME
    USING ERRCODE = '55000';
END;
$$;

-- Wrapper público de auditoría para acciones del panel y de plataforma.
CREATE FUNCTION public.write_audit_log(
  p_tenant_id uuid,
  p_actor_type actor_type,
  p_actor_user_id uuid,
  p_action text,
  p_entity_type text,
  p_entity_id uuid DEFAULT NULL,
  p_old_values jsonb DEFAULT NULL,
  p_new_values jsonb DEFAULT NULL,
  p_reason text DEFAULT NULL,
  p_ip inet DEFAULT NULL
) RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_uid uuid := app.current_user_id();
BEGIN
  IF length(btrim(coalesce(p_action, ''))) = 0 OR length(btrim(coalesce(p_entity_type, ''))) = 0 THEN
    RAISE EXCEPTION 'action y entity_type son obligatorios' USING ERRCODE = '23514';
  END IF;

  IF p_tenant_id IS NULL THEN
    IF NOT (app.is_platform_operator() AND app.is_active_platform_operator(v_uid)) THEN
      RAISE EXCEPTION 'Solo un operador de plataforma puede auditar acciones de plataforma'
        USING ERRCODE = '42501';
    END IF;
  ELSIF p_tenant_id IS DISTINCT FROM app.current_tenant_id()
        AND NOT (app.is_platform_operator() AND app.is_active_platform_operator(v_uid)) THEN
    RAISE EXCEPTION 'No puede auditar otro negocio' USING ERRCODE = '42501';
  END IF;

  IF p_actor_type IN ('cliente', 'sistema') THEN
    IF p_actor_user_id IS NOT NULL THEN
      RAISE EXCEPTION 'El actor % no debe llevar usuario', p_actor_type USING ERRCODE = '23514';
    END IF;
  ELSIF p_actor_type = 'usuario' THEN
    IF p_actor_user_id IS DISTINCT FROM v_uid THEN
      RAISE EXCEPTION 'El actor usuario debe ser el usuario de la sesión' USING ERRCODE = '42501';
    END IF;
  ELSIF p_actor_type = 'operador_plataforma' THEN
    IF p_actor_user_id IS DISTINCT FROM v_uid
       OR NOT (app.is_platform_operator() AND app.is_active_platform_operator(v_uid)) THEN
      RAISE EXCEPTION 'El actor operador_plataforma debe ser el operador de la sesión'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN app.write_audit_log(
    p_tenant_id, p_actor_type, p_actor_user_id, p_action, p_entity_type, p_entity_id,
    p_old_values, p_new_values, p_reason, p_ip
  );
END;
$$;

-- El borrado físico de clientes no está permitido (solo anonimización).
CREATE TRIGGER trg_clients_no_delete
  BEFORE DELETE ON clients
  FOR EACH ROW EXECUTE FUNCTION app.reject_delete();

-- ---------------------------------------------------------------------------
-- 9.2 RLS forzada y políticas
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  t text;
BEGIN
  FOR t IN
    SELECT tablename FROM pg_tables WHERE schemaname = 'public'
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
  END LOOP;
END;
$$;

-- tenants
CREATE POLICY tenants_select_member ON tenants
  FOR SELECT USING (id = app.current_tenant_id() AND app.is_tenant_member(id, app.current_user_id()));
CREATE POLICY tenants_select_operator ON tenants
  FOR SELECT USING (app.is_platform_operator());
CREATE POLICY tenants_insert_operator ON tenants
  FOR INSERT WITH CHECK (app.is_platform_operator());
CREATE POLICY tenants_update_owner ON tenants
  FOR UPDATE
  USING (id = app.current_tenant_id() AND app.is_active_owner(id, app.current_user_id()))
  WITH CHECK (id = app.current_tenant_id() AND app.is_active_owner(id, app.current_user_id()));
CREATE POLICY tenants_update_operator ON tenants
  FOR UPDATE USING (app.is_platform_operator()) WITH CHECK (app.is_platform_operator());

-- users
CREATE POLICY users_select ON users
  FOR SELECT USING (
    id = app.current_user_id()
    OR app.is_platform_operator()
    OR (app.is_tenant_member(app.current_tenant_id(), app.current_user_id())
        AND app.is_tenant_member(app.current_tenant_id(), users.id))
  );
CREATE POLICY users_insert_operator ON users
  FOR INSERT WITH CHECK (app.is_platform_operator());
CREATE POLICY users_update_self ON users
  FOR UPDATE USING (id = app.current_user_id()) WITH CHECK (id = app.current_user_id());
CREATE POLICY users_update_operator ON users
  FOR UPDATE USING (app.is_platform_operator()) WITH CHECK (app.is_platform_operator());

-- memberships
CREATE POLICY memberships_select ON memberships
  FOR SELECT USING (
    (tenant_id = app.current_tenant_id()
      AND (user_id = app.current_user_id() OR app.is_active_owner(tenant_id, app.current_user_id())))
    OR app.is_platform_operator()
  );
CREATE POLICY memberships_owner_all ON memberships
  FOR ALL
  USING (
    (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
    OR app.is_platform_operator()
  )
  WITH CHECK (
    (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
    OR app.is_platform_operator()
  );

-- invitations
CREATE POLICY invitations_owner_all ON invitations
  FOR ALL
  USING (
    (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
    OR app.is_platform_operator()
  )
  WITH CHECK (
    (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
    OR app.is_platform_operator()
  );

-- sessions y recuperación de contraseña
CREATE POLICY sessions_own ON sessions
  FOR ALL USING (user_id = app.current_user_id()) WITH CHECK (user_id = app.current_user_id());
CREATE POLICY password_reset_tokens_own ON password_reset_tokens
  FOR ALL USING (user_id = app.current_user_id()) WITH CHECK (user_id = app.current_user_id());

-- oauth_states
CREATE POLICY oauth_states_owner_all ON oauth_states
  FOR ALL
  USING (
    (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
    OR app.is_platform_operator()
  )
  WITH CHECK (
    (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
    OR app.is_platform_operator()
  );

-- Tablas de negocio con aislamiento simple por tenant_id
DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'services', 'professionals', 'professional_services', 'professional_schedules',
    'tenant_closures', 'professional_blocks', 'clients', 'appointments',
    'appointment_status_history', 'transactions', 'transaction_lines', 'expenses',
    'checkout_sessions', 'payments', 'payment_refunds'
  ]
  LOOP
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT USING (tenant_id = app.current_tenant_id() AND app.is_tenant_member(tenant_id,app.current_user_id()))',
      t || '_tenant_isolation', t
    );
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR ALL USING (tenant_id = app.current_tenant_id() AND app.is_tenant_member(tenant_id,app.current_user_id()) AND EXISTS (SELECT FROM tenants WHERE id = tenant_id AND is_active))',
      t || '_negocio_activo', t
    );
  END LOOP;
END;
$$;

-- payment_accounts: solo dueño activo del negocio
CREATE POLICY payment_accounts_select_owner ON payment_accounts
  FOR SELECT USING (
    tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id())
  );

-- Versiones de aviso y términos: lectura del negocio, escritura del dueño
CREATE POLICY privacy_notice_versions_select ON privacy_notice_versions
  FOR SELECT USING (tenant_id = app.current_tenant_id());
CREATE POLICY privacy_notice_versions_owner_insert ON privacy_notice_versions
  FOR INSERT WITH CHECK (
    tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id())
  );
CREATE POLICY privacy_notice_versions_owner_update ON privacy_notice_versions
  FOR UPDATE
  USING (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
  WITH CHECK (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()));

CREATE POLICY terms_versions_select ON terms_versions
  FOR SELECT USING (tenant_id = app.current_tenant_id());
CREATE POLICY terms_versions_owner_insert ON terms_versions
  FOR INSERT WITH CHECK (
    tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id())
  );
CREATE POLICY terms_versions_owner_update ON terms_versions
  FOR UPDATE
  USING (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
  WITH CHECK (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()));

-- arco_requests: solo dueño activo del negocio
CREATE POLICY arco_requests_owner_all ON arco_requests
  FOR ALL
  USING (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
  WITH CHECK (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()));

-- email_outbox: solo lectura de columnas no sensibles por el dueño (column grants)
CREATE POLICY email_outbox_select_tenant ON email_outbox
  FOR SELECT USING (
    (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
    OR app.is_platform_operator()
  );

-- audit_logs: solo el dueño del negocio (y operadores de plataforma)
CREATE POLICY audit_logs_select_owner ON audit_logs
  FOR SELECT USING (
    (tenant_id = app.current_tenant_id() AND app.is_active_owner(tenant_id, app.current_user_id()))
    OR app.is_platform_operator()
  );

-- security_incident_tenants: el negocio solo lee sus filas
CREATE POLICY security_incident_tenants_select_tenant ON security_incident_tenants
  FOR SELECT USING (tenant_id = app.current_tenant_id() AND owner_notified_at IS NOT NULL
    AND app.is_active_owner(tenant_id, app.current_user_id()));

-- Tablas de plataforma / secretos / webhooks: sin políticas (deny-all).
-- payment_account_secrets, webhook_events, platform_documents, security_incidents.

-- ---------------------------------------------------------------------------
-- Privilegios de tablas y secuencias
-- ---------------------------------------------------------------------------

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, app_runtime, app_worker;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, app_runtime, app_worker;

GRANT USAGE ON SCHEMA public TO app_runtime, app_worker;

-- app_runtime: acceso acotado por RLS y por columnas
GRANT SELECT, INSERT, UPDATE ON tenants TO app_runtime;

GRANT SELECT, INSERT ON users TO app_runtime;
GRANT UPDATE (
  email, password_hash, full_name, is_active, email_verified_at, last_login_at,
  platform_privacy_notice_version, platform_privacy_consent_at,
  platform_terms_version, platform_terms_accepted_at
) ON users TO app_runtime;

GRANT SELECT, INSERT, UPDATE, DELETE ON memberships, invitations TO app_runtime;
GRANT SELECT, INSERT, UPDATE, DELETE ON sessions, password_reset_tokens TO app_runtime;

GRANT SELECT, INSERT, UPDATE, DELETE ON
  services, professionals, professional_services, professional_schedules,
  tenant_closures, professional_blocks
TO app_runtime;

GRANT SELECT, INSERT, UPDATE ON clients TO app_runtime;
GRANT SELECT, INSERT, UPDATE ON appointments TO app_runtime;
GRANT SELECT, INSERT ON appointment_status_history TO app_runtime;
GRANT USAGE, SELECT ON SEQUENCE appointment_status_history_id_seq TO app_runtime;
GRANT SELECT, INSERT, UPDATE ON transactions TO app_runtime;
GRANT SELECT, INSERT ON transaction_lines TO app_runtime;
GRANT SELECT, INSERT, UPDATE ON expenses TO app_runtime;

GRANT SELECT ON payment_accounts, oauth_states TO app_runtime;
GRANT INSERT, UPDATE ON oauth_states TO app_runtime;
GRANT SELECT ON checkout_sessions, payments, payment_refunds TO app_runtime;

GRANT SELECT ON privacy_notice_versions, terms_versions TO app_runtime;
GRANT INSERT ON privacy_notice_versions, terms_versions TO app_runtime;
GRANT UPDATE (is_current) ON privacy_notice_versions, terms_versions TO app_runtime;

GRANT SELECT, INSERT ON arco_requests TO app_runtime;
GRANT UPDATE (identity_verified_at, identity_verification_method, status, handled_by_user_id)
  ON arco_requests TO app_runtime;

GRANT SELECT (
  id, tenant_id, appointment_id, template, status, attempts,
  next_attempt_at, created_at, sent_at
) ON email_outbox TO app_runtime;

GRANT SELECT ON audit_logs, security_incident_tenants TO app_runtime;

-- app_worker no tiene privilegios directos sobre tablas: todo pasa por funciones.

-- ---------------------------------------------------------------------------
-- Límite público: visibilidad del negocio y consultas de solo lectura
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.tenant_is_public(p_tenant_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM tenants t
    WHERE t.id = p_tenant_id
      AND t.is_active
      AND t.is_published
      AND t.legal_name IS NOT NULL AND length(btrim(t.legal_name)) > 0
      AND t.rfc IS NOT NULL AND length(btrim(t.rfc)) > 0
      AND t.address_text IS NOT NULL AND length(btrim(t.address_text)) > 0
      AND t.phone IS NOT NULL AND length(btrim(t.phone)) > 0
      AND t.contact_email IS NOT NULL AND length(btrim(t.contact_email::text)) > 0
      AND EXISTS (
        SELECT 1 FROM privacy_notice_versions p
        WHERE p.tenant_id = t.id AND p.is_current
          AND length(btrim(p.summary_md)) > 0 AND length(btrim(p.body_md)) > 0
      )
      AND EXISTS (
        SELECT 1 FROM terms_versions tv
        WHERE tv.tenant_id = t.id AND tv.is_current
          AND length(btrim(tv.body_md)) > 0
      )
      AND EXISTS (
        SELECT 1 FROM services s
        WHERE s.tenant_id = t.id AND s.is_active
      )
      AND EXISTS (
        SELECT 1
        FROM professionals pr
        WHERE pr.tenant_id = t.id AND pr.is_active
          AND EXISTS (
            SELECT 1 FROM professional_schedules ps
            WHERE ps.tenant_id = t.id AND ps.professional_id = pr.id
          )
          AND EXISTS (
            SELECT 1
            FROM professional_services psv
            JOIN services s2 ON s2.tenant_id = psv.tenant_id AND s2.id = psv.service_id
            WHERE psv.tenant_id = t.id AND psv.professional_id = pr.id AND s2.is_active
          )
      )
  );
$$;

CREATE FUNCTION public.get_storefront(p_slug text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant tenants%ROWTYPE;
  v_result jsonb;
BEGIN
  IF p_slug IS NULL OR length(btrim(p_slug)) = 0 THEN
    RETURN NULL;
  END IF;
  SELECT * INTO v_tenant FROM tenants WHERE slug = p_slug::citext;
  IF NOT FOUND OR NOT app.tenant_is_public(v_tenant.id) THEN
    RETURN NULL;
  END IF;

  SELECT jsonb_build_object(
    'id', v_tenant.id,
    'slug', v_tenant.slug::text,
    'name', v_tenant.name,
    'legal_name', v_tenant.legal_name,
    'rfc', v_tenant.rfc,
    'description', v_tenant.description,
    'logo_url', v_tenant.logo_url,
    'primary_color', v_tenant.primary_color,
    'phone', v_tenant.phone,
    'contact_email', v_tenant.contact_email::text,
    'address_text', v_tenant.address_text,
    'map_url', v_tenant.map_url,
    'social_links', v_tenant.social_links,
    'public_hours', v_tenant.public_hours,
    'timezone', v_tenant.timezone,
    'currency', v_tenant.currency,
    'cancellation_window_hours', v_tenant.cancellation_window_hours,
    'min_advance_minutes', v_tenant.min_advance_minutes,
    'booking_horizon_days', v_tenant.booking_horizon_days,
    'manual_approval', v_tenant.manual_approval,
    'online_payment_enabled', v_tenant.online_payment_enabled,
    'payment_hold_minutes', v_tenant.payment_hold_minutes,
    'privacy_notice_version', pv.version,
    'privacy_summary_md', pv.summary_md,
    'terms_version', tv.version,
    'terms_body_md', tv.body_md
  )
  INTO v_result
  FROM privacy_notice_versions pv
  JOIN terms_versions tv ON tv.tenant_id = v_tenant.id AND tv.is_current
  WHERE pv.tenant_id = v_tenant.id AND pv.is_current;

  RETURN v_result;
END;
$$;

CREATE FUNCTION public.get_public_booking_catalog(p_slug text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant tenants%ROWTYPE;
  v_services jsonb;
  v_professionals jsonb;
  v_closures jsonb;
BEGIN
  IF p_slug IS NULL OR length(btrim(p_slug)) = 0 THEN
    RETURN NULL;
  END IF;
  SELECT * INTO v_tenant FROM tenants WHERE slug = p_slug::citext;
  IF NOT FOUND OR NOT app.tenant_is_public(v_tenant.id) THEN
    RETURN NULL;
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', s.id,
    'name', s.name,
    'description', s.description,
    'duration_minutes', s.duration_minutes,
    'price_cents', s.price_cents,
    'color', s.color
  ) ORDER BY s.name, s.id), '[]'::jsonb)
  INTO v_services
  FROM services s
  WHERE s.tenant_id = v_tenant.id AND s.is_active;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', p.id,
    'display_name', p.display_name,
    'color', p.color,
    'service_ids', (
      SELECT coalesce(jsonb_agg(psv.service_id ORDER BY psv.service_id), '[]'::jsonb)
      FROM professional_services psv
      JOIN services s ON s.tenant_id = psv.tenant_id AND s.id = psv.service_id
      WHERE psv.tenant_id = v_tenant.id AND psv.professional_id = p.id AND s.is_active
    ),
    'schedules', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'weekday', sch.weekday,
        'start_time', sch.start_time,
        'end_time', sch.end_time
      ) ORDER BY sch.weekday, sch.start_time), '[]'::jsonb)
      FROM professional_schedules sch
      WHERE sch.tenant_id = v_tenant.id AND sch.professional_id = p.id
    )
  ) ORDER BY p.display_name, p.id), '[]'::jsonb)
  INTO v_professionals
  FROM professionals p
  WHERE p.tenant_id = v_tenant.id AND p.is_active
    AND EXISTS (
      SELECT 1 FROM professional_schedules sch
      WHERE sch.tenant_id = v_tenant.id AND sch.professional_id = p.id
    )
    AND EXISTS (
      SELECT 1 FROM professional_services psv
      JOIN services s ON s.tenant_id = psv.tenant_id AND s.id = psv.service_id
      WHERE psv.tenant_id = v_tenant.id AND psv.professional_id = p.id AND s.is_active
    );

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'start_date', tc.start_date,
    'end_date', tc.end_date,
    'reason', tc.reason
  ) ORDER BY tc.start_date), '[]'::jsonb)
  INTO v_closures
  FROM tenant_closures tc
  WHERE tc.tenant_id = v_tenant.id AND tc.end_date >= (now() AT TIME ZONE v_tenant.timezone)::date;

  RETURN jsonb_build_object(
    'business', jsonb_build_object(
      'id', v_tenant.id,
      'slug', v_tenant.slug::text,
      'name', v_tenant.name,
      'timezone', v_tenant.timezone,
      'currency', v_tenant.currency,
      'cancellation_window_hours', v_tenant.cancellation_window_hours,
      'min_advance_minutes', v_tenant.min_advance_minutes,
      'booking_horizon_days', v_tenant.booking_horizon_days,
      'manual_approval', v_tenant.manual_approval,
      'online_payment_enabled', v_tenant.online_payment_enabled,
      'payment_hold_minutes', v_tenant.payment_hold_minutes
    ),
    'services', v_services,
    'professionals', v_professionals,
    'closures', v_closures
  );
END;
$$;

CREATE FUNCTION public.get_public_terms(p_slug text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_result jsonb;
BEGIN
  SELECT jsonb_build_object(
    'business_slug', t.slug::text,
    'business_name', t.name,
    'version', tv.version,
    'body_md', tv.body_md,
    'published_at', tv.published_at
  )
  INTO v_result
  FROM tenants t
  JOIN terms_versions tv ON tv.tenant_id = t.id AND tv.is_current
  WHERE t.slug = p_slug::citext AND app.tenant_is_public(t.id);
  RETURN v_result;
END;
$$;

CREATE FUNCTION public.get_public_privacy_notice(p_slug text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_result jsonb;
BEGIN
  SELECT jsonb_build_object(
    'business_slug', t.slug::text,
    'business_name', t.name,
    'version', pv.version,
    'summary_md', pv.summary_md,
    'body_md', pv.body_md,
    'published_at', pv.published_at
  )
  INTO v_result
  FROM tenants t
  JOIN privacy_notice_versions pv ON pv.tenant_id = t.id AND pv.is_current
  WHERE t.slug = p_slug::citext AND app.tenant_is_public(t.id);
  RETURN v_result;
END;
$$;

CREATE FUNCTION public.get_platform_document(p_doc_type platform_document_type)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_result jsonb;
BEGIN
  SELECT jsonb_build_object(
    'doc_type', d.doc_type,
    'version', d.version,
    'title', d.title,
    'body_md', d.body_md,
    'published_at', d.published_at
  )
  INTO v_result
  FROM platform_documents d
  WHERE d.doc_type = p_doc_type AND d.is_current;
  RETURN v_result;
END;
$$;

-- ---------------------------------------------------------------------------
-- Reserva pública y gestión por enlace (flujos 1 a 3)
-- ---------------------------------------------------------------------------

-- Valida que el horario sea reservable según catálogo, horario semanal, cierres,
-- bloqueos, anticipación mínima y horizonte. Devuelve la duración (snapshot o
-- la del servicio actual si no se pasa override).
CREATE FUNCTION app.assert_public_slot(
  p_tenant_id uuid,
  p_service_id uuid,
  p_professional_id uuid,
  p_starts_at timestamptz,
  p_duration_override smallint DEFAULT NULL
) RETURNS smallint
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant tenants%ROWTYPE;
  v_service services%ROWTYPE;
  v_professionals_id uuid;
  v_duration smallint;
  v_ends_at timestamptz;
  v_local_start timestamp;
  v_local_end timestamp;
  v_local_date date;
  v_weekday smallint;
BEGIN
  SELECT * INTO v_tenant FROM tenants WHERE id = p_tenant_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El negocio no existe' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_service FROM services
  WHERE tenant_id = p_tenant_id AND id = p_service_id AND is_active;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El servicio no está disponible' USING ERRCODE = 'P0005';
  END IF;

  SELECT id INTO v_professionals_id FROM professionals
  WHERE tenant_id = p_tenant_id AND id = p_professional_id AND is_active;
  IF v_professionals_id IS NULL THEN
    RAISE EXCEPTION 'El profesional no está disponible' USING ERRCODE = 'P0005';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM professional_services
    WHERE tenant_id = p_tenant_id
      AND professional_id = p_professional_id
      AND service_id = p_service_id
  ) THEN
    RAISE EXCEPTION 'El profesional no ofrece ese servicio' USING ERRCODE = 'P0005';
  END IF;

  v_duration := coalesce(p_duration_override, v_service.duration_minutes);
  IF v_duration IS NULL OR v_duration <= 0 THEN
    RAISE EXCEPTION 'Duración de cita inválida' USING ERRCODE = '23514';
  END IF;

  IF p_starts_at < now() + make_interval(mins => v_tenant.min_advance_minutes) THEN
    RAISE EXCEPTION 'El horario no cumple la anticipación mínima del negocio' USING ERRCODE = 'P0003';
  END IF;
  IF p_starts_at > now() + make_interval(days => v_tenant.booking_horizon_days) THEN
    RAISE EXCEPTION 'El horario excede el horizonte de reserva del negocio' USING ERRCODE = 'P0003';
  END IF;

  v_ends_at := p_starts_at + make_interval(mins => v_duration);
  v_local_start := p_starts_at AT TIME ZONE v_tenant.timezone;
  v_local_end := v_ends_at AT TIME ZONE v_tenant.timezone;
  v_local_date := v_local_start::date;
  v_weekday := EXTRACT(ISODOW FROM v_local_start)::smallint;

  IF v_local_end::date <> v_local_date THEN
    RAISE EXCEPTION 'El horario no está disponible' USING ERRCODE = 'P0003';
  END IF;

  IF EXISTS (
    SELECT 1 FROM tenant_closures tc
    WHERE tc.tenant_id = p_tenant_id
      AND v_local_date BETWEEN tc.start_date AND tc.end_date
  ) THEN
    RAISE EXCEPTION 'El negocio está cerrado en esa fecha' USING ERRCODE = 'P0003';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM professional_schedules sch
    WHERE sch.tenant_id = p_tenant_id
      AND sch.professional_id = p_professional_id
      AND sch.weekday = v_weekday
      AND sch.start_time <= v_local_start::time
      AND sch.end_time >= v_local_end::time
  ) THEN
    RAISE EXCEPTION 'El horario está fuera del horario del profesional' USING ERRCODE = 'P0003';
  END IF;

  IF EXISTS (
    SELECT 1 FROM professional_blocks pb
    WHERE pb.tenant_id = p_tenant_id
      AND pb.professional_id = p_professional_id
      AND tstzrange(pb.starts_at, pb.ends_at, '[)') && tstzrange(p_starts_at, v_ends_at, '[)')
  ) THEN
    RAISE EXCEPTION 'El profesional no está disponible en ese horario' USING ERRCODE = 'P0003';
  END IF;

  RETURN v_duration;
END;
$$;

CREATE FUNCTION public.create_public_booking(
  p_slug text,
  p_appointment_id uuid,
  p_manage_token_hash char(64),
  p_service_id uuid,
  p_professional_id uuid,
  p_starts_at timestamptz,
  p_client_name text,
  p_client_phone text,
  p_client_email citext,
  p_privacy_version text,
  p_terms_version text,
  p_accept_privacy boolean,
  p_accept_terms boolean,
  p_client_ip inet,
  p_payment_policy_version text DEFAULT NULL,
  p_accept_payment_terms boolean DEFAULT false,
  p_accept_financial_consent boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant tenants%ROWTYPE;
  v_service services%ROWTYPE;
  v_duration smallint;
  v_ends_at timestamptz;
  v_status appointment_status;
  v_hold_expires_at timestamptz;
  v_privacy_version text;
  v_terms_version text;
  v_client_id uuid;
  v_phone char(10);
  v_email citext;
  v_name text;
  v_prof_name text;
  v_history_id bigint;
  v_has_payment_fields boolean;
BEGIN
  IF p_slug IS NULL OR length(btrim(p_slug)) = 0 THEN
    RAISE EXCEPTION 'Negocio no disponible' USING ERRCODE = 'P0002';
  END IF;
  IF p_appointment_id IS NULL THEN
    RAISE EXCEPTION 'appointment_id es obligatorio' USING ERRCODE = '23514';
  END IF;
  IF p_manage_token_hash IS NULL OR p_manage_token_hash !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'manage_token_hash inválido' USING ERRCODE = '23514';
  END IF;
  IF p_starts_at IS NULL THEN
    RAISE EXCEPTION 'La fecha y hora de la cita es obligatoria' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_tenant FROM tenants WHERE slug = p_slug::citext;
  IF NOT FOUND OR NOT app.tenant_is_public(v_tenant.id) THEN
    RAISE EXCEPTION 'Negocio no disponible para reservas' USING ERRCODE = 'P0002';
  END IF;

  PERFORM set_config('app.tenant_id', v_tenant.id::text, true);

  v_name := btrim(coalesce(p_client_name, ''));
  IF length(v_name) < 2 THEN
    RAISE EXCEPTION 'El nombre del cliente es obligatorio' USING ERRCODE = '23514';
  END IF;
  v_phone := app.normalize_phone(p_client_phone);
  v_email := nullif(lower(btrim(coalesce(p_client_email::text, ''))), '')::citext;
  IF v_email IS NOT NULL AND position('@' in v_email::text) < 2 THEN
    RAISE EXCEPTION 'El correo del cliente no es válido' USING ERRCODE = '23514';
  END IF;

  SELECT version INTO v_privacy_version FROM privacy_notice_versions
  WHERE tenant_id = v_tenant.id AND is_current;
  SELECT version INTO v_terms_version FROM terms_versions
  WHERE tenant_id = v_tenant.id AND is_current;

  IF NOT coalesce(p_accept_privacy, false) OR p_privacy_version IS DISTINCT FROM v_privacy_version THEN
    RAISE EXCEPTION 'Debe aceptar la versión vigente del aviso de privacidad' USING ERRCODE = '23514';
  END IF;
  IF NOT coalesce(p_accept_terms, false) OR p_terms_version IS DISTINCT FROM v_terms_version THEN
    RAISE EXCEPTION 'Debe aceptar la versión vigente de los términos y condiciones' USING ERRCODE = '23514';
  END IF;
  IF p_client_ip IS NULL THEN
    RAISE EXCEPTION 'Se requiere la IP del cliente para la evidencia de aceptación' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_service FROM services
  WHERE tenant_id = v_tenant.id AND id = p_service_id AND is_active;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El servicio no está disponible' USING ERRCODE = 'P0005';
  END IF;

  v_duration := app.assert_public_slot(v_tenant.id, p_service_id, p_professional_id, p_starts_at);
  v_ends_at := p_starts_at + make_interval(mins => v_duration);

  IF v_tenant.online_payment_enabled THEN
    IF NOT coalesce(p_accept_payment_terms, false)
       OR NOT coalesce(p_accept_financial_consent, false)
       OR p_payment_policy_version IS NULL
       OR p_payment_policy_version IS DISTINCT FROM v_terms_version
    THEN
      RAISE EXCEPTION 'Con pago en línea se requieren las condiciones de pago y el consentimiento financiero expreso'
        USING ERRCODE = '23514';
    END IF;
    v_status := 'pendiente_pago';
    v_hold_expires_at := now() + make_interval(mins => v_tenant.payment_hold_minutes);
    v_has_payment_fields := true;
  ELSIF v_tenant.manual_approval THEN
    v_status := 'pendiente';
    v_hold_expires_at := NULL;
    v_has_payment_fields := false;
  ELSE
    v_status := 'confirmada';
    v_hold_expires_at := NULL;
    v_has_payment_fields := false;
  END IF;

  INSERT INTO clients (tenant_id, name, phone_raw, phone_normalized, email, created_by_user_id)
  VALUES (v_tenant.id, v_name, p_client_phone, v_phone, v_email, NULL)
  ON CONFLICT (tenant_id, phone_normalized) WHERE phone_normalized IS NOT NULL
  DO UPDATE SET
    name = EXCLUDED.name,
    phone_raw = EXCLUDED.phone_raw,
    email = coalesce(EXCLUDED.email, clients.email),
    updated_at = now()
  RETURNING id INTO v_client_id;

  INSERT INTO appointments (
    id, tenant_id, client_id, professional_id, service_id, status, origin,
    starts_at, ends_at, hold_expires_at,
    service_name, duration_minutes, list_price_cents, supplies_cost_cents,
    manage_token_hash, manage_token_expires_at,
    privacy_notice_version, consent_at, consent_ip,
    terms_version, terms_accepted_at, terms_ip,
    payment_policy_version, payment_terms_accepted_at, payment_terms_ip,
    financial_consent_at, financial_consent_ip,
    created_by_user_id, confirmed_at
  ) VALUES (
    p_appointment_id, v_tenant.id, v_client_id, p_professional_id, p_service_id, v_status, 'en_linea',
    p_starts_at, v_ends_at, v_hold_expires_at,
    v_service.name, v_duration, v_service.price_cents, v_service.supplies_cost_cents,
    p_manage_token_hash, v_ends_at + interval '30 days',
    v_privacy_version, now(), p_client_ip,
    v_terms_version, now(), p_client_ip,
    CASE WHEN v_has_payment_fields THEN p_payment_policy_version END,
    CASE WHEN v_has_payment_fields THEN now() END,
    CASE WHEN v_has_payment_fields THEN p_client_ip END,
    CASE WHEN v_has_payment_fields THEN now() END,
    CASE WHEN v_has_payment_fields THEN p_client_ip END,
    NULL,
    CASE WHEN v_status = 'confirmada' THEN now() ELSE NULL END
  );

  INSERT INTO appointment_status_history (
    tenant_id, appointment_id, from_status, to_status, actor, changed_by_user_id,
    reason_code, reason
  ) VALUES (
    v_tenant.id, p_appointment_id, NULL, v_status, 'sistema', NULL,
    'reserva_en_linea', 'Reserva creada desde el sitio público'
  ) RETURNING id INTO v_history_id;

  PERFORM app.write_audit_log(
    v_tenant.id, 'sistema', NULL, 'cita.creada', 'appointment', p_appointment_id,
    NULL,
    jsonb_build_object(
      'status', v_status,
      'origin', 'en_linea',
      'service_id', p_service_id,
      'professional_id', p_professional_id,
      'starts_at', p_starts_at,
      'ends_at', v_ends_at,
      'list_price_cents', v_service.price_cents,
      'duration_minutes', v_duration
    ),
    'Reserva pública'
  );

  IF v_status = 'confirmada' AND v_email IS NOT NULL THEN
    SELECT display_name INTO v_prof_name FROM professionals
    WHERE tenant_id = v_tenant.id AND id = p_professional_id;
    PERFORM app.enqueue_email_internal(
      v_tenant.id, p_appointment_id, v_email, 'confirmacion_cita',
      jsonb_build_object(
        'business_name', v_tenant.name,
        'business_slug', v_tenant.slug::text,
        'timezone', v_tenant.timezone,
        'service_name', v_service.name,
        'professional_name', v_prof_name,
        'starts_at', p_starts_at,
        'ends_at', v_ends_at,
        'duration_minutes', v_duration,
        'list_price_cents', v_service.price_cents,
        'cancellation_window_hours', v_tenant.cancellation_window_hours
      ),
      'cita:' || p_appointment_id::text || ':confirmacion_cita'
    );
  END IF;

  RETURN jsonb_build_object(
    'appointment_id', p_appointment_id,
    'status', v_status,
    'hold_expires_at', v_hold_expires_at,
    'starts_at', p_starts_at,
    'ends_at', v_ends_at,
    'duration_minutes', v_duration,
    'list_price_cents', v_service.price_cents,
    'service_id', p_service_id,
    'service_name', v_service.name,
    'professional_id', p_professional_id,
    'client_id', v_client_id,
    'privacy_notice_version', v_privacy_version,
    'terms_version', v_terms_version,
    'requires_online_payment', v_status = 'pendiente_pago'
  );
END;
$$;

CREATE FUNCTION public.get_appointment_by_token(p_token_hash char(64))
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_appt appointments%ROWTYPE;
  v_tenant tenants%ROWTYPE;
  v_prof_name text;
  v_window_allowed boolean;
BEGIN
  IF p_token_hash IS NULL OR p_token_hash !~ '^[0-9a-f]{64}$' THEN
    RETURN NULL;
  END IF;

  SELECT * INTO v_appt FROM appointments
  WHERE manage_token_hash = p_token_hash
    AND manage_token_expires_at > now()
    AND status IN ('pendiente_pago', 'pendiente', 'confirmada');
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  SELECT * INTO v_tenant FROM tenants WHERE id = v_appt.tenant_id;
  SELECT display_name INTO v_prof_name FROM professionals
  WHERE tenant_id = v_appt.tenant_id AND id = v_appt.professional_id;

  v_window_allowed := v_appt.status IN ('pendiente', 'confirmada')
    AND now() <= v_appt.starts_at - make_interval(hours => v_tenant.cancellation_window_hours);

  RETURN jsonb_build_object(
    'appointment_id', v_appt.id,
    'status', v_appt.status,
    'business_name', v_tenant.name,
    'business_slug', v_tenant.slug::text,
    'business_legal_name', v_tenant.legal_name,
    'business_phone', v_tenant.phone,
    'timezone', v_tenant.timezone,
    'service_name', v_appt.service_name,
    'professional_name', v_prof_name,
    'starts_at', v_appt.starts_at,
    'ends_at', v_appt.ends_at,
    'duration_minutes', v_appt.duration_minutes,
    'list_price_cents', v_appt.list_price_cents,
    'hold_expires_at', v_appt.hold_expires_at,
    'cancellation_window_hours', v_tenant.cancellation_window_hours,
    'can_cancel', v_window_allowed,
    'can_reschedule', v_window_allowed
  );
END;
$$;

CREATE FUNCTION public.cancel_or_reschedule_by_token(
  p_token_hash char(64),
  p_action text,
  p_new_starts_at timestamptz DEFAULT NULL,
  p_reason text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_appt appointments%ROWTYPE;
  v_tenant tenants%ROWTYPE;
  v_payment payments%ROWTYPE;
  v_has_payment boolean := false;
  v_duration smallint;
  v_new_ends_at timestamptz;
  v_history_id bigint;
  v_email citext;
  v_reason text;
  v_prof_name text;
  v_cancel_result jsonb;
BEGIN
  IF p_token_hash IS NULL OR p_token_hash !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Enlace de gestión inválido o vencido' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_appt FROM appointments
  WHERE manage_token_hash = p_token_hash
    AND manage_token_expires_at > now()
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Enlace de gestión inválido o vencido' USING ERRCODE = 'P0002';
  END IF;
  IF v_appt.status = 'pendiente_pago' THEN
    RAISE EXCEPTION 'Una cita pendiente de pago no se gestiona desde este enlace' USING ERRCODE = 'P0004';
  END IF;
  IF v_appt.status NOT IN ('pendiente', 'confirmada') THEN
    RAISE EXCEPTION 'La cita ya no está vigente' USING ERRCODE = 'P0004';
  END IF;

  SELECT * INTO v_tenant FROM tenants WHERE id = v_appt.tenant_id;
  PERFORM set_config('app.tenant_id', v_appt.tenant_id::text, true);

  IF now() > v_appt.starts_at - make_interval(hours => v_tenant.cancellation_window_hours) THEN
    RAISE EXCEPTION 'La cita está fuera de la ventana de cancelación o reprogramación; contacta al negocio'
      USING ERRCODE = 'P0003';
  END IF;

  SELECT email INTO v_email FROM clients
  WHERE tenant_id = v_appt.tenant_id AND id = v_appt.client_id;

  IF p_action = 'reprogramar' THEN
    IF p_new_starts_at IS NULL THEN
      RAISE EXCEPTION 'Debe indicar el nuevo horario' USING ERRCODE = '23514';
    END IF;
    IF p_new_starts_at = v_appt.starts_at THEN
      RAISE EXCEPTION 'El nuevo horario es igual al actual' USING ERRCODE = '23514';
    END IF;

    v_duration := app.assert_public_slot(
      v_appt.tenant_id, v_appt.service_id, v_appt.professional_id,
      p_new_starts_at, v_appt.duration_minutes
    );
    v_new_ends_at := p_new_starts_at + make_interval(mins => v_duration);

    UPDATE appointments
    SET starts_at = p_new_starts_at,
        ends_at = v_new_ends_at,
        manage_token_expires_at = CASE
          WHEN manage_token_hash IS NOT NULL THEN v_new_ends_at + interval '30 days'
          ELSE NULL
        END
    WHERE id = v_appt.id;

    INSERT INTO appointment_status_history (
      tenant_id, appointment_id, from_status, to_status, actor, changed_by_user_id,
      reason_code, reason
    ) VALUES (
      v_appt.tenant_id, v_appt.id, v_appt.status, v_appt.status, 'cliente', NULL,
      'reprogramacion', coalesce(nullif(btrim(p_reason), ''), 'Reprogramación solicitada por el cliente')
    ) RETURNING id INTO v_history_id;

    PERFORM app.write_audit_log(
      v_appt.tenant_id, 'cliente', NULL, 'cita.reprogramada', 'appointment', v_appt.id,
      jsonb_build_object('starts_at', v_appt.starts_at, 'ends_at', v_appt.ends_at),
      jsonb_build_object('starts_at', p_new_starts_at, 'ends_at', v_new_ends_at),
      left(coalesce(p_reason, ''), 500)
    );

    IF v_email IS NOT NULL THEN
      SELECT display_name INTO v_prof_name FROM professionals
      WHERE tenant_id = v_appt.tenant_id AND id = v_appt.professional_id;
      PERFORM app.enqueue_email_internal(
        v_appt.tenant_id, v_appt.id, v_email, 'reprogramacion_cita',
        jsonb_build_object(
          'business_name', v_tenant.name,
          'business_slug', v_tenant.slug::text,
          'timezone', v_tenant.timezone,
          'service_name', v_appt.service_name,
          'professional_name', v_prof_name,
          'starts_at', p_new_starts_at,
          'ends_at', v_new_ends_at,
          'duration_minutes', v_duration,
          'list_price_cents', v_appt.list_price_cents,
          'cancellation_window_hours', v_tenant.cancellation_window_hours
        ),
        'cita:' || v_appt.id::text || ':reprogramacion:' || v_history_id::text
      );
    END IF;

    RETURN jsonb_build_object(
      'resultado', 'reprogramada',
      'appointment_id', v_appt.id,
      'status', v_appt.status,
      'starts_at', p_new_starts_at,
      'ends_at', v_new_ends_at,
      'history_id', v_history_id
    );
  ELSIF p_action = 'cancelar' THEN
    v_reason := coalesce(nullif(btrim(p_reason), ''), 'Cancelación solicitada por el cliente');

    SELECT * INTO v_payment FROM payments
    WHERE tenant_id = v_appt.tenant_id AND appointment_id = v_appt.id
      AND status IN ('aprobado', 'reembolso_pendiente')
      AND transaction_id IS NOT NULL
    ORDER BY created_at DESC
    LIMIT 1
    FOR UPDATE;
    v_has_payment := FOUND AND v_payment.status = 'aprobado';

    IF v_has_payment THEN
      v_cancel_result := app.cancel_appointment_with_refund_internal(
        v_appt.id, 'cliente', NULL, 'cliente', v_reason, 'cancelacion_cliente'
      );
      RETURN jsonb_build_object(
        'resultado', 'cancelada_con_reembolso',
        'appointment_id', v_appt.id,
        'status', 'cancelada',
        'refund', v_cancel_result
      );
    END IF;

    UPDATE appointments
    SET status = 'cancelada',
        hold_expires_at = NULL,
        cancelled_at = now(),
        cancelled_by_user_id = NULL,
        cancellation_actor = 'cliente',
        cancellation_reason_code = 'cliente',
        cancellation_reason = v_reason
    WHERE id = v_appt.id;

    INSERT INTO appointment_status_history (
      tenant_id, appointment_id, from_status, to_status, actor, changed_by_user_id,
      reason_code, reason
    ) VALUES (
      v_appt.tenant_id, v_appt.id, v_appt.status, 'cancelada', 'cliente', NULL,
      'cliente', v_reason
    );

    PERFORM app.write_audit_log(
      v_appt.tenant_id, 'cliente', NULL, 'cita.cancelada', 'appointment', v_appt.id,
      jsonb_build_object('status', v_appt.status),
      jsonb_build_object('status', 'cancelada', 'cancellation_reason_code', 'cliente'),
      v_reason
    );

    IF v_email IS NOT NULL THEN
      PERFORM app.enqueue_email_internal(
        v_appt.tenant_id, v_appt.id, v_email, 'cancelacion_cita',
        jsonb_build_object(
          'business_name', v_tenant.name,
          'business_slug', v_tenant.slug::text,
          'timezone', v_tenant.timezone,
          'service_name', v_appt.service_name,
          'starts_at', v_appt.starts_at,
          'ends_at', v_appt.ends_at,
          'list_price_cents', v_appt.list_price_cents,
          'refunded', false,
          'cancellation_window_hours', v_tenant.cancellation_window_hours
        ),
        'cita:' || v_appt.id::text || ':cancelacion_cita'
      );
    END IF;

    RETURN jsonb_build_object(
      'resultado', 'cancelada',
      'appointment_id', v_appt.id,
      'status', 'cancelada',
      'refund', NULL
    );
  ELSE
    RAISE EXCEPTION 'Acción no reconocida: %', p_action USING ERRCODE = 'P0004';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- Helpers internos adicionales
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.assert_owner_session(p_tenant_id uuid, p_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF p_tenant_id IS NULL OR p_user_id IS NULL
     OR app.current_tenant_id() IS DISTINCT FROM p_tenant_id
     OR app.current_user_id() IS DISTINCT FROM p_user_id
  THEN
    RAISE EXCEPTION 'La sesión no corresponde al negocio o usuario indicado'
      USING ERRCODE = '42501';
  END IF;
  IF NOT app.is_active_owner(p_tenant_id, p_user_id)
     OR NOT EXISTS (SELECT FROM tenants WHERE id = p_tenant_id AND is_active) THEN
    RAISE EXCEPTION 'Se requiere un dueño activo del negocio' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION app.has_active_role(p_tenant_id uuid, p_user_id uuid, p_roles user_role[])
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT p_tenant_id IS NOT NULL AND p_user_id IS NOT NULL AND EXISTS (
    SELECT 1
    FROM memberships m
    JOIN users u ON u.id = m.user_id
    WHERE m.tenant_id = p_tenant_id
      AND m.user_id = p_user_id
      AND m.is_active
      AND u.is_active
      AND m.role = ANY (p_roles)
  );
$$;

-- Solo conserva claves normalizadas permitidas para webhook_events.payload.
CREATE FUNCTION app.sanitize_webhook_payload(p_value jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_key text;
  v_elem jsonb;
  v_result jsonb := '{}'::jsonb;
  v_allowed constant text[] := ARRAY[
    'appointment_id', 'preference_id', 'checkout_session_id', 'payment_account_id',
    'provider_payment_id', 'payment_id', 'provider_refund_id', 'kind', 'status',
    'payment_status', 'refund_status', 'amount_cents', 'refund_amount_cents',
    'processing_fee_cents', 'approved_at', 'rejected_at', 'chargeback_at',
    'completed_at', 'card_brand', 'card_last4', 'external_reference'
  ];
BEGIN
  IF p_value IS NULL OR jsonb_typeof(p_value) <> 'object' THEN
    RETURN '{}'::jsonb;
  END IF;
  FOR v_key, v_elem IN SELECT key, value FROM jsonb_each(p_value) LOOP
    IF v_key = ANY (v_allowed) AND jsonb_typeof(v_elem) <> 'object'
       AND jsonb_typeof(v_elem) <> 'array' THEN
      v_result := v_result || jsonb_build_object(v_key, v_elem);
    END IF;
  END LOOP;
  RETURN v_result;
END;
$$;

CREATE FUNCTION app.is_mx_business_day(p_day date)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_year integer;
  v_month integer;
  v_day integer;
  v_isodow integer;
BEGIN
  IF p_day IS NULL THEN
    RETURN false;
  END IF;
  v_year := EXTRACT(YEAR FROM p_day)::integer;
  v_month := EXTRACT(MONTH FROM p_day)::integer;
  v_day := EXTRACT(DAY FROM p_day)::integer;
  v_isodow := EXTRACT(ISODOW FROM p_day)::integer;

  IF v_isodow >= 6 THEN
    RETURN false;
  END IF;

  -- Festivos federales fijos (calendario fijo de la plataforma, MD-08).
  IF (v_month = 1 AND v_day = 1)
     OR (v_month = 5 AND v_day = 1)
     OR (v_month = 9 AND v_day = 16)
     OR (v_month = 12 AND v_day = 25)
  THEN
    RETURN false;
  END IF;

  -- Festivos federales trasladados a lunes.
  IF v_isodow = 1 AND (
    (v_month = 2 AND v_day <= 7)
    OR (v_month = 3 AND v_day BETWEEN 15 AND 21)
    OR (v_month = 11 AND v_day BETWEEN 15 AND 21)
  ) THEN
    RETURN false;
  END IF;

  -- Transmisión del Poder Ejecutivo Federal (1 de octubre cada 6 años desde 2024).
  IF v_month = 10 AND v_day = 1 AND v_year >= 2024 AND (v_year - 2024) % 6 = 0 THEN
    RETURN false;
  END IF;

  RETURN true;
END;
$$;

CREATE FUNCTION app.add_business_days(p_start timestamptz, p_days integer)
RETURNS timestamptz
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_local timestamp;
  v_date date;
  v_remaining integer;
BEGIN
  IF p_start IS NULL OR p_days IS NULL OR p_days < 0 THEN
    RAISE EXCEPTION 'add_business_days requiere fecha y días hábiles no negativos'
      USING ERRCODE = '23514';
  END IF;
  v_local := p_start AT TIME ZONE 'America/Mexico_City';
  v_date := v_local::date;
  v_remaining := p_days;
  WHILE v_remaining > 0 LOOP
    v_date := v_date + 1;
    IF app.is_mx_business_day(v_date) THEN
      v_remaining := v_remaining - 1;
    END IF;
  END LOOP;
  RETURN (v_date + v_local::time) AT TIME ZONE 'America/Mexico_City';
END;
$$;

CREATE FUNCTION app.resolve_commission_pct(
  p_tenant_id uuid,
  p_professional_id uuid,
  p_service_id uuid
) RETURNS integer
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_pct integer;
BEGIN
  SELECT coalesce(ps.commission_pct_bp, pr.commission_pct_bp, 0)
  INTO v_pct
  FROM professionals pr
  LEFT JOIN professional_services ps
    ON ps.tenant_id = pr.tenant_id
   AND ps.professional_id = pr.id
   AND ps.service_id = p_service_id
  WHERE pr.tenant_id = p_tenant_id AND pr.id = p_professional_id;
  RETURN coalesce(v_pct, 0);
END;
$$;

CREATE FUNCTION app.compute_commission_cents(p_amount_cents bigint, p_pct_bp integer)
RETURNS bigint
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
  SELECT CASE
    WHEN p_amount_cents IS NULL OR p_pct_bp IS NULL THEN 0
    ELSE round(p_amount_cents::numeric * p_pct_bp::numeric / 10000.0)::bigint
  END;
$$;

-- ---------------------------------------------------------------------------
-- Correo transaccional (outbox)
-- ---------------------------------------------------------------------------

CREATE FUNCTION app.enqueue_email_internal(
  p_tenant_id uuid,
  p_appointment_id uuid,
  p_recipient_email citext,
  p_template notification_template,
  p_payload jsonb,
  p_idempotency_key text
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_payload jsonb := coalesce(p_payload, '{}'::jsonb);
  v_id uuid;
BEGIN
  IF p_recipient_email IS NULL OR length(btrim(p_recipient_email::text)) = 0 THEN
    RAISE EXCEPTION 'El destinatario del correo es obligatorio' USING ERRCODE = '23514';
  END IF;
  IF p_idempotency_key IS NULL OR length(btrim(p_idempotency_key)) = 0 THEN
    RAISE EXCEPTION 'La clave de idempotencia del correo es obligatoria' USING ERRCODE = '23514';
  END IF;
  IF jsonb_typeof(v_payload) <> 'object' THEN
    RAISE EXCEPTION 'El payload del correo debe ser un objeto JSON' USING ERRCODE = '23514';
  END IF;
  IF app.jsonb_has_forbidden_email_key(v_payload) THEN
    RAISE EXCEPTION 'El payload del correo no puede contener tokens, contraseñas, secretos ni datos de tarjeta'
      USING ERRCODE = '23514';
  END IF;
  IF p_tenant_id IS NULL AND p_appointment_id IS NOT NULL THEN
    RAISE EXCEPTION 'Un correo de plataforma no puede referir una cita' USING ERRCODE = '23514';
  END IF;
  IF p_tenant_id IS NOT NULL AND p_appointment_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM appointments
      WHERE tenant_id = p_tenant_id AND id = p_appointment_id
    ) THEN
      RAISE EXCEPTION 'La cita % no pertenece al negocio %', p_appointment_id, p_tenant_id
        USING ERRCODE = '23503';
    END IF;
  END IF;

  INSERT INTO email_outbox (
    tenant_id, appointment_id, recipient_email, template, payload,
    idempotency_key, status
  ) VALUES (
    p_tenant_id, p_appointment_id, p_recipient_email, p_template, v_payload,
    p_idempotency_key, 'pendiente'
  )
  ON CONFLICT (idempotency_key) DO NOTHING
  RETURNING id INTO v_id;

  IF v_id IS NULL THEN
    SELECT id INTO v_id FROM email_outbox WHERE idempotency_key = p_idempotency_key;
  END IF;
  RETURN v_id;
END;
$$;

CREATE FUNCTION app.create_online_transaction(
  p_appointment_id uuid,
  p_amount_cents bigint,
  p_approved_at timestamptz
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_appt appointments%ROWTYPE;
  v_pct integer;
  v_commission bigint;
  v_tx_id uuid;
BEGIN
  SELECT * INTO v_appt FROM appointments WHERE id = p_appointment_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La cita % no existe', p_appointment_id USING ERRCODE = '23503';
  END IF;
  IF v_appt.list_price_cents <> p_amount_cents THEN
    RAISE EXCEPTION 'El monto pagado (%) debe ser igual al precio de la cita (%)',
      p_amount_cents, v_appt.list_price_cents USING ERRCODE = '23514';
  END IF;

  v_pct := app.resolve_commission_pct(
    v_appt.tenant_id, v_appt.professional_id, v_appt.service_id
  );
  v_commission := app.compute_commission_cents(p_amount_cents, v_pct);

  INSERT INTO transactions (
    tenant_id, type, appointment_id, client_id, professional_id, payment_method,
    charged_at, status, list_amount_cents, discount_cents, charged_amount_cents,
    tip_cents, supplies_cost_cents, commission_cents, created_by_user_id
  ) VALUES (
    v_appt.tenant_id, 'servicio', v_appt.id, v_appt.client_id, v_appt.professional_id,
    'pago_en_linea', p_approved_at, 'activa', v_appt.list_price_cents, 0,
    p_amount_cents, 0, v_appt.supplies_cost_cents, v_commission, NULL
  ) RETURNING id INTO v_tx_id;

  INSERT INTO transaction_lines (
    tenant_id, transaction_id, line_no, line_type, service_id, concept_name,
    quantity, unit_list_price_cents, discount_cents, supplies_cost_cents,
    professional_id, commission_pct_bp, commission_cents
  ) VALUES (
    v_appt.tenant_id, v_tx_id, 1, 'servicio', v_appt.service_id, v_appt.service_name,
    1, v_appt.list_price_cents, 0, v_appt.supplies_cost_cents,
    v_appt.professional_id, v_pct, v_commission
  );

  RETURN v_tx_id;
END;
$$;

-- Cancelación atómica de cita con reembolso total si tenía pago en línea aprobado.
CREATE FUNCTION app.cancel_appointment_with_refund_internal(
  p_appointment_id uuid,
  p_actor_type actor_type,
  p_actor_user_id uuid,
  p_cancellation_reason_code text,
  p_reason text,
  p_refund_reason refund_reason
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_appt appointments%ROWTYPE;
  v_payment payments%ROWTYPE;
  v_tx transactions%ROWTYPE;
  v_tenant tenants%ROWTYPE;
  v_email citext;
  v_actor text;
  v_reason text;
  v_refund_id uuid;
  v_history_id bigint;
  v_now timestamptz := now();
BEGIN
  IF p_actor_type NOT IN ('cliente', 'usuario', 'sistema') THEN
    RAISE EXCEPTION 'Actor inválido para cancelar una cita' USING ERRCODE = '23514';
  END IF;
  IF p_cancellation_reason_code NOT IN ('pago_no_completado', 'reembolso', 'contracargo', 'cliente', 'negocio', 'otro') THEN
    RAISE EXCEPTION 'Motivo de cancelación inválido: %', p_cancellation_reason_code
      USING ERRCODE = '23514';
  END IF;
  IF p_actor_type = 'usuario' AND p_actor_user_id IS NULL THEN
    RAISE EXCEPTION 'La cancelación por usuario exige actor_user_id' USING ERRCODE = '23514';
  END IF;
  IF p_actor_type IN ('cliente', 'sistema') AND p_actor_user_id IS NOT NULL THEN
    RAISE EXCEPTION 'El actor % no debe llevar usuario', p_actor_type USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_appt FROM appointments WHERE id = p_appointment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La cita % no existe', p_appointment_id USING ERRCODE = 'P0002';
  END IF;
  IF v_appt.status NOT IN ('pendiente', 'confirmada') THEN
    RAISE EXCEPTION 'La cita no se puede cancelar en su estado actual (%)', v_appt.status
      USING ERRCODE = 'P0004';
  END IF;

  IF p_actor_type = 'usuario' AND NOT app.has_active_role(
    v_appt.tenant_id, p_actor_user_id, ARRAY['dueno', 'recepcion']::user_role[]
  ) THEN
    RAISE EXCEPTION 'Solo dueño o recepción pueden cancelar esta cita'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_tenant FROM tenants WHERE id = v_appt.tenant_id;
  SELECT email INTO v_email FROM clients
  WHERE tenant_id = v_appt.tenant_id AND id = v_appt.client_id;

  v_reason := coalesce(nullif(btrim(p_reason), ''), 'Cancelación de la cita');
  IF p_cancellation_reason_code = 'otro' AND length(btrim(coalesce(p_reason, ''))) = 0 THEN
    RAISE EXCEPTION 'El motivo es obligatorio cuando el código es otro' USING ERRCODE = '23514';
  END IF;

  -- Pago vivo con transacción (el índice único garantiza a lo más uno).
  SELECT * INTO v_payment FROM payments
  WHERE tenant_id = v_appt.tenant_id AND appointment_id = v_appt.id
    AND status IN ('aprobado', 'reembolso_pendiente')
    AND transaction_id IS NOT NULL
  ORDER BY created_at DESC
  LIMIT 1
  FOR UPDATE;

  IF FOUND AND v_payment.status <> 'aprobado' THEN
    RAISE EXCEPTION 'La cita ya tiene un reembolso en proceso' USING ERRCODE = 'P0004';
  END IF;

  v_actor := p_actor_type::text;

  UPDATE appointments
  SET status = 'cancelada',
      hold_expires_at = NULL,
      cancelled_at = v_now,
      cancelled_by_user_id = CASE WHEN p_actor_type = 'usuario' THEN p_actor_user_id END,
      cancellation_actor = p_actor_type,
      cancellation_reason_code = p_cancellation_reason_code,
      cancellation_reason = left(v_reason, 500)
  WHERE id = v_appt.id;

  INSERT INTO appointment_status_history (
    tenant_id, appointment_id, from_status, to_status, actor, changed_by_user_id,
    reason_code, reason
  ) VALUES (
    v_appt.tenant_id, v_appt.id, v_appt.status, 'cancelada', p_actor_type,
    CASE WHEN p_actor_type = 'usuario' THEN p_actor_user_id END,
    p_cancellation_reason_code, left(v_reason, 500)
  ) RETURNING id INTO v_history_id;

  PERFORM app.write_audit_log(
    v_appt.tenant_id, p_actor_type, p_actor_user_id, 'cita.cancelada', 'appointment',
    v_appt.id,
    jsonb_build_object('status', v_appt.status),
    jsonb_build_object('status', 'cancelada', 'cancellation_reason_code', p_cancellation_reason_code),
    left(v_reason, 500)
  );

  IF v_payment.id IS NOT NULL THEN
    IF p_refund_reason NOT IN ('cancelacion_cliente', 'cancelacion_negocio') THEN
      RAISE EXCEPTION 'Motivo de reembolso inválido para cancelación: %', p_refund_reason
        USING ERRCODE = '23514';
    END IF;

    UPDATE payments
    SET status = 'reembolso_pendiente'
    WHERE id = v_payment.id;

    INSERT INTO payment_refunds (
      tenant_id, payment_id, amount_cents, reason, status, attempts,
      next_retry_at, requested_by_user_id
    ) VALUES (
      v_payment.tenant_id, v_payment.id, v_payment.amount_cents, p_refund_reason,
      'pendiente', 0, v_now,
      CASE WHEN p_actor_type = 'usuario' THEN p_actor_user_id END
    ) RETURNING id INTO v_refund_id;

    IF v_payment.transaction_id IS NOT NULL THEN
      SELECT * INTO v_tx FROM transactions
      WHERE tenant_id = v_payment.tenant_id AND id = v_payment.transaction_id
      FOR UPDATE;
      IF FOUND AND v_tx.status = 'activa' THEN
        UPDATE transactions
        SET status = 'cancelada',
            cancelled_at = v_now,
            cancelled_by_user_id = NULL,
            cancellation_actor = 'sistema',
            cancellation_reason_code = 'reembolso',
            cancellation_reason = 'Reembolso total por cancelación de la cita'
        WHERE id = v_tx.id;
      END IF;
    END IF;

    PERFORM app.write_audit_log(
      v_payment.tenant_id, p_actor_type, p_actor_user_id, 'reembolso.solicitado',
      'payment_refund', v_refund_id,
      jsonb_build_object('payment_status', v_payment.status),
      jsonb_build_object(
        'payment_id', v_payment.id,
        'payment_status', 'reembolso_pendiente',
        'amount_cents', v_payment.amount_cents,
        'reason', p_refund_reason
      ),
      left(v_reason, 500)
    );

    IF v_email IS NOT NULL THEN
      PERFORM app.enqueue_email_internal(
        v_payment.tenant_id, v_appt.id, v_email, 'confirmacion_reembolso',
        jsonb_build_object(
          'business_name', v_tenant.name,
          'business_legal_name', v_tenant.legal_name,
          'business_phone', v_tenant.phone,
          'business_slug', v_tenant.slug::text,
          'timezone', v_tenant.timezone,
          'service_name', v_appt.service_name,
          'starts_at', v_appt.starts_at,
          'ends_at', v_appt.ends_at,
          'list_price_cents', v_appt.list_price_cents,
          'refund_amount_cents', v_payment.amount_cents,
          'refund_reason', p_refund_reason,
          'cancellation_window_hours', v_tenant.cancellation_window_hours
        ),
        'refund:' || v_payment.id::text
      );
    END IF;

    RETURN jsonb_build_object(
      'appointment_id', v_appt.id,
      'status', 'cancelada',
      'payment_id', v_payment.id,
      'refund_id', v_refund_id,
      'refund_amount_cents', v_payment.amount_cents,
      'refund_reason', p_refund_reason,
      'refund_status', 'pendiente',
      'transaction_id', v_payment.transaction_id
    );
  END IF;

  RETURN jsonb_build_object(
    'appointment_id', v_appt.id,
    'status', 'cancelada',
    'payment_id', NULL,
    'refund', NULL
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- Correo transaccional: API pública y worker
-- ---------------------------------------------------------------------------

CREATE FUNCTION public.enqueue_email(
  p_tenant_id uuid,
  p_appointment_id uuid,
  p_recipient_email citext,
  p_template notification_template,
  p_payload jsonb,
  p_idempotency_key text
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_uid uuid := app.current_user_id();
  v_is_operator boolean := app.is_platform_operator() AND app.is_active_platform_operator(app.current_user_id());
BEGIN
  IF p_tenant_id IS NULL THEN
    IF NOT v_is_operator THEN
      RAISE EXCEPTION 'Solo un operador de plataforma puede encolar correos de plataforma'
        USING ERRCODE = '42501';
    END IF;
  ELSE
    IF p_tenant_id IS DISTINCT FROM app.current_tenant_id() AND NOT v_is_operator THEN
      RAISE EXCEPTION 'No puede encolar correos de otro negocio' USING ERRCODE = '42501';
    END IF;
    IF NOT v_is_operator AND NOT app.is_tenant_member(p_tenant_id, v_uid) THEN
      RAISE EXCEPTION 'Se requiere membresía activa en el negocio' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN app.enqueue_email_internal(
    p_tenant_id, p_appointment_id, p_recipient_email, p_template, p_payload,
    p_idempotency_key
  );
END;
$$;

CREATE FUNCTION public.claim_email_batch(p_limit integer DEFAULT 20)
RETURNS TABLE (
  id uuid,
  tenant_id uuid,
  appointment_id uuid,
  recipient_email citext,
  template notification_template,
  payload jsonb,
  attempts smallint,
  idempotency_key text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_limit integer := greatest(1, least(coalesce(p_limit, 20), 100));
BEGIN
  RETURN QUERY
  WITH candidates AS (
    SELECT e.id
    FROM email_outbox e
    WHERE e.status IN ('pendiente', 'fallido')
      AND e.next_attempt_at <= now()
      AND e.attempts < 8
    ORDER BY e.next_attempt_at, e.created_at
    LIMIT v_limit
    FOR UPDATE SKIP LOCKED
  ),
  claimed AS (
    UPDATE email_outbox e
    SET status = 'enviando',
        attempts = e.attempts + 1
    FROM candidates c
    WHERE e.id = c.id
    RETURNING e.id, e.tenant_id, e.appointment_id, e.recipient_email,
              e.template, e.payload, e.attempts, e.idempotency_key
  )
  SELECT c.id, c.tenant_id, c.appointment_id, c.recipient_email,
         c.template, c.payload, c.attempts, c.idempotency_key
  FROM claimed c;
END;
$$;

CREATE FUNCTION public.mark_email_sent(p_email_id uuid, p_provider_message_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_row email_outbox%ROWTYPE;
BEGIN
  IF p_email_id IS NULL THEN
    RAISE EXCEPTION 'El correo es obligatorio' USING ERRCODE = '23514';
  END IF;
  IF p_provider_message_id IS NULL OR length(btrim(p_provider_message_id)) = 0 THEN
    RAISE EXCEPTION 'El identificador del proveedor es obligatorio' USING ERRCODE = '23514';
  END IF;
  SELECT * INTO v_row FROM email_outbox WHERE id = p_email_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Correo en cola % no encontrado', p_email_id USING ERRCODE = 'P0002';
  END IF;
  IF v_row.status = 'enviado' THEN
    RETURN true;
  END IF;
  IF v_row.status = 'suprimido' THEN
    RETURN false;
  END IF;
  IF v_row.status <> 'enviando' THEN
    RAISE EXCEPTION 'El correo no está en estado enviando (estado actual: %)', v_row.status
      USING ERRCODE = 'P0004';
  END IF;
  UPDATE email_outbox
  SET status = 'enviado',
      sent_at = now(),
      provider_message_id = left(p_provider_message_id, 500),
      payload = '{}'::jsonb,
      last_error = NULL
  WHERE id = p_email_id;
  RETURN true;
END;
$$;

CREATE FUNCTION public.mark_email_failed(
  p_email_id uuid,
  p_error text,
  p_max_attempts integer DEFAULT 5
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_row email_outbox%ROWTYPE;
  v_max integer := greatest(1, coalesce(p_max_attempts, 5));
  v_next timestamptz;
BEGIN
  IF p_email_id IS NULL THEN
    RAISE EXCEPTION 'El correo es obligatorio' USING ERRCODE = '23514';
  END IF;
  SELECT * INTO v_row FROM email_outbox WHERE id = p_email_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Correo en cola % no encontrado', p_email_id USING ERRCODE = 'P0002';
  END IF;
  IF v_row.status IN ('enviado', 'suprimido') THEN
    RETURN false;
  END IF;
  IF v_row.status NOT IN ('enviando', 'pendiente', 'fallido') THEN
    RAISE EXCEPTION 'Transición de correo inválida desde % a fallido', v_row.status
      USING ERRCODE = '23514';
  END IF;
  IF v_row.attempts >= v_max THEN
    v_next := now() + interval '24 hours';
  ELSE
    v_next := now() + make_interval(
      mins => least(60, (power(2, greatest(v_row.attempts - 1, 0)))::integer)
    );
  END IF;
  UPDATE email_outbox
  SET status = 'fallido',
      last_error = left(coalesce(nullif(btrim(p_error), ''), 'Error de envío'), 500),
      next_attempt_at = v_next
  WHERE id = p_email_id;
  RETURN true;
END;
$$;

-- ---------------------------------------------------------------------------
-- Retención de holds vencidos
-- ---------------------------------------------------------------------------

CREATE FUNCTION public.expire_payment_holds(p_limit integer DEFAULT 100)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_id uuid;
  v_appt appointments%ROWTYPE;
  v_tenant tenants%ROWTYPE;
  v_email citext;
  v_count integer := 0;
  v_limit integer := greatest(1, least(coalesce(p_limit, 100), 500));
  v_now timestamptz := now();
BEGIN
  FOR v_id IN
    SELECT a.id
    FROM appointments a
    WHERE a.status = 'pendiente_pago'
      AND a.hold_expires_at <= v_now
    ORDER BY a.hold_expires_at
    LIMIT v_limit
    FOR UPDATE SKIP LOCKED
  LOOP
    SELECT * INTO v_appt FROM appointments WHERE id = v_id FOR UPDATE;
    IF NOT FOUND OR v_appt.status <> 'pendiente_pago'
       OR v_appt.hold_expires_at IS NULL OR v_appt.hold_expires_at > v_now THEN
      CONTINUE;
    END IF;
    SELECT * INTO v_tenant FROM tenants WHERE id = v_appt.tenant_id;
    SELECT email INTO v_email FROM clients
    WHERE tenant_id = v_appt.tenant_id AND id = v_appt.client_id;

    UPDATE appointments
    SET status = 'cancelada',
        hold_expires_at = NULL,
        cancelled_at = v_now,
        cancelled_by_user_id = NULL,
        cancellation_actor = 'sistema',
        cancellation_reason_code = 'pago_no_completado',
        cancellation_reason = 'El plazo para completar el pago en línea venció'
    WHERE id = v_appt.id;

    INSERT INTO appointment_status_history (
      tenant_id, appointment_id, from_status, to_status, actor,
      changed_by_user_id, reason_code, reason
    ) VALUES (
      v_appt.tenant_id, v_appt.id, 'pendiente_pago', 'cancelada', 'sistema', NULL,
      'pago_no_completado', 'El plazo para completar el pago en línea venció'
    );

    UPDATE checkout_sessions
    SET status = 'expirada'
    WHERE tenant_id = v_appt.tenant_id
      AND appointment_id = v_appt.id
      AND status = 'creada';

    PERFORM app.write_audit_log(
      v_appt.tenant_id, 'sistema', NULL, 'cita.cancelada_por_hold', 'appointment',
      v_appt.id,
      jsonb_build_object('status', 'pendiente_pago', 'hold_expires_at', v_appt.hold_expires_at),
      jsonb_build_object('status', 'cancelada', 'cancellation_reason_code', 'pago_no_completado'),
      'Vencimiento del hold de pago'
    );

    IF v_email IS NOT NULL THEN
      PERFORM app.enqueue_email_internal(
        v_appt.tenant_id, v_appt.id, v_email, 'cancelacion_cita',
        jsonb_build_object(
          'business_name', v_tenant.name,
          'business_slug', v_tenant.slug::text,
          'timezone', v_tenant.timezone,
          'service_name', v_appt.service_name,
          'starts_at', v_appt.starts_at,
          'ends_at', v_appt.ends_at,
          'list_price_cents', v_appt.list_price_cents,
          'refunded', false,
          'reason', 'pago_no_completado',
          'cancellation_window_hours', v_tenant.cancellation_window_hours
        ),
        'cita:' || v_appt.id::text || ':cancelacion_por_hold'
      );
    END IF;
    v_count := v_count + 1;
  END LOOP;
  RETURN v_count;
END;
$$;

-- ---------------------------------------------------------------------------
-- Cuenta de Mercado Pago y checkout
-- ---------------------------------------------------------------------------

CREATE FUNCTION public.disconnect_payment_account(p_tenant_id uuid, p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_account payment_accounts%ROWTYPE;
  v_pending_appts integer;
  v_pending_refunds integer;
BEGIN
  PERFORM app.assert_owner_session(p_tenant_id, p_user_id);

  SELECT * INTO v_account
  FROM payment_accounts
  WHERE tenant_id = p_tenant_id
  ORDER BY (status = 'conectada') DESC, created_at DESC
  LIMIT 1
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El negocio no tiene una cuenta de pago registrada' USING ERRCODE = 'P0002';
  END IF;

  SELECT count(*) INTO v_pending_appts
  FROM appointments
  WHERE tenant_id = p_tenant_id AND status = 'pendiente_pago';
  SELECT count(*) INTO v_pending_refunds
  FROM payments
  WHERE tenant_id = p_tenant_id AND status = 'reembolso_pendiente';

  IF v_pending_appts > 0 OR v_pending_refunds > 0 THEN
    RAISE EXCEPTION 'No se puede desconectar la cuenta: hay % citas pendientes de pago y % reembolsos pendientes',
      v_pending_appts, v_pending_refunds
      USING ERRCODE = 'P0006',
            DETAIL = format('citas_pendiente_pago=%s; reembolsos_pendientes=%s', v_pending_appts, v_pending_refunds);
  END IF;

  UPDATE tenants
  SET online_payment_enabled = false
  WHERE id = p_tenant_id AND online_payment_enabled;

  IF v_account.status = 'conectada' THEN
    UPDATE payment_accounts
    SET status = 'desconectada',
        disconnected_at = now(),
        disconnected_by_user_id = p_user_id
    WHERE id = v_account.id;
    DELETE FROM payment_account_secrets WHERE payment_account_id = v_account.id;
    PERFORM app.write_audit_log(
      p_tenant_id, 'usuario', p_user_id, 'cuenta_pago.desconectada', 'payment_account',
      v_account.id,
      jsonb_build_object('status', 'conectada', 'provider_user_id', v_account.provider_user_id,
                         'provider_nickname', v_account.provider_nickname),
      jsonb_build_object('status', 'desconectada', 'online_payment_enabled', false),
      'Desconexión de la cuenta de Mercado Pago'
    );
  ELSE
    DELETE FROM payment_account_secrets WHERE payment_account_id = v_account.id;
  END IF;

  RETURN jsonb_build_object(
    'payment_account_id', v_account.id,
    'tenant_id', p_tenant_id,
    'status', 'desconectada',
    'online_payment_enabled', false
  );
END;
$$;

CREATE FUNCTION public.save_payment_account_tokens(
  p_tenant_id uuid,
  p_user_id uuid,
  p_provider_user_id text,
  p_provider_nickname text,
  p_access_token_enc bytea,
  p_refresh_token_enc bytea,
  p_key_version smallint,
  p_token_expires_at timestamptz
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_account payment_accounts%ROWTYPE;
  v_id uuid;
  v_puid text;
  v_nick text;
  v_final_nick text;
  v_now timestamptz := now();
BEGIN
  PERFORM app.assert_owner_session(p_tenant_id, p_user_id);

  v_puid := nullif(btrim(coalesce(p_provider_user_id, '')), '');
  IF v_puid IS NULL THEN
    RAISE EXCEPTION 'provider_user_id es obligatorio' USING ERRCODE = '23514';
  END IF;
  v_nick := nullif(btrim(coalesce(p_provider_nickname, '')), '');
  IF p_access_token_enc IS NULL OR octet_length(p_access_token_enc) = 0 THEN
    RAISE EXCEPTION 'El token de acceso cifrado es obligatorio' USING ERRCODE = '23514';
  END IF;
  IF p_refresh_token_enc IS NOT NULL AND octet_length(p_refresh_token_enc) = 0 THEN
    RAISE EXCEPTION 'El refresh token cifrado no puede estar vacío' USING ERRCODE = '23514';
  END IF;
  IF p_key_version IS NULL OR p_key_version <= 0 THEN
    RAISE EXCEPTION 'key_version debe ser mayor que cero' USING ERRCODE = '23514';
  END IF;

  PERFORM app.assert_tenant_legal_complete(p_tenant_id);

  SELECT * INTO v_account
  FROM payment_accounts
  WHERE tenant_id = p_tenant_id
  ORDER BY (status = 'conectada') DESC, created_at DESC
  LIMIT 1
  FOR UPDATE;

  BEGIN
    IF v_account.id IS NULL THEN
      INSERT INTO payment_accounts (
        tenant_id, provider, provider_user_id, provider_nickname, status,
        connected_at, connected_by_user_id
      ) VALUES (
        p_tenant_id, 'mercado_pago', v_puid, v_nick, 'conectada', v_now, p_user_id
      ) RETURNING id INTO v_id;
    ELSIF v_account.status = 'conectada' THEN
      IF v_account.provider_user_id IS DISTINCT FROM v_puid THEN
        RAISE EXCEPTION 'El negocio ya tiene conectada otra cuenta de Mercado Pago; desconéctala primero'
          USING ERRCODE = 'P0004';
      END IF;
      v_id := v_account.id;
    ELSE
      UPDATE payment_accounts
      SET status = 'conectada',
          provider_user_id = v_puid,
          provider_nickname = v_nick,
          connected_at = v_now,
          connected_by_user_id = p_user_id,
          disconnected_at = NULL,
          disconnected_by_user_id = NULL
      WHERE id = v_account.id;
      v_id := v_account.id;
    END IF;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Esa cuenta de Mercado Pago ya está conectada a otro negocio; desconéctala primero'
      USING ERRCODE = '23505';
  END;

  INSERT INTO payment_account_secrets (
    payment_account_id, tenant_id, access_token_enc, refresh_token_enc,
    key_version, token_expires_at, updated_at
  ) VALUES (
    v_id, p_tenant_id, p_access_token_enc, p_refresh_token_enc,
    p_key_version, p_token_expires_at, v_now
  )
  ON CONFLICT (payment_account_id) DO UPDATE SET
    access_token_enc = EXCLUDED.access_token_enc,
    refresh_token_enc = EXCLUDED.refresh_token_enc,
    key_version = EXCLUDED.key_version,
    token_expires_at = EXCLUDED.token_expires_at,
    updated_at = EXCLUDED.updated_at;

  SELECT provider_nickname INTO v_final_nick FROM payment_accounts WHERE id = v_id;

  PERFORM app.write_audit_log(
    p_tenant_id, 'usuario', p_user_id,
    CASE
      WHEN v_account.id IS NULL THEN 'cuenta_pago.conectada'
      WHEN v_account.status = 'desconectada' THEN 'cuenta_pago.reconectada'
      ELSE 'cuenta_pago.tokens_actualizados'
    END,
    'payment_account', v_id,
    CASE WHEN v_account.id IS NULL THEN NULL ELSE
      jsonb_build_object(
        'status', v_account.status,
        'provider_user_id', v_account.provider_user_id,
        'provider_nickname', v_account.provider_nickname
      )
    END,
    jsonb_build_object(
      'status', 'conectada',
      'provider_user_id', v_puid,
      'provider_nickname', v_final_nick,
      'key_version', p_key_version,
      'token_expires_at', p_token_expires_at
    ),
    'Conexión OAuth con Mercado Pago'
  );

  RETURN jsonb_build_object(
    'payment_account_id', v_id,
    'status', 'conectada',
    'provider', 'mercado_pago',
    'provider_user_id', v_puid,
    'provider_nickname', v_final_nick
  );
END;
$$;

CREATE FUNCTION public.get_payment_account_token(
  p_tenant_id uuid,
  p_payment_account_id uuid DEFAULT NULL
)
RETURNS TABLE (
  payment_account_id uuid,
  tenant_id uuid,
  provider payment_provider,
  provider_user_id text,
  provider_nickname text,
  access_token_enc bytea,
  refresh_token_enc bytea,
  key_version smallint,
  token_expires_at timestamptz,
  status payment_account_status
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT pa.id, pa.tenant_id, pa.provider, pa.provider_user_id, pa.provider_nickname,
         s.access_token_enc, s.refresh_token_enc, s.key_version, s.token_expires_at,
         pa.status
  FROM payment_accounts pa
  JOIN payment_account_secrets s
    ON s.payment_account_id = pa.id AND s.tenant_id = pa.tenant_id
  WHERE pa.tenant_id = p_tenant_id
    AND (p_tenant_id = app.current_tenant_id() OR session_user = 'app_worker')
    AND (p_payment_account_id IS NULL OR pa.id = p_payment_account_id)
    AND pa.status = 'conectada';
$$;

CREATE FUNCTION public.register_checkout_session(
  p_appointment_id uuid,
  p_preference_id text,
  p_amount_cents bigint,
  p_expires_at timestamptz
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant_id uuid := app.current_tenant_id();
  v_appt appointments%ROWTYPE;
  v_session checkout_sessions%ROWTYPE;
  v_id uuid;
BEGIN
  IF v_tenant_id IS NULL THEN
    RAISE EXCEPTION 'Se requiere el contexto del negocio' USING ERRCODE = '42501';
  END IF;
  IF p_preference_id IS NULL OR length(btrim(p_preference_id)) = 0 THEN
    RAISE EXCEPTION 'provider_preference_id es obligatorio' USING ERRCODE = '23514';
  END IF;
  IF p_amount_cents IS NULL OR p_amount_cents <= 0 THEN
    RAISE EXCEPTION 'El monto de la sesión de checkout debe ser mayor que cero'
      USING ERRCODE = '23514';
  END IF;
  IF p_expires_at IS NULL THEN
    RAISE EXCEPTION 'expires_at es obligatorio' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_appt
  FROM appointments
  WHERE id = p_appointment_id AND tenant_id = v_tenant_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La cita % no existe en el negocio actual', p_appointment_id
      USING ERRCODE = 'P0002';
  END IF;
  IF v_appt.status <> 'pendiente_pago' THEN
    RAISE EXCEPTION 'La cita no está pendiente de pago (estado actual: %)', v_appt.status
      USING ERRCODE = 'P0004';
  END IF;
  IF p_amount_cents IS DISTINCT FROM v_appt.list_price_cents THEN
    RAISE EXCEPTION 'El monto de la preferencia (%) debe ser igual al precio congelado de la cita (%)',
      p_amount_cents, v_appt.list_price_cents USING ERRCODE = '23514';
  END IF;
  IF p_expires_at IS DISTINCT FROM v_appt.hold_expires_at THEN
    RAISE EXCEPTION 'expires_at debe ser igual a hold_expires_at de la cita' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_session
  FROM checkout_sessions
  WHERE tenant_id = v_tenant_id AND provider = 'mercado_pago'
    AND provider_preference_id = p_preference_id;
  IF FOUND THEN
    IF v_session.appointment_id <> v_appt.id THEN
      RAISE EXCEPTION 'La preferencia ya está asociada a otra cita' USING ERRCODE = '23505';
    END IF;
    RETURN jsonb_build_object(
      'checkout_session_id', v_session.id,
      'appointment_id', v_session.appointment_id,
      'preference_id', v_session.provider_preference_id,
      'amount_cents', v_session.amount_cents,
      'expires_at', v_session.expires_at,
      'status', v_session.status,
      'idempotente', true
    );
  END IF;

  BEGIN
    INSERT INTO checkout_sessions (
      tenant_id, appointment_id, provider, provider_preference_id,
      amount_cents, status, expires_at
    ) VALUES (
      v_tenant_id, v_appt.id, 'mercado_pago', p_preference_id,
      p_amount_cents, 'creada', p_expires_at
    ) RETURNING id INTO v_id;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Ya existe una sesión de checkout activa para esta cita' USING ERRCODE = '23505';
  END;

  PERFORM app.write_audit_log(
    v_tenant_id, 'sistema', NULL, 'checkout.creado', 'checkout_session', v_id,
    NULL,
    jsonb_build_object(
      'appointment_id', v_appt.id,
      'amount_cents', p_amount_cents,
      'expires_at', p_expires_at,
      'provider_preference_id', p_preference_id
    ),
    'Preferencia de pago creada'
  );

  RETURN jsonb_build_object(
    'checkout_session_id', v_id,
    'appointment_id', v_appt.id,
    'preference_id', p_preference_id,
    'amount_cents', p_amount_cents,
    'expires_at', p_expires_at,
    'status', 'creada',
    'idempotente', false
  );
END;
$$;

CREATE FUNCTION public.activate_online_payment(
  p_tenant_id uuid,
  p_user_id uuid,
  p_hold_minutes smallint DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_tenant tenants%ROWTYPE;
  v_hold smallint;
BEGIN
  PERFORM app.assert_owner_session(p_tenant_id, p_user_id);

  SELECT * INTO v_tenant FROM tenants WHERE id = p_tenant_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El negocio % no existe', p_tenant_id USING ERRCODE = 'P0002';
  END IF;
  v_hold := coalesce(p_hold_minutes, v_tenant.payment_hold_minutes);
  IF v_hold IS NULL OR v_hold NOT BETWEEN 10 AND 30 THEN
    RAISE EXCEPTION 'payment_hold_minutes debe estar entre 10 y 30' USING ERRCODE = '23514';
  END IF;

  PERFORM app.assert_tenant_legal_complete(p_tenant_id);
  IF NOT EXISTS (
    SELECT 1 FROM payment_accounts
    WHERE tenant_id = p_tenant_id AND status = 'conectada'
  ) THEN
    RAISE EXCEPTION 'El negocio no tiene una cuenta de Mercado Pago conectada' USING ERRCODE = '23514';
  END IF;

  UPDATE tenants
  SET online_payment_enabled = true,
      payment_hold_minutes = v_hold
  WHERE id = p_tenant_id;

  PERFORM app.assert_tenant_publish_requirements(p_tenant_id);

  PERFORM app.write_audit_log(
    p_tenant_id, 'usuario', p_user_id, 'pago_en_linea.activado', 'tenant', p_tenant_id,
    jsonb_build_object('online_payment_enabled', v_tenant.online_payment_enabled,
                       'payment_hold_minutes', v_tenant.payment_hold_minutes),
    jsonb_build_object('online_payment_enabled', true, 'payment_hold_minutes', v_hold),
    'Activación del pago en línea'
  );

  RETURN jsonb_build_object(
    'tenant_id', p_tenant_id,
    'online_payment_enabled', true,
    'payment_hold_minutes', v_hold
  );
END;
$$;

-- Los reintentos conservan la obligación incluso cuando no hubo transacción.
-- next_retry_at reserva el trabajo durante cinco minutos sin mantener abierta
-- una transacción mientras el worker llama al proveedor. El worker usa el
-- mismo payment_id como clave de idempotencia en cada envío a Mercado Pago.
CREATE FUNCTION public.claim_refund_batch(p_limit integer DEFAULT 20)
RETURNS TABLE (payment_id uuid, tenant_id uuid, provider_payment_id text,
               amount_cents bigint, intento integer)
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
  WITH candidatas AS (
    SELECT r.id, p.provider_payment_id FROM payment_refunds r
    JOIN payments p ON p.id = r.payment_id AND p.tenant_id = r.tenant_id
    WHERE r.status IN ('pendiente','fallido') AND p.status = 'reembolso_pendiente'
      AND r.next_retry_at <= now()
    ORDER BY r.next_retry_at, r.id
    LIMIT greatest(0, least(coalesce(p_limit,20),100))
    FOR UPDATE OF r SKIP LOCKED
  )
  UPDATE payment_refunds r SET next_retry_at = now() + interval '5 minutes',
    attempts = r.attempts + 1
  FROM candidatas c WHERE r.id = c.id
  RETURNING r.payment_id, r.tenant_id, c.provider_payment_id, r.amount_cents, r.attempts::integer;
$$;

CREATE FUNCTION public.fail_refund(p_payment_id uuid, p_intento integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  UPDATE payment_refunds r SET status = 'fallido',
    last_error = 'El proveedor no confirmó el reembolso',
    next_retry_at = now() + make_interval(mins => least(60, 1 << least(6,r.attempts - 1)))
  FROM payments p WHERE r.payment_id = p_payment_id AND p.id = r.payment_id
    AND p.status = 'reembolso_pendiente' AND r.status IN ('pendiente','fallido')
    AND r.attempts = p_intento AND p_intento > 0;
  RETURN FOUND;
END;
$$;

CREATE FUNCTION public.complete_refund(p_payment_id uuid, p_provider_refund_id text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  pago payments%ROWTYPE;
  devolucion payment_refunds%ROWTYPE;
BEGIN
  IF nullif(btrim(p_provider_refund_id),'') IS NULL THEN
    RAISE EXCEPTION 'Falta la referencia del reembolso' USING ERRCODE = '23514';
  END IF;
  SELECT * INTO STRICT pago FROM payments WHERE id = p_payment_id FOR UPDATE;
  IF pago.status = 'contracargo' THEN RETURN false; END IF;
  SELECT * INTO STRICT devolucion FROM payment_refunds WHERE payment_id = pago.id FOR UPDATE;
  IF devolucion.provider_refund_id IS NOT NULL
     AND devolucion.provider_refund_id <> p_provider_refund_id THEN
    RAISE EXCEPTION 'Referencia distinta para el mismo reembolso' USING ERRCODE = '23514';
  END IF;
  IF pago.status = 'reembolsado' THEN RETURN false; END IF;
  IF pago.status <> 'reembolso_pendiente' THEN
    RAISE EXCEPTION 'El pago no tiene un reembolso pendiente' USING ERRCODE = '23514';
  END IF;
  IF devolucion.status <> 'procesando' THEN
    UPDATE payment_refunds SET status = 'procesando', provider_refund_id = p_provider_refund_id
    WHERE id = devolucion.id;
  END IF;
  UPDATE payment_refunds SET status = 'completado', completed_at = now(),
    next_retry_at = NULL, last_error = NULL WHERE id = devolucion.id;
  UPDATE payments SET status = 'reembolsado', refunded_at = now() WHERE id = pago.id;
  PERFORM app.write_audit_log(pago.tenant_id,'sistema',NULL,'reembolso.completado',
    'payment_refund',devolucion.id,NULL,jsonb_build_object('payment_id',pago.id));
  RETURN true;
END;
$$;

CREATE FUNCTION public.cancel_appointment(p_tenant_id uuid, p_appointment_id uuid,
  p_user_id uuid, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF p_tenant_id IS DISTINCT FROM app.current_tenant_id()
     OR p_user_id IS DISTINCT FROM app.current_user_id()
     OR NOT app.has_active_role(p_tenant_id,p_user_id,ARRAY['dueno','recepcion']::user_role[]) THEN
    RAISE EXCEPTION 'Se requiere dueño o recepción del negocio' USING ERRCODE = '42501';
  END IF;
  IF nullif(btrim(p_reason),'') IS NULL THEN
    RAISE EXCEPTION 'Indica el motivo de cancelación' USING ERRCODE = '23514';
  END IF;
  PERFORM 1 FROM appointments WHERE id = p_appointment_id AND tenant_id = p_tenant_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Cita no encontrada' USING ERRCODE = 'P0002'; END IF;
  RETURN app.cancel_appointment_with_refund_internal(p_appointment_id,'usuario',p_user_id,
    'negocio',p_reason,'cancelacion_negocio');
END;
$$;

CREATE FUNCTION app.apply_chargeback(pago payments, fecha timestamptz)
RETURNS boolean LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF pago.status NOT IN ('aprobado','reembolso_pendiente') THEN RETURN false; END IF;
  UPDATE payments SET status = 'contracargo', chargeback_at = fecha WHERE id = pago.id;
  IF pago.transaction_id IS NOT NULL THEN
    UPDATE transactions SET status = 'cancelada', cancelled_at = now(),
      cancellation_actor = 'sistema', cancellation_reason_code = 'contracargo'
    WHERE id = pago.transaction_id AND status = 'activa';
    UPDATE appointments SET status = 'cancelada', cancelled_at = now(),
      cancellation_actor = 'sistema', cancellation_reason_code = 'contracargo'
    WHERE id = pago.appointment_id AND status = 'confirmada';
    IF FOUND THEN
      INSERT INTO appointment_status_history(tenant_id,appointment_id,from_status,to_status,actor,reason_code)
      VALUES (pago.tenant_id,pago.appointment_id,'confirmada','cancelada','sistema','contracargo');
    END IF;
  END IF;
  PERFORM app.write_audit_log(pago.tenant_id,'sistema',NULL,'pago.contracargo','payment',pago.id);
  RETURN true;
END;
$$;

CREATE FUNCTION app.approve_payment(pago payments, cita appointments, datos jsonb)
RETURNS void LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  motivo refund_reason;
  referencia uuid;
  fecha timestamptz := (datos->>'approved_at')::timestamptz;
  plantilla notification_template;
  clave text;
  correo citext;
BEGIN
  UPDATE checkout_sessions SET status = 'aprobada' WHERE id = pago.checkout_session_id;
  IF EXISTS (SELECT FROM payments WHERE appointment_id = cita.id AND transaction_id IS NOT NULL) THEN
    motivo := 'cobro_duplicado';
  ELSIF cita.status = 'pendiente_pago' OR
        (cita.status = 'cancelada' AND cita.cancellation_reason_code = 'pago_no_completado') THEN
    BEGIN
      UPDATE appointments SET status = 'confirmada', confirmed_at = now(), hold_expires_at = NULL,
        cancelled_at = NULL, cancellation_actor = NULL, cancelled_by_user_id = NULL,
        cancellation_reason = NULL, cancellation_reason_code = NULL WHERE id = cita.id;
    EXCEPTION WHEN exclusion_violation THEN
      motivo := 'aprobacion_tardia';
    END;
  ELSE
    motivo := 'aprobacion_tardia';
  END IF;

  IF motivo IS NULL THEN
    referencia := app.create_online_transaction(cita.id,pago.amount_cents,fecha);
    INSERT INTO appointment_status_history(tenant_id,appointment_id,from_status,to_status,actor)
    VALUES (cita.tenant_id,cita.id,cita.status,'confirmada','sistema');
    plantilla := 'confirmacion_cita';
    clave := 'cita:' || cita.id || ':confirmacion_cita';
  ELSE
    plantilla := 'confirmacion_reembolso';
    clave := 'refund:' || pago.id;
  END IF;
  UPDATE payments SET status = CASE WHEN motivo IS NULL THEN 'aprobado'::payment_status
    ELSE 'reembolso_pendiente'::payment_status END, transaction_id = referencia,
    approved_at = fecha, processing_fee_cents = (datos->>'processing_fee_cents')::bigint,
    card_brand = datos->>'card_brand', card_last4 = datos->>'card_last4'
  WHERE id = pago.id;
  IF motivo IS NOT NULL THEN
    INSERT INTO payment_refunds(tenant_id,payment_id,amount_cents,reason,next_retry_at)
    VALUES (cita.tenant_id,pago.id,pago.amount_cents,motivo,now());
  END IF;
  PERFORM app.write_audit_log(cita.tenant_id,'sistema',NULL,
    CASE WHEN motivo IS NULL THEN 'pago.aprobado' ELSE 'reembolso.solicitado' END,
    'payment',pago.id,NULL,jsonb_build_object('appointment_id',cita.id,'transaction_id',referencia,'reason_code',motivo));
  SELECT email INTO correo FROM clients WHERE id = cita.client_id;
  IF correo IS NOT NULL THEN
    PERFORM app.enqueue_email_internal(cita.tenant_id,cita.id,correo,plantilla,
      jsonb_build_object('service_name',cita.service_name,'starts_at',cita.starts_at,
        'amount_cents',pago.amount_cents,'provider_payment_id',pago.provider_payment_id,
        'refund_reason',motivo,'payment_policy_version',cita.payment_policy_version),clave);
  END IF;
END;
$$;

-- La API verifica firma, cuenta, moneda MXN y método tarjeta contra el
-- proveedor antes de enviar el estado normalizado en español.
CREATE FUNCTION public.process_webhook_event(p_provider payment_provider, p_provider_event_id text,
  p_event_type text, p_tenant_id uuid, p_datos jsonb, p_signature_valid boolean)
RETURNS webhook_status LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  evento webhook_events%ROWTYPE;
  datos jsonb := app.sanitize_webhook_payload(p_datos);
  estado text := datos->>'status';
  resultado webhook_status := 'ignorado';
  sesion checkout_sessions%ROWTYPE;
  cita appointments%ROWTYPE;
  pago payments%ROWTYPE;
  cuenta uuid := NULL;
BEGIN
  INSERT INTO webhook_events(provider,provider_event_id,event_type,tenant_id,payload,signature_valid,status,processed_at)
  VALUES (p_provider,p_provider_event_id,p_event_type,
    CASE WHEN p_signature_valid THEN p_tenant_id END,
    CASE WHEN p_signature_valid THEN datos ELSE '{}'::jsonb END,p_signature_valid,
    CASE WHEN p_signature_valid THEN 'recibido'::webhook_status ELSE 'ignorado'::webhook_status END,
    CASE WHEN NOT p_signature_valid THEN now() END)
  ON CONFLICT (provider,provider_event_id) DO NOTHING;
  SELECT * INTO STRICT evento FROM webhook_events WHERE provider = p_provider
    AND provider_event_id = p_provider_event_id FOR UPDATE;
  IF NOT p_signature_valid THEN RETURN 'ignorado'; END IF;
  IF evento.signature_valid THEN
    IF evento.tenant_id IS DISTINCT FROM p_tenant_id THEN
      RAISE EXCEPTION 'El evento pertenece a otro negocio' USING ERRCODE = '23514';
    END IF;
    IF evento.status IN ('procesado','ignorado') THEN RETURN evento.status; END IF;
  ELSE
    -- Una notificación no autenticada no puede reservar el ID de un evento válido.
    UPDATE webhook_events SET signature_valid = true, tenant_id = p_tenant_id,
      event_type = p_event_type WHERE id = evento.id;
  END IF;
  BEGIN
    SELECT * INTO STRICT sesion FROM checkout_sessions WHERE tenant_id = p_tenant_id
      AND provider = p_provider AND provider_preference_id = datos->>'preference_id';
    SELECT * INTO STRICT cita FROM appointments WHERE id = sesion.appointment_id FOR UPDATE;
    cuenta := (datos->>'payment_account_id')::uuid;
    IF NOT EXISTS (SELECT FROM payment_accounts WHERE id = cuenta AND tenant_id = p_tenant_id AND provider = p_provider)
       OR sesion.amount_cents IS DISTINCT FROM (datos->>'amount_cents')::bigint
       OR (datos ? 'appointment_id' AND cita.id IS DISTINCT FROM (datos->>'appointment_id')::uuid) THEN
      RAISE EXCEPTION 'Los datos del pago no coinciden con la preferencia';
    END IF;
    SELECT * INTO pago FROM payments WHERE provider = p_provider
      AND provider_payment_id = datos->>'provider_payment_id' FOR UPDATE;
    IF FOUND THEN
      IF pago.checkout_session_id <> sesion.id OR pago.payment_account_id <> cuenta THEN
        RAISE EXCEPTION 'El pago está asociado a otra preferencia o cuenta';
      END IF;
    ELSIF estado IN ('pendiente','rechazado','aprobado') THEN
      INSERT INTO payments(tenant_id,appointment_id,payment_account_id,checkout_session_id,provider,
        provider_payment_id,amount_cents) VALUES (p_tenant_id,cita.id,cuenta,sesion.id,p_provider,
        datos->>'provider_payment_id',sesion.amount_cents) RETURNING * INTO pago;
    ELSIF estado IN ('reembolsado','contracargo') THEN
      RAISE EXCEPTION 'Aún no se recibió el pago de origen';
    END IF;
    IF estado = 'aprobado' AND pago.status = 'pendiente' THEN
      PERFORM app.approve_payment(pago,cita,datos);
      resultado := 'procesado';
    ELSIF estado = 'rechazado' AND pago.status = 'pendiente' THEN
      UPDATE payments SET status = 'rechazado', rejected_at = (datos->>'rejected_at')::timestamptz WHERE id = pago.id;
      UPDATE checkout_sessions SET status = 'rechazada' WHERE id = sesion.id AND status = 'creada';
      resultado := 'procesado';
    ELSIF estado = 'pendiente' AND pago.status = 'pendiente' THEN
      resultado := 'procesado';
    ELSIF estado = 'contracargo' THEN
      IF pago.status = 'pendiente' THEN RAISE EXCEPTION 'Falta la aprobación del pago'; END IF;
      IF app.apply_chargeback(pago,(datos->>'chargeback_at')::timestamptz) THEN resultado := 'procesado'; END IF;
    ELSIF estado = 'reembolsado' THEN
      IF pago.amount_cents IS DISTINCT FROM (datos->>'refund_amount_cents')::bigint THEN
        RAISE EXCEPTION 'El reembolso debe ser total';
      END IF;
      IF public.complete_refund(pago.id,datos->>'provider_refund_id') THEN resultado := 'procesado'; END IF;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    UPDATE webhook_events SET status = 'error', last_error = SQLSTATE, processed_at = NULL,
      payload = datos, attempts = attempts + 1, next_retry_at = now() + interval '1 minute' WHERE id = evento.id;
    RETURN 'error';
  END;
  UPDATE webhook_events SET status = resultado, payload = datos, attempts = attempts + 1,
    processed_at = now(), next_retry_at = NULL, last_error = NULL WHERE id = evento.id;
  RETURN resultado;
END;
$$;

CREATE FUNCTION public.publish_privacy_notice(p_tenant_id uuid, p_user_id uuid,
  p_version text, p_summary_md text, p_body_md text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE documento uuid;
BEGIN
  PERFORM app.assert_owner_session(p_tenant_id,p_user_id);
  PERFORM 1 FROM tenants WHERE id = p_tenant_id FOR UPDATE;
  UPDATE privacy_notice_versions SET is_current = false WHERE tenant_id = p_tenant_id AND is_current;
  INSERT INTO privacy_notice_versions(tenant_id,version,summary_md,body_md,is_current,created_by_user_id)
  VALUES (p_tenant_id,p_version,p_summary_md,p_body_md,true,p_user_id) RETURNING id INTO documento;
  PERFORM app.write_audit_log(p_tenant_id,'usuario',p_user_id,'aviso.publicado','privacy_notice_version',documento);
  RETURN documento;
END;
$$;

CREATE FUNCTION public.publish_terms(p_tenant_id uuid, p_user_id uuid,p_version text,p_body_md text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE documento uuid;
BEGIN
  PERFORM app.assert_owner_session(p_tenant_id,p_user_id);
  PERFORM 1 FROM tenants WHERE id = p_tenant_id FOR UPDATE;
  UPDATE terms_versions SET is_current = false WHERE tenant_id = p_tenant_id AND is_current;
  INSERT INTO terms_versions(tenant_id,version,body_md,is_current,created_by_user_id)
  VALUES (p_tenant_id,p_version,p_body_md,true,p_user_id) RETURNING id INTO documento;
  PERFORM app.write_audit_log(p_tenant_id,'usuario',p_user_id,'terminos.publicados','terms_version',documento);
  RETURN documento;
END;
$$;

CREATE FUNCTION public.publish_platform_document(p_tipo platform_document_type, p_version text,
  p_titulo text,p_contenido text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE documento uuid; usuario uuid := app.current_user_id();
BEGIN
  PERFORM app.require_platform_operator();
  LOCK TABLE platform_documents IN SHARE ROW EXCLUSIVE MODE;
  UPDATE platform_documents SET is_current = false WHERE doc_type = p_tipo AND is_current;
  INSERT INTO platform_documents(doc_type,version,title,body_md,is_current,created_by_user_id)
  VALUES (p_tipo,p_version,p_titulo,p_contenido,true,usuario) RETURNING id INTO documento;
  PERFORM app.write_audit_log(NULL,'operador_plataforma',usuario,'documento.publicado','platform_document',documento);
  RETURN documento;
END;
$$;

CREATE FUNCTION public.register_tip(p_transaction_id uuid,p_delta_cents bigint)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  negocio uuid := app.current_tenant_id();
  usuario uuid := app.current_user_id();
  total bigint;
BEGIN
  IF NOT app.has_active_role(negocio,usuario,ARRAY['dueno','recepcion']::user_role[]) THEN
    RAISE EXCEPTION 'Se requiere dueño o recepción' USING ERRCODE = '42501';
  END IF;
  IF p_delta_cents IS NULL OR p_delta_cents <= 0 THEN
    RAISE EXCEPTION 'La propina debe ser positiva' USING ERRCODE = '23514';
  END IF;
  PERFORM 1 FROM appointments a JOIN transactions t ON t.appointment_id = a.id
    WHERE t.id = p_transaction_id AND t.tenant_id = negocio AND a.status = 'confirmada' FOR UPDATE OF a;
  IF NOT FOUND THEN RAISE EXCEPTION 'La cita no está confirmada'; END IF;
  UPDATE transactions SET tip_cents = tip_cents + p_delta_cents
    WHERE tenant_id = negocio AND id = p_transaction_id AND status = 'activa' AND payment_method = 'pago_en_linea'
    RETURNING tip_cents INTO STRICT total;
  PERFORM app.write_audit_log(negocio,'usuario',usuario,'propina.registrada','transaction',p_transaction_id,
    NULL,jsonb_build_object('tip_cents',total));
  RETURN total;
END;
$$;

CREATE FUNCTION app.create_arco(p_negocio uuid,p_usuario uuid,p_tipo arco_request_type,p_canal arco_channel,
  p_recepcion timestamptz,p_descripcion text,p_cliente uuid,p_actor actor_type)
RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE solicitud uuid;
BEGIN
  INSERT INTO arco_requests(tenant_id,client_id,request_type,channel,received_at,description,
    response_due_at,created_by_user_id) VALUES (p_negocio,p_cliente,p_tipo,p_canal,p_recepcion,p_descripcion,
    app.add_business_days(p_recepcion,20),p_usuario) RETURNING id INTO solicitud;
  PERFORM app.write_audit_log(p_negocio,p_actor,p_usuario,'arco.recibida','arco_request',solicitud);
  RETURN solicitud;
END;
$$;

CREATE FUNCTION public.register_arco_request(p_negocio uuid,p_usuario uuid,p_tipo arco_request_type,
  p_canal arco_channel,p_recepcion timestamptz,p_descripcion text,p_cliente uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  PERFORM app.assert_owner_session(p_negocio,p_usuario);
  IF p_canal = 'soporte_plataforma' THEN RAISE EXCEPTION 'Canal reservado para soporte'; END IF;
  RETURN app.create_arco(p_negocio,p_usuario,p_tipo,p_canal,p_recepcion,p_descripcion,p_cliente,'usuario');
END;
$$;

CREATE FUNCTION public.forward_arco_from_support(p_negocio uuid,p_tipo arco_request_type,
  p_recepcion timestamptz,p_descripcion text,p_cliente uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  PERFORM app.require_platform_operator();
  RETURN app.create_arco(p_negocio,app.current_user_id(),p_tipo,'soporte_plataforma',
    p_recepcion,p_descripcion,p_cliente,'operador_plataforma');
END;
$$;

CREATE FUNCTION app.notify_arco(solicitud arco_requests, etapa text, mensaje text)
RETURNS boolean LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE correo citext;
BEGIN
  SELECT email INTO correo FROM clients WHERE id = solicitud.client_id AND tenant_id = solicitud.tenant_id;
  IF correo IS NULL THEN RETURN false; END IF;
  PERFORM app.enqueue_email_internal(solicitud.tenant_id,NULL,correo,'respuesta_arco',
    jsonb_build_object('request_id',solicitud.id,'etapa',etapa,'mensaje',mensaje),
    'arco:' || solicitud.id || ':' || etapa);
  RETURN true;
END;
$$;

CREATE FUNCTION public.extend_arco_request(p_id uuid,p_aviso text)
RETURNS timestamptz LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE solicitud arco_requests%ROWTYPE;
BEGIN
  PERFORM app.assert_owner_session(app.current_tenant_id(),app.current_user_id());
  IF nullif(btrim(p_aviso),'') IS NULL THEN RAISE EXCEPTION 'Documenta el aviso de prórroga'; END IF;
  UPDATE arco_requests SET status = 'prorrogada',extended_due_at = app.add_business_days(response_due_at,20),
    extension_notified_at = now(),handled_by_user_id = app.current_user_id()
    WHERE id = p_id AND tenant_id = app.current_tenant_id() AND extended_due_at IS NULL AND resolved_at IS NULL
    RETURNING * INTO STRICT solicitud;
  PERFORM app.notify_arco(solicitud,'prorroga',p_aviso);
  PERFORM app.write_audit_log(solicitud.tenant_id,'usuario',app.current_user_id(),'arco.prorrogada','arco_request',p_id);
  RETURN solicitud.extended_due_at;
END;
$$;

CREATE FUNCTION public.resolve_arco_request(p_id uuid,p_tipo text,p_resumen text,p_evidencia text)
RETURNS timestamptz LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE solicitud arco_requests%ROWTYPE;
BEGIN
  PERFORM app.assert_owner_session(app.current_tenant_id(),app.current_user_id());
  IF nullif(btrim(p_evidencia),'') IS NULL OR nullif(btrim(p_resumen),'') IS NULL THEN
    RAISE EXCEPTION 'Indica la resolución y su evidencia';
  END IF;
  UPDATE arco_requests SET status = CASE WHEN p_tipo IN ('rechazada_identidad','rechazada_otra')
      THEN 'rechazada'::arco_request_status ELSE 'resuelta'::arco_request_status END,
    resolution_type = p_tipo, resolved_at = now(), effective_due_at = app.add_business_days(now(),15),
    resolution_summary = p_resumen || E'\nEvidencia: ' || p_evidencia,handled_by_user_id = app.current_user_id()
    WHERE id = p_id AND tenant_id = app.current_tenant_id() AND resolved_at IS NULL
    AND (identity_verified_at IS NOT NULL OR p_tipo = 'rechazada_identidad')
    RETURNING * INTO STRICT solicitud;
  PERFORM app.notify_arco(solicitud,'respuesta',p_resumen);
  PERFORM app.write_audit_log(solicitud.tenant_id,'usuario',app.current_user_id(),'arco.resuelta','arco_request',p_id);
  RETURN solicitud.effective_due_at;
END;
$$;

CREATE FUNCTION public.register_incident(p_codigo text,p_severidad incident_severity,p_detectado timestamptz,
  p_ocurrido timestamptz,p_resumen text,p_medidas text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE incidente uuid;
BEGIN
  PERFORM app.require_platform_operator();
  INSERT INTO security_incidents(incident_code,severity,detected_at,occurred_at,summary,
    containment_measures,created_by_user_id) VALUES (p_codigo,p_severidad,p_detectado,p_ocurrido,
    p_resumen,p_medidas,app.current_user_id()) RETURNING id INTO incidente;
  PERFORM app.write_audit_log(NULL,'operador_plataforma',app.current_user_id(),'incidente.registrado','security_incident',incidente);
  RETURN incidente;
END;
$$;

CREATE FUNCTION public.set_incident_tenants(p_incidente uuid,p_negocios uuid[],p_datos text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  PERFORM app.require_platform_operator();
  INSERT INTO security_incident_tenants(incident_id,tenant_id,affected_data_summary)
    SELECT DISTINCT p_incidente, negocio,p_datos FROM unnest(p_negocios) negocio
    ON CONFLICT (incident_id,tenant_id) DO UPDATE SET affected_data_summary = excluded.affected_data_summary
    WHERE security_incident_tenants.owner_notified_at IS NULL;
  PERFORM app.write_audit_log(NULL,'operador_plataforma',app.current_user_id(),'incidente.afectados','security_incident',p_incidente);
END;
$$;

CREATE FUNCTION public.notify_incident_tenants(p_incidente uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE afectado record; cantidad integer := 0;
BEGIN
  PERFORM app.require_platform_operator();
  FOR afectado IN SELECT s.tenant_id,s.affected_data_summary,i.incident_code,i.summary,i.containment_measures,
      coalesce((SELECT u.email FROM memberships m JOIN users u ON u.id = m.user_id
        WHERE m.tenant_id = s.tenant_id AND m.is_active AND u.is_active AND m.role = 'dueno'
        ORDER BY m.created_at,m.id LIMIT 1),t.contact_email) AS correo
    FROM security_incident_tenants s JOIN security_incidents i ON i.id = s.incident_id
    JOIN tenants t ON t.id = s.tenant_id WHERE i.id = p_incidente AND s.owner_notified_at IS NULL
    ORDER BY s.tenant_id FOR UPDATE OF s LOOP
    PERFORM app.enqueue_email_internal(afectado.tenant_id,NULL,afectado.correo,'aviso_vulneracion',
      jsonb_build_object('codigo',afectado.incident_code,'hechos',afectado.summary,
        'datos_afectados',afectado.affected_data_summary,'medidas',afectado.containment_measures),
      'incident:' || p_incidente || ':tenant:' || afectado.tenant_id);
    UPDATE security_incident_tenants SET owner_notified_at = now(), notification_channel = 'correo',
      notified_by_user_id = app.current_user_id() WHERE incident_id = p_incidente AND tenant_id = afectado.tenant_id;
    PERFORM app.write_audit_log(afectado.tenant_id,'operador_plataforma',app.current_user_id(),
      'incidente.notificado','security_incident',p_incidente);
    cantidad := cantidad + 1;
  END LOOP;
  RETURN cantidad;
END;
$$;

CREATE FUNCTION public.notify_incident_platform_users(p_incidente uuid,p_usuarios uuid[],p_evidencia text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE incidente security_incidents%ROWTYPE; usuario uuid; correo citext;
BEGIN
  PERFORM app.require_platform_operator();
  IF coalesce(cardinality(p_usuarios),0) = 0 OR nullif(btrim(p_evidencia),'') IS NULL THEN
    RAISE EXCEPTION 'Indica los usuarios afectados y la referencia de evidencia';
  END IF;
  SELECT * INTO STRICT incidente FROM security_incidents WHERE id = p_incidente FOR UPDATE;
  FOREACH usuario IN ARRAY p_usuarios LOOP
    SELECT email INTO STRICT correo FROM users WHERE id = usuario;
    PERFORM app.enqueue_email_internal(NULL,NULL,correo,'aviso_vulneracion',jsonb_build_object(
      'codigo',incidente.incident_code,'hechos',incidente.summary,'medidas',incidente.containment_measures),
      'incident:' || p_incidente || ':user:' || usuario);
  END LOOP;
  UPDATE security_incidents SET users_notified_at = coalesce(users_notified_at,now()) WHERE id = p_incidente;
  PERFORM app.write_audit_log(NULL,'operador_plataforma',app.current_user_id(),'incidente.usuarios_notificados',
    'security_incident',p_incidente,NULL,jsonb_build_object('usuarios',p_usuarios,'referencia',p_evidencia));
END;
$$;

CREATE FUNCTION public.confirm_client_notification(p_incidente uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  PERFORM app.assert_owner_session(app.current_tenant_id(),app.current_user_id());
  UPDATE security_incident_tenants SET client_notification_confirmed_at = now()
    WHERE incident_id = p_incidente AND tenant_id = app.current_tenant_id()
      AND owner_notified_at IS NOT NULL AND client_notification_confirmed_at IS NULL;
  IF FOUND THEN
    PERFORM app.write_audit_log(app.current_tenant_id(),'usuario',app.current_user_id(),
      'incidente.clientes_notificados','security_incident',p_incidente);
  ELSIF NOT EXISTS (SELECT FROM security_incident_tenants WHERE incident_id = p_incidente
    AND tenant_id = app.current_tenant_id() AND client_notification_confirmed_at IS NOT NULL) THEN
    RAISE EXCEPTION 'No existe aviso pendiente para el negocio';
  END IF;
END;
$$;

CREATE FUNCTION app.anonymize_client(p_negocio uuid,p_cliente uuid)
RETURNS boolean LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE cliente clients%ROWTYPE;
BEGIN
  SELECT * INTO STRICT cliente FROM clients WHERE tenant_id = p_negocio AND id = p_cliente FOR UPDATE;
  IF cliente.is_anonymized THEN RETURN false; END IF;
  UPDATE email_outbox e SET status = 'suprimido',payload = '{}',recipient_email = 'eliminado@invalid',last_error = NULL
    WHERE e.tenant_id = p_negocio AND e.status IN ('pendiente','fallido','enviando') AND
      (e.recipient_email = cliente.email OR EXISTS (SELECT FROM appointments a WHERE a.id = e.appointment_id AND a.client_id = p_cliente));
  UPDATE clients SET name = 'Cliente eliminado',email = NULL,phone_raw = NULL,phone_normalized = NULL,
    is_anonymized = true,anonymized_at = now() WHERE id = p_cliente;
  RETURN true;
END;
$$;

CREATE FUNCTION public.anonymize_client(p_negocio uuid,p_cliente uuid,p_usuario uuid,p_motivo text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  PERFORM app.assert_owner_session(p_negocio,p_usuario);
  IF nullif(btrim(p_motivo),'') IS NULL THEN RAISE EXCEPTION 'Indica el motivo de anonimización'; END IF;
  IF NOT app.anonymize_client(p_negocio,p_cliente) THEN RETURN false; END IF;
  PERFORM app.write_audit_log(p_negocio,'usuario',p_usuario,'cliente.anonimizado','client',p_cliente);
  RETURN true;
END;
$$;

CREATE FUNCTION public.enforce_tenant_retention(p_negocio uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE cliente uuid; usuario uuid;
BEGIN
  PERFORM 1 FROM tenants WHERE id = p_negocio AND terminated_at <= now() - interval '12 months' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'El negocio no alcanzó el plazo de retención'; END IF;
  FOR cliente IN SELECT id FROM clients WHERE tenant_id = p_negocio AND NOT is_anonymized LOOP
    PERFORM app.anonymize_client(p_negocio,cliente);
  END LOOP;
  DELETE FROM email_outbox WHERE tenant_id = p_negocio;
  DELETE FROM invitations WHERE tenant_id = p_negocio;
  UPDATE arco_requests SET description = NULL, resolution_summary = NULL, identity_verification_method = NULL
    WHERE tenant_id = p_negocio;
  FOR usuario IN SELECT u.id FROM users u JOIN memberships m ON m.user_id = u.id
      WHERE m.tenant_id = p_negocio ORDER BY u.id FOR UPDATE OF u LOOP
    UPDATE memberships SET is_active = false WHERE tenant_id = p_negocio AND user_id = usuario AND is_active;
    IF NOT EXISTS (SELECT FROM memberships m JOIN tenants t ON t.id = m.tenant_id
        WHERE m.user_id = usuario AND m.tenant_id <> p_negocio AND
          (t.terminated_at IS NULL OR t.terminated_at > now() - interval '12 months'))
        AND NOT EXISTS (SELECT FROM users WHERE id = usuario AND is_platform_operator) THEN
      DELETE FROM sessions WHERE user_id = usuario;
      DELETE FROM password_reset_tokens WHERE user_id = usuario;
      UPDATE users SET full_name = 'Usuario eliminado',email = 'eliminado-' || id || '@invalid',
        password_hash = 'inhabilitado',is_active = false,email_verified_at = NULL,last_login_at = NULL WHERE id = usuario;
    END IF;
  END LOOP;
  PERFORM app.write_audit_log(p_negocio,'sistema',NULL,'negocio.anonimizado','tenant',p_negocio);
END;
$$;

CREATE FUNCTION public.purge_email_outbox() RETURNS bigint LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
  WITH bajas AS (DELETE FROM email_outbox WHERE (status = 'enviado' AND sent_at < now() - interval '90 days')
    OR (status IN ('fallido','suprimido') AND created_at < now() - interval '30 days') RETURNING 1)
  SELECT count(*) FROM bajas;
$$;
CREATE FUNCTION public.purge_webhook_events() RETURNS bigint LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
  WITH bajas AS (DELETE FROM webhook_events WHERE received_at < now() - interval '90 days' RETURNING 1)
  SELECT count(*) FROM bajas;
$$;

CREATE FUNCTION public.claim_webhook_batch(p_limit integer DEFAULT 20)
RETURNS TABLE(provider payment_provider,provider_event_id text,event_type text,tenant_id uuid,payload jsonb)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  WITH vencidos AS (
    SELECT id FROM webhook_events WHERE status = 'error' AND signature_valid AND next_retry_at <= now()
    ORDER BY next_retry_at,id LIMIT greatest(0,least(coalesce(p_limit,20),100)) FOR UPDATE SKIP LOCKED
  )
  UPDATE webhook_events e SET next_retry_at = now() + interval '5 minutes'
  FROM vencidos v WHERE e.id = v.id RETURNING e.provider,e.provider_event_id,e.event_type,e.tenant_id,e.payload;
$$;
CREATE FUNCTION public.purge_expired_oauth_states() RETURNS bigint LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
  WITH bajas AS (DELETE FROM oauth_states WHERE consumed_at IS NOT NULL OR expires_at < now() - interval '24 hours' RETURNING 1)
  SELECT count(*) FROM bajas;
$$;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO app_definer;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO app_definer;

-- No modificar las funciones de las extensiones instaladas en public.
DO $$
DECLARE
  f record;
BEGIN
  FOR f IN SELECT p.oid::regprocedure AS firma, n.nspname, p.proname, p.prosecdef
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname IN ('app','public')
      AND NOT EXISTS (SELECT FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass
        AND d.objid = p.oid AND d.deptype = 'e')
  LOOP
    IF f.prosecdef THEN
      EXECUTE format('ALTER FUNCTION %s OWNER TO app_definer',f.firma);
    END IF;
    EXECUTE format('ALTER FUNCTION %s SET search_path = pg_catalog, public, pg_temp',f.firma);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',f.firma);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO app_definer',f.firma);
    IF f.nspname = 'public' AND f.proname IN ('claim_email_batch','mark_email_sent','mark_email_failed',
      'expire_payment_holds','claim_refund_batch','fail_refund','complete_refund','get_payment_account_token',
      'process_webhook_event','claim_webhook_batch','enforce_tenant_retention','purge_email_outbox','purge_webhook_events','purge_expired_oauth_states') THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO app_worker',f.firma);
    END IF;
    IF (f.nspname = 'app' AND f.proname IN ('current_user_id','current_tenant_id','is_tenant_member',
      'is_platform_operator','is_active_owner','user_belongs_to_tenant'))
      OR (f.nspname = 'public' AND f.proname IN ('get_storefront','get_public_booking_catalog',
      'get_public_terms','get_public_privacy_notice','get_platform_document','create_public_booking',
      'get_appointment_by_token','cancel_or_reschedule_by_token','cancel_appointment','write_audit_log',
      'enqueue_email','disconnect_payment_account','save_payment_account_tokens','register_checkout_session',
      'activate_online_payment','process_webhook_event','get_payment_account_token','register_tip',
      'publish_privacy_notice','publish_terms','publish_platform_document','register_arco_request',
      'forward_arco_from_support','extend_arco_request','resolve_arco_request','register_incident','set_incident_tenants',
      'notify_incident_tenants','notify_incident_platform_users','confirm_client_notification','anonymize_client')) THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO app_runtime',f.firma);
    END IF;
  END LOOP;
END;
$$;

COMMIT;
