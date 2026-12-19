# 05 · Diagramas de secuencia — flujos críticos del MVP

| Campo | Valor |
|---|---|
| Producto | SaaS multi-inquilino de agenda y analítica para negocios locales (nombre por definir) |
| Documento | Diagramas de secuencia (UML) de los flujos críticos |
| Versión | 0.1 — borrador para revisión |
| Fecha | 2026-12-18 |
| Rama | `Documentation` |
| Depende de | `docs/01-requisitos-funcionales.md` v0.4 · `docs/02-requisitos-no-funcionales.md` v0.2 · `docs/03-modelo-datos.md` v0.2 · `docs/04-marco-legal.md` v0.1 |
| Estado | Borrador; los diagramas describen el comportamiento acordado en `01`–`03`. Las decisiones de proveedor e infraestructura están en `docs/06-arquitectura.md` |

---

## 1. Propósito y convenciones

Este documento traduce a interacciones concretas las historias de usuario, las reglas de negocio y el modelo de datos de los flujos donde un error es caro: **reservas, concurrencia, pagos en línea, reembolsos, contracargos, cobros, alta de negocios, cumplimiento legal (ARCO, vulneraciones, retención) y baja de negocios**. Sirve de guía para implementar la API, los trabajos programados, las pruebas de integración y los runbooks; no sustituye a `docs/01`–`docs/03`, que son la fuente de verdad.

Convenciones de lectura:

- **Notación:** diagramas Mermaid `sequenceDiagram` (se renderizan en GitHub y en VS Code). Se leen de arriba abajo; `alt`/`else` son caminos excluyentes, `opt` un paso opcional, `loop` una repetición, `par` solicitudes concurrentes y `Note` aclaraciones que no son mensajes.
- **Nombres orientativos:** rutas, funciones y nombres de jobs son ilustrativos; el contrato vinculante es el comportamiento, las tablas y las reglas citadas.
- **Transacciones:** todo cambio de estado se escribe en la misma transacción de base de datos que su historial (`appointment_status_history`), su evidencia (`audit_logs`) y los efectos internos (transacción, pago, reembolso, correo en cola). Si algo falla, se revierte todo el bloque. Las llamadas externas (correo, proveedor de pagos) ocurren después del `COMMIT` o son idempotentes y reintentables.
- **Aislamiento:** las operaciones del panel fijan `SET LOCAL app.tenant_id` y `app.user_id` al inicio de la transacción; las funciones públicas y de webhook son `SECURITY DEFINER` acotadas que resuelven el negocio (por slug o por cuenta de cobro) y fijan el contexto internamente (sección 9 de `docs/03`). RLS y la autorización por rol se aplican siempre en el servidor.
- **Datos y dinero:** montos en centavos MXN (enteros); instantes en UTC; la presentación usa la zona horaria del negocio; el servidor nunca confía en precios, duración, disponibilidad ni montos enviados por el navegador (RN-AGE-03, RN-TRX-06).
- **Idempotencia:** correos (`email_outbox.idempotency_key`), webhooks (`provider`, `provider_event_id`), reembolsos (`payment_id` y `provider_refund_id`), conexión OAuth (`oauth_states` de un solo uso) y jobs (actualizaciones condicionales con `FOR UPDATE SKIP LOCKED`) se pueden reintentar sin duplicar efectos.
- **Privacidad y secretos:** tokens de gestión, `state` OAuth, contraseñas y tokens del proveedor nunca aparecen en logs, en `email_outbox.payload` ni en URLs de páginas con token; en la base solo se guardan sus hashes o su versión cifrada (RNF-PRIV-05, RNF-SEC-07).

**Participantes habituales**

| Participante | Papel |
|---|---|
| `Cliente` / `Titular` | Cliente final que reserva, paga o ejerce derechos ARCO sobre sus datos |
| `Sitio` | Página pública y página de gestión de la cita (renderizado en servidor, móvil primero) |
| `Panel` | Panel del negocio (dueño, recepción, profesional según permisos) |
| `API` | Casos de uso del servidor: valida, autoriza, orquesta y llama a la base de datos y al proveedor de pagos |
| `BD` | PostgreSQL 15+ con RLS forzada, restricciones, triggers y funciones `SECURITY DEFINER` (`docs/03`, sección 9) |
| `Outbox` | Tabla `email_outbox` y worker de correo transaccional (reintentos con retroceso) |
| `MP` | Mercado Pago: Checkout Pro, OAuth de marketplace y API de pagos y reembolsos |
| `Job` | Proceso programado: expiración de holds, reembolsos pendientes, alertas ARCO y retención |
| `Ops` / `Soporte` | Operador o soporte de la plataforma (alta de negocios, incidentes, canal ARCO) |
| `Dueño` / `Recepción` | Roles del panel del negocio (`dueno`, `recepcion`) |

---

## 2. Inventario de flujos

| # | Flujo | Historias | Reglas | Tablas y objetos principales |
|---|---|---|---|---|
| 1 | Reserva pública sin pago en línea (y gestión por enlace) | HU-AGE-01 a HU-AGE-05, HU-PUB-01/02, HU-LEG-01 | RN-AGE-01 a RN-AGE-07, RN-LEG-01 | `tenants`, `services`, `professionals`, `clients`, `appointments`, `privacy_notice_versions`, `terms_versions`, `email_outbox`, `storefront` |
| 2 | Competición por el mismo horario | HU-AGE-03 | RN-AGE-04 | `appointments`, restricción de exclusión GiST |
| 3 | Reserva con pago en línea (hold y preferencia) | HU-AGE-02, HU-PAY-01/02, HU-LEG-01 | RN-AGE-07, RN-PAY-01/02/03, RN-LEG-05 | `appointments`, `checkout_sessions`, `payment_accounts`, `payment_account_secrets`, `oauth_states`, `email_outbox` |
| 4 | Webhook del proveedor y aprobación tardía | HU-PAY-03/04 | RN-PAY-03/04/06, RN-ANA-02 | `webhook_events`, `payments`, `checkout_sessions`, `transactions`, `transaction_lines`, `appointments`, `payments_refunds`, `email_outbox` |
| 5 | Reembolsos totales y contracargos | HU-PAY-05, HU-TRX-04, HU-ADM-07 | RN-PAY-05/06, RN-TRX-03, RN-AGE-02 | `payments`, `payment_refunds`, `transactions`, `appointments`, `appointment_status_history`, `email_outbox` |
| 6 | Cobro, cierre y corrección de citas | HU-TRX-01, HU-PAY-06, HU-TRX-04, HU-TRX-03 | RN-TRX-01 a RN-TRX-06, RN-PAY-06, RN-ADM-01/02 | `transactions`, `transaction_lines`, `expenses`, `appointments`, `payments` |
| 7 | Cuenta de Mercado Pago (OAuth, activación, desconexión) | HU-PAY-01, HU-PAY-07 | RN-PAY-01/02/07, RN-LEG-05 | `payment_accounts`, `payment_account_secrets`, `oauth_states`, `tenants`, `audit_logs` |
| 8 | Alta de negocio, invitación y publicación | HU-ONB-01, HU-ADM-01, HU-LEG-03, HU-PUB-01 | RN-ONB-01, RN-LEG-01/05 | `tenants`, `users`, `memberships`, `invitations`, `privacy_notice_versions`, `terms_versions`, `platform_documents`, `email_outbox`, `audit_logs` |
| 9 | Solicitud ARCO y de revocación | HU-LEG-02, HU-LEG-04, HU-ADM-09 | RN-LEG-02, RN-SEC-05 | `arco_requests`, `clients`, `email_outbox`, `audit_logs`, `v_arco_due` |
| 10 | Vulneración de seguridad y notificación | HU-LEG-05 | RN-LEG-06, RNF-PRIV-08 | `security_incidents`, `security_incident_tenants`, `email_outbox`, `audit_logs` |
| 11 | Baja del negocio, retención y anonimización | HU-ADM-01, HU-TRX-04 (evidencia) | RN-LEG-04, RNF-PRIV-03/04 | `tenants`, `clients`, `users`, `transactions`, `transaction_lines`, `payments`, `payment_refunds`, `expenses`, `arco_requests`, `audit_logs`, esquema `vault` |

---

## 3. Flujo 1 — Reserva pública sin pago en línea

Aplica cuando el negocio no tiene `online_payment_enabled`. Si lo tiene, el paso 4 continúa en el flujo 3 (hold y preferencia). La disponibilidad se calcula en el servidor con la zona horaria del negocio y el horario semanal (RN-AGE-01). El cliente nunca inicia sesión: gestiona su cita con el enlace seguro de su correo.

### 3.1 Confirmar la reserva (camino feliz y conflicto de horario)

```mermaid
sequenceDiagram
    autonumber
    actor Cliente
    participant Sitio as Sitio público (SSR)
    participant API as API de reserva pública
    participant BD as PostgreSQL
    participant Outbox as Cola de correo

    Cliente->>Sitio: Abre /b/{slug} y elige un servicio
    Sitio->>API: Consulta disponibilidad (servicio, profesional opcional, fecha)
    API->>BD: get_storefront(slug) y catálogo público
    Note over API,BD: Solo negocio activo y publicado con identidad legal, aviso vigente, términos y servicios/profesionales activos
    API->>BD: Citas activas del rango, horarios, cierres, bloqueos y reglas (RN-AGE-01)
    API-->>Sitio: Horarios disponibles en la zona del negocio
    Cliente->>Sitio: Elige horario y captura nombre, teléfono y correo (paso 4)
    Sitio-->>Cliente: Resumen revisable + aviso simplificado + dos casillas no premarcadas (aviso y términos)
    Cliente->>Sitio: Marca ambas aceptaciones y confirma
    Sitio->>API: POST create_public_booking
    API->>API: Valida formatos y aceptaciones obligatorias (RN-AGE-07)
    API->>BD: create_public_booking(...)
    Note over BD: SECURITY DEFINER: resuelve el negocio por slug y fija app.tenant_id
    BD->>BD: Recalcula duración, precio y disponibilidad (sin confiar en el cliente)
    BD->>BD: Reutiliza el cliente por teléfono normalizado o lo crea (RN-AGE-06)
    alt Inserción aceptada por la restricción de exclusión
        BD->>BD: INSERT appointment (confirmada o pendiente según manual_approval) con aceptaciones y evidencia
        BD->>BD: INSERT appointment_status_history + audit_logs
        opt Cita confirmada y con correo
            BD->>BD: INSERT email_outbox (confirmacion_cita, idempotente)
        end
        BD->>BD: COMMIT
        API-->>Sitio: 201 con folio y enlace de gestión (token derivado por HMAC)
        Sitio-->>Cliente: Confirmación con fecha, hora, servicio, profesional y enlace de gestión
        Note over Outbox: El worker envía el comprobante: identidad legal, monto con IVA incluido, política y enlace de gestión
    else Datos inválidos o falta una aceptación
        API-->>Sitio: 400/422 con errores por campo
        Sitio-->>Cliente: Muestra los campos o casillas pendientes
    else El horario ya se ocupó (exclusión GiST, código 23P01)
        BD->>BD: ROLLBACK
        API-->>Sitio: 409 "Ese horario ya no está disponible"
        Sitio-->>Cliente: Muestra horarios actualizados sin perder lo capturado
    end
```

Notas:

- Si la cita queda en `pendiente` (aprobación manual), **no** se envía correo de confirmación hasta que el dueño o recepción la confirme desde el panel; al confirmarla se encola `confirmacion_cita` con la misma clave de idempotencia.
- La confirmación de la cita (manual o tras aprobarse el pago) es el **comprobante de la transacción** (RN-LEG-05, D-25) y siempre incluye el enlace de gestión.
- Las aceptaciones se evidencian por separado: versión de `privacy_notice_versions`, versión de `terms_versions`, fecha/hora UTC e IP (RNF-PRIV-02).

### 3.2 Reprogramar o cancelar desde el enlace seguro

```mermaid
sequenceDiagram
    autonumber
    actor Cliente
    participant Sitio as Página de gestión (/g/{token})
    participant API
    participant BD as PostgreSQL
    participant Outbox as Cola de correo

    Cliente->>Sitio: Abre el enlace del correo (token en la URL, nunca en logs)
    Sitio->>API: Consulta la cita por token
    API->>BD: get_appointment_by_token(sha256(token))
    alt Token inválido, expirado o cita terminal
        API-->>Sitio: 404/410 con página informativa
        Sitio-->>Cliente: Explica que el enlace ya no está disponible
    else Cita vigente (pendiente o confirmada)
        Sitio-->>Cliente: Datos de la cita y acciones permitidas
        alt Reprogramar dentro de la ventana de cancelación
            Cliente->>Sitio: Elige nuevo horario
            Sitio->>API: POST reprogramar (token, nuevo horario)
            API->>BD: cancel_or_reschedule_by_token
            BD->>BD: Valida la ventana y la disponibilidad del nuevo horario (RN-AGE-01/05)
            alt Nuevo horario ocupado (23P01)
                BD-->>API: Conflicto
                API-->>Sitio: 409 con horarios actualizados. La cita original queda intacta
            else Nuevo horario libre
                BD->>BD: UPDATE starts_at y ends_at; conserva estado, token y pago en línea si existe
                BD->>BD: Historial de reprogramación + audit_logs; encola reprogramacion_cita
                API-->>Sitio: 200 con la nueva fecha y hora
            end
        else Cancelar dentro de la ventana
            Cliente->>Sitio: Elige motivo y confirma
            Sitio->>API: POST cancelar (token, motivo)
            API->>BD: cancel_or_reschedule_by_token
            alt Cita sin pago en línea aprobado
                BD->>BD: appointment → cancelada (actor cliente); historial + audit_logs; encola cancelacion_cita
                API-->>Sitio: 200 con la cancelación confirmada
            else Cita con pago en línea aprobado
                Note over BD: Flujo 5.1: cancela la cita, inicia el reembolso total del 100 % y cancela la transacción
                API-->>Sitio: 200 "El reembolso se procesará por el mismo medio de pago"
            end
        end
        Note over Cliente,Sitio: Fuera de la ventana el servidor rechaza (403/422) e indica llamar al negocio. Una cita pendiente_pago no se cancela desde aquí
    end
```

---

## 4. Flujo 2 — Competición por el mismo horario (concurrencia)

La comprobación previa de disponibilidad solo mejora la experiencia; **la garantía es la restricción de exclusión GiST** de `appointments` sobre `(tenant_id, professional_id, tstzrange(starts_at, ends_at, '[)'))` para los estados `pendiente_pago`, `pendiente` y `confirmada`.

```mermaid
sequenceDiagram
    autonumber
    actor A as Cliente A
    actor B as Cliente B
    participant API as API create_public_booking
    participant BD as PostgreSQL (GiST)
    participant Outbox as Cola de correo

    par Solicitud concurrente de A
        A->>API: Reserva profesional P, 10:00–10:45
        API->>BD: BEGIN + create_public_booking
    and Solicitud concurrente de B
        B->>API: Reserva profesional P, 10:00–10:45
        API->>BD: BEGIN + create_public_booking
    end
    Note over API,BD: Ambas transacciones ven el horario libre en la comprobación previa (lectura no bloqueante)
    API->>BD: INSERT appointment de A
    API->>BD: INSERT appointment de B
    alt La transacción de A confirma primero
        BD->>BD: GiST acepta la cita A; COMMIT; encola confirmacion_cita de A
        BD-->>API: La cita B viola la restricción de exclusión (SQLSTATE 23P01)
        API->>BD: ROLLBACK de B
        API-->>B: 409 "Ese horario ya no está disponible"
        API-->>A: 201 cita confirmada con enlace de gestión
    else La transacción de B confirma primero
        BD->>BD: GiST acepta la cita B; COMMIT; encola confirmacion_cita de B
        BD-->>API: La cita A viola la restricción de exclusión (SQLSTATE 23P01)
        API->>BD: ROLLBACK de A
        API-->>A: 409 "Ese horario ya no está disponible"
        API-->>B: 201 cita confirmada con enlace de gestión
    end
    Note over A,B: Exactamente una cita persiste; nunca hay dos citas activas traslapadas ni una cita "fantasma"
    Note over Outbox: Solo la cita confirmada genera correo (clave de idempotencia por cita y plantilla)
    Note over API,BD: La prueba de integración inserta directamente sin comprobación previa y verifica que la base rechaza con 23P01
```

Variantes que se comportan igual: un hold `pendiente_pago` vigente compite como una cita confirmada; reprogramar hacia un horario ocupado falla con 23P01 y deja intacta la cita original; las citas `cancelada`, `completada` y `no_show` no bloquean el horario.

---

## 5. Flujo 3 — Reserva con pago en línea (hold y preferencia)

Aplica cuando el negocio tiene `online_payment_enabled = true`. La cita nace en `pendiente_pago` y retiene el horario durante el hold (10 a 30 minutos, 15 por defecto). El paso 4 del flujo 1 es el mismo; aquí se agregan las aceptaciones de pago y la redirección al checkout hospedado.

### 5.1 Crear la cita, la preferencia y redirigir al checkout

```mermaid
sequenceDiagram
    autonumber
    actor Cliente
    participant Sitio as Sitio público (SSR)
    participant API as API de reserva y pagos
    participant BD as PostgreSQL
    participant MP as Mercado Pago (Checkout Pro)

    Cliente->>Sitio: Completa el paso 4 y revisa el resumen de pago
    Note over Sitio,Cliente: Resumen con servicio, profesional, fecha, hora, duración, negocio y razón social, monto total MXN con IVA incluido, hold y política de cancelación y reembolso
    Cliente->>Sitio: Acepta condiciones de pago y otorga consentimiento expreso financiero en casillas separadas
    Sitio->>API: POST create_public_booking + aceptaciones de pago
    API->>BD: BEGIN + create_public_booking(...)
    Note over BD: SECURITY DEFINER: valida aviso y términos vigentes, recalcula precio, duración y disponibilidad, fija app.tenant_id
    BD->>BD: INSERT appointment pendiente_pago con hold_expires_at = now() + payment_hold_minutes y evidencia de las cuatro aceptaciones
    BD->>BD: INSERT appointment_status_history + audit_logs
    BD->>BD: COMMIT
    API-->>Sitio: Cita creada con id y hold_expires_at
    API->>BD: get_payment_account_token(tenant_id) (solo servidor)
    BD-->>API: Cuenta conectada y token cifrado
    API->>API: Descifra el token en memoria (nunca al navegador ni a logs)
    API->>MP: POST /checkout/preferences (items, monto = list_price_cents, external_reference = appointment_id, notification_url, expires)
    alt Preferencia creada
        MP-->>API: preference_id + init_point
        API->>BD: register_checkout_session(appointment_id, preference_id, amount_cents, expires_at = hold_expires_at)
        BD->>BD: INSERT checkout_sessions creada (una sola viva por cita) + audit_logs; COMMIT
        API-->>Sitio: URL del checkout hospedado
        Sitio-->>Cliente: Redirige al dominio de Mercado Pago (la plataforma no ve datos de tarjeta)
        Note over Cliente,MP: El cliente paga en el checkout del proveedor. El retorno del navegador solo muestra "Estamos confirmando tu pago"
    else Falla al crear la preferencia
        API->>BD: Marca la cita cancelada (actor sistema, motivo pago_no_completado) y libera el horario + audit_logs
        API-->>Sitio: 502/503 con mensaje de reintento
        Sitio-->>Cliente: Explica la falla y permite intentar de nuevo sin dejar el horario bloqueado
    end
```

Notas:

- El hold lo garantiza la restricción de exclusión de `appointments`; un `pendiente_pago` vigente bloquea el horario igual que una cita confirmada. Si el hold vence, el flujo 4.2 lo libera.
- Un pago rechazado **no** cancela la cita ni libera el horario (HU-PAY-03): el cliente puede reintentar mientras el hold siga vigente. Cada reintento crea una nueva preferencia; la preferencia anterior se marca `rechazada` o `abandonada` para dejar libre el índice único de sesión viva por cita.
- Con pago en línea activo no aplica la aprobación manual de reservas (RN-PAY-02): la cita solo puede pasar a `confirmada` por el webhook de aprobación.
- La comisión de Mercado Pago la absorbe el negocio y no se suma al monto que paga el cliente (D-19).

### 5.2 Retorno del navegador y vencimiento del hold

```mermaid
sequenceDiagram
    autonumber
    actor Cliente
    participant Sitio as Página de estado de pago
    participant API
    participant BD as PostgreSQL
    participant Job as Job de holds (cada minuto)
    participant MP as Mercado Pago

    MP-->>Sitio: Redirige de vuelta con parámetros de retorno (no confiables)
    Sitio->>API: Consulta el estado de la cita
    API->>BD: Lee appointment, checkout_sessions y payments del negocio
    alt Pago aún sin webhook
        API-->>Sitio: Muestra "Estamos confirmando tu pago" y el tiempo restante del hold (no confirma la cita)
    else Webhook ya procesado
        API-->>Sitio: Muestra el estado real según la base (confirmada, rechazada o expirada)
    end
    Note over Job,BD: En paralelo, el job de holds se ejecuta al menos cada minuto
    Job->>BD: Reclama citas pendiente_pago con hold_expires_at <= now() (FOR UPDATE SKIP LOCKED)
    Job->>MP: Consulta el pago de la preferencia por external_reference (opcional, para detectar aprobaciones tardías)
    alt No hay pago aprobado
        Job->>BD: UPDATE appointment → cancelada (motivo pago_no_completado, actor sistema); checkout_sessions creada → expirada o abandonada; historial + audit_logs; COMMIT
        Note over Job,BD: No crea transacción ni envía correo de cancelación; el horario queda libre
    else Existe un pago aprobado aún no procesado
        Job->>BD: Invoca process_webhook_event con el evento sintético idempotente del proveedor (flujo 6.2)
    end
```

---

## 6. Flujo 4 — Webhook del proveedor, aprobación y aprobación tardía

El endpoint público del webhook nunca confía en los parámetros de la URL ni en el cuerpo sin verificar la firma. Responde rápido, registra el evento en `webhook_events` y ejecuta el efecto en una transacción corta; si algo falla devuelve error para que el proveedor reintente y además el job de reintentos procesa los eventos en `error`.

### 6.1 Recepción, firma, idempotencia y evento fuera de orden

```mermaid
sequenceDiagram
    autonumber
    participant MP as Mercado Pago (webhook)
    participant API as Endpoint /webhooks/mercadopago
    participant BD as PostgreSQL
    participant Cola as Worker de webhooks

    MP->>API: POST notificación (tipo, data.id, firma)
    API->>API: Verifica la firma con el secreto del webhook de la plataforma
    alt Firma inválida o ausente
        API->>BD: Registra traza saneada (signature_valid = false, payload = {}, status = ignorado) sin datos del cuerpo
        API-->>MP: 401/403
    else Firma válida
        API->>BD: get_payment_account_token por cuenta de cobro (resuelve tenant_id) y descifra en memoria
        API->>MP: GET /v1/payments/{id} para obtener estado, monto, comisión, marca y últimos 4
        MP-->>API: Datos del pago (sin PAN ni CVV)
        API->>BD: process_webhook_event(provider, provider_event_id, event_type, tenant_id, datos_normalizados)
        BD->>BD: INSERT webhook_events ... ON CONFLICT (provider, provider_event_id) DO NOTHING
        alt Evento duplicado
            BD-->>API: Sin cambios (idempotente); 200
            API-->>MP: 200 OK
        else Evento nuevo
            BD->>BD: BEGIN; bloquea pago y cita afectados (SELECT ... FOR UPDATE)
            alt Evento con estado menos avanzado que el ya guardado (fuera de orden)
                BD->>BD: No retrocede el pago; marca webhook_events procesado o ignorado
                BD->>BD: COMMIT
                API-->>MP: 200 OK
            else Pago aprobado
                Note over BD: Flujo 6.2 (aprobación en o antes del hold, o aprobación tardía)
                BD->>BD: Efecto atómico de aprobación; COMMIT
                API-->>MP: 200 OK
            else Pago rechazado o pendiente
                BD->>BD: UPSERT payments (rechazado con rejected_at, o pendiente) + checkout_sessions; la cita sigue pendiente_pago
                BD->>BD: Historial si aplica + audit_logs; webhook_events procesado; COMMIT
                API-->>MP: 200 OK
            else Evento de reembolso o contracargo
                Note over BD: Flujo 7.1 (reembolso) o 7.2 (contracargo)
                BD->>BD: Aplica complete_refund o apply_chargeback; COMMIT
                API-->>MP: 200 OK
            end
        end
    end
    opt Fallo interno al procesar
        BD-->>API: Error (la transacción se revirtió)
        API->>BD: webhook_events.status = error, attempts + 1, next_retry_at con retroceso
        API-->>MP: 5xx para que el proveedor reintente
        Cola->>BD: Job de reintentos reclama eventos error vencidos y vuelve a llamar a process_webhook_event
    end
```

### 6.2 Efecto atómico de la aprobación y aprobación tardía

```mermaid
sequenceDiagram
    autonumber
    participant API as process_webhook_event
    participant BD as PostgreSQL
    participant Outbox as Cola de correo

    API->>BD: BEGIN
    API->>BD: Bloquea payments, checkout_sessions y appointments de la cita
    alt El pago ya estaba aprobado o la cita ya fue confirmada por este pago
        BD-->>API: No-op idempotente
    else Cita pendiente_pago (aprobación dentro del hold)
        BD->>BD: payments → aprobado (approved_at = fecha del proveedor, processing_fee_cents, marca y últimos 4)
        BD->>BD: checkout_sessions → aprobada
        BD->>BD: appointment → confirmada (actor sistema); appointment_status_history + audit_logs
        BD->>BD: INSERT transactions (servicio, pago_en_linea, charged_at = approved_at, monto = amount_cents, propina 0, snapshots de insumos y comisión vigentes) + transaction_lines
        BD->>BD: payments.transaction_id = nueva transacción
        BD->>BD: enqueue_email(confirmacion_cita, idempotency_key = cita:{id}:confirmacion_cita) con enlace de gestión derivado
        BD->>BD: COMMIT
        Note over Outbox: El worker envía el comprobante con referencia del proveedor, monto, política y enlace de gestión
    else Cita cancelada por pago_no_completado (aprobación tardía)
        API->>BD: ¿El horario sigue libre? (reevaluación de exclusión GiST en el UPDATE)
        alt Horario libre
            BD->>BD: payments → aprobado con approved_at, comisión y transaction_id
            BD->>BD: checkout_sessions → aprobada
            BD->>BD: appointment cancelada → confirmada (excepción de pago tardío, actor sistema); historial + audit_logs
            BD->>BD: INSERT transactions (pago_en_linea) + transaction_lines; enqueue_email(confirmacion_cita)
            BD->>BD: COMMIT
        else Horario ya ocupado por otra cita activa
            BD->>BD: INSERT payments directo en reembolso_pendiente (con approved_at y comisión, transaction_id NULL)
            BD->>BD: checkout_sessions → aprobada
            BD->>BD: INSERT payment_refunds (100 %, motivo aprobacion_tardia, estado pendiente, solicitado por sistema)
            BD->>BD: Historial + audit_logs; enqueue_email(confirmacion_reembolso); la cita sigue cancelada
            BD->>BD: COMMIT
        end
    else Cita cancelada por el negocio antes del pago o pago de una cita ya no vigente
        BD->>BD: INSERT payments directo en reembolso_pendiente + payment_refunds (100 %, motivo aprobacion_tardia, sin transacción)
        BD->>BD: checkout_sessions → aprobada; audit_logs; enqueue_email(confirmacion_reembolso); COMMIT
    end
    Note over BD: Cualquier fallo revierte todo y el webhook_events queda en error para reintento
```

Notas:

- La transacción de un pago aprobado se crea con los **snapshots vigentes al aprobar** (precio de lista cobrado, costo de insumos y comisión del profesional); cambios posteriores de precios o comisiones no la alteran (RN-ANA-03, MD-04).
- El índice único de pago vivo por cita y el `CHECK` de `transaction_id` impiden dos transacciones o dos pagos vivos para la misma cita. Si el proveedor aprueba un segundo cobro de la misma cita, se registra en `reembolso_pendiente` sin transacción, con `payment_refunds.reason = 'cobro_duplicado'`, y se reembolsa (flujo 7).
- El estado `aprobado` exige `transaction_id` y `processing_fee_cents`; los pagos sin transacción (aprobación tardía sin horario o cobro duplicado) no suman ingresos ni comisión de procesamiento en la analítica.

---

## 7. Flujo 5 — Reembolsos totales y contracargos

### 7.1 Cancelación dentro de la política: inicio atómico del reembolso

```mermaid
sequenceDiagram
    autonumber
    actor Actor as Cliente (enlace) o Dueño/Recepción (panel)
    participant API
    participant BD as PostgreSQL
    participant Outbox as Cola de correo
    participant Job as Job process_refunds (cada minuto)
    participant MP as Mercado Pago

    Actor->>API: Cancela la cita pagada en línea (cliente dentro de la ventana, o negocio siempre con motivo)
    API->>BD: BEGIN; SET LOCAL app.tenant_id / app.user_id
    BD->>BD: Bloquea la cita y su pago vivo; valida política RN-PAY-05 y permisos
    alt Fuera de la ventana del cliente, cita no cancelable o sin pago aprobado
        BD->>BD: ROLLBACK
        API-->>Actor: 403/409/422 con explicación
    else Cancelación permitida con pago aprobado
        BD->>BD: appointment → cancelada (actor cliente o usuario, motivo); appointment_status_history + audit_logs
        BD->>BD: payments aprobado → reembolso_pendiente
        BD->>BD: INSERT payment_refunds (100 % de amount_cents, motivo cancelacion_cliente o cancelacion_negocio, pendiente, next_retry_at = now())
        BD->>BD: transactions → cancelada (actor sistema, motivo reembolso, cancelled_at = now()); conserva snapshots
        BD->>BD: enqueue_email(confirmacion_reembolso, idempotency_key = refund:{payment_id})
        BD->>BD: COMMIT
        API-->>Actor: 200 "El reembolso se procesará por el mismo medio de pago"
        Note over Outbox: Correo de cancelación con monto reembolsado, política y enlace de gestión
        Job->>BD: Reclama reembolsos pendientes o fallidos con next_retry_at <= now() (FOR UPDATE SKIP LOCKED)
        Job->>BD: get_payment_account_token(tenant_id) y descifra en memoria
        Job->>MP: POST /v1/payments/{payment_id}/refunds (monto total, idempotencia local por payment_id)
        alt Proveedor acepta el reembolso
            MP-->>Job: provider_refund_id
            Job->>BD: complete_refund: refund → completado (completed_at), payment → reembolsado (refunded_at), attempts + 1; audit_logs; COMMIT
            Note over BD: Si el webhook de reembolso llega antes o después, complete_refund es idempotente
        else Falla la llamada al proveedor
            MP-->>Job: Error o timeout
            Job->>BD: refund → fallido con last_error, attempts + 1, next_retry_at con retroceso; el pago sigue reembolso_pendiente
            Note over Job,BD: Tras N intentos fallidos el dueño ve una alerta con la referencia del pago; se sigue reintentando
        end
    end
```

Notas:

- La cita queda `cancelada`, la transacción cancelada deja de contar en la analítica y el pago en `reembolso_pendiente` mantiene viva la obligación de reembolso. Si la cancelación se hace desde la página del cliente, `requested_by_user_id` es `NULL`; si la hace el negocio, es el usuario que cancela.
- Un reembolso también puede nacer sin transacción en la aprobación tardía sin horario o por cobro duplicado (flujo 6.2); en esos casos el pago ya está en `reembolso_pendiente` y el job lo procesa igual.
- Si el proveedor confirma el reembolso por webhook, el flujo 6.1 despacha el evento a `complete_refund`; nunca se crea un segundo reembolso porque `payment_refunds` tiene `UNIQUE (tenant_id, payment_id)`.

### 7.2 Contracargo notificado por el proveedor

```mermaid
sequenceDiagram
    autonumber
    participant MP as Mercado Pago (webhook)
    participant API as process_webhook_event
    participant BD as PostgreSQL

    MP->>API: Notificación de contracargo con firma válida
    API->>BD: process_webhook_event (idempotente por provider_event_id)
    API->>BD: BEGIN; bloquea payment, transaction y appointment
    alt Pago en estado aprobado o reembolso_pendiente (no terminal)
        BD->>BD: payments → contracargo con chargeback_at
        alt El pago tiene transacción (aprobado o reembolso_pendiente con transacción)
            BD->>BD: transactions → cancelada (actor sistema, motivo contracargo, cancelled_at = now()); transaction_id se conserva
            alt Cita confirmada
                BD->>BD: appointment confirmada → cancelada (actor sistema, motivo contracargo); historial
            else Cita completada
                BD->>BD: La cita permanece completada (no existe completada → cancelada; MD-02)
            end
        else Pago sin transacción (aprobación tardía sin horario o cobro duplicado)
            BD->>BD: transaction_id sigue NULL; no hay transacción que cancelar; la cita ya está cancelada
        end
        BD->>BD: audit_logs; webhook_events procesado; COMMIT
        Note over BD: La analítica revierte ingreso y comisión en el periodo original; el dueño ve el aviso en la cita y en el libro
    else Pago ya reembolsado, en contracargo o inexistente
        BD->>BD: No-op o evento ignorado; COMMIT
    end
```

Notas:

- Un contracargo sobre una cita pagada en línea no reembolsa: es el proveedor quien lo notifica y la evidencia se gestiona en su panel.
- Si la cita estaba `completada`, permanece `completada`; la transacción cancelada conserva montos, snapshots y motivo para el contador. La cita completada ya no puede completarse otra vez ni cobrarse.
- El contracargo sobre un pago en `reembolso_pendiente` pasa el pago a `contracargo` (terminal) y, si existe, la transacción a cancelada; el reembolso pendiente deja de ejecutarse al no haber pago vivo. La conciliación de ambos movimientos se hace en el panel del proveedor.
- Un contracargo sobre un pago sin transacción (aprobación tardía sin horario o cobro duplicado) también pasa el pago a `contracargo` con `transaction_id NULL`; no hay transacción ni cita que modificar (la cita ya estaba cancelada).

---

## 8. Flujo 6 — Cobro, cierre y corrección de citas

### 8.1 Cobrar y completar una cita sin pago en línea

```mermaid
sequenceDiagram
    autonumber
    actor Usuario as Dueño o Recepción
    participant Panel
    participant API
    participant BD as PostgreSQL

    Usuario->>Panel: Abre "Cobrar y completar" en una cita confirmada
    Panel->>API: POST cobrar-y-completar (cita, descuento, costo, propina, método)
    API->>BD: BEGIN; SET LOCAL app.tenant_id / app.user_id
    BD->>BD: Verifica sesión, membresía y rol; bloquea la cita FOR UPDATE
    alt Cita ya completada, cancelada, no_show o pendiente_pago
        BD->>BD: ROLLBACK
        API-->>Panel: 409 con el estado actual y el motivo
    else Cita con pago en línea aprobado
        BD->>BD: ROLLBACK
        API-->>Panel: 422 "La cita ya está pagada en línea; usar Completar cita"
    else Cita confirmada sin pago en línea y hora válida
        BD->>BD: Comisión del profesional: par servicio-profesional, luego general, luego 0 % (RN-ADM-02)
        BD->>BD: Recalcula monto = list_price − descuento y comisión en centavos (medio hacia arriba)
        BD->>BD: INSERT transactions (servicio, método manual, charged_at = now(), snapshots, created_by_user_id) + transaction_lines
        BD->>BD: appointment → completada (actor usuario); appointment_status_history + audit_logs
        BD->>BD: COMMIT
        API-->>Panel: 201 con la transacción y el resumen
    end
    Note over BD: Si dos personas cobran a la vez, el bloqueo FOR UPDATE hace que la segunda vea completada y falle sin duplicar
```

Notas:

- El servidor recalcula la comisión y los snapshots con los datos vigentes; no confía en montos ni porcentajes del navegador. El formulario muestra el desglose antes de confirmar, pero el porcentaje no se edita en esa pantalla (HU-TRX-01).
- El cobro manual admite `efectivo`, `tarjeta`, `transferencia` u `otro`; `pago_en_linea` solo lo asigna el sistema al aprobar un pago (RN-TRX-02). La propina se guarda aparte y no paga comisión ni entra en la analítica de ingresos.
- La venta directa (Should, HU-TRX-02) sigue el mismo patrón sin cita: una transacción `venta_directa` con una o más líneas `concepto`, sin tocar la agenda ni el inventario.

### 8.2 Completar una cita pagada en línea y propina en el salón

```mermaid
sequenceDiagram
    autonumber
    actor Usuario as Dueño o Recepción
    participant Panel
    participant API
    participant BD as PostgreSQL

    Usuario->>Panel: Abre una cita confirmada con etiqueta "Pagada en línea"
    Panel->>API: POST completar-cita-pagada (cita, propina opcional)
    API->>BD: BEGIN; SET LOCAL app.tenant_id / app.user_id
    BD->>BD: Bloquea la cita FOR UPDATE
    alt Cita no está confirmada o la transacción del pago no está activa
        BD->>BD: ROLLBACK
        API-->>Panel: 409/422 con el motivo (p. ej. contracargo previo)
    else Cita confirmada y transacción pago_en_linea activa
        BD->>BD: appointment → completada (actor usuario); appointment_status_history + audit_logs
        opt Propina en el salón mayor a 0
            BD->>BD: register_tip(transaction_id, delta): solo incrementa transactions.tip_cents
            BD->>BD: audit_logs (sin tocar monto cobrado, comisión, insumos ni margen)
        end
        BD->>BD: COMMIT
        API-->>Panel: 200 con la cita completada y la transacción
    end
    Note over BD: No se crea una segunda transacción ni se pide método de pago; el índice único de transacción activa por cita lo impide
```

### 8.3 Cancelar manualmente una transacción o un gasto

```mermaid
sequenceDiagram
    autonumber
    actor Dueno as Dueño
    participant Panel
    participant API
    participant BD as PostgreSQL

    Dueno->>Panel: Cancela una transacción manual o un gasto con motivo (≥ 5 caracteres)
    Panel->>API: POST cancelar (tipo, id, motivo)
    API->>BD: BEGIN; SET LOCAL app.tenant_id / app.user_id
    BD->>BD: Verifica rol dueño; bloquea la fila FOR UPDATE
    alt Transacción con método pago_en_linea
        BD->>BD: ROLLBACK
        API-->>Panel: 422 "Los cobros en línea se revierten cancelando la cita o por contracargo"
    else Transacción manual activa o gasto activo
        BD->>BD: UPDATE status = cancelada, cancellation_actor = usuario, motivo, cancelled_at/by
        opt Transacción de servicio con cita completada
            BD->>BD: appointment completada → confirmada (sin borrar historial); appointment_status_history + audit_logs
            Note over BD: La cita puede volver a cobrarse; la transacción cancelada permanece visible y fuera de la analítica
        end
        BD->>BD: audit_logs; COMMIT
        API-->>Panel: 200 con el registro cancelado
    else Ya cancelada
        BD->>BD: ROLLBACK
        API-->>Panel: 409 "El registro ya está cancelado"
    end
```

---

## 9. Flujo 7 — Cuenta de Mercado Pago (OAuth, activación y desconexión)

### 9.1 Conectar la cuenta por OAuth

```mermaid
sequenceDiagram
    autonumber
    actor Dueno as Dueño
    participant Panel
    participant API as API de pagos
    participant BD as PostgreSQL
    participant MP as Mercado Pago (OAuth)

    Dueno->>Panel: "Conectar cuenta de Mercado Pago"
    Panel->>API: POST /pagos/oauth/start
    API->>BD: BEGIN; SET LOCAL app.tenant_id / app.user_id; verifica rol dueño
    API->>API: Genera state aleatorio (≥ 32 bytes) y calcula su SHA-256
    API->>BD: INSERT oauth_states (tenant_id, user_id, state_hash, expires_at = now() + 10 min); COMMIT
    API-->>Panel: URL de autorización del proveedor con client_id, redirect_uri, state
    Panel-->>Dueno: Redirige al dominio de Mercado Pago
    Dueno->>MP: Autoriza los permisos necesarios (crear cobros, consultar pagos, reembolsar)
    MP-->>Panel: Redirige al callback con code y state
    Panel->>API: GET /pagos/oauth/callback?code=...&state=...
    API->>BD: BEGIN; UPDATE oauth_states SET consumed_at = now() WHERE state_hash = sha256(state) AND consumed_at IS NULL AND expires_at > now() RETURNING tenant_id, user_id
    alt State inexistente, vencido, reutilizado o de otro negocio
        API->>BD: ROLLBACK
        API-->>Panel: 400 "No se pudo validar la conexión, intenta de nuevo"
    else State válido de un solo uso
        API->>MP: POST /oauth/token (code, client_id, client_secret, redirect_uri)
        MP-->>API: access_token, refresh_token, expires_in, user_id, nickname
        API->>API: Cifra los tokens con AES-256-GCM y clave del gestor de secretos (key_version), en memoria
        API->>BD: save_payment_account_tokens(tenant_id, user_id, provider_user_id, nickname, ciphertext, key_version)
        alt La cuenta del proveedor ya está conectada a otro negocio
            BD->>BD: ROLLBACK (índice único de provider_user_id conectado)
            API-->>Panel: 409 "Esa cuenta ya está conectada en otro negocio; desconéctala primero"
        else Cuenta disponible
            BD->>BD: UPSERT payment_accounts (conectada) + payment_account_secrets; audit_logs (sin tokens); COMMIT
            API-->>Panel: 200 "Cuenta conectada: {nickname}" (sin tokens)
            Note over API,BD: Los tokens nunca llegan al navegador, logs, auditoría ni email_outbox
        end
    end
```

### 9.2 Activar o desactivar el pago en línea y desconectar la cuenta

```mermaid
sequenceDiagram
    autonumber
    actor Dueno as Dueño
    participant Panel
    participant API as API de pagos
    participant BD as PostgreSQL
    participant MP as Mercado Pago

    Dueno->>Panel: Activa el interruptor "Pago en línea"
    Panel->>API: POST /pagos/activar (hold_minutes)
    API->>BD: BEGIN; SET LOCAL app.tenant_id / app.user_id; verifica rol dueño
    alt Cuenta conectada y negocio con identidad legal, aviso y términos vigentes aptos para pago en línea
        BD->>BD: UPDATE tenants SET online_payment_enabled = true, payment_hold_minutes BETWEEN 10 AND 30
        BD->>BD: Trigger diferido valida cuenta conectada y requisitos legales; audit_logs; COMMIT
        API-->>Panel: 200 "Pago en línea activo"; las reservas nuevas crean citas pendiente_pago
    else Falta cuenta conectada, razón social, RFC, domicilio, aviso con mención de pago en línea o términos con política
        BD->>BD: ROLLBACK
        API-->>Panel: 422 con la lista de requisitos faltantes
    end
    Note over Dueno,API: Al desactivarlo, las reservas nuevas vuelven al flujo sin pago; las citas ya pagadas no se afectan
    Dueno->>Panel: "Desconectar cuenta de Mercado Pago"
    Panel->>API: POST /pagos/desconectar
    API->>BD: BEGIN; disconnect_payment_account(tenant_id, user_id)
    BD->>BD: Bloquea la cuenta y cuenta citas pendiente_pago y pagos en reembolso_pendiente
    alt Hay citas pendiente_pago o reembolsos pendientes
        BD->>BD: ROLLBACK
        API-->>Panel: 409 con el número de citas y reembolsos pendientes
    else Sin pendientes
        API->>MP: Revoca el token en el proveedor (mejor esfuerzo)
        BD->>BD: payment_accounts → desconectada (disconnected_at/by); DELETE de payment_account_secrets; tenants.online_payment_enabled = false; audit_logs; COMMIT
        API-->>Panel: 200 "Cuenta desconectada"; el historial de pagos se conserva
    end
```

Notas:

- Solo el dueño ve y opera esta sección; cualquier otro rol recibe 403. Las credenciales de prueba viven en el gestor de secretos del ambiente de pruebas y nunca se usan credenciales de producción en desarrollo ni en CI.
- La cuenta de Mercado Pago es del negocio y recibe el dinero directamente; la plataforma no capta, retiene ni dispersa fondos (D-17, RN-PAY-01). Mercado Pago es proveedor de pagos del negocio, no subprocesador de la plataforma.
- Al reconectar el mismo negocio se reutiliza la fila de `payment_accounts` y se crea una nueva fila de secretos; nunca puede haber dos negocios conectados con el mismo `provider_user_id`.

---

## 10. Flujo 8 — Alta de negocio, invitación del dueño y publicación

```mermaid
sequenceDiagram
    autonumber
    actor Ops as Operador de plataforma
    actor Dueno as Dueño
    participant Back as Backend de plataforma
    participant Panel
    participant BD as PostgreSQL
    participant Outbox as Cola de correo

    Ops->>Back: Crea negocio (nombre comercial, slug, zona horaria, MXN, teléfono, correo del dueño; identidad legal opcional)
    Back->>BD: BEGIN; INSERT tenants (is_active, is_published = false, online_payment_enabled = false)
    Back->>BD: INSERT invitation rol dueno (token_hash, expires_at = now() + 72 h, invited_by_user_id = operador) + audit_logs
    Back->>BD: enqueue_email(invitacion_usuario, idempotency_key = invitation:{id}); COMMIT
    Outbox-->>Dueno: Correo de invitación con enlace de un solo uso
    Dueno->>Panel: Abre el enlace y establece su contraseña (≥ 10 caracteres)
    Panel->>Back: POST aceptar-invitación (token, contraseña)
    Back->>BD: BEGIN; busca invitation por sha256(token) vigente (no aceptada, no revocada, no vencida)
    alt Enlace inválido, vencido, revocado o ya usado
        Back-->>Panel: 400/410 con página informativa
    else Enlace válido
        Back->>BD: UPDATE users (password_hash argon2/bcrypt) + invitation.accepted_at + membresía dueno activa + audit_logs; COMMIT
        Panel-->>Dueno: Inicia sesión con cookie HttpOnly, Secure, SameSite=Lax
        Panel-->>Dueno: Muestra por separado aviso de privacidad y términos de la plataforma (casillas no premarcadas)
        Dueno->>Panel: Acepta ambos documentos vigentes
        Panel->>Back: POST aceptar-documentos-plataforma
        Back->>BD: Guarda users.platform_privacy_notice_version/consent_at y platform_terms_version/accepted_at + audit_logs con IP
        Note over Dueno,BD: Sin ambas aceptaciones el panel no permite continuar
    end
    Dueno->>Panel: Completa identidad legal, publica aviso de privacidad (integral y simplificado) y términos desde plantillas
    Panel->>Back: publish_privacy_notice, publish_terms, alta de servicios, profesionales y horarios
    Back->>BD: Inserta versiones inmutables y marca la vigente; audit_logs
    Dueno->>Panel: Marca "Publicar mi página"
    Panel->>Back: POST publicar-negocio
    Back->>BD: BEGIN; UPDATE tenants SET is_published = true
    alt Faltan requisitos legales o catálogo mínimo
        BD->>BD: El trigger diferido tenants_legal_publish_check rechaza (ROLLBACK)
        Back-->>Panel: 422 con la lista de requisitos faltantes (identidad, aviso, términos, servicios/profesionales activos)
    else Requisitos completos
        BD->>BD: COMMIT; audit_logs
        Back-->>Panel: 200 "Página publicada"; storefront(slug) ya responde
    end
```

Notas:

- Los documentos de plataforma (`aviso_privacidad`, `terminos_plataforma`, `politica_cookies`, `lista_subprocesadores`) se publican versionados en `platform_documents`; los textos legales revisados por abogado son tarea de negocio previa al lanzamiento (V-01, V-04, V-10).
- El aviso y los términos del negocio son versiones inmutables: publicar una nueva versión no altera citas pasadas, que conservan la etiqueta de versión aceptada.
- El enlace de invitación se entrega por correo sin guardar el token en claro: en la base solo queda `token_hash` y el token nunca se escribe en `email_outbox.payload`, logs ni auditoría. El alta no envía credenciales de pago ni crea la cuenta de Mercado Pago; eso lo hace el dueño en el flujo 7.

---

## 11. Flujo 9 — Solicitud ARCO y de revocación

Aplica a solicitudes de clientes de un negocio (la plataforma canaliza las recibidas por soporte y el dueño las atiende como responsable) y a solicitudes sobre usuarios del panel cuando la plataforma actúa como responsable. Los plazos se cuentan en **días hábiles** (sábados, domingos y festivos oficiales excluidos) con el calendario configurado (art. 2 LFPDPPP 2025; MD-08).

```mermaid
sequenceDiagram
    autonumber
    actor Titular as Titular o representante
    actor Dueno as Dueño
    participant Soporte as Soporte de plataforma
    participant Panel
    participant API
    participant BD as PostgreSQL
    participant Outbox as Cola de correo
    participant Job as Job de alertas ARCO

    alt Solicitud recibida por el canal de soporte de la plataforma
        Titular->>Soporte: Solicita acceso, rectificación, cancelación, oposición o revocación
        Soporte->>API: forward_arco_from_support(negocio, datos mínimos, fecha de recepción)
        API->>BD: Función SECURITY DEFINER acotada: crea la solicitud en arco_requests del negocio destino (canal soporte_plataforma) sin dar acceso general al operador; audit_logs
    else Solicitud recibida directamente por el negocio
        Titular->>Dueno: Solicita ARCO o revocación (panel, correo, teléfono o presencial)
        Dueno->>Panel: Registra la solicitud (tipo, canal, fecha de recepción, descripción, cliente)
        Panel->>API: register_arco_request(...)
        API->>BD: BEGIN; SET LOCAL app.tenant_id / app.user_id; verifica rol dueño
    end
    BD->>BD: Calcula response_due_at = received_at + 20 días hábiles; INSERT arco_requests (recibida) + audit_logs; COMMIT
    Dueno->>Panel: Verifica identidad del titular o representante y documenta el medio
    Panel->>BD: Actualiza identity_verified_at / método y estado en_verificacion o en_proceso
    alt Identidad no verificable
        Dueno->>Panel: Rechaza motivadamente con evidencia
        Panel->>API: resolve_arco_request(resolution_type = rechazada_identidad, resumen)
        API->>BD: resolved_at = now(), effective_due_at = resolved_at + 15 días hábiles, status rechazada; audit_logs
        API->>BD: enqueue_email(respuesta_arco, idempotency_key = arco:{id}:respuesta); COMMIT
    else Identidad verificada y plazo suficiente
        opt Prórroga única
            Dueno->>Panel: Solicita prórroga por un periodo igual y avisa al titular
            Panel->>API: extend_arco_request(id, aviso)
            API->>BD: extended_due_at = response_due_at + 20 días hábiles, extension_notified_at = now(), status prorrogada; enqueue_email(respuesta_arco); audit_logs
        end
        Job->>BD: Revisa v_arco_due; alerta al dueño a 5 y 2 días hábiles del vencimiento y marca vencidas
        Dueno->>Panel: Resuelve: registra tipo de resolución, resumen y evidencia
        alt Acceso
            Panel->>API: Exporta datos personales e historial del cliente en JSON/CSV (≤ 1 min)
        else Rectificación
            Panel->>API: Edita nombre, teléfono o correo validando unicidad por teléfono
        else Cancelación
            Panel->>API: anonymize_client con doble confirmación
            API->>BD: Cliente: nombre "Cliente eliminado", teléfono y correo NULL, is_anonymized = true; suprime correos pendientes; conserva citas, montos y registros financieros en bloqueo; explica la obligación legal
        else Oposición o revocación
            Panel->>API: Deja de tratar la finalidad objetada o rechaza motivadamente si es necesaria por contrato u obligación legal
        end
        Panel->>API: resolve_arco_request(resolution_type, resumen, evidencia)
        API->>BD: BEGIN; resolved_at = now(), effective_due_at = resolved_at + 15 días hábiles, status resuelta; audit_logs; enqueue_email(respuesta_arco); COMMIT
        Note over Job,BD: El job vigila effective_due_at hasta que la determinación quede efectivamente ejecutada; la respuesta al titular registra fecha, medio y evidencia
    end
    Outbox-->>Titular: Respuesta con la determinación, evidencia y, si aplica, explicación del bloqueo legal
```

Notas:

- La atención es gratuita (art. 34 LFPDPPP) y toda acción queda en auditoría. La revocación no tiene efectos retroactivos y no procede cuando el tratamiento es necesario para cumplir una obligación legal o contractual (p. ej. registros financieros en bloqueo; RN-LEG-02).
- Si el cliente se anonimiza, la fila de `clients` permanece como “Cliente eliminado” para que citas, transacciones y la propia solicitud sigan teniendo referencia; los registros financieros sin datos personales se conservan en la bóveda restringida (MD-07).
- Los plazos de 20 + 15 días hábiles, la prórroga única notificada y las alertas se prueban con reloj y calendario de días hábiles simulados (HU-LEG-04): viernes, festivo, vencimiento y prórroga. Las solicitudes de usuarios del panel se atienden por la plataforma como responsable con el mismo procedimiento.

---

## 12. Flujo 10 — Vulneración de seguridad y notificación

```mermaid
sequenceDiagram
    autonumber
    actor Ops as Operador de plataforma
    participant Back as Backend de plataforma
    participant BD as PostgreSQL
    participant Outbox as Cola de correo
    actor Dueno as Dueño del negocio afectado
    actor Clientes as Clientes del negocio

    Note over Ops: Se activa el runbook de incidentes (RNF-PRIV-08, V-07)
    Ops->>Back: Registra el incidente (código INC-AAAA-####, severidad, fechas, resumen)
    Back->>BD: register_incident(...) como operador de plataforma (is_platform_operator = on); audit_logs
    Ops->>Back: Declara los negocios afectados y qué datos se vieron afectados
    Back->>BD: set_incident_tenants(incident_id, lista solo de afectados); audit_logs
    Ops->>Back: Ordena notificar a los negocios afectados
    Back->>BD: notify_incident_tenants(incident_id) (idempotente por incidente y negocio)
    loop Solo cada negocio afectado sin notificación previa
        BD->>BD: INSERT email_outbox (aviso_vulneracion, idempotency_key = incident:{id}:tenant:{tenant_id}) con hechos, datos, medidas, recomendaciones y contacto
        BD->>BD: UPDATE security_incident_tenants (owner_notified_at = now(), notification_channel = correo); crea alerta en el panel del dueño; audit_logs
    end
    Outbox-->>Dueno: Correo de aviso de vulneración (sin dilación indebida)
    Dueno->>Back: Consulta el incidente en su panel (solo ve sus propias filas por RLS)
    Dueno->>Back: Descarga la plantilla para informar a sus clientes
    Dueno->>Clientes: Informa de forma inmediata a los titulares afectados (art. 19 LFPDPPP)
    Dueno->>Back: Confirma que informó a sus clientes
    Back->>BD: confirm_client_notification(incident_id): client_notification_confirmed_at = now() (≥ owner_notified_at); audit_logs
    opt La plataforma es responsable (usuarios del panel)
        Ops->>Back: Marca users_notified_at y ejecuta notify_incident_platform_users(incident_id)
        Back->>BD: Encola aviso_vulneracion para los usuarios afectados (tenant_id NULL), registra destinatarios y evidencia; audit_logs
    end
    Ops->>Back: Actualiza medidas de contención y pasa el incidente a contenido
    Ops->>Back: Cierra el incidente con análisis posterior (postmortem) y acciones correctivas
    Back->>BD: register/actualiza security_incidents: abierto → contenido → cerrado (closed_at y postmortem obligatorios); audit_logs
    Note over Ops,BD: Ningún negocio ve incidentes de otros ni el detalle no notificado. Si no hubo datos personales afectados, el incidente se registra y no se notifica
```

Notas:

- La plataforma, como encargada, no informa directamente a los clientes finales del negocio: entrega al dueño los hechos y datos necesarios para que él, como responsable, informe de inmediato a los titulares (art. 19 LFPDPPP; RN-LEG-06). Cuando la plataforma es responsable de los datos (usuarios del panel), notifica directamente a sus titulares.
- La tabla `security_incidents` no tiene acceso para negocios; el negocio solo lee sus filas de `security_incident_tenants` y confirma la notificación a sus clientes mediante función. Todos los registros de notificación (destinatario, fecha, canal y evidencia) quedan en `email_outbox`, `security_incident_tenants` y `audit_logs`.
- El aviso no incluye datos personales de titulares en el resumen de datos afectados; el detalle de la revisión legal y el simulacro de mesa previo al lanzamiento están en `docs/04` (V-07).

---

## 13. Flujo 11 — Baja del negocio, retención y anonimización

```mermaid
sequenceDiagram
    autonumber
    actor Dueno as Dueño o Operador de plataforma
    participant Panel as Panel o backend de plataforma
    participant BD as PostgreSQL
    participant Outbox as Cola de correo
    participant Job as Job enforce_tenant_retention
    participant Vault as Esquema vault (vault_reader)

    Dueno->>Panel: Solicita la baja del negocio (o el operador la ejecuta por incumplimiento)
    Panel->>BD: BEGIN; bloquea tenants; verifica que no haya citas pendiente_pago ni reembolsos pendientes
    alt Hay citas pendiente_pago o reembolsos pendientes
        Panel-->>Dueno: 409 con el detalle; primero se resuelven los pendientes
    else Sin pendientes
        BD->>BD: Cancela citas futuras no atendidas según la política; suprime correos pendientes hacia clientes
        BD->>BD: Desconecta la cuenta de pagos: payment_accounts → desconectada, elimina payment_account_secrets
        BD->>BD: tenants: terminated_at = now(), is_active = false, is_published = false, online_payment_enabled = false; audit_logs; COMMIT
        Note over Panel,BD: El sitio público responde 404; no se aceptan reservas ni pagos nuevos
        Panel-->>Dueno: Confirma la baja y ofrece exportación completa JSON/CSV
    end
    Note over Dueno,BD: Durante 12 meses desde terminated_at el dueño accede en solo lectura y de forma auditada para consultar y exportar sus datos
    Job->>BD: Periódicamente busca tenants con terminated_at <= now() - interval '12 months'
    Job->>BD: enforce_tenant_retention(tenant_id) en una transacción por negocio
    BD->>BD: Anonimiza todos los clients (nombre "Cliente eliminado", teléfono y correo NULL, is_anonymized = true), igual que anonymize_client
    BD->>BD: Desactiva memberships y elimina o anonimiza datos personales de users del negocio
    BD->>BD: Purga email_outbox del negocio y suprime cualquier resto de PII; audit_logs no tenía PII por diseño
    BD->>BD: Conserva sin datos personales transactions, transaction_lines, payments, payment_refunds, expenses, evidencia ARCO anonimizada, security_incident_tenants y audit_logs
    BD->>BD: Deja el negocio en estado lógico baja_anonimizada (sin acceso de usuarios del negocio por RLS); COMMIT
    Note over BD,Vault: Los registros financieros quedan disponibles solo mediante las vistas del esquema vault
    Vault->>BD: SELECT de solo lectura sobre columnas financieras sin PII (contador o asesor legal); cada consulta queda registrada
    Job->>BD: Al vencer el plazo legal confirmado (CFF 5 años / Código de Comercio 10 años; por defecto 10 años, MD-07) purga los registros de la bóveda y lo registra en auditoría
    Note over Job,BD: Respaldos: expiran a 14 días (PITR 7 días). Tras un desastre, el runbook reaplica la anonimización antes de abrir el servicio (RNF-PRIV-04)
```

Notas:

- La baja no borra de inmediato los registros financieros: primero hay 12 meses de consulta/exportación; después se anonimizan los datos personales y los registros contables sin PII pasan a la bóveda restringida por el plazo legal que confirme el contador (V-03, MD-07). A falta de confirmación se aplica el plazo mayor de 10 años.
- El rol de aplicación no tiene acceso al esquema `vault`; solo `vault_reader` (contador o asesor legal) lee sus vistas, con registro de cada consulta. La purga física al vencer el plazo es la única excepción al principio de no borrado y la ejecuta un job autorizado con auditoría.
- En el MVP no existen datos de deudores por incumplimiento contractual (no hay crédito ni cuentas por cobrar): todos los cobros son al contado o pagados en línea por adelantado. Si v1.1 incorpora crédito, se agregará la supresión a los 72 meses del art. 10 LFPDPPP.
- La anonimización de un cliente individual (ARCO) reutiliza la misma operación de `anonymize_client` del flujo 9, sin esperar la baja del negocio.

---

## 14. Matriz de cobertura y pruebas de integración sugeridas

| Flujo | Historias y reglas | Pruebas críticas (base de datos real, reloj simulado donde aplique) |
|---|---|---|
| 1. Reserva sin pago | HU-AGE-01 a 05, HU-PUB-01/02, HU-LEG-01; RN-AGE-01/03/05/06/07, RN-LEG-01 | Aceptaciones separadas obligatorias; recálculo de precio/duración; reutilización de cliente por teléfono; rechazo fuera de ventana; token de gestión inválido/expirado |
| 2. Concurrencia | HU-AGE-03; RN-AGE-04 | Dos inserciones simultáneas al mismo horario: exactamente una gana y la otra recibe 23P01/409; reprogramación a horario ocupado deja intacta la cita |
| 3. Reserva con pago | HU-AGE-02, HU-PAY-01/02, HU-LEG-01; RN-PAY-01/02/03, RN-LEG-05 | Hold creado con `hold_expires_at`; preferencia con monto = precio de lista; fallo de preferencia libera el horario; retorno del navegador no confirma la cita |
| 4. Webhook y aprobación | HU-PAY-03/04, HU-PAY-06; RN-PAY-03/04/06, RN-ANA-02 | Firma inválida 401/403; evento duplicado no duplica pago, transacción ni correo; evento fuera de orden no retrocede; vencimiento de hold libera el horario; aprobación tardía con horario libre reconfirma y sin horario reembolsa; segundo cobro aprobado se reembolsa |
| 5. Reembolsos y contracargos | HU-PAY-05, HU-TRX-04; RN-PAY-05/06, RN-TRX-03, RN-AGE-02 | Cancelación en ventana y por negocio inician reembolso atómico; no-show conserva pago y transacción; fallo de proveedor deja `reembolso_pendiente` y reintenta; contracargo en `confirmada` cancela cita y en `completada` la conserva; contracargo de pago sin transacción no falla |
| 6. Cobro y corrección | HU-TRX-01/03/04, HU-PAY-06, HU-ADM-07; RN-TRX-01 a 05, RN-ADM-01/02 | Doble cobro concurrente falla; cita pagada en línea no acepta cobro manual; propina no altera monto, comisión ni margen; cancelar transacción manual devuelve la cita a `confirmada`; transacción en línea no se cancela manualmente; inmutabilidad de montos y líneas |
| 7. Cuenta de Mercado Pago | HU-PAY-01/07; RN-PAY-01/02/07, RN-LEG-05 | `state` vencido/reutilizado/de otro negocio se rechaza; tokens cifrados y ausentes de logs y respuestas; no se puede activar sin requisitos legales; desconexión bloqueada con pendientes; `provider_user_id` no se conecta a dos negocios |
| 8. Alta y publicación | HU-ONB-01, HU-ADM-01, HU-LEG-01/03, HU-PUB-01; RN-ONB-01, RN-LEG-01/05 | Invitación de un solo uso con vencimiento; aceptación separada de documentos de plataforma; publicación rechazada sin identidad, aviso o términos; versiones inmutables y una vigente |
| 9. ARCO y revocación | HU-LEG-02/04, HU-ADM-09; RN-LEG-02, RN-SEC-05 | 20 días hábiles desde recepción; viernes y festivo; prórroga única notificada; 15 días hábiles para hacer efectiva la determinación; alertas a 5 y 2 días; anonimización conserva registros financieros; canalización por soporte sin acceso general |
| 10. Vulneración | HU-LEG-05; RN-LEG-06, RNF-PRIV-08 | Incidente con dos negocios afectados notifica solo a los afectados; idempotencia del aviso; confirmación del negocio con fecha ≥ notificación; cierre exige postmortem; usuario de plataforma notificado cuando aplica |
| 11. Baja y retención | HU-ADM-01, HU-TRX-04; RN-LEG-04, RNF-PRIV-03/04 | Baja bloqueada con holds o reembolsos pendientes; a los 12 meses anonimiza clientes y usuarios y conserva finanzas sin PII; `vault_reader` es el único que lee la bóveda; purga al vencer el plazo; restauración reaplica anonimización |

---

## 15. Supuestos, decisiones abiertas y trazabilidad

- **Decisiones abiertas de arquitectura:** los participantes `API`, `Sitio`, `Panel`, `Outbox`, `Job` y `Ops` son componentes lógicos. Su tecnología, proveedor de correo, colas, almacenamiento de imágenes, monitoreo, cifrado de credenciales, región y respaldos se resuelven en `docs/06-arquitectura.md` y en los ADRs (DA-01 a DA-08 de `docs/02`, MD-01 y MD-05/MD-06 de `docs/03`).
- **Mercado Pago:** los nombres de recursos y parámetros (`/checkout/preferences`, `/v1/payments/{id}`, `/oauth/token`, firma del webhook) son orientativos y deben ajustarse a la especificación vigente del proveedor y al modelo de marketplace acordado (V-06 de `docs/04`). Las pruebas usan credenciales sandbox.
- **Calendario de días hábiles:** los plazos ARCO usan un calendario configurable que excluye sábados, domingos y festivos oficiales; la fuente y actualización de festivos se valida con abogado (V-02, MD-08).
- **Retención:** el plazo de la bóveda queda en 10 años por defecto hasta que contador y abogado confirmen 5 vs. 10 años (V-03, MD-07). El tratamiento de deudores a 72 meses no aplica al MVP.
- **Aprobación tardía y cobro duplicado:** se modelan como pagos sin transacción en `reembolso_pendiente` para no ensuciar ingresos ni márgenes; su contracargo se soporta con `transaction_id NULL`.
- **Fuente de verdad:** ante cualquier diferencia entre este documento y `docs/01`–`docs/03`, prevalecen los requisitos, las reglas de negocio y el modelo de datos; estos diagramas deben actualizarse cuando cambie alguno de ellos.

---

## Historial de versiones

| Versión | Fecha | Cambio | Autor |
|---|---|---|---|
| 0.1 | 2026-12-18 | Versión inicial: convenciones, inventario de 11 flujos y diagramas de secuencia de reserva, concurrencia, pago en línea, webhook/aprobación tardía, reembolsos, contracargos, cobro y corrección, cuenta de Mercado Pago, alta y publicación, ARCO, vulneraciones y baja/retención, con matriz de cobertura y supuestos | Equipo de producto e ingeniería |
