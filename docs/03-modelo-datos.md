# 03 · Modelo de datos — MVP

| Campo | Valor |
|---|---|
| Producto | SaaS multi-inquilino de agenda y analítica para negocios locales (nombre por definir) |
| Documento | Modelo de datos lógico y físico (Postgres 15+) |
| Versión | 0.2 — borrador para revisión (incluye modelo de cumplimiento legal mexicano) |
| Fecha | 2026-12-18 |
| Rama | `Documentation` |
| Depende de | `docs/01-requisitos-funcionales.md` v0.4 · `docs/02-requisitos-no-funcionales.md` v0.2 · `docs/04-marco-legal.md` v0.1 |
| Estado | Borrador; las decisiones de modelo abiertas están en la sección 12 |

---

## 1. Propósito y convenciones

Este documento traduce los requisitos funcionales (`01`) y no funcionales (`02`) a un **modelo relacional en PostgreSQL**. Es la fuente de verdad para las migraciones SQL y para los diagramas entidad-relación. No contiene código de aplicación.

Convenciones obligatorias del modelo:

| Tema | Convención |
|---|---|
| Motor | PostgreSQL 15 o superior; extensiones `btree_gist` (llaves uuid en GiST para restricciones de exclusión) y `citext` (correos y slugs sin distinguir mayúsculas). |
| Claves primarias | `uuid` generado con `gen_random_uuid()`. Las tablas de alto volumen e historial usan `bigint GENERATED ALWAYS AS IDENTITY`. |
| Aislamiento | Toda tabla con datos de negocio tiene `tenant_id uuid NOT NULL` con llave foránea a `tenants(id)`. Las tablas hijas usan **llaves foráneas compuestas** `(tenant_id, x_id)` contra `UNIQUE (tenant_id, id)` de la tabla padre: la base de datos impide mezclar negocios aunque la aplicación falle. |
| RLS | Row Level Security activa y forzada en todas las tablas de negocio (sección 9). El rol de aplicación no es dueño de las tablas ni tiene `BYPASSRLS`. |
| Tiempo | `timestamptz` en UTC para instantes; `date` para fechas locales del negocio (gastos, cierres); `time` para horarios semanales en hora local del negocio. La conversión usa `tenants.timezone`. |
| Dinero | `bigint` en centavos MXN (prohibido `float`/`double`). Los porcentajes de comisión se guardan en puntos base (`integer`), 1 % = 100 pb; con un decimal máximo por comisión, el valor debe ser múltiplo de 10 pb. |
| Nombres | Tablas y columnas en inglés snake_case singular/plural consistente; valores de enums y códigos en español sin acentos (`pendiente_pago`, `dueno`, `reembolso_pendiente`). La interfaz traduce los valores. |
| Borrado | Nada con historial se elimina físicamente (`ON DELETE RESTRICT` en todas las llaves foráneas). Se desactiva (`is_active`) o se cancela (`status = 'cancelada'`, con motivo). Solo se permite `DELETE` en registros sin historial (un servicio sin citas ni transacciones, un bloqueo mal capturado, una invitación revocada) y en datos personales anonimizados según la sección de retención. |
| Retención y bloqueo | Los datos personales se conservan mientras la cuenta está activa y, tras la baja del negocio, hasta 12 meses para consulta/exportación; después se anonimizan o suprimen (RNF-PRIV-04). Los registros financieros de la operación (transacciones, líneas, pagos, reembolsos, gastos y folios), sin datos personales de clientes, se conservan en una **bóveda restringida** por el plazo legal que confirme el contador (5 años CFF y/o 10 años Código de Comercio; MD-07). La anonimización de `clients` no elimina montos, fechas ni estados. Los datos de deudores por incumplimiento contractual se eliminan a los 72 meses de la fecha del incumplimiento (art. 10 LFPDPPP). |
| Enums | `CREATE TYPE ... AS ENUM` para estados y categorías estables; los códigos que pueden crecer con el negocio (motivos de cancelación) son `text` con catálogo en aplicación. |
| Auditoría | Columnas `created_at`/`updated_at` (`timestamptz NOT NULL DEFAULT now()`, `updated_at` por trigger). Las acciones sensibles se registran en `audit_logs` (append-only). |
| Zona horaria | La base nunca usa `now()::date` para decidir el día del negocio: el periodo se calcula con `AT TIME ZONE tenants.timezone` (sección 8). |

---

## 2. Vista general del dominio

El modelo se organiza en siete módulos. Hay **33 tablas**: las de negocio y soporte operativo se aíslan con `tenant_id` y RLS; las de plataforma (`users`, `sessions`, `password_reset_tokens`, `webhook_events`, `platform_documents`, `security_incidents`) se protegen con políticas propias (sección 9).

| Módulo | Tablas | Notas |
|---|---|---|
| Plataforma e identidad | `tenants`, `users`, `memberships`, `invitations`, `sessions`, `password_reset_tokens`, `privacy_notice_versions`, `terms_versions` | `tenants` es la raíz de aislamiento y guarda la identidad legal publicable (razón social, RFC, domicilio). `users` y sus credenciales viven fuera del alcance de un negocio. Avisos y términos se versionan por negocio. |
| Catálogo y equipo | `services`, `professionals`, `professional_services`, `professional_schedules`, `tenant_closures`, `professional_blocks` | Precios en centavos; comisiones en pb; horario semanal en hora local. |
| Clientes y agenda | `clients`, `appointments`, `appointment_status_history` | `appointments` concentra el hold de pago (`hold_expires_at`), las aceptaciones legales (aviso, términos, condiciones de pago y consentimiento financiero) y la restricción de exclusión que impide traslapes. |
| Transacciones y gastos | `transactions`, `transaction_lines`, `expenses` | Snapshots inmutables; una sola transacción activa por cita. |
| Pagos en línea | `payment_accounts`, `payment_account_secrets`, `oauth_states`, `checkout_sessions`, `payments`, `payment_refunds`, `webhook_events` | Credenciales cifradas separadas de los metadatos; pagos y reembolsos idempotentes por identificador del proveedor. |
| Cumplimiento legal y datos personales | `arco_requests`, `platform_documents`, `security_incidents`, `security_incident_tenants` | Solicitudes ARCO y de revocación con plazos legales; documentos versionados de la plataforma (aviso de privacidad, política de cookies, términos y lista de subprocesadores); registro de vulneraciones y notificación a los negocios afectados. |
| Operación | `email_outbox`, `audit_logs` | Cola de correo con idempotencia por cita y tipo; auditoría inmutable. |

**Flujo de datos esencial**

1. El cliente reserva en `/b/{slug}`: se resuelve el negocio por slug, se crea/reutiliza el cliente por teléfono normalizado y se inserta la cita. Si el pago en línea está activo, nace en `pendiente_pago` con `hold_expires_at`; si no, en `pendiente` o `confirmada`.
2. Si hay pago en línea, el servidor crea una preferencia en Mercado Pago (`checkout_sessions`) y redirige al checkout hospedado. El webhook crea/actualiza el `payment` y, al aprobarse, en una sola transacción de base de datos: pago `aprobado`, cita `confirmada`, `transactions` + `transaction_lines` con método `pago_en_linea` y fecha de cobro = fecha de aprobación.
3. En el salón, una cita sin pago en línea se cierra con “Cobrar y completar” (crea transacción y pasa a `completada` en una transacción). Una cita pagada en línea se cierra con “Completar cita” (solo cambia estado y, opcionalmente, registra propina).
4. La analítica se calcula siempre sobre `transactions` activas, `transaction_lines` y `expenses`; las comisiones de procesamiento salen de `payments` vigentes (sección 8).
5. Cumplimiento legal: al reservar se registran por separado la aceptación del aviso de privacidad (simplificado visible + versión del integral) y la de los términos y condiciones; antes del checkout se registran la aceptación de las condiciones de pago y el consentimiento expreso para datos financieros. El dueño no puede publicar ni activar el pago en línea sin identidad legal (razón social, RFC y domicilio físico), aviso vigente y términos vigentes. Las solicitudes ARCO y de revocación se registran en `arco_requests` con plazos legales y los incidentes de seguridad en `security_incidents`/`security_incident_tenants`.

---

## 3. Diagramas entidad-relación

Los diagramas se dividen en tres vistas para mantenerlos legibles; las relaciones entre vistas se indican con texto. Los atributos muestran las columnas clave; el catálogo completo está en la sección 5.

### 3.1 Negocio, agenda, transacciones y gastos

```mermaid
erDiagram
    tenants ||--o{ memberships : "tiene"
    tenants ||--o{ invitations : "emite"
    tenants ||--o{ privacy_notice_versions : "publica"
    tenants ||--o{ terms_versions : "publica"
    tenants ||--o{ arco_requests : "atiende"
    clients |o--o{ arco_requests : "solicita"
    users ||--o{ arco_requests : "gestiona"
    tenants ||--o{ services : "ofrece"
    tenants ||--o{ professionals : "emplea"
    tenants ||--o{ tenant_closures : "cierra"
    tenants ||--o{ clients : "registra"
    tenants ||--o{ appointments : "agenda"
    tenants ||--o{ transactions : "cobra"
    tenants ||--o{ expenses : "gasta"
    users ||--o{ memberships : "pertenece"
    users ||--o{ invitations : "invita"
    professionals |o--o| memberships : "vincula"
    professionals ||--o{ professional_services : "presta"
    services ||--o{ professional_services : "es_prestado"
    professionals ||--o{ professional_schedules : "horario_semanal"
    professionals ||--o{ professional_blocks : "ausencias"
    clients ||--o{ appointments : "reserva"
    professionals ||--o{ appointments : "atiende"
    services ||--o{ appointments : "servicio_agendado"
    appointments ||--o{ appointment_status_history : "historial"
    appointments ||--o| transactions : "cobro_de_servicio"
    transactions ||--|{ transaction_lines : "lineas"
    services ||--o{ transaction_lines : "servicio_snapshot"
    professionals ||--o{ transaction_lines : "comision_snapshot"
    users ||--o{ appointments : "crea"
    users ||--o{ transactions : "cobra"
    users ||--o{ expenses : "registra"

    tenants {
        uuid id PK
        citext slug UK
        text name
        text legal_name "razon social, obligatoria para publicar"
        varchar rfc "12-13, obligatorio para publicar y pago en linea"
        text address_text "domicilio fisico en Mexico"
        text timezone "America/Mexico_City"
        char3 currency "MXN"
        smallint cancellation_window_hours
        smallint min_advance_minutes
        smallint booking_horizon_days
        boolean manual_approval
        boolean online_payment_enabled
        smallint payment_hold_minutes "10 a 30, default 15"
        boolean is_published
        boolean is_active
        timestamptz terminated_at "inicio de retencion de baja"
    }
    users {
        uuid id PK
        citext email UK
        text password_hash
        text full_name
        boolean is_platform_operator
        boolean is_active
        text platform_privacy_notice_version
        timestamptz platform_privacy_consent_at
        text platform_terms_version
        timestamptz platform_terms_accepted_at
    }
    memberships {
        uuid id PK
        uuid tenant_id FK
        uuid user_id FK
        user_role role "dueno, recepcion, profesional"
        uuid professional_id FK "opcional, solo profesional"
        boolean is_active
    }
    invitations {
        uuid id PK
        uuid tenant_id FK
        citext email
        user_role role
        uuid professional_id FK
        char64 token_hash UK
        timestamptz expires_at "72 h"
        timestamptz accepted_at
        timestamptz revoked_at
    }
    privacy_notice_versions {
        uuid id PK
        uuid tenant_id FK
        text version
        text summary_md "aviso simplificado I-IV y enlace al integral"
        text body_md "aviso integral I-VI"
        boolean is_current
        timestamptz published_at
        uuid created_by_user_id FK
    }
    terms_versions {
        uuid id PK
        uuid tenant_id FK
        text version
        text body_md
        boolean is_current
        timestamptz published_at
        uuid created_by_user_id FK
    }
    arco_requests {
        uuid id PK
        uuid tenant_id FK
        uuid client_id FK "nullable"
        arco_request_type request_type
        arco_channel channel
        arco_request_status status
        timestamptz received_at
        timestamptz identity_verified_at
        timestamptz response_due_at "20 dias habiles"
        timestamptz extended_due_at "prorroga unica"
        timestamptz effective_due_at "15 dias habiles tras resolver"
        timestamptz resolved_at
        text resolution_type
        text resolution_summary
        uuid handled_by_user_id FK
        timestamptz created_at
    }
    services {
        uuid id PK
        uuid tenant_id FK
        text name
        text description
        smallint duration_minutes "5 a 480, multiplo de 5"
        bigint price_cents
        bigint supplies_cost_cents
        char7 color
        boolean is_active
    }
    professionals {
        uuid id PK
        uuid tenant_id FK
        text display_name
        char7 color
        integer commission_pct_bp "0 a 10000, multiplo de 10"
        boolean is_active
    }
    professional_services {
        uuid tenant_id PK
        uuid professional_id PK
        uuid service_id PK
        integer commission_pct_bp "opcional, override"
    }
    professional_schedules {
        uuid id PK
        uuid tenant_id FK
        uuid professional_id FK
        smallint weekday "1 lunes a 7 domingo"
        time start_time
        time end_time
        smallint start_min "generada"
        smallint end_min "generada"
    }
    tenant_closures {
        uuid id PK
        uuid tenant_id FK
        date start_date
        date end_date
        text reason
    }
    professional_blocks {
        uuid id PK
        uuid tenant_id FK
        uuid professional_id FK
        timestamptz starts_at
        timestamptz ends_at
        text reason
    }
    clients {
        uuid id PK
        uuid tenant_id FK
        text name
        text phone_raw
        char10 phone_normalized "unico por negocio si no anonimizado"
        citext email
        boolean is_anonymized
        timestamptz anonymized_at
    }
    appointments {
        uuid id PK
        uuid tenant_id FK
        uuid client_id FK
        uuid professional_id FK
        uuid service_id FK
        appointment_status status "pendiente_pago, pendiente, confirmada, completada, cancelada, no_show"
        appointment_origin origin "en_linea, manual"
        timestamptz starts_at
        timestamptz ends_at
        timestamptz hold_expires_at "solo pendiente_pago"
        text service_name "snapshot"
        smallint duration_minutes "snapshot"
        bigint list_price_cents "snapshot"
        bigint supplies_cost_cents "snapshot"
        char64 manage_token_hash UK
        text privacy_notice_version
        timestamptz consent_at
        inet consent_ip
        text terms_version
        timestamptz terms_accepted_at
        inet terms_ip
        text payment_policy_version
        timestamptz payment_terms_accepted_at
        inet payment_terms_ip
        timestamptz financial_consent_at
        inet financial_consent_ip
        timestamptz confirmed_at
        timestamptz completed_at
        timestamptz cancelled_at
        timestamptz no_show_at
        uuid cancelled_by_user_id FK
        actor_type cancellation_actor
        text cancellation_reason_code
        text cancellation_reason
    }
    appointment_status_history {
        bigint id PK
        uuid tenant_id FK
        uuid appointment_id FK
        appointment_status from_status
        appointment_status to_status
        actor_type actor
        uuid changed_by_user_id FK
        text reason_code
        text reason
        timestamptz created_at
    }
    transactions {
        uuid id PK
        uuid tenant_id FK
        transaction_type type "servicio, venta_directa"
        uuid appointment_id FK "unica activa por cita"
        uuid client_id FK
        uuid professional_id FK
        payment_method payment_method "efectivo, tarjeta, transferencia, otro, pago_en_linea"
        timestamptz charged_at "fecha de cobro"
        transaction_status status "activa, cancelada"
        bigint list_amount_cents
        bigint discount_cents
        bigint charged_amount_cents "lista menos descuento"
        bigint tip_cents "fuera de ingresos y margenes"
        bigint supplies_cost_cents "snapshot"
        bigint commission_cents "snapshot"
        bigint direct_cost_cents "generada: insumos mas comision"
        uuid created_by_user_id FK "null si sistema"
        timestamptz cancelled_at
        uuid cancelled_by_user_id FK
        actor_type cancellation_actor
        text cancellation_reason_code
        text cancellation_reason
    }
    transaction_lines {
        uuid id PK
        uuid tenant_id FK
        uuid transaction_id FK
        smallint line_no
        line_type line_type "servicio, concepto"
        uuid service_id FK "snapshot"
        text concept_name "snapshot"
        smallint quantity
        bigint unit_list_price_cents
        bigint discount_cents
        bigint charged_amount_cents
        bigint supplies_cost_cents
        uuid professional_id FK
        integer commission_pct_bp "snapshot"
        bigint commission_cents "snapshot"
        bigint direct_cost_cents "generada: insumos mas comision"
    }
    expenses {
        uuid id PK
        uuid tenant_id FK
        expense_category category "renta, insumos, nomina, servicios, publicidad, otro"
        date expense_date "fecha local del negocio"
        bigint amount_cents
        text description
        expense_status status "activo, cancelado"
        uuid created_by_user_id FK
        timestamptz cancelled_at
        uuid cancelled_by_user_id FK
        text cancellation_reason
    }
```

### 3.2 Pagos en línea

```mermaid
erDiagram
    tenants ||--o{ payment_accounts : "conecta"
    tenants ||--o{ oauth_states : "inicia"
    payment_accounts ||--|| payment_account_secrets : "credenciales_cifradas"
    payment_accounts ||--o{ payments : "recibe"
    appointments ||--o{ checkout_sessions : "intentos_de_pago"
    appointments ||--o{ payments : "pagos"
    checkout_sessions ||--o{ payments : "preferencia"
    payments ||--o| payment_refunds : "reembolso_unico"
    payments |o--o| transactions : "transaccion_de_venta"
    tenants ||--o{ webhook_events : "resuelto_por_cuenta"

    payment_accounts {
        uuid id PK
        uuid tenant_id FK
        payment_provider provider "mercado_pago"
        text provider_user_id "collector id, UK con provider"
        text provider_nickname
        payment_account_status status "conectada, desconectada"
        timestamptz connected_at
        uuid connected_by_user_id FK
        timestamptz disconnected_at
        uuid disconnected_by_user_id FK
    }
    payment_account_secrets {
        uuid payment_account_id PK
        uuid tenant_id FK
        bytea access_token_enc "AES-256-GCM"
        bytea refresh_token_enc "AES-256-GCM"
        smallint key_version
        timestamptz token_expires_at
        timestamptz updated_at
    }
    oauth_states {
        uuid id PK
        uuid tenant_id FK
        uuid user_id FK
        char64 state_hash UK
        timestamptz expires_at "10 min"
        timestamptz consumed_at
    }
    checkout_sessions {
        uuid id PK
        uuid tenant_id FK
        uuid appointment_id FK
        payment_provider provider
        text provider_preference_id UK
        bigint amount_cents "100 por ciento del servicio"
        checkout_status status "creada, aprobada, rechazada, abandonada, expirada"
        timestamptz created_at
        timestamptz expires_at
    }
    payments {
        uuid id PK
        uuid tenant_id FK
        uuid appointment_id FK
        uuid payment_account_id FK
        uuid checkout_session_id FK
        payment_provider provider
        text provider_payment_id "UK con provider"
        payment_status status "pendiente, aprobado, rechazado, reembolsado, reembolso_pendiente, contracargo"
        bigint amount_cents
        char3 currency "MXN"
        bigint processing_fee_cents "comision del proveedor"
        text card_brand
        char4 card_last4
        timestamptz approved_at
        timestamptz rejected_at
        timestamptz refunded_at
        timestamptz chargeback_at
        uuid transaction_id FK UK "transaccion creada al aprobar"
    }
    payment_refunds {
        uuid id PK
        uuid tenant_id FK
        uuid payment_id FK "unico por pago en MVP"
        bigint amount_cents "igual al monto del pago"
        refund_reason reason "cancelacion_cliente, cancelacion_negocio, aprobacion_tardia, cobro_duplicado"
        refund_status status "pendiente, procesando, completado, fallido"
        smallint attempts
        timestamptz next_retry_at
        text last_error
        text provider_refund_id "UK cuando existe"
        uuid requested_by_user_id FK "null si sistema"
        timestamptz created_at
        timestamptz completed_at
    }
    webhook_events {
        bigint id PK
        payment_provider provider
        text provider_event_id "UK con provider"
        text event_type
        uuid tenant_id FK "resuelto"
        jsonb payload "saneado, sin datos de tarjeta"
        boolean signature_valid
        webhook_status status "recibido, procesado, ignorado, error"
        smallint attempts
        text last_error
        timestamptz received_at
        timestamptz processed_at
        timestamptz next_retry_at
    }
```

### 3.3 Seguridad, comunicaciones y auditoría

```mermaid
erDiagram
    users ||--o{ sessions : "abre"
    users ||--o{ password_reset_tokens : "solicita"
    users ||--o{ audit_logs : "actor"
    tenants ||--o{ email_outbox : "encola"
    tenants ||--o{ audit_logs : "registra"
    appointments ||--o{ email_outbox : "notifica"
    users ||--o{ invitations : "invita"
    users ||--o{ platform_documents : "publica"
    users ||--o{ security_incidents : "registra"
    security_incidents ||--o{ security_incident_tenants : "afecta"
    tenants ||--o{ security_incident_tenants : "notificado"

    sessions {
        uuid id PK
        uuid user_id FK
        char64 token_hash UK
        timestamptz created_at
        timestamptz expires_at "maximo 7 dias"
        timestamptz revoked_at
        inet ip
        text user_agent
    }
    password_reset_tokens {
        uuid id PK
        uuid user_id FK
        char64 token_hash UK
        timestamptz expires_at "30 min"
        timestamptz used_at
    }
    email_outbox {
        uuid id PK
        uuid tenant_id FK "nullable en correos de plataforma"
        uuid appointment_id FK
        citext recipient_email
        notification_template template
        jsonb payload "solo referencias, sin datos de tarjeta"
        text idempotency_key UK "cita mas tipo de aviso"
        email_status status "pendiente, enviando, enviado, fallido, suprimido"
        smallint attempts
        timestamptz next_attempt_at
        text last_error
        text provider_message_id
        timestamptz created_at
        timestamptz sent_at
    }
    audit_logs {
        bigint id PK
        uuid tenant_id FK "nullable en acciones de plataforma"
        actor_type actor_type "usuario, cliente, sistema, operador_plataforma"
        uuid actor_user_id FK
        text action
        text entity_type
        uuid entity_id
        jsonb old_values
        jsonb new_values
        text reason
        inet ip
        timestamptz created_at
    }
    platform_documents {
        uuid id PK
        platform_document_type doc_type
        text version
        text title
        text body_md
        boolean is_current
        timestamptz published_at
        uuid created_by_user_id FK
    }
    security_incidents {
        uuid id PK
        text incident_code UK
        incident_severity severity
        incident_status status
        timestamptz detected_at
        timestamptz occurred_at "nullable, puede ser anterior a la deteccion"
        text summary
        text containment_measures
        timestamptz users_notified_at "notificacion a usuarios de plataforma"
        timestamptz closed_at
        text postmortem
        uuid created_by_user_id FK "operador que registra"
    }
    security_incident_tenants {
        uuid incident_id PK
        uuid tenant_id PK
        text affected_data_summary
        timestamptz owner_notified_at
        uuid notified_by_user_id FK
        text notification_channel
        timestamptz client_notification_confirmed_at
        timestamptz created_at
    }
```

---

## 4. Enumeraciones y dominios

| Enum | Valores | Se usa en |
|---|---|---|
| `user_role` | `dueno`, `recepcion`, `profesional` | `memberships`, `invitations` |
| `appointment_status` | `pendiente_pago`, `pendiente`, `confirmada`, `completada`, `cancelada`, `no_show` | `appointments`, `appointment_status_history` |
| `appointment_origin` | `en_linea`, `manual` | `appointments` |
| `actor_type` | `usuario`, `cliente`, `sistema`, `operador_plataforma` | historial, cancelaciones, `audit_logs` |
| `transaction_type` | `servicio`, `venta_directa` | `transactions` |
| `transaction_status` | `activa`, `cancelada` | `transactions` |
| `payment_method` | `efectivo`, `tarjeta`, `transferencia`, `otro`, `pago_en_linea` | `transactions` |
| `line_type` | `servicio`, `concepto` | `transaction_lines` |
| `expense_category` | `renta`, `insumos`, `nomina`, `servicios`, `publicidad`, `otro` | `expenses` |
| `expense_status` | `activo`, `cancelado` | `expenses` |
| `payment_provider` | `mercado_pago` | pagos y cuentas (deja espacio a otros proveedores) |
| `payment_account_status` | `conectada`, `desconectada` | `payment_accounts` |
| `checkout_status` | `creada`, `aprobada`, `rechazada`, `abandonada`, `expirada` | `checkout_sessions` |
| `payment_status` | `pendiente`, `aprobado`, `rechazado`, `reembolsado`, `reembolso_pendiente`, `contracargo` | `payments` |
| `refund_status` | `pendiente`, `procesando`, `completado`, `fallido` | `payment_refunds` |
| `refund_reason` | `cancelacion_cliente`, `cancelacion_negocio`, `aprobacion_tardia`, `cobro_duplicado` | `payment_refunds` |
| `webhook_status` | `recibido`, `procesado`, `ignorado`, `error` | `webhook_events` |
| `email_status` | `pendiente`, `enviando`, `enviado`, `fallido`, `suprimido` | `email_outbox` |
| `notification_template` | `confirmacion_cita`, `cancelacion_cita`, `reprogramacion_cita`, `recordatorio_cita`, `invitacion_usuario`, `recuperacion_contrasena`, `confirmacion_reembolso`, `respuesta_arco`, `aviso_vulneracion` | `email_outbox` |
| `arco_request_type` | `acceso`, `rectificacion`, `cancelacion`, `oposicion`, `revocacion` | `arco_requests` |
| `arco_channel` | `panel`, `correo`, `telefono`, `presencial`, `soporte_plataforma` | `arco_requests` |
| `arco_request_status` | `recibida`, `en_verificacion`, `en_proceso`, `prorrogada`, `resuelta`, `rechazada` | `arco_requests` |
| `platform_document_type` | `aviso_privacidad`, `politica_cookies`, `terminos_plataforma`, `lista_subprocesadores` | `platform_documents` |
| `incident_severity` | `baja`, `media`, `alta`, `critica` | `security_incidents` |
| `incident_status` | `abierto`, `contenido`, `cerrado` | `security_incidents` |

**Dominios por `CHECK` (no enums):**

- `slug`: `^[a-z0-9]+(-[a-z0-9]+)*$`, longitud 3–60, sin palabras reservadas (`admin`, `api`, `panel`, `login`, `b`, `www`, `app`, `static`, `assets`).
- `rfc`: 12 o 13 caracteres en mayúsculas con formato de RFC mexicano (persona moral o física), sin espacios; obligatorio para publicar el negocio y para activar el pago en línea (se valida en aplicación y con `CHECK` de patrón).
- `color`: `^#[0-9a-fA-F]{6}$`. `card_last4`: `^[0-9]{4}$`. `phone_normalized`: `^[0-9]{10}$`.
- `commission_pct_bp` (en `professionals` y `professional_services`): `0..10000` y `% 10 = 0` (un decimal porcentual como máximo).
- `timezone`: debe existir en `pg_timezone_names` (validación en trigger o en aplicación; la base usa la zona para todos los cálculos de periodo).
- `currency`: `MXN` en el MVP (el campo queda para no rehacer el modelo).
- Hashes de tokens: `char(64)` con SHA-256 en hexadecimal; nunca se guarda el token en claro.

---

## 5. Catálogo de tablas

Leyenda: **Nulo** = `Sí` acepta `NULL`; **No** = `NOT NULL`. `created_at`/`updated_at` son `timestamptz NOT NULL DEFAULT now()` salvo que se indique otra cosa. Las llaves foráneas son `ON DELETE RESTRICT` y `ON UPDATE NO ACTION`.

### 5.1 Plataforma e identidad

#### `tenants` — negocio (raíz de aislamiento)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK, `gen_random_uuid()` |
| `slug` | citext | No | Único; formato y palabras reservadas por `CHECK`; identificador de la URL pública |
| `name` | text | No | Nombre comercial |
| `legal_name` | text | Sí | Razón social; obligatoria para publicar y para activar el pago en línea (RN-LEG-05) |
| `rfc` | varchar(13) | Sí | RFC mexicano (12–13 caracteres, patrón `CHECK`); obligatorio para publicar y para el pago en línea |
| `description` | text | Sí | Texto público |
| `logo_url` | text | Sí | Ruta/URL en almacenamiento de objetos (nunca binario en la base) |
| `primary_color` | char(7) | Sí | Color de marca |
| `phone` | text | Sí | Teléfono público; obligatorio para publicar |
| `contact_email` | citext | Sí | Correo público y “responder a” de los correos; obligatorio para publicar |
| `address_text` | text | Sí | Domicilio físico en México, público y obligatorio para publicar |
| `map_url` | text | Sí | Enlace a Google Maps (sin iframe) |
| `social_links` | jsonb | No | `{}` por defecto; redes configuradas |
| `public_hours` | jsonb | No | `[]` por defecto; horario de atención **informativo** para el sitio público; no calcula disponibilidad |
| `timezone` | text | No | `America/Mexico_City` por defecto; validada contra `pg_timezone_names` |
| `currency` | char(3) | No | `MXN` |
| `cancellation_window_hours` | smallint | No | 24 por defecto; `CHECK >= 0`; ventana del cliente para cancelar/reprogramar |
| `min_advance_minutes` | smallint | No | 60 por defecto; `CHECK >= 0` |
| `booking_horizon_days` | smallint | No | 60 por defecto; `CHECK BETWEEN 1 AND 365` |
| `manual_approval` | boolean | No | `false` por defecto; solo aplica cuando el pago en línea está inactivo (RN-PAY-02) |
| `online_payment_enabled` | boolean | No | `false` por defecto; interruptor del dueño |
| `payment_hold_minutes` | smallint | No | 15 por defecto; `CHECK BETWEEN 10 AND 30` |
| `is_published` | boolean | No | `false` por defecto; el dueño publica su página |
| `is_active` | boolean | No | `true` por defecto; un negocio inactivo responde 404 |
| `terminated_at` | timestamptz | Sí | Fecha de baja; inicia el periodo de retención de 12 meses antes de anonimizar datos personales (RNF-PRIV-04; MD-07) |
| `created_at` / `updated_at` | timestamptz | No | — |

Reglas de integridad:

- `online_payment_enabled = true` exige una fila en `payment_accounts` con `status = 'conectada'`. Se garantiza con un *constraint trigger* diferido que revisa la coherencia al confirmar la transacción (activar sin cuenta falla; desconectar con el interruptor encendido obliga a apagarlo en la misma transacción).
- `is_published = true` exige `legal_name`, `rfc`, `address_text`, `phone` y `contact_email` no nulos, una fila vigente en `privacy_notice_versions` (con `summary_md` y `body_md`) y una fila vigente en `terms_versions`; `online_payment_enabled = true` exige además esos mismos datos legales, aviso y términos vigentes (RN-LEG-01/05). Lo garantiza el *constraint trigger* diferido `tenants_legal_publish_check` y lo refleja la vista pública `storefront`; el panel muestra al dueño qué requisito falta.
- `CHECK (rfc IS NULL OR rfc ~ '^[A-ZÑ&]{3,4}[0-9]{2}[0-1][0-9][0-3][0-9][A-Z0-9]{3}$')`.
- La desconexión de la cuenta se bloquea si hay citas en `pendiente_pago` o pagos en estado `reembolso_pendiente` (RN-PAY-07); la regla vive en la función de desconexión y en una prueba de integración.
- Un negocio es visible en el sitio público si `is_active AND is_published` y tiene al menos un servicio activo y un profesional activo con horario (HU-ONB-01); lo aplica la vista pública `storefront`.
- Tras la baja (`terminated_at`), un proceso de retención a los 12 meses anonimiza los clientes y datos personales de usuarios del negocio y conserva los registros financieros sin PII en la bóveda restringida por el plazo legal (sección 10; MD-07); ningún dato contable se borra antes de ese plazo.

#### `users` — usuario del panel o de plataforma

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `email` | citext | No | Único; se normaliza a minúsculas |
| `password_hash` | text | No | argon2id o bcrypt (RNF-SEC-03). Nunca se muestra |
| `full_name` | text | No | Nombre |
| `is_platform_operator` | boolean | No | `false` por defecto; operador de plataforma (herramienta de alta), sin acceso a datos de negocios |
| `is_active` | boolean | No | `false` desactiva el acceso de inmediato |
| `email_verified_at` | timestamptz | Sí | — |
| `last_login_at` | timestamptz | Sí | — |
| `platform_privacy_notice_version` | text | Sí | Versión del aviso de privacidad de la plataforma aceptada en el primer acceso (HU-LEG-03) |
| `platform_privacy_consent_at` | timestamptz | Sí | Fecha/hora UTC de aceptación del aviso de la plataforma; obligatoria para operar el panel |
| `platform_terms_version` | text | Sí | Versión de los términos de la plataforma aceptada |
| `platform_terms_accepted_at` | timestamptz | Sí | Fecha/hora UTC de aceptación de los términos de la plataforma |
| `created_at` / `updated_at` | timestamptz | No | — |

Notas: en el MVP cada usuario pertenece a un solo negocio mediante `memberships`. Un operador de plataforma no tiene membresía y RLS le impide leer tablas de negocio (sección 9). La aceptación del aviso de la plataforma y de sus términos es separada (dos casillas no premarcadas, RNF-PRIV-02), se exige en el primer acceso y se vuelve a pedir cuando cambia la versión vigente; la evidencia incluye versión, fecha/hora e IP (`audit_logs`). Si se adopta un proveedor de autenticación gestionado (DA-01), `password_hash`/`sessions`/`password_reset_tokens` los administra ese proveedor y esta tabla queda como perfil enlazado por `id` (ver MD-01).

#### `memberships` — usuario ↔ negocio con rol

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `user_id` | uuid | No | FK → `users(id)` |
| `role` | user_role | No | `dueno`, `recepcion`, `profesional` |
| `professional_id` | uuid | Sí | Solo para rol `profesional`; vínculo al registro de profesional (puede estar vacío: agenda vacía, HU-ADM-08) |
| `is_active` | boolean | No | `true` por defecto |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones: `UNIQUE (tenant_id, user_id)`; `UNIQUE (user_id) WHERE is_active` (un solo negocio por usuario en el MVP; se elimina el índice si se abre multi-negocio); `UNIQUE (professional_id) WHERE professional_id IS NOT NULL AND is_active` (un profesional no puede estar vinculado a dos usuarios activos); FK compuesta `(tenant_id, professional_id)` → `professionals(tenant_id, id)`; `CHECK (role = 'profesional' OR professional_id IS NULL)`. Un trigger diferido impide dejar un negocio sin al menos un dueño activo.

#### `invitations` — invitaciones a usuarios y al dueño inicial

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `email` | citext | No | Correo invitado |
| `role` | user_role | No | `dueno`, `recepcion` o `profesional` |
| `professional_id` | uuid | Sí | Solo rol `profesional` |
| `token_hash` | char(64) | No | Único; hash SHA-256 del token del enlace |
| `expires_at` | timestamptz | No | `created_at + 72 h`; `CHECK (expires_at > created_at)` |
| `accepted_at` | timestamptz | Sí | Un solo uso |
| `revoked_at` | timestamptz | Sí | Revocación por el dueño |
| `invited_by_user_id` | uuid | Sí | `NULL` si la creó el operador de plataforma en el alta (HU-ONB-01) |
| `created_at` | timestamptz | No | — |

Restricciones: `CHECK (role = 'profesional' OR professional_id IS NULL)`; `CHECK (accepted_at IS NULL OR revoked_at IS NULL)`; FK compuesta `(tenant_id, professional_id)`. Índice parcial `(tenant_id, email)` de invitaciones vigentes (no aceptadas ni revocadas). El alta asistida crea la invitación del dueño en la misma transacción que el negocio.

#### `sessions` — sesiones de panel

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `user_id` | uuid | No | FK → `users(id)` |
| `token_hash` | char(64) | No | Único; hash SHA-256 de la cookie de sesión |
| `created_at` | timestamptz | No | — |
| `expires_at` | timestamptz | No | Máximo 7 días; `CHECK (expires_at <= created_at + interval '7 days')` |
| `revoked_at` | timestamptz | Sí | Logout o cambio de contraseña |
| `ip` | inet | Sí | Solo para seguridad/auditoría; no se registra en logs técnicos |
| `user_agent` | text | Sí | — |

#### `password_reset_tokens`

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `user_id` | uuid | No | FK → `users(id)` |
| `token_hash` | char(64) | No | Único; un solo uso |
| `created_at` | timestamptz | No | — |
| `expires_at` | timestamptz | No | `created_at + 30 min` |
| `used_at` | timestamptz | Sí | Al usarse cierra las demás sesiones del usuario |

#### `privacy_notice_versions` — aviso de privacidad versionado por negocio

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `version` | text | No | Etiqueta de versión (p. ej. `2026-12-18`); única por negocio |
| `summary_md` | text | No | Aviso **simplificado**: fracciones I–IV del art. 15 LFPDPPP y enlace/sitio del aviso integral (art. 16) |
| `body_md` | text | No | Aviso **integral**: fracciones I–VI del art. 15, finalidades que requieren consentimiento y procedimiento/medio para comunicar cambios |
| `is_current` | boolean | No | `false` por defecto; único vigente por negocio |
| `published_at` | timestamptz | No | `now()` |
| `created_by_user_id` | uuid | No | FK → `users(id)`; debe ser dueño activo del negocio |

Restricciones: `UNIQUE (tenant_id, version)`; índice único parcial `(tenant_id) WHERE is_current`; `CHECK (length(btrim(summary_md)) > 0 AND length(btrim(body_md)) > 0)`. Las versiones publicadas no se editan ni se borran (trigger); publicar una nueva marca la anterior como no vigente en la misma transacción. Publicar un aviso exige que el usuario sea dueño activo del negocio y que la identidad legal del responsable esté completa (trigger `privacy_notice_legal_identity_check`). Las citas guardan la etiqueta `privacy_notice_version` (traza de consentimiento, sin FK para que sobreviva a cambios). Un negocio no puede publicarse sin aviso vigente (trigger en `tenants`). El aviso se muestra en `/b/{slug}/aviso-de-privacidad` (integral) y el simplificado en el paso de datos.

#### `terms_versions` — términos y condiciones versionados por negocio

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `version` | text | No | Única por negocio |
| `body_md` | text | No | Términos y condiciones (LFPC arts. 85 y 90; NMX-COE 5.2.1; RN-LEG-05) |
| `is_current` | boolean | No | `false` por defecto; único vigente por negocio |
| `published_at` | timestamptz | No | `now()` |
| `created_by_user_id` | uuid | No | FK → `users(id)`; debe ser dueño activo |

Restricciones: `UNIQUE (tenant_id, version)`; índice único parcial `(tenant_id) WHERE is_current`; `CHECK (length(btrim(body_md)) > 0)`. Versiones inmutables (trigger); publicar una nueva marca la anterior como no vigente. Las citas guardan `terms_version` (sin FK) como evidencia de la versión aceptada. El cuerpo debe incluir la política de cancelación/reembolso (D-22), el canal de reclamaciones con días, horarios y plazo de respuesta, y los demás extremos de RN-LEG-05; la revisión de contenido es legal (V-04), no del software. Un negocio no puede publicarse ni activar el pago en línea sin términos vigentes.

#### `arco_requests` — solicitudes ARCO y de revocación

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `client_id` | uuid | Sí | FK compuesta `(tenant_id, client_id)` → `clients`; `NULL` si la solicitud no se vincula a un cliente (p. ej. usuario del panel o prospecto) |
| `request_type` | arco_request_type | No | `acceso`, `rectificacion`, `cancelacion`, `oposicion`, `revocacion` |
| `channel` | arco_channel | No | `panel`, `correo`, `telefono`, `presencial`, `soporte_plataforma` |
| `status` | arco_request_status | No | `recibida`, `en_verificacion`, `en_proceso`, `prorrogada`, `resuelta`, `rechazada` |
| `received_at` | timestamptz | No | Fecha/hora UTC de recepción de la solicitud |
| `description` | text | Sí | Detalle de la solicitud |
| `identity_verified_at` | timestamptz | Sí | Fecha/hora de verificación de identidad del titular o representante |
| `identity_verification_method` | text | Sí | Medio documentado (correo registrado, enlace de gestión, presencial, otro) |
| `response_due_at` | timestamptz | No | `received_at` + 20 días hábiles (calendario de festivos); `CHECK (response_due_at > received_at)` |
| `extended_due_at` | timestamptz | Sí | Prórroga única por un periodo igual; `CHECK (extended_due_at IS NULL OR extended_due_at > response_due_at)` |
| `extension_notified_at` | timestamptz | Sí | Aviso al titular de la prórroga |
| `resolved_at` | timestamptz | Sí | Fecha de determinación; obligatoria en `resuelta` o `rechazada` |
| `effective_due_at` | timestamptz | Sí | `resolved_at` + 15 días hábiles para hacer efectiva la determinación |
| `resolution_type` | text | Sí | `acceso_entregado`, `rectificado`, `anonimizado`, `bloqueado`, `oposicion_aplicada`, `revocacion_aplicada`, `rechazada_identidad`, `rechazada_otra` |
| `resolution_summary` | text | Sí | Explicación para el titular y evidencia |
| `response_sent_at` | timestamptz | Sí | Fecha de envío de la respuesta |
| `response_channel` | text | Sí | Correo, presencial u otro |
| `handled_by_user_id` | uuid | Sí | FK → `users(id)` (dueño o quien tramita; operador de plataforma si es canal de soporte) |
| `created_by_user_id` | uuid | No | FK → `users(id)`; usuario que registra la solicitud |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones e índices:

- `CHECK ((status IN ('resuelta','rechazada')) = (resolved_at IS NOT NULL AND effective_due_at IS NOT NULL AND resolution_type IS NOT NULL))`; `CHECK (status <> 'prorrogada' OR (extended_due_at IS NOT NULL AND resolved_at IS NULL))`; `CHECK (extended_due_at IS NULL OR extension_notified_at IS NOT NULL)` (la prórroga siempre se notifica al titular y se conserva como historial aun después de resolver); `CHECK (resolved_at IS NULL OR effective_due_at >= resolved_at)`; la fecha límite vigente es `coalesce(extended_due_at, response_due_at)` mientras la solicitud esté abierta.
- Índices: `(tenant_id, status, response_due_at)` (alertas y semáforo), `(tenant_id, client_id, received_at)` (ficha del cliente), parcial `(effective_due_at) WHERE resolved_at IS NOT NULL AND status = 'resuelta'` (alertas de hacer efectiva la determinación).
- Los plazos se calculan en el dominio al registrar la solicitud y al prorrogar/resolver, con el calendario de días hábiles configurado (sábados, domingos y festivos oficiales); la base valida coherencia y el job de alertas revisa `response_due_at`, `extended_due_at` y `effective_due_at` (RNF-PRIV-03, HU-LEG-04).
- La tabla conserva la evidencia aunque el cliente se anonimice (la fila de `clients` permanece como “Cliente eliminado”); no se borra. La canalización de solicitudes recibidas por soporte de la plataforma a un negocio se hace mediante una función `SECURITY DEFINER` acotada (sección 9) y queda en auditoría; el operador no obtiene acceso general a la tabla.
- Tras la baja del negocio, las solicitudes se conservan como evidencia de cumplimiento en la bóveda restringida por el plazo legal que confirme el abogado (V-02/V-03), con el contenido personal anonimizado cuando aplique.

---

### 5.2 Catálogo y equipo

#### `services` — servicios del negocio

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `name` | text | No | Nombre público |
| `description` | text | Sí | Descripción corta |
| `duration_minutes` | smallint | No | `CHECK (duration_minutes BETWEEN 5 AND 480 AND duration_minutes % 5 = 0)` |
| `price_cents` | bigint | No | Precio de lista al público, `CHECK (price_cents >= 0)` |
| `supplies_cost_cents` | bigint | No | Costo directo de insumos, `CHECK (supplies_cost_cents >= 0)` |
| `color` | char(7) | No | Color en agenda (`#RRGGBB`) |
| `is_active` | boolean | No | `true` por defecto; inactivo no se ofrece ni aparece en el sitio |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones: `UNIQUE (tenant_id, id)` (destino de FKs compuestas); índice parcial `(tenant_id) WHERE is_active`. Los cambios de precio, duración o costo no tocan citas ni transacciones existentes (son snapshots). El borrado físico solo es posible si no hay citas ni líneas de transacción que lo referencien (lo garantiza la FK `RESTRICT`); si hay historial, se desactiva (RN-ADM-04).

#### `professionals` — profesionales del negocio

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `display_name` | text | No | Nombre visible |
| `color` | char(7) | No | Color en agenda |
| `commission_pct_bp` | integer | No | Comisión general en puntos base; `CHECK (commission_pct_bp BETWEEN 0 AND 10000 AND commission_pct_bp % 10 = 0)` |
| `is_active` | boolean | No | `true` por defecto |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones: `UNIQUE (tenant_id, id)`. La desactivación con citas activas futuras sin reasignar o cancelar se bloquea en la aplicación y se verifica con una consulta dentro de la misma transacción. Un profesional aparece en el sitio público solo si está activo y ofrece al menos un servicio activo.

#### `professional_services` — servicios que ofrece cada profesional y comisión específica

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `professional_id` | uuid | No | FK compuesta `(tenant_id, professional_id)` → `professionals` |
| `service_id` | uuid | No | FK compuesta `(tenant_id, service_id)` → `services` |
| `commission_pct_bp` | integer | Sí | Comisión específica del par; si es `NULL` aplica la general; mismo `CHECK` de rango y múltiplo de 10 pb |
| `created_at` | timestamptz | No | — |

PK `(tenant_id, professional_id, service_id)` (las FKs compuestas `(tenant_id, professional_id)` y `(tenant_id, service_id)` garantizan que el servicio y el profesional sean del mismo negocio). Índice `(tenant_id, service_id)`.

#### `professional_schedules` — horario semanal por profesional

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `professional_id` | uuid | No | FK compuesta `(tenant_id, professional_id)` |
| `weekday` | smallint | No | ISO-8601: `1` lunes … `7` domingo (`CHECK BETWEEN 1 AND 7`) |
| `start_time` | time | No | Hora local del negocio |
| `end_time` | time | No | `CHECK (end_time > start_time)`; un bloque no cruza medianoche |
| `start_min` | smallint | No | Generada: `EXTRACT(EPOCH FROM start_time) / 60` |
| `end_min` | smallint | No | Generada: `EXTRACT(EPOCH FROM end_time) / 60` |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones: `EXCLUDE USING gist (professional_id WITH =, weekday WITH =, int4range(start_min, end_min, '[)') WITH &&)` impide bloques traslapados del mismo profesional y día (HU-ADM-03). Los descansos se modelan partiendo el bloque en dos (RN-ADM-06). Índice `(tenant_id, professional_id, weekday)`.

#### `tenant_closures` — cierres del negocio (días festivos, vacaciones colectivas)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `start_date` | date | No | Fecha local del negocio (inclusive) |
| `end_date` | date | No | `CHECK (end_date >= start_date)` (inclusive) |
| `reason` | text | No | Motivo visible |
| `created_by_user_id` | uuid | No | FK → `users(id)` |
| `created_at` | timestamptz | No | — |

Índice `(tenant_id, start_date, end_date)`. Afecta a todos los profesionales; no cancela citas existentes por sí solo (RN-ADM-05). Se puede borrar si se capturó por error y no hay citas activas dentro del rango (validación en la transacción de borrado).

#### `professional_blocks` — ausencias y bloqueos por profesional

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `professional_id` | uuid | No | FK compuesta `(tenant_id, professional_id)` |
| `starts_at` | timestamptz | No | UTC |
| `ends_at` | timestamptz | No | `CHECK (ends_at > starts_at)` |
| `reason` | text | No | Motivo |
| `created_by_user_id` | uuid | No | FK → `users(id)` |
| `created_at` | timestamptz | No | — |

Restricciones: `EXCLUDE USING gist (professional_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)` evita bloqueos traslapados del mismo profesional. Índice `(tenant_id, professional_id, starts_at)`. No cancela citas automáticamente (RN-ADM-05).

---

### 5.3 Clientes y agenda

#### `clients` — clientes del negocio

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `name` | text | No | Nombre; si está anonimizado es exactamente `Cliente eliminado` |
| `phone_raw` | text | Sí | Formato capturado (se conserva para mostrar); `NULL` si anonimizado |
| `phone_normalized` | char(10) | Sí | 10 dígitos MX; `NULL` si anonimizado |
| `email` | citext | Sí | Opcional; minúsculas; `NULL` si anonimizado |
| `is_anonymized` | boolean | No | `false` por defecto |
| `anonymized_at` | timestamptz | Sí | Fecha de la anonimización |
| `created_by_user_id` | uuid | Sí | `NULL` si se creó en reserva pública |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones:

- `CHECK ((is_anonymized AND phone_normalized IS NULL AND phone_raw IS NULL AND email IS NULL AND name = 'Cliente eliminado') OR (NOT is_anonymized AND phone_normalized ~ '^[0-9]{10}$'))`.
- Índice único parcial `(tenant_id, phone_normalized) WHERE phone_normalized IS NOT NULL`: un cliente por teléfono normalizado y negocio (RN-AGE-06); los anonimizados no compiten por el teléfono y permiten que un cliente nuevo use ese número.
- `UNIQUE (tenant_id, id)` para FKs compuestas. Índice `(tenant_id, name)` (búsqueda por prefijo); la búsqueda parcial por nombre/teléfono puede usar `pg_trgm` si se implementa HU-ADM-09.
- La anonimización (RN-LEG-02) es un `UPDATE` de esta fila; las citas y transacciones conservan montos, fechas y estados. Las colas pendientes de correo del cliente se cancelan (`suprimido`). La fila anonimizada no se borra físicamente: permite que las llaves foráneas de citas, transacciones y `arco_requests` sigan apuntando a un registro sin datos personales y que los registros financieros se conserven en bloqueo (MD-07).

#### `appointments` — citas

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `client_id` | uuid | No | FK compuesta `(tenant_id, client_id)` → `clients` |
| `professional_id` | uuid | No | FK compuesta `(tenant_id, professional_id)` → `professionals` |
| `service_id` | uuid | No | FK compuesta `(tenant_id, service_id)` → `services` |
| `status` | appointment_status | No | Estado actual (RN-AGE-02) |
| `origin` | appointment_origin | No | `en_linea` o `manual` |
| `starts_at` / `ends_at` | timestamptz | No | UTC; `CHECK (ends_at > starts_at)` |
| `hold_expires_at` | timestamptz | Sí | Solo en `pendiente_pago`; `now() + tenants.payment_hold_minutes` |
| `service_name` | text | No | **Snapshot** del nombre del servicio al agendar |
| `duration_minutes` | smallint | No | **Snapshot** de la duración |
| `list_price_cents` | bigint | No | **Snapshot** del precio de lista; base del checkout |
| `supplies_cost_cents` | bigint | No | **Snapshot** del costo de insumos |
| `manage_token_hash` | char(64) | Sí | Único; hash SHA-256 del token de gestión (enlace del correo y consulta de estado). El token se deriva con HMAC-SHA-256(`appointment_id`, clave del servidor) para que el worker de correo pueda recalcularlo sin guardarlo en claro (MD-06) |
| `manage_token_expires_at` | timestamptz | Sí | `ends_at + 30 días` por defecto |
| `privacy_notice_version` | text | No | Versión del aviso aceptada al reservar (obligatoria también en manual: el usuario declara haber informado al cliente) |
| `consent_at` | timestamptz | No | Fecha/hora UTC del consentimiento o declaración |
| `consent_ip` | inet | Sí | Obligatoria en citas `en_linea` (`CHECK`) |
| `terms_version` | text | No | Versión de los términos y condiciones aceptada (obligatoria también en manual: el usuario declara haber informado al cliente del aviso y los términos) |
| `terms_accepted_at` | timestamptz | No | Fecha/hora UTC de la aceptación de términos |
| `terms_ip` | inet | Sí | Obligatoria en citas `en_linea` (`CHECK`) |
| `payment_policy_version` | text | Sí | Versión de la política de cancelación/reembolso aceptada antes del checkout (solo con pago en línea activo) |
| `payment_terms_accepted_at` | timestamptz | Sí | Aceptación de las condiciones de pago (casilla separada de las anteriores) |
| `payment_terms_ip` | inet | Sí | — |
| `financial_consent_at` | timestamptz | Sí | **Consentimiento expreso** para el tratamiento de datos financieros o patrimoniales por el proveedor de pagos (art. 7 LFPDPPP; solo con pago en línea activo) |
| `financial_consent_ip` | inet | Sí | — |
| `created_by_user_id` | uuid | Sí | `NULL` en citas en línea; obligatorio en manuales |
| `confirmed_at` | timestamptz | Sí | — |
| `completed_at` | timestamptz | Sí | Solo en `completada` |
| `cancelled_at` | timestamptz | Sí | Solo en `cancelada` |
| `no_show_at` | timestamptz | Sí | Solo en `no_show` |
| `cancelled_by_user_id` | uuid | Sí | `NULL` si canceló el cliente o el sistema |
| `cancellation_actor` | actor_type | Sí | `usuario`, `cliente` o `sistema` |
| `cancellation_reason_code` | text | Sí | Códigos: `pago_no_completado`, `reembolso`, `contracargo`, `cliente`, `negocio`, `otro` |
| `cancellation_reason` | text | Sí | Texto libre o ítem predefinido |
| `created_at` / `updated_at` | timestamptz | No | — |

**Restricciones clave**

```sql
-- Sin dobles reservas: los holds de pago compiten como citas activas (RN-AGE-04)
ALTER TABLE appointments ADD CONSTRAINT appointments_no_overlap
EXCLUDE USING gist (
  tenant_id WITH =,
  professional_id WITH =,
  tstzrange(starts_at, ends_at, '[)') WITH &&
) WHERE (status IN ('pendiente_pago', 'pendiente', 'confirmada'));
```

- `CHECK ((status = 'pendiente_pago') = (hold_expires_at IS NOT NULL))`: el hold existe solo mientras la cita está pendiente de pago y se limpia al confirmar o cancelar.
- `CHECK ((origin = 'manual') = (created_by_user_id IS NOT NULL))`.
- `CHECK (origin = 'manual' OR (consent_ip IS NOT NULL AND terms_ip IS NOT NULL))`.
- `CHECK ((payment_policy_version IS NULL) = (payment_terms_accepted_at IS NULL) AND (payment_policy_version IS NULL) = (payment_terms_ip IS NULL))`.
- `CHECK ((financial_consent_at IS NULL) = (financial_consent_ip IS NULL))`.
- Trigger `appointments_payment_consent_check` (BEFORE INSERT/UPDATE): si la cita nace o está en `pendiente_pago`, exige `payment_policy_version`, `payment_terms_accepted_at`, `payment_terms_ip`, `financial_consent_at` y `financial_consent_ip` no nulos (aceptación de condiciones de pago y consentimiento expreso del art. 7 LFPDPPP, HU-PAY-02); en citas sin pago en línea esos campos deben ser `NULL`.
- `CHECK ((manage_token_hash IS NULL) = (manage_token_expires_at IS NULL))`.
- Coherencia de estados: `status IN ('confirmada','completada','no_show') ⇒ confirmed_at IS NOT NULL`; `(status = 'completada') = (completed_at IS NOT NULL)`; `(status = 'no_show') = (no_show_at IS NOT NULL)`; `(status = 'cancelada') = (cancelled_at IS NOT NULL)`; si `status = 'cancelada'` entonces `cancellation_actor IS NOT NULL` y hay al menos un motivo; en cualquier otro estado los campos de cancelación son `NULL`.
- El `list_price_cents` de la cita es el precio que se cobra en el checkout (precio congelado al agendar, HU-ADM-02); al aprobarse el pago, la transacción toma los snapshots de la cita y calcula la comisión del profesional con la configuración vigente en ese momento (RN-ADM-02, RN-PAY-02).

**Índices**

- `(tenant_id, starts_at)` — agenda diaria/semanal y conteos por periodo.
- `(tenant_id, professional_id, starts_at)` — cálculo de disponibilidad (consulta acotada por rango de fecha, RNF-PERF-03).
- `(tenant_id, client_id, starts_at)` — historial del cliente.
- Parcial `(hold_expires_at) WHERE status = 'pendiente_pago'` — job de expiración de holds (HU-PAY-04).
- Único `(manage_token_hash)`.

**Máquina de estados (trigger de validación)**

| Desde | Hacia | Actor permitido | Condición |
|---|---|---|---|
| (nueva) | `pendiente_pago` | `sistema` | Negocio con `online_payment_enabled`; `hold_expires_at = now() + payment_hold_minutes` |
| (nueva) | `pendiente` | `sistema` o `usuario` | Reserva en línea con aprobación manual y sin pago en línea, o cita manual que se deja pendiente |
| (nueva) | `confirmada` | `sistema` o `usuario` | Reserva en línea sin aprobación manual y sin pago en línea, o cita manual |
| `pendiente_pago` | `confirmada` | `sistema` | Solo al procesar pago aprobado por webhook; limpia `hold_expires_at` y fija `confirmed_at` |
| `pendiente_pago` | `cancelada` | `sistema` o `usuario` | Sistema: vencimiento del hold (`pago_no_completado`). Usuario: cancelación desde panel (dueño/recepción) |
| `pendiente` | `confirmada` | `usuario` | Confirmación manual desde el panel |
| `pendiente` | `cancelada` | `usuario` o `cliente` | Motivo obligatorio; el cliente solo dentro de la ventana |
| `confirmada` | `completada` | `usuario` | Sin pago en línea: en la misma transacción crea la transacción de venta. Pagada en línea: exige la transacción de la cita activa y permite propina opcional (RN-PAY-06) |
| `confirmada` | `cancelada` | `cliente`, `usuario` o `sistema` | Motivo obligatorio. Si hay pago aprobado, la cancelación por `cliente`/`usuario` dispara el reembolso total (RN-PAY-05). Un **contracargo** notificado por el proveedor ejecuta esta transición con actor `sistema` y motivo `contracargo` (MD-02); si la cita ya estaba `completada`, permanece `completada` y solo se cancela la transacción |
| `confirmada` | `no_show` | `usuario` | `now() >= starts_at + tolerancia`; si hay pago, no se reembolsa |
| `cancelada` (`pago_no_completado`) | `confirmada` | `sistema` | **Única excepción a la terminalidad**: pago tardío aprobado y horario libre; atómico con el pago y la transacción (RN-PAY-04) |
| Cualquier otra | — | — | Rechazada con error de transición inválida |

Reprogramar es un `UPDATE` de `starts_at`/`ends_at` sin cambiar de estado, permitido solo en `pendiente` y `confirmada`; la restricción de exclusión se reevalúa, el token de gestión no cambia y la acción se registra en `appointment_status_history` (como evento de reprogramación) y en `audit_logs`.

#### `appointment_status_history` — historial de actividad de la cita

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | bigint identity | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `appointment_id` | uuid | No | FK compuesta `(tenant_id, appointment_id)` → `appointments` |
| `from_status` | appointment_status | Sí | `NULL` en la creación |
| `to_status` | appointment_status | No | Estado nuevo |
| `actor` | actor_type | No | Quién ejecutó el cambio |
| `changed_by_user_id` | uuid | Sí | Obligatorio si `actor = 'usuario'`; `NULL` si `cliente` o `sistema` |
| `reason_code` | text | Sí | Código de motivo |
| `reason` | text | Sí | Texto libre o detalle |
| `created_at` | timestamptz | No | `now()` |

Índice `(tenant_id, appointment_id, created_at)`. La tabla es **append-only** (trigger que rechaza `UPDATE` y `DELETE`). Las reprogramaciones se registran como fila con `from_status = to_status` y `reason_code = 'reprogramacion'`. El detalle ampliado (valores antes/después) vive en `audit_logs`.

---

### 5.4 Transacciones y gastos

#### `transactions` — cobros del negocio (servicio o venta directa)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `type` | transaction_type | No | `servicio` o `venta_directa` |
| `appointment_id` | uuid | Sí | FK compuesta `(tenant_id, appointment_id)` → `appointments`; obligatoria si `type = 'servicio'`, `NULL` si `venta_directa` |
| `client_id` | uuid | Sí | FK compuesta `(tenant_id, client_id)` → `clients`; cliente de la cita o de la venta directa |
| `professional_id` | uuid | Sí | FK compuesta `(tenant_id, professional_id)` → `professionals`; obligatorio en `servicio`, opcional en `venta_directa` |
| `payment_method` | payment_method | No | `efectivo`, `tarjeta`, `transferencia`, `otro` o `pago_en_linea` |
| `charged_at` | timestamptz | No | Fecha de cobro que asigna el periodo analítico; en pago en línea = `payments.approved_at` |
| `status` | transaction_status | No | `activa` por defecto; `cancelada` solo por cancelación con motivo |
| `list_amount_cents` | bigint | No | Suma de precios de lista de las líneas; ≥ 0 |
| `discount_cents` | bigint | No | 0 por defecto; ≥ 0 y ≤ `list_amount_cents` |
| `charged_amount_cents` | bigint | No | `list_amount_cents − discount_cents`; ≥ 0 |
| `tip_cents` | bigint | No | 0 por defecto; ≥ 0. Se guarda aparte: no es ingreso, no paga comisión, no entra en márgenes |
| `supplies_cost_cents` | bigint | No | **Snapshot** de la suma de costos de insumos de las líneas; ≥ 0 |
| `commission_cents` | bigint | No | **Snapshot** de la suma de comisiones del profesional de las líneas; ≥ 0 |
| `direct_cost_cents` | bigint | No | Generada: `supplies_cost_cents + commission_cents` |
| `created_by_user_id` | uuid | Sí | FK → `users(id)`; `NULL` solo si `payment_method = 'pago_en_linea'` (la crea el sistema) |
| `created_at` | timestamptz | No | `now()` (fecha del cobro efectivo en el sistema) |
| `cancelled_at` | timestamptz | Sí | Solo en `cancelada` |
| `cancelled_by_user_id` | uuid | Sí | FK → `users(id)`; obligatorio si `cancellation_actor = 'usuario'`, `NULL` si `sistema` |
| `cancellation_actor` | actor_type | Sí | `usuario` o `sistema` (el cliente no cancela transacciones) |
| `cancellation_reason_code` | text | Sí | Catálogo en aplicación: `reembolso`, `contracargo`, `error_captura`, `cobro_duplicado`, `descuento_incorrecto`, `otro` |
| `cancellation_reason` | text | Sí | Texto libre; obligatorio (≥ 5 caracteres) en cancelaciones manuales |
| `updated_at` | timestamptz | No | Por trigger (solo cambia con la propina o la cancelación) |

**Restricciones e integridad**

- `CHECK (list_amount_cents >= 0 AND discount_cents >= 0 AND discount_cents <= list_amount_cents AND charged_amount_cents = list_amount_cents - discount_cents AND tip_cents >= 0 AND supplies_cost_cents >= 0 AND commission_cents >= 0 AND direct_cost_cents = supplies_cost_cents + commission_cents)`.
- `CHECK ((type = 'servicio') = (appointment_id IS NOT NULL))`; `CHECK (type = 'venta_directa' OR professional_id IS NOT NULL)`; `CHECK (client_id IS NOT NULL OR type = 'venta_directa')`.
- `CHECK ((payment_method = 'pago_en_linea') = (created_by_user_id IS NULL))`: el cobro manual siempre tiene usuario; la transacción de un pago en línea solo la crea el sistema.
- **Una sola transacción activa por cita** (RN-TRX-01, RN-ADM-01): `CREATE UNIQUE INDEX transactions_one_active_per_appointment ON transactions (tenant_id, appointment_id) WHERE status = 'activa' AND appointment_id IS NOT NULL;`. Las transacciones canceladas permanecen como historial y permiten volver a cobrar la cita.
- **Un solo pago por transacción**: `payments.transaction_id` es único; a la inversa, toda transacción con `payment_method = 'pago_en_linea'` tiene exactamente un pago en estado `aprobado`, `reembolso_pendiente`, `reembolsado` o `contracargo` que la referencia (trigger diferido `transactions_online_payment_check`).
- Cancelación: `CHECK ((status = 'cancelada') = (cancelled_at IS NOT NULL AND cancellation_actor IS NOT NULL AND cancellation_reason_code IS NOT NULL))`; `CHECK (cancellation_actor IS DISTINCT FROM 'usuario' OR cancelled_by_user_id IS NOT NULL)`; `CHECK (cancellation_actor IS DISTINCT FROM 'sistema' OR cancelled_by_user_id IS NULL)`; `CHECK (cancellation_reason_code IS DISTINCT FROM 'otro' OR cancellation_reason IS NOT NULL)`; `CHECK (status <> 'cancelada' OR cancellation_actor <> 'usuario' OR length(btrim(coalesce(cancellation_reason, ''))) >= 5)`.
- **Inmutabilidad (RN-TRX-03):** trigger `transactions_immutable` rechaza `DELETE` y rechaza `UPDATE` de cualquier columna de identidad, montos, snapshots o fechas de cobro. Solo permite: (a) `activa → cancelada` (una sola vez), fijando los campos de cancelación; (b) incrementar `tip_cents` en una transacción `activa` mediante la función `register_tip` (propina pagada en el salón para una cita ya pagada en línea, RN-PAY-06); el trigger rechaza reducir la propina o cambiarla junto con otra columna. No se puede reactivar una transacción cancelada.
- **Coherencia con la cita:** si la transacción es de una cita pagada en línea (`payment_method = 'pago_en_linea'`), `charged_at = payments.approved_at` y `charged_amount_cents = payments.amount_cents` (trigger diferido `transactions_online_payment_check`); los snapshots de insumos y comisión se calculan con la configuración vigente al aprobarse el pago (RN-PAY-02, RN-PAY-06).

**Índices:** `(tenant_id, charged_at) WHERE status = 'activa'`; `(tenant_id, client_id, charged_at)`; `(tenant_id, professional_id, charged_at)`; `(tenant_id, payment_method, charged_at)`; único parcial de transacción activa por cita (arriba). El libro de movimientos y la analítica filtran siempre por `tenant_id` y `status`.

#### `transaction_lines` — líneas (snapshots) de una transacción

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `transaction_id` | uuid | No | FK compuesta `(tenant_id, transaction_id)` → `transactions` |
| `line_no` | smallint | No | Consecutivo dentro de la transacción, desde 1; `UNIQUE (tenant_id, transaction_id, line_no)` |
| `line_type` | line_type | No | `servicio` (una por transacción de servicio) o `concepto` (venta directa) |
| `service_id` | uuid | Sí | FK compuesta `(tenant_id, service_id)` → `services`; **snapshot** de referencia; obligatoria en `servicio`, `NULL` en `concepto` |
| `concept_name` | text | No | **Snapshot** del nombre del servicio o del concepto vendido |
| `quantity` | smallint | No | > 0; en `servicio` es 1; en `concepto` permite varias unidades |
| `unit_list_price_cents` | bigint | No | **Snapshot** del precio unitario de lista; ≥ 0 |
| `discount_cents` | bigint | No | 0 por defecto; ≥ 0 y ≤ `quantity * unit_list_price_cents` |
| `charged_amount_cents` | bigint | No | Generada: `quantity * unit_list_price_cents − discount_cents`; ≥ 0 |
| `supplies_cost_cents` | bigint | No | **Snapshot** del costo de insumos de la línea; en venta directa guarda el costo directo capturado (0 por defecto); ≥ 0 |
| `professional_id` | uuid | Sí | FK compuesta `(tenant_id, professional_id)` → `professionals`; obligatorio en `servicio`, opcional en `concepto` |
| `commission_pct_bp` | integer | Sí | **Snapshot** del porcentaje de comisión aplicado (0–10000, múltiplo de 10); `NULL` si la línea no tiene profesional |
| `commission_cents` | bigint | No | **Snapshot** de la comisión calculada; 0 si no hay profesional; ≥ 0 |
| `direct_cost_cents` | bigint | No | Generada: `supplies_cost_cents + commission_cents` |

**Restricciones e integridad**

- `CHECK (quantity > 0 AND unit_list_price_cents >= 0 AND discount_cents >= 0 AND discount_cents <= quantity * unit_list_price_cents AND charged_amount_cents = quantity * unit_list_price_cents - discount_cents AND supplies_cost_cents >= 0 AND commission_cents >= 0 AND direct_cost_cents = supplies_cost_cents + commission_cents)`.
- `CHECK ((line_type = 'servicio') = (service_id IS NOT NULL))`; `CHECK (line_type = 'concepto' OR professional_id IS NOT NULL)`; `CHECK (line_type = 'concepto' OR quantity = 1)`; `CHECK (commission_pct_bp IS NULL OR (commission_pct_bp BETWEEN 0 AND 10000 AND commission_pct_bp % 10 = 0))`; `CHECK ((professional_id IS NULL) = (commission_pct_bp IS NULL))`.
- Trigger diferido `transaction_lines_sum_check` (al confirmar la transacción): la suma de `unit_list_price_cents * quantity`, `discount_cents`, `charged_amount_cents`, `supplies_cost_cents`, `commission_cents` de las líneas de cada transacción debe ser igual a `transactions.list_amount_cents`, `discount_cents`, `charged_amount_cents`, `supplies_cost_cents` y `commission_cents`; una transacción de servicio tiene exactamente una línea `servicio` y una venta directa al menos una línea `concepto`.
- **Inmutabilidad:** trigger `transaction_lines_immutable` rechaza `UPDATE` y `DELETE`; las líneas se crean junto con la transacción y no cambian nunca (ni con la cancelación, que vive en la cabecera). `ON DELETE RESTRICT` desde `transactions`.
- Índice `(tenant_id, service_id)` para la analítica por servicio; `(tenant_id, professional_id)` para comisiones por profesional.

#### `expenses` — gastos del negocio

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `category` | expense_category | No | `renta`, `insumos`, `nomina`, `servicios`, `publicidad`, `otro` |
| `expense_date` | date | No | Fecha local del negocio (RN-TRX-05); no puede ser futura respecto del día local del negocio (trigger con `tenants.timezone`) |
| `amount_cents` | bigint | No | > 0 |
| `description` | text | Sí | Descripción opcional; máximo 500 caracteres |
| `status` | expense_status | No | `activo` por defecto; `cancelado` solo por cancelación con motivo |
| `created_by_user_id` | uuid | No | FK → `users(id)`; solo el dueño registra gastos (RN-TRX-05) |
| `created_at` | timestamptz | No | `now()` |
| `cancelled_at` | timestamptz | Sí | Solo en `cancelado` |
| `cancelled_by_user_id` | uuid | Sí | FK → `users(id)`; obligatorio en `cancelado` |
| `cancellation_reason` | text | Sí | Obligatorio en `cancelado` (≥ 5 caracteres) |
| `updated_at` | timestamptz | No | Por trigger |

**Restricciones e integridad**

- `CHECK (amount_cents > 0)`; `CHECK ((status = 'cancelado') = (cancelled_at IS NOT NULL AND cancelled_by_user_id IS NOT NULL AND cancellation_reason IS NOT NULL))`; `CHECK (status <> 'cancelado' OR length(btrim(cancellation_reason)) >= 5)`.
- Trigger `expenses_immutable` rechaza `DELETE` y cualquier `UPDATE` que no sea `activo → cancelado` (una sola vez) con sus campos de cancelación; no se editan montos, fecha, categoría ni descripción (se cancela y se captura de nuevo, RN-TRX-05).
- Índices: `(tenant_id, expense_date)`; `(tenant_id, status, expense_date)`.

---

### 5.5 Pagos en línea

> Las tablas de este módulo existen para el pago completo con tarjeta mediante **Mercado Pago Checkout Pro** en la cuenta del negocio (modelo marketplace, OAuth). La plataforma nunca recibe, retiene ni dispersa fondos ni almacena datos de tarjeta: el formulario de tarjeta vive solo en el dominio del proveedor (alcance PCI SAQ A; RN-PAY-01). Las credenciales de la cuenta viven cifradas en `payment_account_secrets`; el resto de las tablas solo guarda identificadores, montos, estados, comisión del proveedor y, si el proveedor los devuelve, marca y últimos cuatro dígitos.

#### `payment_accounts` — cuenta de Mercado Pago conectada por negocio

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `provider` | payment_provider | No | `mercado_pago` (el enum deja espacio a otros proveedores) |
| `provider_user_id` | text | No | Identificador del cobrador en el proveedor (`collector_id` / `user_id`); resuelve el webhook a un negocio |
| `provider_nickname` | text | Sí | Nombre o correo parcial que el panel muestra como “Cuenta conectada: …” |
| `status` | payment_account_status | No | `conectada` o `desconectada` |
| `connected_at` | timestamptz | No | `now()` |
| `connected_by_user_id` | uuid | No | FK → `users(id)`; dueño |
| `disconnected_at` | timestamptz | Sí | Solo en `desconectada` |
| `disconnected_by_user_id` | uuid | Sí | FK → `users(id)`; solo en `desconectada` |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones:

- Índice único parcial `(tenant_id, provider) WHERE status = 'conectada'`: una sola cuenta conectada por negocio y proveedor. Índice único parcial `(provider, provider_user_id) WHERE status = 'conectada'`: una cuenta de cobro del proveedor no puede estar conectada simultáneamente a dos negocios (evita que un webhook se atribuya al negocio equivocado); la reconexión del mismo negocio reutiliza la fila y la reconexión por otro negocio exige desconectar primero.
- `CHECK ((status = 'conectada') = (disconnected_at IS NULL AND disconnected_by_user_id IS NULL))`; `CHECK (disconnected_at IS NULL OR disconnected_at >= connected_at)`.
- Al desconectar: `status = 'desconectada'`, se conservan `connected_at`/`connected_by_user_id` como historial, se **elimina la fila** de `payment_account_secrets` (las credenciales se invalidan y dejan de existir en la base; el `access_token_enc` no admite valor vacío) y se apaga `tenants.online_payment_enabled` en la misma transacción. La desconexión se bloquea (función `disconnect_payment_account`) si hay citas en `pendiente_pago` o pagos en `reembolso_pendiente` (RN-PAY-07, HU-PAY-01).
- Activar `tenants.online_payment_enabled` exige cuenta `conectada` (trigger diferido en `tenants`); activar la cuenta (OAuth) exige que el usuario sea dueño y que el negocio cumpla los requisitos legales de publicación y pago (HU-PAY-01).
- RLS: el dueño lee y opera sus cuentas; recepción y profesional no tienen acceso. Las columnas de `provider_user_id` y `provider_nickname` no son secretos; los tokens viven aparte.

#### `payment_account_secrets` — credenciales OAuth cifradas (tabla separada)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `payment_account_id` | uuid | No | PK y FK → `payment_accounts(id)` |
| `tenant_id` | uuid | No | FK → `tenants(id)`; coherencia con la cuenta (trigger) |
| `access_token_enc` | bytea | No | Access token cifrado con AES-256-GCM; incluye nonce/tag en el formato interno |
| `refresh_token_enc` | bytea | Sí | Refresh token cifrado si el proveedor lo emite |
| `key_version` | smallint | No | Versión de la clave de cifrado (rotación); la clave nunca vive en la base |
| `token_expires_at` | timestamptz | Sí | Expiración del access token según el proveedor |
| `updated_at` | timestamptz | No | `now()` en cada escritura |

Restricciones: `CHECK (octet_length(access_token_enc) > 0)`; `CHECK (refresh_token_enc IS NULL OR octet_length(refresh_token_enc) > 0)`; `CHECK (key_version > 0)`. RLS activa y **sin políticas para el rol de aplicación**: solo las funciones `SECURITY DEFINER` de pagos (sección 9) leen o escriben esta tabla; `REVOKE ALL` al rol de aplicación. Los tokens nunca se copian a `audit_logs`, `email_outbox`, logs, respuestas HTTP ni código cliente (RNF-SEC-07). El descifrado ocurre solo en memoria, en el servidor, para llamar al proveedor.

#### `oauth_states` — estados OAuth de un solo uso

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `user_id` | uuid | No | FK → `users(id)`; dueño que inicia la conexión |
| `state_hash` | char(64) | No | Único; SHA-256 del parámetro `state`; nunca se guarda en claro |
| `expires_at` | timestamptz | No | `created_at + 10 minutos` |
| `consumed_at` | timestamptz | Sí | Se marca una sola vez al recibir el callback |
| `created_at` | timestamptz | No | `now()` |

Restricciones: `UNIQUE (state_hash)`; `CHECK (expires_at > created_at)`. El callback consume el estado con `UPDATE ... SET consumed_at = now() WHERE state_hash = $1 AND consumed_at IS NULL AND expires_at > now() RETURNING ...`; si no devuelve fila, se rechaza (CSRF o replay). Índice `(tenant_id, expires_at)` para la purga de estados vencidos (> 24 h). RLS por negocio; sin acceso de otros roles.

#### `checkout_sessions` — preferencias de Checkout Pro por intento de pago

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `appointment_id` | uuid | No | FK compuesta `(tenant_id, appointment_id)` → `appointments` |
| `provider` | payment_provider | No | `mercado_pago` |
| `provider_preference_id` | text | No | Único; id de la preferencia devuelto por el proveedor |
| `amount_cents` | bigint | No | 100 % del `appointments.list_price_cents` congelado al agendar; > 0 |
| `status` | checkout_status | No | `creada`, `aprobada`, `rechazada`, `abandonada`, `expirada` |
| `created_at` | timestamptz | No | `now()` |
| `expires_at` | timestamptz | No | Igual a `appointments.hold_expires_at` (el hold del horario) |

Restricciones:

- `UNIQUE (provider_preference_id)`; `UNIQUE (tenant_id, id)` para las FKs compuestas de `payments`.
- Índice único parcial `(tenant_id, appointment_id) WHERE status = 'creada'`: como máximo una preferencia viva por cita. Un reintento tras rechazo, abandono o expiración crea una fila nueva; las anteriores se conservan como historial.
- `CHECK (amount_cents > 0)`; `CHECK (expires_at > created_at)`; trigger diferido `checkout_session_amount_check`: `amount_cents = appointments.list_price_cents` de la cita.
- Transiciones: `creada → aprobada` (cuando el webhook aprueba un pago de esa preferencia), `creada → rechazada` (último intento rechazado o preferencia cancelada), `creada → abandonada` (el hold vence sin pago y el cliente no vuelve), `creada → expirada` (job de holds o expiración de la preferencia). `aprobada` es terminal. La sesión `aprobada` es la que referencia el pago aprobado; un pago aprobado exige `checkout_session_id` con estado `aprobada` (trigger diferido).
- RLS: lectura para dueño y recepción del negocio; escritura solo por el servidor (funciones de reserva y webhook).

#### `payments` — pagos notificados por el proveedor

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `appointment_id` | uuid | No | FK compuesta `(tenant_id, appointment_id)` → `appointments` |
| `payment_account_id` | uuid | No | FK compuesta `(tenant_id, payment_account_id)` → `payment_accounts`; cuenta que recibió el dinero |
| `checkout_session_id` | uuid | No | FK compuesta `(tenant_id, checkout_session_id)` → `checkout_sessions` |
| `provider` | payment_provider | No | `mercado_pago` |
| `provider_payment_id` | text | No | Id del pago en el proveedor; único con `provider` (idempotencia) |
| `status` | payment_status | No | `pendiente`, `aprobado`, `rechazado`, `reembolsado`, `reembolso_pendiente`, `contracargo` |
| `amount_cents` | bigint | No | Monto aprobado o intentado en MXN; > 0 |
| `currency` | char(3) | No | `MXN` (`CHECK`) |
| `processing_fee_cents` | bigint | Sí | Comisión del proveedor informada al aprobar; ≥ 0; `NULL` en pagos no aprobados; la absorbe el negocio (D-19) |
| `card_brand` | text | Sí | Marca devuelta por el proveedor (p. ej. `visa`), si existe |
| `card_last4` | char(4) | Sí | Últimos cuatro dígitos devueltos por el proveedor, si existen; `^[0-9]{4}$` |
| `approved_at` | timestamptz | Sí | Fecha/hora UTC de aprobación = `charged_at` de la transacción creada |
| `rejected_at` | timestamptz | Sí | Solo en `rechazado` |
| `refunded_at` | timestamptz | Sí | Solo en `reembolsado` |
| `chargeback_at` | timestamptz | Sí | Solo en `contracargo` |
| `transaction_id` | uuid | Sí | FK compuesta `(tenant_id, transaction_id)` → `transactions`; única; obligatoria en `aprobado`; `NULL` en `pendiente`, `rechazado` y en los pagos sin transacción (aprobación tardía sin horario, cobro duplicado o el contracargo de esos pagos) |
| `created_at` / `updated_at` | timestamptz | No | — |

**Restricciones e integridad**

- `UNIQUE (provider, provider_payment_id)`: un pago del proveedor se guarda una sola vez aunque el webhook llegue repetido o en desorden (idempotencia, RN-PAY-04).
- `UNIQUE (tenant_id, transaction_id)` (índice único parcial `WHERE transaction_id IS NOT NULL`): una transacción no puede ser referenciada por dos pagos; un pago aprobado tiene exactamente una transacción.
- Índice único parcial `(tenant_id, appointment_id) WHERE status = 'aprobado' OR (status = 'reembolso_pendiente' AND transaction_id IS NOT NULL)`: como máximo un pago vivo con transacción por cita. Un cobro duplicado se registra en `reembolso_pendiente` sin transacción y se reembolsa con motivo `cobro_duplicado`.
- `CHECK (amount_cents > 0 AND currency = 'MXN')`; `CHECK (processing_fee_cents IS NULL OR processing_fee_cents >= 0)`; `CHECK ((card_brand IS NULL) = (card_last4 IS NULL))`; `CHECK (card_last4 IS NULL OR card_last4 ~ '^[0-9]{4}$')`.
- Coherencia estado/fechas: `rejected_at`, `refunded_at` y `chargeback_at` son obligatorios únicamente en su respectivo estado. `approved_at` y `processing_fee_cents` se conservan desde la aprobación, incluso tras un reembolso o contracargo. `CHECK (status <> 'aprobado' OR transaction_id IS NOT NULL)`: aprobar exige una transacción; reembolsar o recibir un contracargo conserva la referencia original, incluso si era `NULL` por cobro duplicado o aprobación tardía.
- Trigger `payments_transition_guard` (BEFORE UPDATE): solo permite las transiciones `pendiente → aprobado | rechazado`, `aprobado → reembolso_pendiente | reembolsado | contracargo`, `reembolso_pendiente → reembolsado | contracargo` (si un intento de reembolso falla, el pago permanece en `reembolso_pendiente` y se reintenta; no vuelve a `aprobado`); `rechazado`, `reembolsado` y `contracargo` son terminales. Un pago en `reembolso_pendiente` puede pasar directo a `reembolsado` cuando la API del proveedor confirma el reembolso en la misma llamada. Prohíbe modificar `provider_payment_id`, `amount_cents`, `currency`, `appointment_id`, `payment_account_id`, `checkout_session_id`, `approved_at`. `processing_fee_cents` solo se fija al aprobar y no cambia. `card_brand`/`card_last4` solo al aprobar. `transaction_id` solo se fija en la misma transacción de aprobación y no cambia.
- **Alta directa en `reembolso_pendiente` (sin transición):** el sistema puede insertar un pago directamente en `reembolso_pendiente` (con `approved_at` y comisión) solo cuando el cobro debe reembolsarse sin crear transacción: aprobación tardía sin horario libre o cobro duplicado. El trigger diferido `payments_refund_without_transaction_check` exige que un pago `reembolso_pendiente`/`reembolsado` con `transaction_id NULL` tenga un `payment_refunds` vigente por el 100 % y que, si es aprobación tardía, la cita esté `cancelada` con motivo `pago_no_completado`. Ningún otro pago puede insertarse ya aprobado.
- **Efecto atómico de la aprobación (RN-PAY-06, HU-PAY-03):** en una sola transacción de base de datos, la función de procesamiento del webhook: (1) inserta/actualiza el pago a `aprobado` con `approved_at` y comisión; (2) marca `checkout_sessions.status = 'aprobada'`; (3) pasa la cita de `pendiente_pago` a `confirmada` (o de `cancelada` por `pago_no_completado` a `confirmada` si el horario sigue libre); (4) crea `transactions` (método `pago_en_linea`, `charged_at = approved_at`, `charged_amount_cents = amount_cents`, propina 0, snapshots de la cita y comisión del profesional vigente) con su línea; (5) fija `payments.transaction_id`. Si la aprobación es tardía y el horario ya está ocupado, el pago se registra en `reembolso_pendiente` sin transacción y se crea `payment_refunds` con motivo `aprobacion_tardia` (el reembolso sigue el flujo de la sección 5.5). Cualquier fallo revierte todo y el evento queda para reintento.
- **Efecto de reembolso y contracargo:** al cancelarse una cita pagada dentro de la política (RN-PAY-05), en la misma transacción: la cita pasa a `cancelada`, se inserta `payment_refunds` en `pendiente` con el 100 % del monto, el pago pasa a `reembolso_pendiente`, la transacción se cancela con `cancellation_actor = 'sistema'`, `cancellation_reason_code = 'reembolso'` y se encola el correo `confirmacion_reembolso`. En la aprobación tardía sin horario y en el cobro duplicado el reembolso se crea sin transacción (pago ya en `reembolso_pendiente`). Cuando el proveedor confirma el reembolso (webhook o respuesta de la API), el pago pasa a `reembolsado` con `refunded_at` y el reembolso a `completado`. Un **contracargo** notificado por el proveedor pasa el pago a `contracargo` con `chargeback_at`, cancela la transacción asociada (si existe) con motivo `contracargo` y actor `sistema`, y deja la cita `cancelada` si estaba `confirmada` o `completada` si ya se había completado (no existe transición `completada → cancelada`; MD-02). Si el pago no tiene transacción (aprobación tardía sin horario o cobro duplicado), pasa a `contracargo` con `transaction_id NULL`, sin transacción que cancelar y con la cita ya `cancelada`.
- La comisión de procesamiento (`processing_fee_cents`) se resta solo en la utilidad estimada y se cuenta en el periodo de `approved_at`; si el pago está `reembolsado` (reembolso total), deja de contar (RN-ANA-02). Un pago `contracargo` no cuenta como ingreso ni como comisión (su transacción está cancelada). Un pago sin transacción (aprobación tardía sin horario o cobro duplicado) no suma ingreso ni comisión de procesamiento.
- RLS y roles: aislamiento por `tenant_id`. Dueño y recepción pueden leer pagos de su negocio (HU-PAY-07); el profesional solo ve el estado de pago de sus propias citas a través de la vista `v_appointment_payment_status` (sin montos ni comisión). La escritura solo ocurre por funciones del servidor/webhook; ningún rol del panel puede modificar pagos. Las exportaciones y respuestas nunca incluyen tokens ni datos de tarjeta más allá de marca y últimos 4.

**Índices:** `(provider, provider_payment_id)` único; `(tenant_id, appointment_id)`; `(tenant_id, status, approved_at)` (analítica de comisiones y conciliación); `(tenant_id, approved_at)`; parcial `(tenant_id, approved_at) WHERE status IN ('aprobado', 'reembolso_pendiente')`; único parcial de pago vivo por cita; `(tenant_id, checkout_session_id)`.

#### `payment_refunds` — reembolsos totales (uno por pago)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | No | FK → `tenants(id)` |
| `payment_id` | uuid | No | FK compuesta `(tenant_id, payment_id)` → `payments`; único: un solo reembolso por pago en el MVP |
| `amount_cents` | bigint | No | Igual a `payments.amount_cents` (reembolso total; lo valida trigger diferido) |
| `reason` | refund_reason | No | `cancelacion_cliente`, `cancelacion_negocio`, `aprobacion_tardia` |
| `status` | refund_status | No | `pendiente`, `procesando`, `completado`, `fallido` |
| `attempts` | smallint | No | 0 por defecto; incrementa en cada intento de llamada al proveedor |
| `next_retry_at` | timestamptz | Sí | Siguiente reintento con retroceso exponencial mientras esté pendiente o fallido |
| `last_error` | text | Sí | Último error del proveedor (sin secretos ni datos de tarjeta) |
| `provider_refund_id` | text | Sí | Id del reembolso en el proveedor; único cuando existe |
| `requested_by_user_id` | uuid | Sí | FK → `users(id)`; `NULL` si lo originó el sistema (cancelación en línea, aprobación tardía o cobro duplicado) |
| `created_at` | timestamptz | No | `now()` |
| `completed_at` | timestamptz | Sí | Solo en `completado` |
| `updated_at` | timestamptz | No | Por trigger |

**Restricciones e integridad**

- `UNIQUE (tenant_id, payment_id)`; índice único parcial `(provider_refund_id) WHERE provider_refund_id IS NOT NULL` (idempotencia de la confirmación del proveedor; si en el futuro hay más de un proveedor se añade `provider`).
- `CHECK (amount_cents > 0 AND attempts >= 0)`; `CHECK ((status = 'completado') = (completed_at IS NOT NULL))`; `CHECK (completed_at IS NULL OR completed_at >= created_at)`; `CHECK (status IN ('pendiente', 'fallido') OR provider_refund_id IS NOT NULL)` (una vez aceptado por el proveedor, el id existe).
- Trigger diferido `payment_refunds_amount_check`: `amount_cents = payments.amount_cents` del pago referenciado; el reembolso solo puede crearse para un pago en estado `aprobado`, `reembolso_pendiente` o `reembolsado`; si el pago ya tiene un reembolso `completado`, no se modifica. Transiciones: `pendiente → procesando → completado | fallido`; `fallido → pendiente | procesando` (reintento con nueva programación en `next_retry_at`); `completado` es terminal. Los reintentos actualizan la misma fila (idempotencia por `payment_id` y `provider_refund_id`).
- Flujo operativo: job `process_refunds` (al menos cada minuto) toma reembolsos `pendiente`/`fallido` con `next_retry_at <= now()`, llama a la API del proveedor con el token descifrado, guarda `provider_refund_id` y pasa a `procesando`; el webhook de reembolso (o la respuesta síncrona) confirma `completado`, actualiza el pago a `reembolsado` y encola el correo de confirmación. Tras N intentos fallidos, el dueño ve una alerta en el panel (HU-PAY-05).
- RLS: lectura para dueño y recepción del negocio; escritura solo por funciones del servidor/webhook.

**Índices:** único `(tenant_id, payment_id)`; parcial `(next_retry_at) WHERE status IN ('pendiente', 'procesando', 'fallido')`; `(tenant_id, status)`; único parcial de `provider_refund_id`.

#### `webhook_events` — eventos del proveedor (tabla de plataforma)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | bigint identity | No | PK |
| `provider` | payment_provider | No | `mercado_pago` |
| `provider_event_id` | text | No | Id del evento en el proveedor; único con `provider` (idempotencia) |
| `event_type` | text | No | Tipo de notificación del proveedor (p. ej. `payment.updated`) |
| `tenant_id` | uuid | Sí | FK → `tenants(id)`; negocio resuelto por la cuenta de cobro; `NULL` si no se pudo resolver |
| `payload` | jsonb | No | **Saneado**: solo ids, tipo, estado, fechas, montos y comisión del proveedor; sin datos de tarjeta, sin PII innecesaria; `'{}'` si la firma no fue válida |
| `signature_valid` | boolean | No | Resultado de la verificación de firma |
| `status` | webhook_status | No | `recibido`, `procesado`, `ignorado`, `error` |
| `attempts` | smallint | No | 0 por defecto |
| `last_error` | text | Sí | Último error de procesamiento (sin secretos) |
| `received_at` | timestamptz | No | `now()` |
| `processed_at` | timestamptz | Sí | Solo en `procesado` o `ignorado` |
| `next_retry_at` | timestamptz | Sí | Reintento con retroceso para `recibido`/`error` |

**Restricciones e integridad**

- `UNIQUE (provider, provider_event_id)`.
- `CHECK (attempts >= 0)`; `CHECK (signature_valid OR payload = '{}'::jsonb)`; `CHECK ((status IN ('procesado', 'ignorado')) = (processed_at IS NOT NULL))`.
- El endpoint público del webhook **no escribe directamente** en tablas: verifica la firma (según la especificación vigente del proveedor), rechaza con 401/403 las firmas inválidas (solo se registra la métrica y, si acaso, una fila con `signature_valid = false`, `payload = '{}'`, `status = 'ignorado'`), y para eventos válidos llama a la función `SECURITY DEFINER process_webhook_event(...)` que: inserta el evento con `ON CONFLICT (provider, provider_event_id) DO NOTHING` (si ya existe y está procesado, termina); resuelve `tenant_id` por la cuenta de cobro (`payment_accounts.provider_user_id`); si no hay cuenta conectada, lo marca `ignorado`; si lo hay, aplica el efecto de la sección de `payments` en una sola transacción y marca `procesado`. Un fallo deja `status = 'error'`, incrementa `attempts` y programa `next_retry_at`; el proveedor también reintenta. El procesamiento es idempotente y tolera eventos duplicados y fuera de orden (un `payment.updated` con estado menos avanzado que el ya guardado no retrocede el pago).
- **Implementación local (0011–0012):** el endpoint verifica la firma del proveedor y una firma propia del negocio en `notification_url`. `app.notificar_mp` persiste el aviso en `app.avisos_mp` o registra `ignorado` si ya no hay cuenta conectada. El negocio firmado selecciona la cuenta candidata; el worker consulta al proveedor, contrasta `collector_id` con `provider_user_id` y verifica preferencia, cita, importe, moneda y tarjeta antes de llamar a `process_webhook_event`. La clave normalizada es `mp:<pago>:<estado>` para unificar webhook y conciliación. El aviso conserva los fallos de consulta o validación; tras persistir el evento, sus reintentos corresponden a `webhook_events`.
- Retención: al menos 90 días para diagnóstico y conciliación (job de purga); no contiene datos de tarjeta ni PII de contacto.
- **RLS y permisos:** tabla de plataforma sin política para el rol de aplicación (`REVOKE ALL`); solo la función `process_webhook_event` (propietario `SECURITY DEFINER` restringido), el worker de reintentos y las métricas operativas acceden. Ningún miembro de un negocio puede leerla. Índices: único `(provider, provider_event_id)`; `(tenant_id, received_at)`; parcial `(status, next_retry_at) WHERE status IN ('recibido', 'error')`; `(provider, event_type)`.

---

### 5.6 Operación

#### `email_outbox` — cola de correo transaccional (outbox)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `tenant_id` | uuid | Sí | FK → `tenants(id)`; `NULL` en correos de plataforma (p. ej. respuesta ARCO a un usuario de plataforma, aviso de vulneración a usuarios de plataforma, recuperación de contraseña de un operador) |
| `appointment_id` | uuid | Sí | FK compuesta `(tenant_id, appointment_id)` → `appointments`; solo en correos de cita |
| `recipient_email` | citext | No | Destinatario; se elimina si el cliente se anonimiza (`suprimido`) |
| `template` | notification_template | No | `confirmacion_cita`, `cancelacion_cita`, `reprogramacion_cita`, `recordatorio_cita`, `invitacion_usuario`, `recuperacion_contrasena`, `confirmacion_reembolso`, `respuesta_arco`, `aviso_vulneracion` |
| `payload` | jsonb | No | `'{}'` por defecto; **solo referencias y datos de renderizado**: ids, nombre comercial, servicio, fechas, montos, folio, enlaces públicos; nunca tokens, contraseñas, credenciales ni datos de tarjeta (RNF-PRIV-05) |
| `idempotency_key` | text | No | Único; evita correos duplicados (p. ej. `cita:{appointment_id}:{template}`, `refund:{payment_id}`, `arco:{arco_request_id}:{evento}`) |
| `status` | email_status | No | `pendiente`, `enviando`, `enviado`, `fallido`, `suprimido` |
| `attempts` | smallint | No | 0 por defecto |
| `next_attempt_at` | timestamptz | No | `now()` por defecto; retroceso exponencial en fallos |
| `last_error` | text | Sí | Último error del proveedor de correo (sin PII ni secretos) |
| `provider_message_id` | text | Sí | Id del mensaje en el proveedor de correo |
| `created_at` | timestamptz | No | `now()` |
| `sent_at` | timestamptz | Sí | Solo en `enviado` |

**Restricciones e integridad**

- `UNIQUE (idempotency_key)`; `CHECK (length(btrim(recipient_email::text)) > 0)`; `CHECK (attempts >= 0)`; `CHECK ((status = 'enviado') = (sent_at IS NOT NULL))`; `CHECK (status <> 'enviado' OR provider_message_id IS NOT NULL)`; `CHECK (tenant_id IS NOT NULL OR appointment_id IS NULL)`.
- El correo de confirmación es el **comprobante de la transacción** (RN-LEG-05; D-25): la plantilla `confirmacion_cita` incluye folio, identidad legal del negocio, servicio, profesional, fecha/hora con zona, duración, monto total con “IVA incluido”, método de pago, referencia del proveedor si aplica, política de cancelación/reembolso, enlace de gestión, enlace al aviso de privacidad y canal de reclamaciones. `cancelacion_cita` y `confirmacion_reembolso` incluyen el monto reembolsado y la política. `respuesta_arco` se usa para respuestas del negocio a solicitudes ARCO y `aviso_vulneracion` para la plantilla que el negocio envía a sus clientes o la plataforma a sus usuarios (HU-LEG-04/05).
- **Enlace de gestión sin token en claro:** el enlace de `confirmacion_cita`/`cancelacion_cita`/`reprogramacion_cita`/`recordatorio_cita` se renderiza en el worker con el token de gestión derivado de forma determinista (`HMAC-SHA-256(appointment_id, clave del servidor)` con versiones de clave aceptadas); en la base solo se guarda su hash (`appointments.manage_token_hash`) y el worker lo recalcula al enviar. El token nunca se guarda en `payload` ni en logs. El worker borra `payload` (o lo deja en `'{}'`) después de enviar.
- El worker (`send_emails`) reclama filas con `UPDATE ... SET status = 'enviando' WHERE id IN (SELECT id FROM email_outbox WHERE status IN ('pendiente', 'fallido') AND next_attempt_at <= now() ORDER BY created_at LIMIT n FOR UPDATE SKIP LOCKED)`, envía por el proveedor transaccional y marca `enviado` o `fallido` con reintentos y límite de intentos. Un fallo definitivo se muestra en observabilidad y no bloquea la operación de negocio (RNF-INT-02/03).
- **Supresión:** al anonimizar un cliente (RN-LEG-02), sus correos pendientes o fallidos pasan a `suprimido`, se limpia `payload` y `recipient_email` se sustituye por un valor no identificable (`eliminado@invalid`). Los correos `enviado` con PII se purgan por retención (90 días desde `sent_at`; 30 días para fallidos/suprimidos desde `created_at`) mediante el job `purge_email_outbox`.
- RLS: las filas con `tenant_id` se aíslan por negocio; el dueño/operador puede consultar el estado en el panel solo como métrica; la escritura la hacen funciones del servidor (`enqueue_email` interna). Las filas de plataforma (`tenant_id IS NULL`) solo las crea el sistema mediante funciones `SECURITY DEFINER` y no son visibles para negocios.
- Índices: único `(idempotency_key)`; parcial `(status, next_attempt_at) WHERE status IN ('pendiente', 'fallido')`; `(tenant_id, created_at)`; `(appointment_id)`.

#### `audit_logs` — auditoría inmutable (append-only)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | bigint identity | No | PK |
| `tenant_id` | uuid | Sí | FK → `tenants(id)`; `NULL` en acciones de plataforma (incidentes, documentos, ARCO de usuarios de plataforma) |
| `actor_type` | actor_type | No | `usuario`, `cliente`, `sistema`, `operador_plataforma` |
| `actor_user_id` | uuid | Sí | FK → `users(id)`; `NULL` si `cliente` o `sistema` |
| `action` | text | No | Verbo en español snake_case (`cita.cancelada`, `transaccion.creada`, `cliente.anonimizado`, `aviso.publicado`, `arco.registrada`, `incidente.notificado`, etc.) |
| `entity_type` | text | No | Tabla o agregado afectado (`appointment`, `transaction`, `expense`, `client`, `privacy_notice_version`, `terms_version`, `arco_request`, `security_incident`, etc.) |
| `entity_id` | uuid | Sí | Id de la entidad afectada cuando aplica |
| `old_values` | jsonb | Sí | Valores anteriores permitidos; **nunca datos personales de clientes** (solo ids, estados, montos, versiones y nombres de campos) |
| `new_values` | jsonb | Sí | Valores nuevos permitidos, con la misma regla |
| `reason` | text | Sí | Motivo o detalle cuando aplica |
| `ip` | inet | Sí | IP del actor si aplica |
| `created_at` | timestamptz | No | `now()` |

Restricciones: índices `(tenant_id, created_at DESC)`, `(tenant_id, entity_type, entity_id)`, `(tenant_id, action)`, `(tenant_id, actor_user_id)`. Trigger `audit_logs_append_only` que rechaza `UPDATE` y `DELETE`. `old_values`/`new_values` se sanean en la función `write_audit_log` (se excluyen correo, teléfono, nombre, tokens, secretos y `payload` de correo); así la anonimización de un cliente no requiere reescribir la auditoría y la auditoría no se convierte en una copia de los datos personales. RLS: el dueño puede leer la auditoría de su negocio (HU-SEC-05); recepción y profesional no; las escrituras las hacen funciones del servidor y no hay escritura directa del rol de aplicación. Retención: se conserva en la bóveda restringida junto con los registros financieros por el plazo legal que confirme el contador (MD-07); las acciones de plataforma las conserva la plataforma con la misma regla.

---

### 5.7 Cumplimiento legal y datos personales (plataforma)

#### `platform_documents` — documentos versionados de la plataforma

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `doc_type` | platform_document_type | No | `aviso_privacidad` (plataforma como responsable de datos de usuarios y prospectos), `politica_cookies`, `terminos_plataforma`, `lista_subprocesadores` |
| `version` | text | No | Etiqueta de versión (p. ej. `2026-12-18`); única por tipo |
| `title` | text | No | Título visible |
| `body_md` | text | No | Contenido en Markdown, en español |
| `is_current` | boolean | No | `false` por defecto; único vigente por tipo |
| `published_at` | timestamptz | No | `now()` |
| `created_by_user_id` | uuid | Sí | FK → `users(id)`; `NULL` en documentos semilla creados por migración |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones e integridad:

- `UNIQUE (doc_type, version)`; índice único parcial `(doc_type) WHERE is_current`; `CHECK (length(btrim(title)) > 0 AND length(btrim(body_md)) > 0)`.
- Versiones inmutables: trigger `platform_documents_immutable` permite `UPDATE` únicamente de `is_current` (para marcar la anterior como no vigente) y rechaza `DELETE`; publicar una nueva versión (`publish_platform_document`) marca la anterior no vigente y la nueva vigente en la misma transacción. Las versiones se pueden redactar/editar antes de `published_at` a través de la función de publicación; una vez publicadas no cambian.
- Contenido mínimo exigido por tipo (validado en la función de publicación, no por el software en su fondo): `aviso_privacidad` con los seis elementos del art. 15 LFPDPPP, la lista de encargados/subprocesadores y la política de cookies; `lista_subprocesadores` con finalidad, datos tratados y país de ubicación; `politica_cookies` con el inventario de cookies esenciales y la ausencia de rastreadores; `terminos_plataforma` con las condiciones de uso del panel. El detalle y la revisión legal están en `docs/04` (V-01, V-04, V-10).
- **Orden de publicación y aceptación:** el usuario del panel acepta por separado el `aviso_privacidad` y los `terminos_plataforma` vigentes en su primer acceso (o cuando cambian de versión); la evidencia se guarda en `users.platform_privacy_notice_version/consent_at` y `users.platform_terms_version/accepted_at` y se detalla en `audit_logs` (con IP). HU-LEG-03.
- RLS y permisos: tabla de plataforma; lectura pública de los documentos vigentes (política de cookies, aviso, términos y lista de subprocesadores en URLs permanentes) a través de la vista `platform_public_documents` o de la función `get_platform_document(doc_type)`, que solo exponen filas con `is_current = true`; lectura de todas las versiones y escritura solo para operadores de plataforma (`users.is_platform_operator`) mediante la función de publicación; `REVOKE` de `INSERT/UPDATE/DELETE` directos al rol de aplicación. Validación con abogado antes de publicar en producción (V-01/V-04/V-10).

#### `security_incidents` — registro de vulneraciones e incidentes (plataforma)

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `id` | uuid | No | PK |
| `incident_code` | text | No | Único; formato `INC-AAAA-####` |
| `severity` | incident_severity | No | `baja`, `media`, `alta`, `critica` |
| `status` | incident_status | No | `abierto`, `contenido`, `cerrado` |
| `detected_at` | timestamptz | No | Cuándo se detectó |
| `occurred_at` | timestamptz | Sí | Cuándo ocurrió, si se conoce; puede ser anterior a la detección |
| `summary` | text | No | Resumen del incidente |
| `containment_measures` | text | Sí | Medidas de contención y erradicación adoptadas |
| `users_notified_at` | timestamptz | Sí | Cuándo se notificó a los usuarios de plataforma afectados (cuando la plataforma es responsable) |
| `closed_at` | timestamptz | Sí | Solo en `cerrado` |
| `postmortem` | text | Sí | Análisis posterior y acciones correctivas; obligatorio al cerrar |
| `created_by_user_id` | uuid | No | FK → `users(id)`; operador de plataforma que registra |
| `created_at` / `updated_at` | timestamptz | No | — |

Restricciones: `UNIQUE (incident_code)`; `CHECK (incident_code ~ '^INC-[0-9]{4}-[0-9]{4}$')`; `CHECK (occurred_at IS NULL OR occurred_at <= detected_at)`; `CHECK ((status = 'cerrado') = (closed_at IS NOT NULL))`; `CHECK (status <> 'cerrado' OR length(btrim(coalesce(postmortem, ''))) > 0)`; `CHECK (closed_at IS NULL OR closed_at >= detected_at)`; `CHECK (length(btrim(summary)) > 0)`. El estado avanza `abierto → contenido → cerrado` (el cierre exige `postmortem`); puede volver a `abierto`/`contenido` si se reabre, con registro en `audit_logs`.

RLS y permisos: tabla de plataforma **sin acceso para negocios**; solo operadores de plataforma (`is_platform_operator`) leen y escriben a través de las funciones de incidentes, y cada acción queda en `audit_logs`. `REVOKE ALL` al rol de aplicación; el panel de negocio no la consulta. La notificación a los negocios afectados se realiza mediante `security_incident_tenants`. Retención: el registro se conserva como evidencia de cumplimiento; no contiene PII de titulares (solo la referencia a los negocios afectados y el resumen de datos afectados).

#### `security_incident_tenants` — negocios afectados por un incidente y notificación

| Columna | Tipo | Nulo | Notas |
|---|---|:---:|---|
| `incident_id` | uuid | No | PK compuesta y FK → `security_incidents(id)` |
| `tenant_id` | uuid | No | PK compuesta y FK → `tenants(id)` |
| `affected_data_summary` | text | No | Qué datos del negocio se vieron afectados (p. ej. “nombre y teléfono de clientes; sin datos de pago”) |
| `owner_notified_at` | timestamptz | Sí | Cuándo se notificó al dueño del negocio (correo y/o panel) |
| `notified_by_user_id` | uuid | Sí | FK → `users(id)`; operador que notificó o `NULL` si lo hizo el sistema |
| `notification_channel` | text | Sí | `correo`, `panel`, `telefono`, `presencial`, `otro` (catálogo en aplicación) |
| `client_notification_confirmed_at` | timestamptz | Sí | Cuándo el negocio confirma haber informado a sus clientes afectados (art. 19 LFPDPPP) |
| `created_at` | timestamptz | No | `now()` |

Restricciones e integridad:

- `PRIMARY KEY (incident_id, tenant_id)`; `CHECK (length(btrim(affected_data_summary)) > 0)`; `CHECK ((owner_notified_at IS NULL) = (notification_channel IS NULL))`; `CHECK (notified_by_user_id IS NULL OR owner_notified_at IS NOT NULL)`; `CHECK (client_notification_confirmed_at IS NULL OR owner_notified_at IS NOT NULL AND client_notification_confirmed_at >= owner_notified_at)`.
- Flujo (HU-LEG-05, RN-LEG-06, RNF-PRIV-08): ante una vulneración confirmada que afecte datos personales, el operador registra el incidente y la lista de negocios afectados (y solo esos); la función `notify_incident_tenants(incident_id)` encola un correo `aviso_vulneracion` por negocio afectado (con idempotency key `incident:{incident_id}:tenant:{tenant_id}`), crea una alerta en el panel del dueño y fija `owner_notified_at` y `notification_channel = 'correo'` al encolar; si se notifica por otro canal, el operador lo registra. El negocio marca `client_notification_confirmed_at` al informar a sus clientes. Si la plataforma es responsable (usuarios del panel), el operador marca `users_notified_at` y la función `notify_incident_platform_users(incident_id)` encola los correos `aviso_vulneracion` a los usuarios afectados.
- RLS: el negocio solo puede leer sus propias filas (`tenant_id` de la sesión) y actualizar únicamente `client_notification_confirmed_at` mediante la función `confirm_client_notification(incident_id)`; las columnas de notificación de la plataforma solo las escriben operadores de plataforma mediante funciones `SECURITY DEFINER`; el negocio nunca ve incidentes de otros negocios ni el detalle de `security_incidents` no notificado. Índice `(tenant_id, created_at DESC)`.
- Retención: se conserva como evidencia de cumplimiento (plazo legal a confirmar en V-07); el resumen de datos afectados no debe incluir PII de titulares.

---

## 6. Integridad, restricciones y triggers (resumen)

Las reglas críticas no dependen solo de la aplicación: viven en la base de datos y se prueban con pruebas de integración que intentan violarlas directamente.

| Regla | Mecanismo | Tablas |
|---|---|---|
| Aislamiento entre negocios | `tenant_id NOT NULL`, llaves foráneas compuestas `(tenant_id, id)` y RLS forzada | todas las de negocio |
| Sin traslapes de citas activas | Restricción de exclusión GiST sobre `(tenant_id, professional_id, tstzrange(starts_at, ends_at, '[)'))` con `WHERE status IN ('pendiente_pago','pendiente','confirmada')` | `appointments` |
| Una transacción activa por cita | Índice único parcial `(tenant_id, appointment_id) WHERE status = 'activa' AND appointment_id IS NOT NULL` | `transactions` |
| Un pago vivo por cita; un pago por transacción | Índices únicos parciales y `UNIQUE (tenant_id, transaction_id)` | `payments` |
| Idempotencia de webhooks y reembolsos | `UNIQUE (provider, provider_event_id)`; `UNIQUE (tenant_id, payment_id)`; único parcial de `provider_refund_id` | `webhook_events`, `payment_refunds` |
| Importes no negativos y derivados | `CHECK` de montos, `charged = lista − descuento`, `direct_cost = insumos + comisión` | `transactions`, `transaction_lines`, `expenses`, `payments` |
| Suma de líneas = cabecera | Trigger diferido `transaction_lines_sum_check` | `transactions`, `transaction_lines` |
| Pago en línea ↔ transacción ↔ cita | Triggers diferidos `transactions_online_payment_check`, `checkout_session_amount_check` y efecto atómico de aprobación | `payments`, `transactions`, `appointments`, `checkout_sessions` |
| Requisitos legales para publicar y cobrar en línea | Trigger diferido `tenants_legal_publish_check` (identidad legal, aviso y términos vigentes; cuenta conectada para pago en línea) y `privacy_notice_legal_identity_check` | `tenants`, `privacy_notice_versions`, `terms_versions`, `payment_accounts` |
| Consentimientos evidenciados y separados | `CHECK` de `appointments` + trigger `appointments_payment_consent_check` (condiciones de pago y consentimiento financiero cuando hay pago en línea) | `appointments` |
| Máquina de estados de la cita | Trigger `appointments_transition_guard` (solo transiciones de RN-AGE-02; excepción de pago tardío solo por sistema) | `appointments` |
| Inmutabilidad de historial | Triggers que rechazan `DELETE` y `UPDATE` no permitidos: `transactions_immutable`, `transaction_lines_immutable`, `expenses_immutable`, `appointment_status_history_append_only`, `audit_logs_append_only`, `privacy_notice_versions_immutable`, `terms_versions_immutable`, `platform_documents_immutable` | varias |
| Plazos ARCO coherentes | `CHECK` de estados/fechas y cálculo en dominio con calendario de días hábiles | `arco_requests` |
| Un solo documento vigente por tipo/negocio | Índice único parcial `WHERE is_current` | `privacy_notice_versions`, `terms_versions`, `platform_documents` |
| Credenciales de pago aisladas | Tabla sin acceso directo del rol de aplicación; solo funciones `SECURITY DEFINER`; cifrado AES-256-GCM con clave fuera de la base | `payment_account_secrets` |

Ninguna tabla usa `ON DELETE CASCADE`. Los borrados permitidos son limitados (registros sin historial, filas de trabajo vencidas como `oauth_states` o `webhook_events` antiguos) y los procesos de retención se ejecutan con funciones auditadas, nunca con borrado libre del rol de aplicación.

---

## 7. Vistas y objetos de lectura

| Objeto | Tipo | Propósito |
|---|---|---|
| `storefront` | Vista | Negocios visibles: `is_active AND is_published`, identidad legal completa (`legal_name`, `rfc`, `address_text`, `phone`, `contact_email`), aviso vigente con `summary_md` y `body_md`, términos vigentes, al menos un servicio activo y un profesional activo con horario. Expone solo columnas públicas; el backend la consulta por `slug`. |
| `public_booking_catalog` | Vista | Servicios activos, profesionales activos que los ofrecen y horarios semanales del negocio público; nunca expone comisiones, costos ni correos de usuarios. |
| `public_terms` / `public_privacy_notice` | Vistas | Versión vigente de `terms_versions.summary_md`/`body_md` y `privacy_notice_versions.summary_md`/`body_md` por negocio publicado, para `/b/{slug}/terminos` y `/b/{slug}/aviso-de-privacidad`. |
| `platform_public_documents` | Vista | Documentos vigentes de `platform_documents` (`is_current`) para las URLs públicas de la plataforma. |
| `v_active_transactions` | Vista (`security_invoker`) | Transacciones activas con sus columnas derivadas; hereda RLS y sirve de base al libro de movimientos y a la analítica. |
| `v_appointment_payment_status` | Vista (`security_invoker`) | Estado de pago de cada cita (sin montos ni comisión) para el profesional y la agenda. |
| `v_arco_due` | Vista (`security_invoker`) | Solicitudes ARCO abiertas con `response_due_at`, `extended_due_at` y `effective_due_at`, días hábiles restantes (calculados en la aplicación) y marca de vencida; alimenta las alertas de HU-LEG-04. |
| `v_refunds_pending` | Vista (`security_invoker`) | Reembolsos en `pendiente`/`procesando`/`fallido` con su cita, pago y siguiente reintento; alimenta la alerta del panel. |

Todas las vistas de negocio se crean con `WITH (security_invoker = true)` (PostgreSQL 15+) para que la RLS del usuario que consulta se aplique; las vistas públicas (`storefront`, catálogo y documentos) se leen solo desde el servidor con consultas parametrizadas por slug y no conceden acceso directo al rol anónimo de la base. Las métricas y agregados se calculan con las consultas de la sección 8, siempre acotadas por `tenant_id`.

---

## 8. Consultas de analítica (referencia)

Los cálculos de RN-ANA-02 se implementan con estas consultas base (siempre parametrizadas por `tenant_id`; el periodo se convierte con `tenants.timezone`, nunca con `now()::date`).

**Resumen mensual (dashboard, HU-ANA-01)**

```sql
-- $1 = tenant_id, $2 = cualquier instante del mes a consultar (timestamptz)
WITH b AS (
  SELECT
    (date_trunc('month', $2 AT TIME ZONE t.timezone) AT TIME ZONE t.timezone) AS start_at,
    ((date_trunc('month', $2 AT TIME ZONE t.timezone) + interval '1 month') AT TIME ZONE t.timezone) AS end_at,
    date_trunc('month', $2 AT TIME ZONE t.timezone)::date AS start_date,
    (date_trunc('month', $2 AT TIME ZONE t.timezone) + interval '1 month')::date AS end_date
  FROM tenants t
  WHERE t.id = $1
),
tx AS (
  SELECT coalesce(sum(charged_amount_cents), 0) AS income_cents,
         count(*) FILTER (WHERE charged_amount_cents > 0) AS ticket_count,
         coalesce(sum(direct_cost_cents), 0) AS direct_cost_cents
  FROM transactions, b
  WHERE tenant_id = $1 AND status = 'activa'
    AND charged_at >= b.start_at AND charged_at < b.end_at
),
ex AS (
  SELECT coalesce(sum(amount_cents), 0) AS expenses_cents
  FROM expenses, b
  WHERE tenant_id = $1 AND status = 'activo'
    AND expense_date >= b.start_date AND expense_date < b.end_date
),
fees AS (
  SELECT coalesce(sum(processing_fee_cents), 0) AS processing_fees_cents
  FROM payments, b
  WHERE tenant_id = $1 AND status IN ('aprobado', 'reembolso_pendiente')
    AND transaction_id IS NOT NULL
    AND approved_at >= b.start_at AND approved_at < b.end_at
),
ap AS (
  SELECT count(*) AS completed_appointments
  FROM appointments, b
  WHERE tenant_id = $1 AND status = 'completada'
    AND starts_at >= b.start_at AND starts_at < b.end_at
)
SELECT tx.income_cents,
       CASE WHEN tx.ticket_count > 0
            THEN round(tx.income_cents::numeric / tx.ticket_count)::bigint END AS avg_ticket_cents,
       tx.ticket_count,
       ap.completed_appointments,
       ex.expenses_cents,
       fees.processing_fees_cents,
       tx.direct_cost_cents,
       (tx.income_cents - tx.direct_cost_cents - ex.expenses_cents - fees.processing_fees_cents) AS estimated_profit_cents
FROM tx, ex, fees, ap;
```

**Ganancia y margen por servicio (HU-ANA-02)**

```sql
SELECT l.service_id,
       max(l.concept_name) AS service_name,
       count(*) AS times_sold,
       sum(l.charged_amount_cents) AS income_cents,
       sum(l.direct_cost_cents) AS direct_cost_cents,
       sum(l.charged_amount_cents - l.direct_cost_cents) AS profit_cents,
       CASE WHEN sum(l.charged_amount_cents) > 0
            THEN round(100.0 * sum(l.charged_amount_cents - l.direct_cost_cents)
                       / sum(l.charged_amount_cents), 1) END AS margin_pct
FROM transactions t
JOIN transaction_lines l ON l.tenant_id = t.tenant_id AND l.transaction_id = t.id
WHERE t.tenant_id = $1 AND t.status = 'activa'
  AND t.charged_at >= $2 AND t.charged_at < $3
  AND l.line_type = 'servicio'
GROUP BY l.service_id
ORDER BY profit_cents DESC;
```

**Citas e ingresos por profesional (HU-ANA-03)**

```sql
WITH bounds AS (SELECT $2::timestamptz AS start_at, $3::timestamptz AS end_at),
ap AS (
  SELECT professional_id,
         count(*) FILTER (WHERE status = 'completada') AS completed_appointments,
         count(*) FILTER (WHERE status = 'cancelada') AS cancelled_appointments,
         count(*) FILTER (WHERE status = 'no_show') AS no_show_appointments
  FROM appointments, bounds
  WHERE tenant_id = $1 AND starts_at >= start_at AND starts_at < end_at
  GROUP BY professional_id
),
inc AS (
  SELECT professional_id,
         coalesce(sum(charged_amount_cents), 0) AS income_cents,
         coalesce(sum(commission_cents), 0) AS commission_cents,
         count(*) FILTER (WHERE charged_amount_cents > 0) AS sales_count
  FROM transactions, bounds
  WHERE tenant_id = $1 AND status = 'activa' AND type = 'servicio'
    AND charged_at >= start_at AND charged_at < end_at
  GROUP BY professional_id
)
SELECT p.id, p.display_name,
       coalesce(ap.completed_appointments, 0) AS completed_appointments,
       coalesce(ap.cancelled_appointments, 0) AS cancelled_appointments,
       coalesce(ap.no_show_appointments, 0) AS no_show_appointments,
       coalesce(inc.income_cents, 0) AS income_cents,
       coalesce(inc.commission_cents, 0) AS commission_cents,
       CASE WHEN coalesce(inc.sales_count, 0) > 0
            THEN round(inc.income_cents::numeric / inc.sales_count)::bigint END AS avg_ticket_cents
FROM professionals p
LEFT JOIN ap ON ap.professional_id = p.id
LEFT JOIN inc ON inc.professional_id = p.id
WHERE p.tenant_id = $1
ORDER BY p.display_name;
```

Notas: (a) las transacciones pagadas en línea cuentan en el mes de `charged_at` (= `approved_at`) y, si se cancelan por reembolso o contracargo, dejan de contar en ese mismo periodo; (b) la comisión de procesamiento solo suma pagos `aprobado` o `reembolso_pendiente` **con transacción** (`transaction_id IS NOT NULL`) en el periodo de `approved_at` y se resta únicamente en la utilidad estimada (un pago de aprobación tardía sin horario o cobro duplicado no tiene transacción y no suma ingreso ni comisión); (c) los gastos usan `expense_date` local contra los límites de fecha locales del negocio; (d) las citas completadas usan `starts_at` dentro del rango UTC equivalente al mes local.

---

## 9. Seguridad a nivel de fila (RLS) y funciones `SECURITY DEFINER`

### 9.1 Contexto de sesión

Cada transacción de la aplicación fija el contexto con `SET LOCAL` (se limpia automáticamente al terminar la transacción):

```sql
SET LOCAL app.tenant_id = '<uuid del negocio>';
SET LOCAL app.user_id = '<uuid del usuario>';
SET LOCAL app.is_platform_operator = 'on';  -- solo el backend de plataforma, nunca el panel de negocio
```

Las funciones auxiliares `app.current_tenant_id()`, `app.current_user_id()` y `app.is_platform_operator()` leen esos valores y devuelven `NULL`/`false` si no están fijados; una comparación con `NULL` no devuelve filas. Todas las tablas de negocio tienen `ALTER TABLE ... ENABLE ROW LEVEL SECURITY` y `FORCE ROW LEVEL SECURITY`; el rol de aplicación no es dueño de las tablas ni tiene `BYPASSRLS`.

### 9.2 Políticas por clase de tabla

| Tabla(s) | SELECT | INSERT / UPDATE / DELETE | Notas |
|---|---|---|---|
| Tablas de negocio con `tenant_id` (`services`, `professionals`, `professional_services`, `professional_schedules`, `tenant_closures`, `professional_blocks`, `clients`, `appointments`, `appointment_status_history`, `transactions`, `transaction_lines`, `expenses`, `payment_accounts`, `checkout_sessions`, `payments`, `payment_refunds`, `privacy_notice_versions`, `terms_versions`, `arco_requests`, `security_incident_tenants`) | `tenant_id = app.current_tenant_id()`; además, la aplicación restringe por rol (matriz 3.2): profesional solo sus citas, recepción sin gastos, etc. | `WITH CHECK (tenant_id = app.current_tenant_id())`; la escritura directa solo existe donde el rol lo permite (p. ej. el panel no escribe `payments` ni `transaction_lines`, lo hacen funciones) | Las políticas no sustituyen la autorización por rol: RLS aísla negocios; el backend autoriza acciones |
| `tenants` | Miembros del negocio (`id = app.current_tenant_id()`) | UPDATE solo por dueño y solo columnas de configuración; la identidad legal y la publicación pasan por funciones/trigger de validación | El sitio público no consulta `tenants` directo: usa `get_storefront(slug)` |
| `users` | Propio usuario o usuarios con membresía en el negocio actual | UPDATE solo del propio perfil y de las aceptaciones de documentos de plataforma; `is_platform_operator` no es actualizable por el rol de aplicación (`REVOKE UPDATE (is_platform_operator)` y trigger) | `password_hash` lo administra la capa de autenticación |
| `memberships`, `invitations` | Dueño del negocio; el propio usuario ve su membresía | Dueño, con reglas de último dueño activo | `sessions`, `password_reset_tokens`, `oauth_states`: solo el propio usuario o el servidor de autenticación (dueño de las filas) |
| `clients` | Dueño y recepción del negocio | Dueño y recepción; la anonimización solo el dueño mediante `anonymize_client` | El borrado físico no está permitido |
| `audit_logs` | Dueño del negocio (filas de su `tenant_id`) | Sin INSERT/UPDATE/DELETE directos: escritura con `write_audit_log` (`SECURITY DEFINER`); append-only | Las filas de plataforma no son visibles para negocios |
| `email_outbox` | Sin acceso directo del panel a `payload`/`recipient_email`; el dueño consulta la vista `v_email_status` (plantilla, estado, fechas) | Escritura con `enqueue_email` y el worker del servidor; `suprimido` y purga con funciones del sistema | Las filas de plataforma (`tenant_id IS NULL`) solo las crea el sistema |
| `payment_account_secrets` | Sin políticas para el rol de aplicación (deny-all) | Solo funciones de pagos (`SECURITY DEFINER`) | `REVOKE ALL` al rol de aplicación |
| `webhook_events`, `platform_documents`, `security_incidents` | Sin acceso directo del rol de aplicación; funciones y vistas específicas (`get_platform_document`, `platform_public_documents`, funciones de operador de plataforma) | Solo funciones `SECURITY DEFINER` que verifican `app.is_platform_operator()` o el worker de pagos y registran auditoría | `REVOKE ALL`; los negocios solo ven sus filas de `security_incident_tenants` |

### 9.3 Funciones `SECURITY DEFINER`

Todas se crean con `SET search_path = pg_catalog, public`, sin SQL dinámico, con validaciones explícitas de parámetros y con `EXECUTE` revocado de `PUBLIC` y concedido solo al rol que las usa. Cada una deja rastro en `audit_logs` cuando modifica datos.

| Ámbito | Funciones (nombre orientativo) | Qué garantizan |
|---|---|---|
| Contexto | `app.current_tenant_id()`, `app.current_user_id()`, `app.is_platform_operator()` | Lectura segura de la sesión; nunca lanzan error por variable vacía |
| Límite público | `get_storefront(slug)`, `get_public_booking_catalog(slug)`, `get_public_terms(slug)`, `get_public_privacy_notice(slug)`, `get_platform_document(doc_type)` | Solo exponen negocio activo y publicado con requisitos legales completos y documentos vigentes; solo columnas públicas; no aceptan `tenant_id` ni SQL dinámico |
| Reserva pública | `create_public_booking(...)`, `get_appointment_by_token(token_hash)`, `cancel_or_reschedule_by_token(...)` | Resuelven negocio por slug, validan versiones vigentes de aviso y términos, recalculan precio/duración desde el servicio, insertan con `app.tenant_id` fijado internamente y devuelven solo lo necesario; la exclusión GiST sigue siendo la garantía de no traslape |
| Pagos | `disconnect_payment_account(...)`, `save_payment_account_tokens(...)`, `get_payment_account_token(...)` (solo worker), `register_checkout_session(...)`, `process_webhook_event(...)`, `request_refund(...)`, `complete_refund(...)`, `apply_chargeback(...)` | Resuelven el negocio desde la cuenta de cobro para webhooks; aplican los efectos atómicos; nadie más lee `payment_account_secrets`; las operaciones de panel siguen sujetas a membresía y rol |
| Correo | `enqueue_email(...)`, `claim_email_batch(n)`, `mark_email_sent(...)`, `mark_email_failed(...)` | Idempotencia por `idempotency_key`; el worker no necesita acceso general a tablas de negocio |
| Cumplimiento | `publish_privacy_notice(...)`, `publish_terms(...)`, `publish_platform_document(...)`, `register_arco_request(...)`, `extend_arco_request(...)`, `resolve_arco_request(...)`, `register_incident(...)`, `set_incident_tenants(...)`, `notify_incident_tenants(...)`, `confirm_client_notification(...)`, `forward_arco_from_support(...)` | Validan rol (dueño del negocio u operador de plataforma), coherencia de versiones/plazos y escriben auditoría; `forward_arco_from_support` solo crea la solicitud en el negocio destino sin dar al operador acceso general a `arco_requests` |
| Retención | `anonymize_client(...)`, `enforce_tenant_retention(...)`, `purge_email_outbox()`, `purge_webhook_events()`, `purge_expired_oauth_states()` | Ejecutan la retención y anonimización con privilegios acotados y auditoría; solo el rol de trabajos programados puede invocarlas cuando corresponde |

La bóveda restringida (MD-07) se implementa con un esquema `vault` propiedad de un rol sin acceso de la aplicación: vistas de solo lectura sobre las columnas financieras sin PII de `transactions`, `transaction_lines`, `payments`, `payment_refunds`, `expenses`, `audit_logs`, `arco_requests` (evidencia) y `security_incident_tenants`, con `GRANT SELECT` únicamente al rol `vault_reader` (contador o asesor legal) y registro de cada consulta. El rol de aplicación y los usuarios del negocio no tienen acceso al esquema `vault`.

---

## 10. Ciclo de vida, retención y eliminación

### 10.1 Alta y publicación

1. El operador de plataforma crea `tenants` (nombre comercial, slug, zona horaria, contacto; opcionalmente identidad legal) y la invitación del dueño (`invitations`), que envía `invitacion_usuario` por `email_outbox`.
2. El dueño establece su contraseña, inicia sesión y acepta por separado el aviso de privacidad y los términos de la plataforma (`users.platform_*`, evidencia en `audit_logs`).
3. El dueño completa la identidad legal (`legal_name`, `rfc`, `address_text`, `phone`, `contact_email`), publica el aviso de privacidad integral/simplificado (`privacy_notice_versions`) y los términos (`terms_versions`) a partir de las plantillas, y crea servicios, profesionales y horarios.
4. Solo cuando el negocio cumple todos los requisitos (`tenants_legal_publish_check` + servicio/profesional activos) puede marcarse `is_published = true` y aparecer en `storefront`. El panel muestra la lista de requisitos faltantes.
5. Para el pago en línea: el dueño conecta su cuenta de Mercado Pago por OAuth (`oauth_states` → `payment_accounts` + `payment_account_secrets`), completa los requisitos legales y activa `online_payment_enabled` (vuelve a validar el trigger y la función `activate_online_payment`).

### 10.2 Operación

- Cada reserva en línea guarda las aceptaciones separadas (aviso, términos y, si hay pago, condiciones de pago y consentimiento financiero) con versión, fecha/hora e IP.
- La aprobación de un pago crea la transacción y confirma la cita en una transacción de base de datos; la cancelación dentro de la política crea el reembolso y cancela la transacción; los contracargos y reembolsos tardíos siguen MD-02.
- Las solicitudes ARCO y de revocación se registran en `arco_requests` con sus plazos; los incidentes de seguridad en `security_incidents`/`security_incident_tenants`.
- Los correos se envían por `email_outbox` con idempotencia; los `webhook_events` se purgan a los 90 días; los `oauth_states` vencidos a las 24 horas.
- Cambiar de versión un aviso o los términos no altera citas pasadas: las citas conservan la etiqueta de versión aceptada y las versiones anteriores permanecen consultables.

### 10.3 Baja del negocio

1. El dueño solicita la baja (o el operador la ejecuta por incumplimiento); se marca `tenants.terminated_at = now()`, `is_active = false`, `is_published = false` y `online_payment_enabled = false`. Antes de desconectar la cuenta de pagos se resuelven citas en `pendiente_pago` y reembolsos pendientes; se suprimen recordatorios y correos pendientes hacia clientes y se cancela cualquier cita futura no atendida según la política.
2. Durante **12 meses** desde `terminated_at` los datos del negocio se conservan para consulta y exportación completa (JSON/CSV) por el dueño; el sitio público ya no existe y no se aceptan reservas ni pagos nuevos. El acceso es de solo lectura y auditado.
3. Al cumplirse los 12 meses, el job `enforce_tenant_retention` (con reloj simulado en pruebas): (a) anonimiza a todos los `clients` (misma operación que `anonymize_client`: nombre “Cliente eliminado”, sin teléfono, correo ni vínculo con usuario); (b) elimina o anonimiza los datos personales de los usuarios del negocio (`users` y `memberships` se desactivan; correo/nombre se sustituyen por valores no identificables cuando no haya obligación de conservarlos); (c) limpia `email_outbox` y `audit_logs` no debe contener PII por diseño; (d) conserva **sin datos personales** los registros financieros (`transactions`, `transaction_lines`, `payments`, `payment_refunds`, `expenses`), la evidencia de `arco_requests` (anonimizada en su parte personal), `security_incident_tenants` y `audit_logs`, accesibles solo mediante el esquema `vault` (rol `vault_reader`, solo lectura y auditoría). El negocio queda en estado `baja_anonimizada` lógico (no accesible por RLS a usuarios del negocio).
4. Los registros financieros de la bóveda se conservan por el plazo legal que confirme el contador: **CFF 5 años** y/o **Código de Comercio 10 años**; a falta de confirmación se aplica el plazo mayor (10 años) y se marca la decisión en MD-07. Al vencer, un job autorizado los purga (solo entonces se permite `DELETE` físico) y lo registra en auditoría.
5. **Deudores por incumplimiento contractual (art. 10 LFPDPPP, 72 meses):** el MVP no otorga crédito ni genera registros de deudores (todos los cobros son al contado o pagados en línea por adelantado), por lo que no existen datos de esa categoría. Si v1.1 incorpora cuentas por cobrar o crédito, se añadirá la marca de deudor y la supresión a los 72 meses contados desde el incumplimiento.
6. **Respaldos:** expiran a los 14 días (PITR 7 días); la restauración de un respaldo para recuperación de desastre no debe reactivar datos personales ya suprimidos en un ambiente activo: el runbook exige reaplicar la anonimización antes de abrir el servicio (`RNF-PRIV-03/04`).
7. **Correo y auditoría:** `email_outbox` se purga a los 90 días (enviados) y 30 días (fallidos/suprimidos); `webhook_events` a los 90 días; `audit_logs` no contiene PII de clientes y sigue la retención de la bóveda.

### 10.4 Anonimización de un cliente (ARCO)

`anonymize_client(tenant_id, client_id, actor_user_id, motivo)` actualiza `clients` (nombre “Cliente eliminado”, `phone_raw`, `phone_normalized` y `email` a `NULL`, `is_anonymized = true`, `anonymized_at`), suprime correos pendientes del cliente, resuelve las solicitudes ARCO relacionadas y escribe auditoría. No borra la fila, de modo que citas, transacciones y `arco_requests` siguen apuntando a un registro sin datos personales; la restricción única parcial de teléfono deja de aplicar y el número puede volver a usarse en un cliente nuevo. Las transacciones y citas conservan montos, fechas y estados.

---

## 11. Trazabilidad requisitos → modelo

### 11.1 Historias de usuario

| Historias (`docs/01`) | Tablas y objetos principales |
|---|---|
| HU-PUB-01, HU-PUB-02, HU-PUB-03 | `tenants`, `privacy_notice_versions`, `terms_versions`, `services`, `professionals`, `professional_services`, `professional_schedules`, `tenant_closures`, `storefront`, `public_booking_catalog`, `public_terms`, `public_privacy_notice` |
| HU-AGE-01 a HU-AGE-07 | `services`, `professionals`, `professional_schedules`, `clients`, `appointments`, `appointment_status_history`, `privacy_notice_versions`, `terms_versions`, `checkout_sessions`, `payments`, `transactions`, `transaction_lines`, `email_outbox` |
| HU-ADM-01, HU-ADM-02, HU-ADM-03, HU-ADM-04 | `tenants`, `privacy_notice_versions`, `terms_versions`, `services`, `professionals`, `professional_services`, `professional_schedules`, `tenant_closures`, `professional_blocks` |
| HU-ADM-05, HU-ADM-06, HU-ADM-07 | `appointments`, `appointment_status_history`, `clients`, `payments`, `payment_refunds`, `transactions`, `audit_logs` |
| HU-ADM-08, HU-ADM-09 | `users`, `memberships`, `invitations`, `sessions`, `password_reset_tokens`, `clients`, `arco_requests`, `v_arco_due` |
| HU-TRX-01 a HU-TRX-05 | `transactions`, `transaction_lines`, `expenses`, `appointments`, `payments`, `v_active_transactions` |
| HU-ANA-01 a HU-ANA-07 | `transactions`, `transaction_lines`, `expenses`, `payments`, `appointments`, `services`, `professionals` (consultas de la sección 8) |
| HU-SEC-01 a HU-SEC-05 | RLS y `SECURITY DEFINER` (sección 9) sobre todas las tablas; `users`, `sessions`, `password_reset_tokens`, `memberships`, `audit_logs` |
| HU-LEG-01, HU-LEG-02 | `tenants`, `privacy_notice_versions`, `terms_versions`, `appointments`, `clients`, `arco_requests`, `email_outbox`, `audit_logs` |
| HU-LEG-03 | `platform_documents`, `users` (`platform_*`), `platform_public_documents` |
| HU-LEG-04 | `arco_requests`, `clients`, `email_outbox`, `audit_logs`, `v_arco_due` |
| HU-LEG-05 | `security_incidents`, `security_incident_tenants`, `email_outbox`, `audit_logs` |
| HU-PAY-01 | `payment_accounts`, `payment_account_secrets`, `oauth_states`, `tenants` |
| HU-PAY-02, HU-PAY-03, HU-PAY-04 | `appointments`, `checkout_sessions`, `payments`, `webhook_events`, `transactions`, `transaction_lines`, `email_outbox` |
| HU-PAY-05, HU-PAY-06 | `payments`, `payment_refunds`, `transactions`, `appointments`, `appointment_status_history`, `email_outbox`, `v_refunds_pending` |
| HU-PAY-07 | `payments`, `checkout_sessions`, `payment_accounts`, `v_appointment_payment_status` |
| HU-ONB-01 | `tenants`, `users`, `memberships`, `invitations`, `email_outbox`, `privacy_notice_versions`, `terms_versions`, `platform_documents` |

### 11.2 Reglas y requisitos no funcionales

| Regla / RNF | Mecanismo en el modelo |
|---|---|
| RN-AGE-02, RN-AGE-04 (estados y no traslape) | Máquina de estados trigger + restricción de exclusión GiST (sección 5.3) |
| RN-AGE-07, RN-LEG-01 (consentimientos separados) | `appointments.privacy_notice_version/consent_at/consent_ip`, `terms_version/terms_accepted_at/terms_ip`, `payment_policy_version/payment_terms_*`, `financial_consent_*`; CHECKs y trigger `appointments_payment_consent_check` |
| RN-LEG-01/05 (avisos, términos, identidad legal) | `tenants.legal_name/rfc/address_text`, `privacy_notice_versions`, `terms_versions`, trigger `tenants_legal_publish_check`, `storefront`, `public_terms`, `public_privacy_notice` |
| RN-LEG-02, RNF-PRIV-03 (ARCO, plazos) | `arco_requests` (`response_due_at`, `extended_due_at`, `effective_due_at`), `v_arco_due`, `anonymize_client`; MD-08 |
| RN-LEG-03, RNF-PRIV-06/07 (encargados, confidencialidad) | Contratos y lista en `platform_documents` (`lista_subprocesadores`), `audit_logs`; no es una tabla de negocio |
| RN-LEG-04, RNF-PRIV-04 (retención y bloqueo) | `tenants.terminated_at`, `enforce_tenant_retention`, esquema `vault`; MD-07 |
| RN-LEG-06, RNF-PRIV-08 (vulneraciones) | `security_incidents`, `security_incident_tenants`, plantilla `aviso_vulneracion` |
| RNF-PRIV-09 (cookies) | Política en `platform_documents` (`politica_cookies`); el modelo no tiene tablas de rastreo |
| RN-PAY-01 a RN-PAY-07, RNF-SEC-07 | `payment_accounts`, `payment_account_secrets`, `oauth_states`, `checkout_sessions`, `payments`, `payment_refunds`, `webhook_events`; triggers y funciones de la sección 5.5 |
| RN-TRX-01 a RN-TRX-06, RNF-ANA | `transactions`, `transaction_lines`, `expenses`, triggers de inmutabilidad y coherencia, consultas de la sección 8 |
| RNF-SEC-01, RNF-SEC-02, RNF-SEC-03 (aislamiento, auth, autorización) | RLS forzada, `tenant_id` + FKs compuestas, `SECURITY DEFINER` acotadas, `users`/`sessions`, matriz de roles |
| RNF-PRIV-05 (PII fuera de URLs y logs) | Tokens hasheados (`manage_token_hash`, `state_hash`), `audit_logs` sin PII, `email_outbox.payload` sin tokens, enlace derivado por HMAC (MD-06) |

---

## 12. Decisiones abiertas del modelo

| ID | Tema | Decisión propuesta / estado |
|---|---|---|
| MD-01 | Autenticación gestionada frente a propia (DA-01) | `users`, `sessions` y `password_reset_tokens` se conservan como perfil y credenciales; si se adopta un proveedor gestionado, este administra credenciales/sesiones y `users.id` enlaza con el sujeto del proveedor. Las aceptaciones de documentos de plataforma y el rol `is_platform_operator` viven en `users` y no se delegan al proveedor. **Cerrada** en `docs/06-arquitectura.md` (ADR-03): autenticación propia con argon2id y sesiones en base. |
| MD-02 | Pago tardío y contracargo | La cita cancelada por `pago_no_completado` puede volver a `confirmada` solo si el pago tardío se aprueba y el horario sigue libre (en la misma transacción). Si el horario ya no está libre, se reembolsa el 100 %. Un contracargo de una cita `completada` deja la cita `completada` y solo cancela la transacción (motivo `contracargo`, actor `sistema`); de una cita `confirmada` la deja `cancelada`. Alineado con `docs/01` (RN-AGE-02, RN-PAY-04/05, RN-TRX-03) y `docs/04` §4. **Cerrada** en diseño; validar con contador el efecto fiscal del contracargo (V-05). |
| MD-03 | Venta directa sin tabla propia | Se modela como `transactions.type = 'venta_directa'` con una o más líneas `concepto` (`service_id NULL`), costo directo en `supplies_cost_cents` y comisión 0 salvo profesional con comisión. No hay inventario ni catálogo de productos en el MVP. **Cerrada**. |
| MD-04 | Snapshots y precio congelado | `appointments` congela `service_name`, `duration_minutes`, `list_price_cents` y `supplies_cost_cents` al agendar; el checkout cobra ese `list_price_cents`. Al aprobarse el pago o al cobrar manualmente, `transactions` y `transaction_lines` congelan precios, descuentos, insumos, comisión y porcentaje. Cambiar el catálogo no altera citas ya agendadas ni transacciones pasadas; la comisión del profesional se calcula con la configuración vigente al aprobar el pago/cerrar la cita (RN-PAY-02, RN-ADM-02). **Cerrada**. |
| MD-05 | Comisión del proveedor de pagos y conciliación | `payments.processing_fee_cents` se toma del recurso de pago del proveedor al aprobar y se guarda una sola vez; no se prorratea por línea ni reduce el margen por servicio. Si el proveedor no informa la comisión al aprobar, se registra 0 y se marca para conciliación manual (alerta al dueño). La analítica suma comisiones de pagos `aprobado`/`reembolso_pendiente` con transacción por `approved_at`, las excluye cuando el pago quedó `reembolsado` o `contracargo` y no cuenta comisiones de pagos sin transacción (aprobación tardía sin horario o cobro duplicado). Validar con el proveedor el momento exacto en que informa la comisión (V-06). **Parcial**: diseño de conciliación en `docs/06-arquitectura.md` (ADR-12), pendiente V-06. |
| MD-06 | Token de gestión sin almacenamiento en claro | El token del enlace de gestión se deriva con HMAC-SHA-256(`appointment_id`, clave del servidor) y en `appointments.manage_token_hash` se guarda su SHA-256. El worker de correo recalcula el token al renderizar la plantilla; el token nunca se guarda en `email_outbox.payload` ni en logs. La rotación de la clave mantiene las versiones anteriores aceptadas hasta que expiren los tokens (30 días después de la cita). Alternativa si el equipo prefiere tokens aleatorios: cifrar el token en `payload` con clave del servidor. **Cerrada** en `docs/06-arquitectura.md` (ADR-13): derivación HMAC con anillo `LINK_TOKEN_KEYS` y contextos separados para gestión, invitación y recuperación; los correos de invitación y recuperación se encolan con solo el identificador en `payload`. |
| MD-07 | Retención, bóveda y plazos legales | 12 meses de acceso tras la baja; luego anonimización de PII y conservación de registros financieros sin PII + auditoría + evidencia ARCO/incidentes en el esquema `vault` (solo lectura para `vault_reader`, con auditoría). Plazo: 5 años (CFF) y/o 10 años (Código de Comercio); hasta confirmación con contador (V-03, D-24) se aplica el mayor (10 años) y se purga al vencer. `email_outbox` 90/30 días, `webhook_events` 90 días, respaldos 14 días/PITR 7 días. El MVP no genera datos de deudores; si v1.1 da crédito, se suprime a los 72 meses (art. 10 LFPDPPP). **Abierta** hasta validación contable/legal. |
| MD-08 | Cómputo de días hábiles y festivos ARCO | Los plazos se calculan en el dominio con un calendario de días hábiles configurable (lunes a viernes, excluyendo los días festivos oficiales que publique el calendario de la plataforma; se actualiza cada año) y se guardan como timestamptz (`response_due_at`, `extended_due_at`, `effective_due_at`). La prórroga es única y se registra con `extension_notified_at`. El job de alertas revisa los vencimientos a los 5 y 2 días hábiles y marca vencidas. El calendario concreto y la interpretación de los plazos se validan con abogado (V-02). **Cerrada en diseño** (`docs/06-arquitectura.md`, ADR-14); pendiente V-02. |

---

## Historial de versiones

| Versión | Fecha | Cambio | Autor |
|---|---|---|---|
| 0.1 | 2026-12-18 | Versión inicial: convenciones, panorama, diagramas ER, enums y catálogo de tablas de plataforma, catálogo, clientes y agenda (hasta secciones 5.3) | Equipo de producto e ingeniería |
| 0.2 | 2026-12-18 | Modelo completo y alineado con la legislación mexicana (`docs/04-marco-legal.md`): identidad legal y bloqueo de publicación en `tenants`; `terms_versions`, `arco_requests`, `platform_documents`, `security_incidents` y `security_incident_tenants`; aceptaciones separadas y consentimiento financiero en `appointments`; columnas de aceptación de plataforma en `users`; catálogo de `transactions`, `transaction_lines`, `expenses`, `payment_accounts`, `payment_account_secrets`, `oauth_states`, `checkout_sessions`, `payments`, `payment_refunds`, `webhook_events`, `email_outbox` y `audit_logs`; integridad, vistas, analítica, RLS y funciones `SECURITY DEFINER`, ciclo de vida y retención, trazabilidad y decisiones MD-01 a MD-08. Total: 33 tablas. Revisión de consistencia: pagos sin transacción (`reembolso_pendiente`/`reembolsado`/`contracargo` con `transaction_id NULL`) para aprobación tardía sin horario y cobro duplicado, motivo `cobro_duplicado`, comisiones solo con `transaction_id IS NOT NULL`, desconexión que elimina la fila de `payment_account_secrets`; estado de MD-01/MD-06/MD-08 actualizado tras `docs/06-arquitectura.md` | Equipo de producto e ingeniería |


