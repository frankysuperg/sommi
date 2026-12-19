-- 0001 · Esquema base del MVP
-- Alineado con docs/03-modelo-datos.md (33 tablas, 25 enums).
-- Se ejecuta como app_migrator sobre PostgreSQL 16 con btree_gist y citext.

BEGIN;

CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE EXTENSION IF NOT EXISTS citext;

CREATE SCHEMA IF NOT EXISTS app;
REVOKE CREATE ON SCHEMA app FROM PUBLIC;
GRANT USAGE ON SCHEMA app TO app_definer, app_runtime, app_worker;
GRANT CREATE ON SCHEMA app TO app_definer;
GRANT CREATE ON SCHEMA public TO app_definer;

-- Las funciones nuevas no son ejecutables por PUBLIC; cada migración concede
-- EXECUTE solo a los roles que las usan.
ALTER DEFAULT PRIVILEGES IN SCHEMA app REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

-- ---------------------------------------------------------------------------
-- Enumeraciones (docs/03 §4)
-- ---------------------------------------------------------------------------

CREATE TYPE user_role AS ENUM ('dueno', 'recepcion', 'profesional');
CREATE TYPE appointment_status AS ENUM (
  'pendiente_pago', 'pendiente', 'confirmada', 'completada', 'cancelada', 'no_show'
);
CREATE TYPE appointment_origin AS ENUM ('en_linea', 'manual');
CREATE TYPE actor_type AS ENUM ('usuario', 'cliente', 'sistema', 'operador_plataforma');
CREATE TYPE transaction_type AS ENUM ('servicio', 'venta_directa');
CREATE TYPE transaction_status AS ENUM ('activa', 'cancelada');
CREATE TYPE payment_method AS ENUM ('efectivo', 'tarjeta', 'transferencia', 'otro', 'pago_en_linea');
CREATE TYPE line_type AS ENUM ('servicio', 'concepto');
CREATE TYPE expense_category AS ENUM ('renta', 'insumos', 'nomina', 'servicios', 'publicidad', 'otro');
CREATE TYPE expense_status AS ENUM ('activo', 'cancelado');
CREATE TYPE payment_provider AS ENUM ('mercado_pago');
CREATE TYPE payment_account_status AS ENUM ('conectada', 'desconectada');
CREATE TYPE checkout_status AS ENUM ('creada', 'aprobada', 'rechazada', 'abandonada', 'expirada');
CREATE TYPE payment_status AS ENUM (
  'pendiente', 'aprobado', 'rechazado', 'reembolsado', 'reembolso_pendiente', 'contracargo'
);
CREATE TYPE refund_status AS ENUM ('pendiente', 'procesando', 'completado', 'fallido');
CREATE TYPE refund_reason AS ENUM (
  'cancelacion_cliente', 'cancelacion_negocio', 'aprobacion_tardia', 'cobro_duplicado'
);
CREATE TYPE webhook_status AS ENUM ('recibido', 'procesado', 'ignorado', 'error');
CREATE TYPE email_status AS ENUM ('pendiente', 'enviando', 'enviado', 'fallido', 'suprimido');
CREATE TYPE notification_template AS ENUM (
  'confirmacion_cita', 'cancelacion_cita', 'reprogramacion_cita', 'recordatorio_cita',
  'invitacion_usuario', 'recuperacion_contrasena', 'confirmacion_reembolso',
  'respuesta_arco', 'aviso_vulneracion'
);
CREATE TYPE arco_request_type AS ENUM ('acceso', 'rectificacion', 'cancelacion', 'oposicion', 'revocacion');
CREATE TYPE arco_channel AS ENUM ('panel', 'correo', 'telefono', 'presencial', 'soporte_plataforma');
CREATE TYPE arco_request_status AS ENUM (
  'recibida', 'en_verificacion', 'en_proceso', 'prorrogada', 'resuelta', 'rechazada'
);
CREATE TYPE platform_document_type AS ENUM (
  'aviso_privacidad', 'politica_cookies', 'terminos_plataforma', 'lista_subprocesadores'
);
CREATE TYPE incident_severity AS ENUM ('baja', 'media', 'alta', 'critica');
CREATE TYPE incident_status AS ENUM ('abierto', 'contenido', 'cerrado');

-- ---------------------------------------------------------------------------
-- 5.1 Plataforma e identidad
-- ---------------------------------------------------------------------------

CREATE TABLE tenants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug citext NOT NULL,
  name text NOT NULL,
  legal_name text,
  rfc varchar(13),
  description text,
  logo_url text,
  primary_color char(7),
  phone text,
  contact_email citext,
  address_text text,
  map_url text,
  social_links jsonb NOT NULL DEFAULT '{}'::jsonb,
  public_hours jsonb NOT NULL DEFAULT '[]'::jsonb,
  timezone text NOT NULL DEFAULT 'America/Mexico_City',
  currency char(3) NOT NULL DEFAULT 'MXN',
  cancellation_window_hours smallint NOT NULL DEFAULT 24,
  min_advance_minutes smallint NOT NULL DEFAULT 60,
  booking_horizon_days smallint NOT NULL DEFAULT 60,
  manual_approval boolean NOT NULL DEFAULT false,
  online_payment_enabled boolean NOT NULL DEFAULT false,
  payment_hold_minutes smallint NOT NULL DEFAULT 15,
  is_published boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  terminated_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT tenants_slug_key UNIQUE (slug),
  CONSTRAINT tenants_name_not_blank CHECK (length(btrim(name)) > 0),
  CONSTRAINT tenants_slug_format CHECK (
    slug::text = lower(slug::text)
    AND length(slug::text) BETWEEN 3 AND 60
    AND slug::text ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
    AND slug::text NOT IN ('admin', 'api', 'panel', 'login', 'b', 'www', 'app', 'static', 'assets')
  ),
  CONSTRAINT tenants_rfc_format CHECK (
    rfc IS NULL OR (
      char_length(rfc) BETWEEN 12 AND 13
      AND rfc ~ '^[A-ZÑ&]{3,4}[0-9]{2}[0-1][0-9][0-3][0-9][A-Z0-9]{3}$'
    )
  ),
  CONSTRAINT tenants_primary_color_format CHECK (
    primary_color IS NULL OR primary_color ~ '^#[0-9a-fA-F]{6}$'
  ),
  CONSTRAINT tenants_currency_mxn CHECK (currency = 'MXN'),
  CONSTRAINT tenants_cancellation_window_check CHECK (cancellation_window_hours >= 0),
  CONSTRAINT tenants_min_advance_check CHECK (min_advance_minutes >= 0),
  CONSTRAINT tenants_booking_horizon_check CHECK (booking_horizon_days BETWEEN 1 AND 365),
  CONSTRAINT tenants_payment_hold_check CHECK (payment_hold_minutes BETWEEN 10 AND 30),
  CONSTRAINT tenants_social_links_object CHECK (jsonb_typeof(social_links) = 'object'),
  CONSTRAINT tenants_public_hours_array CHECK (jsonb_typeof(public_hours) = 'array'),
  CONSTRAINT tenants_terminated_inactive CHECK (
    terminated_at IS NULL OR (is_active = false AND is_published = false AND online_payment_enabled = false)
  )
);

CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email citext NOT NULL,
  password_hash text NOT NULL,
  full_name text NOT NULL,
  is_platform_operator boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  email_verified_at timestamptz,
  last_login_at timestamptz,
  platform_privacy_notice_version text,
  platform_privacy_consent_at timestamptz,
  platform_terms_version text,
  platform_terms_accepted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT users_email_key UNIQUE (email),
  CONSTRAINT users_email_lowercase CHECK (email::text = lower(email::text)),
  CONSTRAINT users_email_not_blank CHECK (length(btrim(email::text)) > 0),
  CONSTRAINT users_password_hash_not_blank CHECK (length(btrim(password_hash)) > 0),
  CONSTRAINT users_full_name_not_blank CHECK (length(btrim(full_name)) > 0),
  CONSTRAINT users_platform_privacy_pair CHECK (
    (platform_privacy_notice_version IS NULL) = (platform_privacy_consent_at IS NULL)
  ),
  CONSTRAINT users_platform_terms_pair CHECK (
    (platform_terms_version IS NULL) = (platform_terms_accepted_at IS NULL)
  )
);

CREATE TABLE services (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  name text NOT NULL,
  description text,
  duration_minutes smallint NOT NULL,
  price_cents bigint NOT NULL,
  supplies_cost_cents bigint NOT NULL DEFAULT 0,
  color char(7) NOT NULL DEFAULT '#2563EB',
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT services_tenant_id_id_key UNIQUE (tenant_id, id),
  CONSTRAINT services_name_not_blank CHECK (length(btrim(name)) > 0),
  CONSTRAINT services_duration_check CHECK (
    duration_minutes BETWEEN 5 AND 480 AND duration_minutes % 5 = 0
  ),
  CONSTRAINT services_price_check CHECK (price_cents >= 0),
  CONSTRAINT services_supplies_cost_check CHECK (supplies_cost_cents >= 0),
  CONSTRAINT services_color_format CHECK (color ~ '^#[0-9a-fA-F]{6}$')
);
CREATE INDEX services_tenant_active_idx ON services (tenant_id) WHERE is_active;

CREATE TABLE professionals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  display_name text NOT NULL,
  color char(7) NOT NULL DEFAULT '#2563EB',
  commission_pct_bp integer NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT professionals_tenant_id_id_key UNIQUE (tenant_id, id),
  CONSTRAINT professionals_display_name_not_blank CHECK (length(btrim(display_name)) > 0),
  CONSTRAINT professionals_color_format CHECK (color ~ '^#[0-9a-fA-F]{6}$'),
  CONSTRAINT professionals_commission_check CHECK (
    commission_pct_bp BETWEEN 0 AND 10000 AND commission_pct_bp % 10 = 0
  )
);

CREATE TABLE memberships (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  role user_role NOT NULL,
  professional_id uuid,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT memberships_tenant_user_key UNIQUE (tenant_id, user_id),
  CONSTRAINT memberships_professional_fk FOREIGN KEY (tenant_id, professional_id)
    REFERENCES professionals (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT memberships_role_professional_check CHECK (
    role = 'profesional' OR professional_id IS NULL
  )
);
CREATE UNIQUE INDEX memberships_one_active_per_user
  ON memberships (user_id) WHERE is_active;
CREATE UNIQUE INDEX memberships_one_active_user_per_professional
  ON memberships (professional_id) WHERE professional_id IS NOT NULL AND is_active;

CREATE TABLE invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  email citext NOT NULL,
  role user_role NOT NULL,
  professional_id uuid,
  token_hash char(64) NOT NULL,
  expires_at timestamptz NOT NULL,
  accepted_at timestamptz,
  revoked_at timestamptz,
  invited_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT invitations_token_hash_key UNIQUE (token_hash),
  CONSTRAINT invitations_professional_fk FOREIGN KEY (tenant_id, professional_id)
    REFERENCES professionals (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT invitations_email_lowercase CHECK (email::text = lower(email::text)),
  CONSTRAINT invitations_token_hash_format CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT invitations_expires_check CHECK (expires_at > created_at),
  CONSTRAINT invitations_role_professional_check CHECK (
    role = 'profesional' OR professional_id IS NULL
  ),
  CONSTRAINT invitations_not_accepted_and_revoked CHECK (
    accepted_at IS NULL OR revoked_at IS NULL
  )
);
CREATE INDEX invitations_vigentes_idx
  ON invitations (tenant_id, email) WHERE accepted_at IS NULL AND revoked_at IS NULL;

CREATE TABLE sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  token_hash char(64) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  ip inet,
  user_agent text,
  CONSTRAINT sessions_token_hash_key UNIQUE (token_hash),
  CONSTRAINT sessions_token_hash_format CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT sessions_expires_check CHECK (
    expires_at > created_at AND expires_at <= created_at + interval '7 days'
  )
);
CREATE INDEX sessions_user_active_idx ON sessions (user_id) WHERE revoked_at IS NULL;

CREATE TABLE password_reset_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  token_hash char(64) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  CONSTRAINT password_reset_tokens_token_hash_key UNIQUE (token_hash),
  CONSTRAINT password_reset_tokens_token_hash_format CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT password_reset_tokens_expires_check CHECK (
    expires_at > created_at AND expires_at <= created_at + interval '30 minutes'
  )
);
CREATE INDEX password_reset_tokens_user_idx ON password_reset_tokens (user_id, created_at DESC);

CREATE TABLE privacy_notice_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  version text NOT NULL,
  summary_md text NOT NULL,
  body_md text NOT NULL,
  is_current boolean NOT NULL DEFAULT false,
  published_at timestamptz NOT NULL DEFAULT now(),
  created_by_user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT privacy_notice_versions_tenant_version_key UNIQUE (tenant_id, version),
  CONSTRAINT privacy_notice_versions_content_check CHECK (
    length(btrim(version)) > 0
    AND length(btrim(summary_md)) > 0
    AND length(btrim(body_md)) > 0
  )
);
CREATE UNIQUE INDEX privacy_notice_versions_one_current
  ON privacy_notice_versions (tenant_id) WHERE is_current;

CREATE TABLE terms_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  version text NOT NULL,
  body_md text NOT NULL,
  is_current boolean NOT NULL DEFAULT false,
  published_at timestamptz NOT NULL DEFAULT now(),
  created_by_user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT terms_versions_tenant_version_key UNIQUE (tenant_id, version),
  CONSTRAINT terms_versions_content_check CHECK (
    length(btrim(version)) > 0 AND length(btrim(body_md)) > 0
  )
);
CREATE UNIQUE INDEX terms_versions_one_current
  ON terms_versions (tenant_id) WHERE is_current;

CREATE TABLE arco_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  client_id uuid,
  request_type arco_request_type NOT NULL,
  channel arco_channel NOT NULL,
  status arco_request_status NOT NULL DEFAULT 'recibida',
  received_at timestamptz NOT NULL DEFAULT now(),
  description text,
  identity_verified_at timestamptz,
  identity_verification_method text,
  response_due_at timestamptz NOT NULL,
  extended_due_at timestamptz,
  extension_notified_at timestamptz,
  resolved_at timestamptz,
  effective_due_at timestamptz,
  resolution_type text,
  resolution_summary text,
  response_sent_at timestamptz,
  response_channel text,
  handled_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_by_user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT arco_requests_due_check CHECK (response_due_at > received_at),
  CONSTRAINT arco_requests_extended_due_check CHECK (
    extended_due_at IS NULL OR extended_due_at > response_due_at
  ),
  CONSTRAINT arco_requests_extension_notified_check CHECK (
    extended_due_at IS NULL OR extension_notified_at IS NOT NULL
  ),
  CONSTRAINT arco_requests_resolved_pair_check CHECK (
    (status IN ('resuelta', 'rechazada')) = (
      resolved_at IS NOT NULL AND effective_due_at IS NOT NULL AND resolution_type IS NOT NULL
    )
  ),
  CONSTRAINT arco_requests_prorrogada_check CHECK (
    status <> 'prorrogada' OR (extended_due_at IS NOT NULL AND resolved_at IS NULL)
  ),
  CONSTRAINT arco_requests_effective_after_resolved_check CHECK (
    resolved_at IS NULL OR effective_due_at >= resolved_at
  ),
  CONSTRAINT arco_requests_resolution_type_check CHECK (
    resolution_type IS NULL OR resolution_type IN (
      'acceso_entregado', 'rectificado', 'anonimizado', 'bloqueado',
      'oposicion_aplicada', 'revocacion_aplicada', 'rechazada_identidad', 'rechazada_otra'
    )
  )
);
CREATE INDEX arco_requests_status_due_idx ON arco_requests (tenant_id, status, response_due_at);
CREATE INDEX arco_requests_client_idx ON arco_requests (tenant_id, client_id, received_at);
CREATE INDEX arco_requests_effective_due_idx
  ON arco_requests (effective_due_at) WHERE resolved_at IS NOT NULL AND status = 'resuelta';

-- ---------------------------------------------------------------------------
-- 5.2 Catálogo y equipo (servicios y profesionales ya creados arriba)
-- ---------------------------------------------------------------------------

CREATE TABLE professional_services (
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  professional_id uuid NOT NULL,
  service_id uuid NOT NULL,
  commission_pct_bp integer,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, professional_id, service_id),
  CONSTRAINT professional_services_professional_fk FOREIGN KEY (tenant_id, professional_id)
    REFERENCES professionals (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT professional_services_service_fk FOREIGN KEY (tenant_id, service_id)
    REFERENCES services (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT professional_services_commission_check CHECK (
    commission_pct_bp IS NULL OR (
      commission_pct_bp BETWEEN 0 AND 10000 AND commission_pct_bp % 10 = 0
    )
  )
);
CREATE INDEX professional_services_service_idx ON professional_services (tenant_id, service_id);
CREATE INDEX professional_services_professional_idx ON professional_services (tenant_id, professional_id);

CREATE TABLE professional_schedules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  professional_id uuid NOT NULL,
  weekday smallint NOT NULL,
  start_time time NOT NULL,
  end_time time NOT NULL,
  start_min smallint GENERATED ALWAYS AS ((EXTRACT(EPOCH FROM start_time) / 60)::smallint) STORED,
  end_min smallint GENERATED ALWAYS AS ((EXTRACT(EPOCH FROM end_time) / 60)::smallint) STORED,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT professional_schedules_professional_fk FOREIGN KEY (tenant_id, professional_id)
    REFERENCES professionals (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT professional_schedules_weekday_check CHECK (weekday BETWEEN 1 AND 7),
  CONSTRAINT professional_schedules_times_check CHECK (end_time > start_time),
  CONSTRAINT professional_schedules_no_overlap EXCLUDE USING gist (
    professional_id WITH =,
    weekday WITH =,
    int4range(start_min::integer, end_min::integer, '[)') WITH &&
  )
);
CREATE INDEX professional_schedules_tenant_prof_idx
  ON professional_schedules (tenant_id, professional_id, weekday);

CREATE TABLE tenant_closures (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  start_date date NOT NULL,
  end_date date NOT NULL,
  reason text NOT NULL,
  created_by_user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT tenant_closures_range_check CHECK (end_date >= start_date),
  CONSTRAINT tenant_closures_reason_not_blank CHECK (length(btrim(reason)) > 0)
);
CREATE INDEX tenant_closures_range_idx ON tenant_closures (tenant_id, start_date, end_date);

CREATE TABLE professional_blocks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  professional_id uuid NOT NULL,
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL,
  reason text NOT NULL,
  created_by_user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT professional_blocks_professional_fk FOREIGN KEY (tenant_id, professional_id)
    REFERENCES professionals (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT professional_blocks_range_check CHECK (ends_at > starts_at),
  CONSTRAINT professional_blocks_reason_not_blank CHECK (length(btrim(reason)) > 0),
  CONSTRAINT professional_blocks_no_overlap EXCLUDE USING gist (
    professional_id WITH =,
    tstzrange(starts_at, ends_at, '[)') WITH &&
  )
);
CREATE INDEX professional_blocks_tenant_prof_idx
  ON professional_blocks (tenant_id, professional_id, starts_at);

-- ---------------------------------------------------------------------------
-- 5.3 Clientes y agenda
-- ---------------------------------------------------------------------------

CREATE TABLE clients (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  name text NOT NULL,
  phone_raw text,
  phone_normalized char(10),
  email citext,
  is_anonymized boolean NOT NULL DEFAULT false,
  anonymized_at timestamptz,
  created_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT clients_tenant_id_id_key UNIQUE (tenant_id, id),
  CONSTRAINT clients_anonymized_check CHECK (
    (is_anonymized AND phone_normalized IS NULL AND phone_raw IS NULL AND email IS NULL
      AND name = 'Cliente eliminado')
    OR (NOT is_anonymized AND phone_normalized ~ '^[0-9]{10}$')
  ),
  CONSTRAINT clients_anonymized_at_pair CHECK ((is_anonymized) = (anonymized_at IS NOT NULL)),
  CONSTRAINT clients_email_lowercase CHECK (email IS NULL OR email::text = lower(email::text)),
  CONSTRAINT clients_name_not_blank CHECK (length(btrim(name)) > 0)
);
CREATE UNIQUE INDEX clients_tenant_phone_key
  ON clients (tenant_id, phone_normalized) WHERE phone_normalized IS NOT NULL;
CREATE INDEX clients_tenant_name_idx ON clients (tenant_id, name);

ALTER TABLE arco_requests
  ADD CONSTRAINT arco_requests_client_fk FOREIGN KEY (tenant_id, client_id)
  REFERENCES clients (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION;

CREATE TABLE appointments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  client_id uuid NOT NULL,
  professional_id uuid NOT NULL,
  service_id uuid NOT NULL,
  status appointment_status NOT NULL DEFAULT 'pendiente',
  origin appointment_origin NOT NULL,
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL,
  hold_expires_at timestamptz,
  service_name text NOT NULL,
  duration_minutes smallint NOT NULL,
  list_price_cents bigint NOT NULL,
  supplies_cost_cents bigint NOT NULL DEFAULT 0,
  manage_token_hash char(64),
  manage_token_expires_at timestamptz,
  privacy_notice_version text NOT NULL,
  consent_at timestamptz NOT NULL,
  consent_ip inet,
  terms_version text NOT NULL,
  terms_accepted_at timestamptz NOT NULL,
  terms_ip inet,
  payment_policy_version text,
  payment_terms_accepted_at timestamptz,
  payment_terms_ip inet,
  financial_consent_at timestamptz,
  financial_consent_ip inet,
  created_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  confirmed_at timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  no_show_at timestamptz,
  cancelled_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  cancellation_actor actor_type,
  cancellation_reason_code text,
  cancellation_reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT appointments_tenant_id_id_key UNIQUE (tenant_id, id),
  CONSTRAINT appointments_client_fk FOREIGN KEY (tenant_id, client_id)
    REFERENCES clients (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT appointments_professional_fk FOREIGN KEY (tenant_id, professional_id)
    REFERENCES professionals (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT appointments_service_fk FOREIGN KEY (tenant_id, service_id)
    REFERENCES services (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT appointments_manage_token_hash_key UNIQUE (manage_token_hash),
  CONSTRAINT appointments_manage_token_hash_format CHECK (
    manage_token_hash IS NULL OR manage_token_hash ~ '^[0-9a-f]{64}$'
  ),
  CONSTRAINT appointments_manage_token_pair CHECK (
    (manage_token_hash IS NULL) = (manage_token_expires_at IS NULL)
  ),
  CONSTRAINT appointments_time_range_check CHECK (
    ends_at > starts_at AND ends_at = starts_at + (duration_minutes * interval '1 minute')
  ),
  CONSTRAINT appointments_snapshots_check CHECK (
    duration_minutes > 0 AND list_price_cents >= 0 AND supplies_cost_cents >= 0
    AND length(btrim(service_name)) > 0
  ),
  CONSTRAINT appointments_hold_check CHECK (
    (status = 'pendiente_pago') = (hold_expires_at IS NOT NULL)
  ),
  CONSTRAINT appointments_origin_manual_check CHECK (
    (origin = 'manual') = (created_by_user_id IS NOT NULL)
  ),
  CONSTRAINT appointments_online_ip_check CHECK (
    origin = 'manual' OR (consent_ip IS NOT NULL AND terms_ip IS NOT NULL)
  ),
  CONSTRAINT appointments_payment_policy_pair_check CHECK (
    (payment_policy_version IS NULL) = (payment_terms_accepted_at IS NULL)
    AND (payment_policy_version IS NULL) = (payment_terms_ip IS NULL)
  ),
  CONSTRAINT appointments_financial_consent_pair_check CHECK (
    (financial_consent_at IS NULL) = (financial_consent_ip IS NULL)
  ),
  CONSTRAINT appointments_confirmation_check CHECK (
    status NOT IN ('confirmada', 'completada', 'no_show') OR confirmed_at IS NOT NULL
  ),
  CONSTRAINT appointments_completed_check CHECK (
    (status = 'completada') = (completed_at IS NOT NULL)
  ),
  CONSTRAINT appointments_no_show_check CHECK (
    (status = 'no_show') = (no_show_at IS NOT NULL)
  ),
  CONSTRAINT appointments_cancelled_check CHECK (
    (status = 'cancelada') = (
      cancelled_at IS NOT NULL AND cancellation_actor IS NOT NULL
      AND cancellation_reason_code IS NOT NULL
    )
  ),
  CONSTRAINT appointments_cancellation_actor_check CHECK (
    cancellation_actor IS NULL OR cancellation_actor IN ('usuario', 'cliente', 'sistema')
  ),
  CONSTRAINT appointments_cancelled_by_check CHECK (
    (cancellation_actor IS NOT DISTINCT FROM 'usuario') = (cancelled_by_user_id IS NOT NULL)
  ),
  CONSTRAINT appointments_cancellation_reason_code_check CHECK (
    cancellation_reason_code IS NULL OR cancellation_reason_code IN (
      'pago_no_completado', 'reembolso', 'contracargo', 'cliente', 'negocio', 'otro'
    )
  ),
  CONSTRAINT appointments_active_cancellation_fields_check CHECK (
    status = 'cancelada' OR (
      cancelled_by_user_id IS NULL AND cancellation_reason_code IS NULL AND cancellation_reason IS NULL
    )
  ),
  CONSTRAINT appointments_cancellation_other_reason_check CHECK (
    cancellation_reason_code IS DISTINCT FROM 'otro' OR cancellation_reason IS NOT NULL
  ),
  CONSTRAINT appointments_no_overlap EXCLUDE USING gist (
    tenant_id WITH =,
    professional_id WITH =,
    tstzrange(starts_at, ends_at, '[)') WITH &&
  ) WHERE (status IN ('pendiente_pago', 'pendiente', 'confirmada'))
);
CREATE INDEX appointments_tenant_starts_idx ON appointments (tenant_id, starts_at);
CREATE INDEX appointments_tenant_prof_starts_idx ON appointments (tenant_id, professional_id, starts_at);
CREATE INDEX appointments_tenant_client_starts_idx ON appointments (tenant_id, client_id, starts_at);
CREATE INDEX appointments_hold_expires_idx
  ON appointments (hold_expires_at) WHERE status = 'pendiente_pago';

CREATE TABLE appointment_status_history (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  appointment_id uuid NOT NULL,
  from_status appointment_status,
  to_status appointment_status NOT NULL,
  actor actor_type NOT NULL,
  changed_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  reason_code text,
  reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT appointment_status_history_appointment_fk FOREIGN KEY (tenant_id, appointment_id)
    REFERENCES appointments (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT appointment_status_history_actor_check CHECK (
    (actor <> 'usuario' OR changed_by_user_id IS NOT NULL)
    AND (actor NOT IN ('cliente', 'sistema') OR changed_by_user_id IS NULL)
  )
);
CREATE INDEX appointment_status_history_appointment_idx
  ON appointment_status_history (tenant_id, appointment_id, created_at);

-- ---------------------------------------------------------------------------
-- 5.4 Transacciones y gastos
-- ---------------------------------------------------------------------------

CREATE TABLE transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  type transaction_type NOT NULL,
  appointment_id uuid,
  client_id uuid,
  professional_id uuid,
  payment_method payment_method NOT NULL,
  charged_at timestamptz NOT NULL,
  status transaction_status NOT NULL DEFAULT 'activa',
  list_amount_cents bigint NOT NULL,
  discount_cents bigint NOT NULL DEFAULT 0,
  charged_amount_cents bigint NOT NULL,
  tip_cents bigint NOT NULL DEFAULT 0,
  supplies_cost_cents bigint NOT NULL,
  commission_cents bigint NOT NULL,
  direct_cost_cents bigint GENERATED ALWAYS AS (supplies_cost_cents + commission_cents) STORED,
  created_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  cancelled_at timestamptz,
  cancelled_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  cancellation_actor actor_type,
  cancellation_reason_code text,
  cancellation_reason text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT transactions_tenant_id_id_key UNIQUE (tenant_id, id),
  CONSTRAINT transactions_appointment_fk FOREIGN KEY (tenant_id, appointment_id)
    REFERENCES appointments (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT transactions_client_fk FOREIGN KEY (tenant_id, client_id)
    REFERENCES clients (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT transactions_professional_fk FOREIGN KEY (tenant_id, professional_id)
    REFERENCES professionals (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT transactions_amounts_check CHECK (
    list_amount_cents >= 0 AND discount_cents >= 0 AND discount_cents <= list_amount_cents
    AND charged_amount_cents = list_amount_cents - discount_cents
    AND tip_cents >= 0 AND supplies_cost_cents >= 0 AND commission_cents >= 0
    AND direct_cost_cents = supplies_cost_cents + commission_cents
  ),
  CONSTRAINT transactions_type_appointment_check CHECK (
    (type = 'servicio') = (appointment_id IS NOT NULL)
  ),
  CONSTRAINT transactions_type_professional_check CHECK (
    type = 'venta_directa' OR professional_id IS NOT NULL
  ),
  CONSTRAINT transactions_client_check CHECK (
    client_id IS NOT NULL OR type = 'venta_directa'
  ),
  CONSTRAINT transactions_online_creator_check CHECK (
    (payment_method = 'pago_en_linea') = (created_by_user_id IS NULL)
  ),
  CONSTRAINT transactions_cancelled_check CHECK (
    (status = 'cancelada') = (
      cancelled_at IS NOT NULL AND cancellation_actor IS NOT NULL
      AND cancellation_reason_code IS NOT NULL
    )
  ),
  CONSTRAINT transactions_cancellation_actor_check CHECK (
    cancellation_actor IS NULL OR cancellation_actor IN ('usuario', 'sistema')
  ),
  CONSTRAINT transactions_cancellation_actor_user_check CHECK (
    cancellation_actor IS DISTINCT FROM 'usuario' OR cancelled_by_user_id IS NOT NULL
  ),
  CONSTRAINT transactions_cancellation_actor_system_check CHECK (
    cancellation_actor IS DISTINCT FROM 'sistema' OR cancelled_by_user_id IS NULL
  ),
  CONSTRAINT transactions_cancellation_other_check CHECK (
    cancellation_reason_code IS DISTINCT FROM 'otro' OR cancellation_reason IS NOT NULL
  ),
  CONSTRAINT transactions_cancellation_manual_reason_check CHECK (
    status <> 'cancelada' OR cancellation_actor <> 'usuario'
    OR length(btrim(coalesce(cancellation_reason, ''))) >= 5
  ),
  CONSTRAINT transactions_active_cancellation_fields_check CHECK (
    status = 'cancelada' OR (
      cancelled_at IS NULL AND cancelled_by_user_id IS NULL AND cancellation_actor IS NULL
      AND cancellation_reason_code IS NULL AND cancellation_reason IS NULL
    )
  )
);
CREATE UNIQUE INDEX transactions_one_active_per_appointment
  ON transactions (tenant_id, appointment_id)
  WHERE status = 'activa' AND appointment_id IS NOT NULL;
CREATE INDEX transactions_tenant_charged_active_idx
  ON transactions (tenant_id, charged_at) WHERE status = 'activa';
CREATE INDEX transactions_tenant_client_charged_idx
  ON transactions (tenant_id, client_id, charged_at);
CREATE INDEX transactions_tenant_prof_charged_idx
  ON transactions (tenant_id, professional_id, charged_at);
CREATE INDEX transactions_tenant_method_charged_idx
  ON transactions (tenant_id, payment_method, charged_at);

CREATE TABLE transaction_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  transaction_id uuid NOT NULL,
  line_no smallint NOT NULL,
  line_type line_type NOT NULL,
  service_id uuid,
  concept_name text NOT NULL,
  quantity smallint NOT NULL,
  unit_list_price_cents bigint NOT NULL,
  discount_cents bigint NOT NULL DEFAULT 0,
  charged_amount_cents bigint GENERATED ALWAYS AS (
    (quantity::bigint * unit_list_price_cents) - discount_cents
  ) STORED,
  supplies_cost_cents bigint NOT NULL DEFAULT 0,
  professional_id uuid,
  commission_pct_bp integer,
  commission_cents bigint NOT NULL DEFAULT 0,
  direct_cost_cents bigint GENERATED ALWAYS AS (supplies_cost_cents + commission_cents) STORED,
  CONSTRAINT transaction_lines_transaction_fk FOREIGN KEY (tenant_id, transaction_id)
    REFERENCES transactions (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT transaction_lines_service_fk FOREIGN KEY (tenant_id, service_id)
    REFERENCES services (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT transaction_lines_professional_fk FOREIGN KEY (tenant_id, professional_id)
    REFERENCES professionals (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT transaction_lines_line_no_key UNIQUE (tenant_id, transaction_id, line_no),
  CONSTRAINT transaction_lines_amounts_check CHECK (
    quantity > 0 AND unit_list_price_cents >= 0 AND discount_cents >= 0
    AND discount_cents <= quantity::bigint * unit_list_price_cents
    AND charged_amount_cents = quantity::bigint * unit_list_price_cents - discount_cents
    AND supplies_cost_cents >= 0 AND commission_cents >= 0
    AND direct_cost_cents = supplies_cost_cents + commission_cents
  ),
  CONSTRAINT transaction_lines_service_check CHECK (
    (line_type = 'servicio') = (service_id IS NOT NULL)
  ),
  CONSTRAINT transaction_lines_service_professional_check CHECK (
    line_type = 'concepto' OR professional_id IS NOT NULL
  ),
  CONSTRAINT transaction_lines_service_quantity_check CHECK (
    line_type = 'concepto' OR quantity = 1
  ),
  CONSTRAINT transaction_lines_concept_name_check CHECK (length(btrim(concept_name)) > 0),
  CONSTRAINT transaction_lines_commission_pct_check CHECK (
    commission_pct_bp IS NULL OR (
      commission_pct_bp BETWEEN 0 AND 10000 AND commission_pct_bp % 10 = 0
    )
  ),
  CONSTRAINT transaction_lines_commission_pair_check CHECK (
    (professional_id IS NULL) = (commission_pct_bp IS NULL)
  )
);
CREATE INDEX transaction_lines_tenant_service_idx ON transaction_lines (tenant_id, service_id);
CREATE INDEX transaction_lines_tenant_prof_idx ON transaction_lines (tenant_id, professional_id);

CREATE TABLE expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  category expense_category NOT NULL,
  expense_date date NOT NULL,
  amount_cents bigint NOT NULL,
  description text,
  status expense_status NOT NULL DEFAULT 'activo',
  created_by_user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  cancelled_at timestamptz,
  cancelled_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  cancellation_reason text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT expenses_amount_check CHECK (amount_cents > 0),
  CONSTRAINT expenses_description_length_check CHECK (
    description IS NULL OR char_length(description) <= 500
  ),
  CONSTRAINT expenses_cancelled_check CHECK (
    (status = 'cancelado') = (
      cancelled_at IS NOT NULL AND cancelled_by_user_id IS NOT NULL
      AND cancellation_reason IS NOT NULL
    )
  ),
  CONSTRAINT expenses_cancellation_reason_check CHECK (
    status <> 'cancelado' OR length(btrim(cancellation_reason)) >= 5
  )
);
CREATE INDEX expenses_tenant_date_idx ON expenses (tenant_id, expense_date);
CREATE INDEX expenses_tenant_status_date_idx ON expenses (tenant_id, status, expense_date);

-- ---------------------------------------------------------------------------
-- 5.5 Pagos en línea
-- ---------------------------------------------------------------------------

CREATE TABLE payment_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  provider payment_provider NOT NULL,
  provider_user_id text NOT NULL,
  provider_nickname text,
  status payment_account_status NOT NULL DEFAULT 'conectada',
  connected_at timestamptz NOT NULL DEFAULT now(),
  connected_by_user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  disconnected_at timestamptz,
  disconnected_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_accounts_tenant_id_id_key UNIQUE (tenant_id, id),
  CONSTRAINT payment_accounts_provider_user_not_blank CHECK (length(btrim(provider_user_id)) > 0),
  CONSTRAINT payment_accounts_disconnected_check CHECK (
    (status = 'conectada') = (disconnected_at IS NULL AND disconnected_by_user_id IS NULL)
  ),
  CONSTRAINT payment_accounts_disconnected_after_connected_check CHECK (
    disconnected_at IS NULL OR disconnected_at >= connected_at
  )
);
CREATE UNIQUE INDEX payment_accounts_one_connected_per_tenant_provider
  ON payment_accounts (tenant_id, provider) WHERE status = 'conectada';
CREATE UNIQUE INDEX payment_accounts_one_connected_per_provider_user
  ON payment_accounts (provider, provider_user_id) WHERE status = 'conectada';

CREATE TABLE payment_account_secrets (
  payment_account_id uuid PRIMARY KEY
    REFERENCES payment_accounts(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  access_token_enc bytea NOT NULL,
  refresh_token_enc bytea,
  key_version smallint NOT NULL,
  token_expires_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_account_secrets_access_token_check CHECK (octet_length(access_token_enc) > 0),
  CONSTRAINT payment_account_secrets_refresh_token_check CHECK (
    refresh_token_enc IS NULL OR octet_length(refresh_token_enc) > 0
  ),
  CONSTRAINT payment_account_secrets_key_version_check CHECK (key_version > 0)
);

CREATE TABLE oauth_states (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  state_hash char(64) NOT NULL,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT oauth_states_state_hash_key UNIQUE (state_hash),
  CONSTRAINT oauth_states_state_hash_format CHECK (state_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT oauth_states_expires_check CHECK (expires_at > created_at)
);
CREATE INDEX oauth_states_tenant_expires_idx ON oauth_states (tenant_id, expires_at);

CREATE TABLE checkout_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  appointment_id uuid NOT NULL,
  provider payment_provider NOT NULL,
  provider_preference_id text NOT NULL,
  amount_cents bigint NOT NULL,
  status checkout_status NOT NULL DEFAULT 'creada',
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  CONSTRAINT checkout_sessions_tenant_id_id_key UNIQUE (tenant_id, id),
  CONSTRAINT checkout_sessions_preference_key UNIQUE (provider_preference_id),
  CONSTRAINT checkout_sessions_appointment_fk FOREIGN KEY (tenant_id, appointment_id)
    REFERENCES appointments (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT checkout_sessions_preference_not_blank CHECK (
    length(btrim(provider_preference_id)) > 0
  ),
  CONSTRAINT checkout_sessions_amount_check CHECK (amount_cents > 0),
  CONSTRAINT checkout_sessions_expires_check CHECK (expires_at > created_at)
);
CREATE UNIQUE INDEX checkout_sessions_one_creada_per_appointment
  ON checkout_sessions (tenant_id, appointment_id) WHERE status = 'creada';
CREATE INDEX checkout_sessions_tenant_appointment_idx
  ON checkout_sessions (tenant_id, appointment_id);

CREATE TABLE payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  appointment_id uuid NOT NULL,
  payment_account_id uuid NOT NULL,
  checkout_session_id uuid NOT NULL,
  provider payment_provider NOT NULL,
  provider_payment_id text NOT NULL,
  status payment_status NOT NULL DEFAULT 'pendiente',
  amount_cents bigint NOT NULL,
  currency char(3) NOT NULL DEFAULT 'MXN',
  processing_fee_cents bigint,
  card_brand text,
  card_last4 char(4),
  approved_at timestamptz,
  rejected_at timestamptz,
  refunded_at timestamptz,
  chargeback_at timestamptz,
  transaction_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payments_tenant_id_id_key UNIQUE (tenant_id, id),
  CONSTRAINT payments_provider_payment_key UNIQUE (provider, provider_payment_id),
  CONSTRAINT payments_appointment_fk FOREIGN KEY (tenant_id, appointment_id)
    REFERENCES appointments (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT payments_account_fk FOREIGN KEY (tenant_id, payment_account_id)
    REFERENCES payment_accounts (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT payments_checkout_session_fk FOREIGN KEY (tenant_id, checkout_session_id)
    REFERENCES checkout_sessions (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT payments_transaction_fk FOREIGN KEY (tenant_id, transaction_id)
    REFERENCES transactions (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT payments_provider_payment_not_blank CHECK (
    length(btrim(provider_payment_id)) > 0
  ),
  CONSTRAINT payments_amount_check CHECK (amount_cents > 0 AND currency = 'MXN'),
  CONSTRAINT payments_processing_fee_check CHECK (
    processing_fee_cents IS NULL OR processing_fee_cents >= 0
  ),
  CONSTRAINT payments_card_pair_check CHECK (
    (card_brand IS NULL) = (card_last4 IS NULL)
  ),
  CONSTRAINT payments_card_last4_check CHECK (
    card_last4 IS NULL OR card_last4 ~ '^[0-9]{4}$'
  ),
  CONSTRAINT payments_rejected_check CHECK ((status = 'rechazado') = (rejected_at IS NOT NULL)),
  CONSTRAINT payments_refunded_check CHECK ((status = 'reembolsado') = (refunded_at IS NOT NULL)),
  CONSTRAINT payments_chargeback_check CHECK ((status = 'contracargo') = (chargeback_at IS NOT NULL)),
  CONSTRAINT payments_approved_at_check CHECK (
    (approved_at IS NOT NULL) = (
      status IN ('aprobado', 'reembolso_pendiente', 'reembolsado', 'contracargo')
    )
  ),
  CONSTRAINT payments_processing_fee_status_check CHECK (
    (processing_fee_cents IS NOT NULL) = (
      status IN ('aprobado', 'reembolso_pendiente', 'reembolsado', 'contracargo')
    )
  ),
  CONSTRAINT payments_approved_transaction_check CHECK (
    status <> 'aprobado' OR transaction_id IS NOT NULL
  ),
  CONSTRAINT payments_transaction_status_check CHECK (
    status IN ('aprobado', 'reembolso_pendiente', 'reembolsado', 'contracargo')
    OR transaction_id IS NULL
  )
);
CREATE UNIQUE INDEX payments_one_per_transaction
  ON payments (tenant_id, transaction_id) WHERE transaction_id IS NOT NULL;
-- Un pago vivo por cita: los pagos en reembolso_pendiente SIN transacción
-- (aprobación tardía sin horario o cobro duplicado) no bloquean el índice,
-- porque pueden coexistir con el pago original de la cita.
CREATE UNIQUE INDEX payments_one_live_per_appointment
  ON payments (tenant_id, appointment_id)
  WHERE status = 'aprobado'
     OR (status = 'reembolso_pendiente' AND transaction_id IS NOT NULL);
CREATE INDEX payments_tenant_appointment_idx ON payments (tenant_id, appointment_id);
CREATE INDEX payments_tenant_status_approved_idx ON payments (tenant_id, status, approved_at);
CREATE INDEX payments_tenant_approved_idx ON payments (tenant_id, approved_at);
CREATE INDEX payments_tenant_live_approved_idx
  ON payments (tenant_id, approved_at)
  WHERE status IN ('aprobado', 'reembolso_pendiente');
CREATE INDEX payments_tenant_checkout_idx ON payments (tenant_id, checkout_session_id);

CREATE TABLE payment_refunds (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  payment_id uuid NOT NULL,
  amount_cents bigint NOT NULL,
  reason refund_reason NOT NULL,
  status refund_status NOT NULL DEFAULT 'pendiente',
  attempts smallint NOT NULL DEFAULT 0,
  next_retry_at timestamptz,
  last_error text,
  provider_refund_id text,
  requested_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_refunds_payment_key UNIQUE (tenant_id, payment_id),
  CONSTRAINT payment_refunds_payment_fk FOREIGN KEY (tenant_id, payment_id)
    REFERENCES payments (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT payment_refunds_amount_attempts_check CHECK (amount_cents > 0 AND attempts >= 0),
  CONSTRAINT payment_refunds_completed_check CHECK (
    (status = 'completado') = (completed_at IS NOT NULL)
  ),
  CONSTRAINT payment_refunds_completed_after_created_check CHECK (
    completed_at IS NULL OR completed_at >= created_at
  ),
  CONSTRAINT payment_refunds_provider_id_check CHECK (
    status IN ('pendiente', 'fallido') OR provider_refund_id IS NOT NULL
  )
);
CREATE UNIQUE INDEX payment_refunds_provider_refund_key
  ON payment_refunds (provider_refund_id) WHERE provider_refund_id IS NOT NULL;
CREATE INDEX payment_refunds_retry_idx
  ON payment_refunds (next_retry_at)
  WHERE status IN ('pendiente', 'procesando', 'fallido');
CREATE INDEX payment_refunds_tenant_status_idx ON payment_refunds (tenant_id, status);

CREATE TABLE webhook_events (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  provider payment_provider NOT NULL,
  provider_event_id text NOT NULL,
  event_type text NOT NULL,
  tenant_id uuid REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  signature_valid boolean NOT NULL,
  status webhook_status NOT NULL DEFAULT 'recibido',
  attempts smallint NOT NULL DEFAULT 0,
  last_error text,
  received_at timestamptz NOT NULL DEFAULT now(),
  processed_at timestamptz,
  next_retry_at timestamptz,
  CONSTRAINT webhook_events_provider_event_key UNIQUE (provider, provider_event_id),
  CONSTRAINT webhook_events_attempts_check CHECK (attempts >= 0),
  CONSTRAINT webhook_events_invalid_signature_payload_check CHECK (
    signature_valid OR payload = '{}'::jsonb
  ),
  CONSTRAINT webhook_events_processed_check CHECK (
    (status IN ('procesado', 'ignorado')) = (processed_at IS NOT NULL)
  ),
  CONSTRAINT webhook_events_ids_not_blank CHECK (
    length(btrim(provider_event_id)) > 0 AND length(btrim(event_type)) > 0
  )
);
CREATE INDEX webhook_events_tenant_received_idx ON webhook_events (tenant_id, received_at);
CREATE INDEX webhook_events_retry_idx
  ON webhook_events (status, next_retry_at) WHERE status IN ('recibido', 'error');
CREATE INDEX webhook_events_provider_type_idx ON webhook_events (provider, event_type);

-- ---------------------------------------------------------------------------
-- 5.6 Operación
-- ---------------------------------------------------------------------------

CREATE TABLE email_outbox (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  appointment_id uuid,
  recipient_email citext NOT NULL,
  template notification_template NOT NULL,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  idempotency_key text NOT NULL,
  status email_status NOT NULL DEFAULT 'pendiente',
  attempts smallint NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  last_error text,
  provider_message_id text,
  created_at timestamptz NOT NULL DEFAULT now(),
  sent_at timestamptz,
  CONSTRAINT email_outbox_idempotency_key_key UNIQUE (idempotency_key),
  CONSTRAINT email_outbox_appointment_fk FOREIGN KEY (tenant_id, appointment_id)
    REFERENCES appointments (tenant_id, id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  CONSTRAINT email_outbox_recipient_not_blank CHECK (length(btrim(recipient_email::text)) > 0),
  CONSTRAINT email_outbox_idempotency_not_blank CHECK (length(btrim(idempotency_key)) > 0),
  CONSTRAINT email_outbox_payload_object_check CHECK (jsonb_typeof(payload) = 'object'),
  CONSTRAINT email_outbox_attempts_check CHECK (attempts >= 0),
  CONSTRAINT email_outbox_sent_check CHECK ((status = 'enviado') = (sent_at IS NOT NULL)),
  CONSTRAINT email_outbox_provider_message_check CHECK (
    status <> 'enviado' OR provider_message_id IS NOT NULL
  ),
  CONSTRAINT email_outbox_platform_appointment_check CHECK (
    tenant_id IS NOT NULL OR appointment_id IS NULL
  )
);
CREATE INDEX email_outbox_pending_idx
  ON email_outbox (status, next_attempt_at) WHERE status IN ('pendiente', 'fallido');
CREATE INDEX email_outbox_tenant_created_idx ON email_outbox (tenant_id, created_at);
CREATE INDEX email_outbox_appointment_idx ON email_outbox (appointment_id);

CREATE TABLE audit_logs (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  tenant_id uuid REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  actor_type actor_type NOT NULL,
  actor_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  action text NOT NULL,
  entity_type text NOT NULL,
  entity_id uuid,
  old_values jsonb,
  new_values jsonb,
  reason text,
  ip inet,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT audit_logs_action_not_blank CHECK (length(btrim(action)) > 0),
  CONSTRAINT audit_logs_entity_not_blank CHECK (length(btrim(entity_type)) > 0),
  CONSTRAINT audit_logs_actor_user_check CHECK (
    (actor_type IN ('cliente', 'sistema')) = (actor_user_id IS NULL)
  ),
  CONSTRAINT audit_logs_json_objects_check CHECK (
    (old_values IS NULL OR jsonb_typeof(old_values) = 'object')
    AND (new_values IS NULL OR jsonb_typeof(new_values) = 'object')
  )
);
CREATE INDEX audit_logs_tenant_created_idx ON audit_logs (tenant_id, created_at DESC);
CREATE INDEX audit_logs_tenant_entity_idx ON audit_logs (tenant_id, entity_type, entity_id);
CREATE INDEX audit_logs_tenant_action_idx ON audit_logs (tenant_id, action);
CREATE INDEX audit_logs_tenant_actor_idx ON audit_logs (tenant_id, actor_user_id);

-- ---------------------------------------------------------------------------
-- 5.7 Cumplimiento legal y datos personales (plataforma)
-- ---------------------------------------------------------------------------

CREATE TABLE platform_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  doc_type platform_document_type NOT NULL,
  version text NOT NULL,
  title text NOT NULL,
  body_md text NOT NULL,
  is_current boolean NOT NULL DEFAULT false,
  published_at timestamptz NOT NULL DEFAULT now(),
  created_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT platform_documents_type_version_key UNIQUE (doc_type, version),
  CONSTRAINT platform_documents_content_check CHECK (
    length(btrim(version)) > 0 AND length(btrim(title)) > 0
    AND length(btrim(body_md)) > 0
  )
);
CREATE UNIQUE INDEX platform_documents_one_current
  ON platform_documents (doc_type) WHERE is_current;

CREATE TABLE security_incidents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  incident_code text NOT NULL,
  severity incident_severity NOT NULL,
  status incident_status NOT NULL DEFAULT 'abierto',
  detected_at timestamptz NOT NULL,
  occurred_at timestamptz,
  summary text NOT NULL,
  containment_measures text,
  users_notified_at timestamptz,
  closed_at timestamptz,
  postmortem text,
  created_by_user_id uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT security_incidents_code_key UNIQUE (incident_code),
  CONSTRAINT security_incidents_code_format CHECK (incident_code ~ '^INC-[0-9]{4}-[0-9]{4}$'),
  CONSTRAINT security_incidents_summary_not_blank CHECK (length(btrim(summary)) > 0),
  CONSTRAINT security_incidents_occurred_check CHECK (
    occurred_at IS NULL OR occurred_at <= detected_at
  ),
  CONSTRAINT security_incidents_closed_check CHECK (
    (status = 'cerrado') = (closed_at IS NOT NULL)
  ),
  CONSTRAINT security_incidents_postmortem_check CHECK (
    status <> 'cerrado' OR length(btrim(coalesce(postmortem, ''))) > 0
  ),
  CONSTRAINT security_incidents_closed_after_detected_check CHECK (
    closed_at IS NULL OR closed_at >= detected_at
  )
);

CREATE TABLE security_incident_tenants (
  incident_id uuid NOT NULL REFERENCES security_incidents(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  affected_data_summary text NOT NULL,
  owner_notified_at timestamptz,
  notified_by_user_id uuid REFERENCES users(id) ON DELETE RESTRICT ON UPDATE NO ACTION,
  notification_channel text,
  client_notification_confirmed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (incident_id, tenant_id),
  CONSTRAINT security_incident_tenants_summary_not_blank CHECK (
    length(btrim(affected_data_summary)) > 0
  ),
  CONSTRAINT security_incident_tenants_notified_pair_check CHECK (
    (owner_notified_at IS NULL) = (notification_channel IS NULL)
  ),
  CONSTRAINT security_incident_tenants_notified_by_check CHECK (
    notified_by_user_id IS NULL OR owner_notified_at IS NOT NULL
  ),
  CONSTRAINT security_incident_tenants_client_confirmation_check CHECK (
    client_notification_confirmed_at IS NULL OR (
      owner_notified_at IS NOT NULL
      AND client_notification_confirmed_at >= owner_notified_at
    )
  ),
  CONSTRAINT security_incident_tenants_channel_check CHECK (
    notification_channel IS NULL OR notification_channel IN (
      'correo', 'panel', 'telefono', 'presencial', 'otro'
    )
  )
);
CREATE INDEX security_incident_tenants_tenant_created_idx
  ON security_incident_tenants (tenant_id, created_at DESC);

COMMIT;
