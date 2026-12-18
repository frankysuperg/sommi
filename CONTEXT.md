# CONTEXT.md — Contexto del proyecto para IAs y desarrolladores

> **Lee este archivo primero.** Es un resumen de orientación rápida (mapa, no el territorio).
> La fuente de verdad detallada está en `docs/01`–`docs/05`. Si este resumen contradice a
> esos documentos, prevalecen ellos (ver §13). Actualiza este archivo cuando cambie una
> decisión relevante.
>
> | Campo | Valor |
> |---|---|
> | Producto | SaaS multi-inquilino de agenda y analítica para negocios locales (nombre por definir) |
> | Nombre en repo/carpeta | `Sommi-Total` (remoto: `frankysuperg/summi`) |
> | Idioma del producto | Español de México (`es-MX`), moneda MXN |
> | Estado | **Fase de documentación: todavía no hay código** (ver §2) |
> | Actualizado | 2026-12-18 |

---

## 1. Resumen en 30 segundos

Es un SaaS **multi-inquilino** (una sola base de código y un despliegue, muchos negocios
aislados entre sí) con dos caras:

1. **Sitio público por negocio** (`/b/{slug}`): el cliente final ve servicios, precios y
   horarios, y reserva en línea en máximo 4 pasos, sin crear cuenta. Opcionalmente paga
   con tarjeta en el checkout hospedado de **Mercado Pago** de la cuenta del propio negocio.
2. **Panel del negocio**: agenda diaria/semanal, servicios, profesionales, horarios,
   bloqueos, cobro de citas, gastos, libro de movimientos y analítica básica
   (ingresos, ganancia/margen por servicio, por profesional, utilidad estimada).

El arquetipo de negocio es un **salón/barbería**, pero el diseño es genérico para
negocios locales que venden servicios con cita. El criterio de éxito del MVP: un salón
piloto opera **dos semanas completas sin ayuda del equipo** recibiendo reservas en
línea, cobrando, registrando gastos y consultando sus indicadores.

**No es** (en el MVP): app móvil nativa, marketplace que reciba dinero, sistema de
inventario, CRM completo, ni sistema de facturación CFDI.

---

## 2. Estado real del repositorio (importante)

| Hecho | Detalle |
|---|---|
| Código | **No existe aún.** Sin `package.json`, sin migraciones, sin tests. Todo es documentación de diseño. |
| Rama actual | `Documentation`, basada en el único commit `df269c7 "Initial commit"`. |
| `README.md` raíz | Portada breve del proyecto que enlaza a este `CONTEXT.md` y a `docs/`. La orientación detallada vive aquí y en `docs/`. |
| `docs/01`–`05` | Documentos de diseño v0.x en borrador. **Están sin versionar** (`?? docs/` en `git status`). |
| `inspo_imgs/ui_kit_example.jpg` | Referencia visual "Soft UI Kit" (ver §12). También sin versionar. |
| Remoto | `origin` → `github.com:frankysuperg/summi.git`; `main` ya está publicado en el remoto. |
| Stack tecnológico | **Sin decidir** (framework web, hosting, correo, colas…). Solo hay decisiones de datos/behavior derivadas de los RNF; ver DA-01…DA-08 en §11. |

Consecuencia práctica para cualquier IA/desarrollador: **no asumas un stack**. Antes de
escribir código hay que cerrar las decisiones DA-01…DA-08 y producir el documento de
arquitectura (ver §13, referencias rotas).

---

## 3. Mapa de documentos (`docs/`)

| Documento | Qué contiene | Versión/estado |
|---|---|---|
| `01-requisitos-funcionales.md` (~134 KB) | Alcance MVP, actores y permisos, glosario, reglas de negocio RN-*, 49 historias de usuario (40 Must, 8 Should, 1 Could) con criterios de aceptación, criterios de release, decisiones D-01…D-26, backlog v2 | v0.4, borrador |
| `02-requisitos-no-funcionales.md` (~59 KB) | Rendimiento, disponibilidad, seguridad, privacidad, escalabilidad, UX/accesibilidad, localización, mantenibilidad, observabilidad, integraciones, matriz de verificación, riesgos y decisiones DA-01…DA-08 | v0.2, borrador |
| `03-modelo-datos.md` (~142 KB) | Modelo relacional PostgreSQL 15+: **33 tablas**, enums, restricciones/triggers, vistas, consultas de analítica, RLS y funciones `SECURITY DEFINER`, retención, decisiones MD-01…MD-08 | v0.2, borrador |
| `04-marco-legal.md` (~40 KB) | Marco legal mexicano aplicable (LFPDPPP 2025, LFPC, NMX-COE-001-SCFI-2018, CFF, Código de Comercio), matriz de cumplimiento, brechas corregidas, validaciones externas V-01…V-10 | v0.1, borrador informativo (no sustituye asesoría legal) |
| `05-diagramas-secuencia.md` (~63 KB) | 11 flujos críticos en Mermaid (reserva, concurrencia, pago/webhook, reembolsos/contracargos, cobro, OAuth, alta, ARCO, vulneraciones, baja) + matriz de pruebas sugeridas | v0.1, borrador |

**Jerarquía de verdad:** `01` (funcional) y `03` (datos) mandan sobre `05` (diagramas,
que son derivados). `02` define cómo se verifica; `04` mapea obligaciones legales a
requisitos. Nunca apartes alcance de un diagrama sin revisar `01`.

---

## 4. Alcance del MVP

### Dentro (Must, salvo nota)
- Sitio público por negocio: identidad, servicios, contacto, ubicación, horarios, SEO local.
- Reserva en línea **sin registro** (4 pasos) con motor de disponibilidad y prevención
  de dobles reservas en base de datos.
- Pagos en línea opcionales por negocio: cuenta de Mercado Pago propia vía OAuth,
  pago del 100 % con tarjeta por Checkout Pro hospedado, hold de horario, confirmación
  por webhook, reembolsos automáticos y conciliación.
- Gestión de la cita por enlace seguro del correo (cancelar/reprogramar dentro de la
  ventana configurable; por defecto 24 h).
- Panel: configuración/marca, servicios con costo directo, profesionales con horarios y
  comisiones, bloqueos/cierres, agenda, cita manual, ciclo de vida, usuarios y roles,
  directorio de clientes (Should).
- Transacciones (cobro al completar, venta directa Should), gastos, libro de movimientos.
- Analítica básica del mes: ingresos, ticket promedio, ganancia y margen por servicio,
  citas/ingresos/comisiones por profesional, utilidad estimada. Export CSV, rankings y
  comparativo mensual son **Should**.
- Correos transaccionales (confirmación = comprobante, cancelación, reprogramación,
  recordatorio 24 h Should, reembolso, invitación, recuperación de contraseña).
- Cumplimiento legal MX completo en diseño (ver §9): avisos versionados por negocio,
  identidad legal publicable, consentimientos separados y evidenciados, ARCO, retención
  con bloqueo/bóveda, notificación de vulneraciones.

### Fuera del MVP (v1.1/v2, no implementar salvo orden explícita)
Anticipos/depósitos, OXXO/SPEI/otras pasarelas, propina en línea, políticas de reembolso
configurables por negocio, cobro recurrente de la mensualidad SaaS dentro de la
plataforma, WhatsApp/SMS, CFDI/PAC, inventario, lealtad/paquetes/membresías/cupones,
reseñas, lista de espera, multi-sucursal, dominio propio, autoregistro de negocios,
app nativa, multi-idioma, Google Calendar, PDF, analítica avanzada (ocupación,
retención, LTV), datos de salud/alergias y notas libres de cliente, 2FA obligatorio,
portal público de ARCO, cookies de analítica/marketing.

---

## 5. Actores, roles y permisos

| Actor | Quién es / notas |
|---|---|
| Cliente final | Reserva y paga sin cuenta ni inicio de sesión. Gestiona su cita con token. |
| Dueño | Control total dentro de su negocio. Único que configura, ve analítica/gastos, gestiona usuarios, conecta pagos y atiende ARCO. |
| Recepción | Agenda y cobro. No configura, no ve analítica ni gastos, no cancela transacciones. |
| Profesional | Solo su propia agenda (+ no-show de las suyas; ve contacto del cliente en sus citas; ve estado de pago sin importes). Puede no tener usuario. |
| Operador de plataforma | Alta asistida de negocios e incidentes/soporte. **No ve datos operativos de los negocios** (RLS lo impide). |
| Mercado Pago | Checkout hospedado, cobro a la cuenta del negocio, webhooks de pago/reembolso/contracargo. |

Un *usuario* panel pertenece a un negocio vía **membresía** con rol
`dueno | recepcion | profesional` (en BD sin acentos). En el MVP cada usuario pertenece
a **un solo** negocio. Regla de oro: **todo lo no listado en la matriz de permisos se
deniega por defecto, y se verifica en el servidor en cada lectura y mutación** (ocultar
botones no es seguridad). Matriz completa: `docs/01` §3.2.

---

## 6. Dominio y modelo de datos (resumen)

PostgreSQL 15+, **33 tablas** en 7 módulos. Detalle columna a columna en `docs/03` §5.

| Módulo | Tablas |
|---|---|
| Plataforma e identidad | `tenants` (raíz de aislamiento; guarda identidad legal), `users`, `memberships`, `invitations`, `sessions`, `password_reset_tokens`, `privacy_notice_versions`, `terms_versions`, `arco_requests` |
| Catálogo y equipo | `services`, `professionals`, `professional_services`, `professional_schedules`, `tenant_closures`, `professional_blocks` |
| Clientes y agenda | `clients`, `appointments` (hold + evidencias legales + snapshots), `appointment_status_history` |
| Transacciones y gastos | `transactions`, `transaction_lines`, `expenses` |
| Pagos en línea | `payment_accounts`, `payment_account_secrets` (cifrado, tabla separada), `oauth_states`, `checkout_sessions`, `payments`, `payment_refunds`, `webhook_events` |
| Cumplimiento (plataforma) | `platform_documents`, `security_incidents`, `security_incident_tenants` |
| Operación | `email_outbox`, `audit_logs` |

**Conceptos clave:** *tenant/negocio* = unidad de aislamiento; *slug* = URL pública
(`/b/{slug}`); *cita* con estado y origen (`en_linea|manual`); *transacción* 1:1 con la
cita cobrada (o venta directa sin cita); *costo directo* = insumos + comisión del
profesional (congelado en la transacción); *hold* = retención temporal del horario
mientras se paga.

### Convenciones obligatorias del modelo
- PK `uuid` (`gen_random_uuid()`), salvo historial/auditoría/webhooks/correo en `bigint identity`.
- **Toda** tabla de negocio: `tenant_id uuid NOT NULL` + FK compuesta `(tenant_id, x_id)`
  contra `UNIQUE (tenant_id, id)` del padre, para que ni por error de app se mezclen negocios.
- Dinero: **`bigint` en centavos MXN, nunca float**. Comisiones en puntos base
  `integer` (1 % = 100 pb, múltiplo de 10). Redondeo medio hacia arriba a centavos en
  una única función de dominio.
- Tiempo: `timestamptz` en UTC; `date` para fechas locales del negocio; horarios
  semanales en hora local. El "día/mes" de un negocio se calcula con
  `AT TIME ZONE tenants.timezone`, **nunca** con `now()::date`.
- Nombres de tablas/columnas en inglés snake_case; valores de enums **en español sin
  acentos** (`pendiente_pago`, `dueno`, `reembolso_pendiente`). La UI traduce.
- Nada con historial se borra: `ON DELETE RESTRICT` en todas las FK; se desactiva
  (`is_active`) o se cancela con motivo. Transacciones, líneas, gastos, historial y
  auditoría son inmutables por trigger (append-only donde aplica).
- Tokens (sesión, invitación, gestión, OAuth `state`, reset) se guardan **hasheados**
  SHA-256, nunca en claro; el de gestión se deriva por HMAC y lo recalcula el worker
  de correo (MD-06, aún abierto).

---

## 7. Reglas de negocio críticas (invariantes)

### 7.1 Aislamiento y seguridad (no negociable)
- **RLS activa y forzada** en todas las tablas de negocio; políticas comparan contra
  `app.tenant_id` fijado con `SET LOCAL` por transacción. El rol de app **no** es dueño
  de tablas ni tiene `BYPASSRLS`, y no puede hacer DDL.
- Existe (debe existir) prueba automatizada de aislamiento en CI: con negocios A y B,
  ninguna vía (URL, API, server actions, filtros, exportaciones) lee datos ajenos.
  Una tabla nueva con `tenant_id` sin política ni prueba rompe CI.
- Escrituras sensibles solo vía funciones `SECURITY DEFINER` acotadas (reserva pública,
  pagos, correo, cumplimiento, retención) con `search_path` fijo y auditoría.
- Contraseñas argon2id/bcrypt, mínimo 10 caracteres, límites de intentos, sesiones
  `HttpOnly/Secure/SameSite=Lax` (máx. 7 días), tokens ≥128 bits con expiración.
- Secretos fuera del repo; credenciales de pago cifradas AES-256-GCM con clave fuera
  de la BD, nunca en logs/respuestas/navegador. La plataforma **nunca** ve ni guarda
  datos de tarjeta (PAN/CVV/vencimiento): alcance PCI **SAQ A**.

### 7.2 Disponibilidad y no-doble-reserva
Un horario es reservable solo si: cae en bloque semanal del profesional **y** el servicio
completo cabe; no choca con descanso/bloqueo/cierre/cita activa; respeta anticipación
mínima (def. 60 min) y horizonte (def. 60 días). Slots cada 15 min desde la apertura.

- **Garantía real = restricción de exclusión GiST** en `appointments` sobre
  `(tenant_id, professional_id, tstzrange(starts_at, ends_at, '[)'))`
  `WHERE status IN ('pendiente_pago','pendiente','confirmada')`.
  Dos peticiones al mismo horario → exactamente una persiste; la otra recibe **409**
  (SQLSTATE 23P01). La comprobación previa en app es solo UX.
- El servidor **nunca confía** en precio/duración/disponibilidad del cliente: recalcula
  desde el servicio y valida pertenencia al negocio (RN-AGE-03).
- Cliente único por negocio según **teléfono normalizado a 10 dígitos**; el mismo
  teléfono en otro negocio es otro cliente. En cita manual el correo es opcional pero
  las reglas de disponibilidad son las mismas.

### 7.3 Máquina de estados de la cita
Estados: `pendiente_pago`, `pendiente`, `confirmada`, `completada`, `cancelada`,
`no_show`. Terminales: las tres últimas.

- Nueva en línea con pago activo → `pendiente_pago` (+`hold_expires_at`, def. 15 min,
  rango 10–30); sin pago → `confirmada` (o `pendiente` si hay aprobación manual).
- `pendiente_pago → confirmada` **solo por webhook** de pago aprobado (el retorno del
  navegador no confirma nada).
- **Única excepción a la terminalidad:** `cancelada(pago_no_completado) → confirmada`
  únicamente por el sistema ante pago tardío aprobado **y** horario aún libre, en la
  misma transacción que el pago y la transacción de venta. Si el horario ya se ocupó,
  se reembolsa el 100 % y la cita sigue cancelada.
- Completar sin pago en línea = "Cobrar y completar" (crea la transacción en la misma
  operación). Completar con pago en línea = solo cambia estado y admite propina en
  salón; **nunca** se cobra dos veces.
- Contracargo: si la cita estaba `completada` **permanece** `completada` (solo se
  cancela la transacción con motivo `contracargo`); si estaba `confirmada` pasa a
  `cancelada`. No existe transición `completada → cancelada`.
- Reprogramar = cambiar `inicio/fin` de la misma cita (mismo estado y token; si venía
  pagada conserva el pago, sin nuevo cobro). Cancelar nunca borra: cambia estado,
  exige motivo y queda en historial/auditoría.

### 7.4 Dinero: transacciones, comisiones y analítica
- **Snapshots inmutables**: al cobrar/agendar se congelan precio de lista, costo de
  insumos, % y monto de comisión. Cambiar el catálogo hoy no altera el pasado.
- Monto cobrado = precio de lista − descuento (0 ≤ dto ≤ lista). **Propina aparte**:
  no es ingreso, no paga comisión, no entra en márgenes. Métodos manuales:
  `efectivo|tarjeta|transferencia|otro`; `pago_en_linea` solo lo asigna el sistema.
- Comisión del profesional: % específico por servicio → % general → 0 %, sobre
  (monto − descuento), **sin propina**, redondeada a centavos y congelada al cobrar.
- Transacciones/gastos: **sin DELETE ni UPDATE de montos**. Se cancelan con motivo
  (≥5 caracteres; solo dueño en manual). Cancelar una transacción de servicio devuelve
  la cita a `confirmada` para recobrarla; la de `pago_en_linea` no se cancela a mano
  (solo el sistema, por reembolso/contracargo).
- Analítica (solo datos **activos**, siempre filtrada por `tenant_id`, mes calendario
  en zona del negocio): Ingresos = Σ monto cobrado (la cita pagada en línea cuenta en
  la fecha de **aprobación del pago**, aunque la cita sea de otro mes) ·
  Ticket promedio sobre transacciones > 0 · Ganancia = cobrado − costo directo ·
  Margen = ganancia/cobrado (`—` si denominador 0) · Utilidad estimada = ingresos −
  costo directo − gastos − **comisiones de procesamiento** (la comisión de Mercado
  Pago la absorbe el negocio, resta solo aquí, no en el margen por servicio).

### 7.5 Pagos en línea (Mercado Pago, modelo marketplace)
- Cada negocio conecta **su propia** cuenta MP por OAuth; el dinero entra directo ahí.
  La plataforma **no recibe, retiene ni dispersa fondos** y no cobra comisión en el MVP.
- Pago siempre por el **100 %** del precio vigente (congelado como snapshot de la cita),
  sin propina. Anticipos, OXXO y SPEI fuera del MVP. Solo tarjeta con Checkout Pro
  hospedado por redirección; formularios de tarjeta en dominio propio: prohibidos.
- Hold: la cita `pendiente_pago` bloquea el horario (compite en la exclusión GiST).
  Job idempotente cada ≥1 min cancela holds vencidos (`pago_no_completado`) y libera.
  Un pago rechazado **no** cancela: el cliente puede reintentar hasta vencer el hold.
- Webhook: **única fuente de verdad** del pago (firma verificada, idempotente por
  `(provider, provider_event_id)`, tolera duplicados y fuera de orden). Al aprobar, en
  **una sola transacción BD**: pago `aprobado` (+`processing_fee_cents`, marca/últimos 4
  si el proveedor los da) → cita `confirmada` → se crea la transacción `pago_en_linea`
  con `charged_at = approved_at` y snapshots vigentes. Si algo falla, revierte todo y
  el evento queda en `webhook_events` para reintento. Conciliación periódica (≤10 min)
  contra el proveedor por si un webhook no llegó.
- Política de reembolso fija del MVP (visible antes de pagar y en términos; D-22):
  cliente cancela dentro de la ventana → **100 %**; el negocio cancela → **100 %**;
  aprobación tardía sin horario → **100 %** automático. Fuera de la ventana (el cliente
  no puede cancelar en línea), no-show, o hold vencido sin pago → **sin reembolso**.
  Reembolso fallido → `reembolso_pendiente`, reintentos con retroceso y alerta al dueño.
- Contracargo: pago a `contracargo`, transacción cancelada por el sistema (motivo
  `contracargo`), ingreso revertido en su periodo original. Desconectar la cuenta MP
  se bloquea si hay citas `pendiente_pago` o reembolsos pendientes. Tokens MP nunca
  salen del servidor (solo funciones `SECURITY DEFINER` leen `payment_account_secrets`).

### 7.6 Cumplimiento legal operativo e identidad publicable
- **Puerta de publicación**: un negocio no puede `is_published` ni activar pago en
  línea sin identidad legal completa (razón social, RFC 12–13, domicilio físico MX,
  teléfono, correo), aviso de privacidad vigente (integral + simplificado) y términos
  vigentes. Lo garantiza trigger diferido `tenants_legal_publish_check`; el panel
  lista qué falta. Igual, el sitio público solo expone negocios que cumplen todo
  (vista `storefront`).
- **Consentimientos separados y evidenciados** (versión + fecha UTC + IP de cada uno):
  (a) aviso de privacidad —casilla no premarcada, simplificado visible + enlace al
  integral—; (b) términos y condiciones —casilla **distinta**—; (c) si hay pago en
  línea: condiciones de pago + **consentimiento expreso** para datos financieros
  (art. 7 LFPDPPP), antes del checkout. Nueva versión legal nunca reescribe
  aceptaciones pasadas (las citas guardan la etiqueta de versión aceptada).
- **ARCO/revocación**: registro en `arco_requests` con plazos en **días hábiles**
  (calendario configurable sin sábados, domingos ni festivos): determinación en
  **20 días hábiles** (+1 prórroga única e igual, avisada), efectiva en **15 días
  hábiles** más; alertas a 5 y 2 días; atención gratuita y auditada. Anonimizar =
  "Cliente eliminado", teléfono/correo a NULL, correos pendientes suprimidos, pero
  montos/fechas/estados se conservan. Revocación sin efectos retroactivos; no procede
  si el tratamiento es necesario por contrato u obligación legal (p. ej. finanzas).
- **Retención/baja**: tras la baja, 12 meses de consulta/exportación de solo lectura;
  luego PII de clientes anonimizadas y registros financieros **sin PII** a bóveda
  restringida (esquema `vault`, solo `vault_reader`) por plazo legal **pendiente de
  confirmar** (5 años CFF y/o 10 años Código de Comercio; por defecto se aplica 10,
  MD-07/D-24). Datos de deudores a 72 meses: **no aplica en MVP** (no hay crédito).
- **Vulneraciones**: registro `security_incidents`; la plataforma (encargada) avisa
  sin dilación **solo a los negocios afectados** para que el responsable informe de
  inmediato a sus titulares (art. 19); si la plataforma es responsable (usuarios
  panel), avisa directo a sus usuarios. Solo cookies esenciales de primera parte;
  correo sin píxeles; sin analítica/marketing en MVP.
- **Correo transaccional** por `email_outbox` idempotente (`cita:{id}:{template}`,
  `refund:{payment_id}`…), reintentos con retroceso; un fallo de correo **nunca**
  revierte la cita. El correo de confirmación es el **comprobante de la transacción**
  (folio, identidad legal, monto con IVA incluido, método, referencia MP, política,
  enlace de gestión, canal de reclamaciones). **CFDI fuera del MVP**: lo emite el negocio.

---

## 8. Marco legal mexicano (síntesis; detalle en `docs/04`)

| Norma | Qué exige al diseño |
|---|---|
| LFPDPPP 2025 | Aviso integral (art. 15, I–VI) y simplificado (art. 16); consentimiento expreso para datos financieros (art. 7); ARCO con plazos 20+15 días hábiles (arts. 29–31); seguridad y confidencialidad (arts. 18–20); encargados por contrato y transferencias informadas (arts. 35–36) |
| LFPC + NMX-COE-001-SCFI-2018 | Precio total con IVA incluido sin cargos ocultos (art. 7 BIS); identidad legal y canal de reclamaciones visibles (76 BIS); términos de adhesión sin cláusulas abusivas (arts. 85/90); comprobante (art. 12); aceptación de términos **distinta** del aviso (NMX 5.2.2) |
| CFF / Código de Comercio | Conservación contable/financiera 5 / 10 años → retención con bloqueo/bóveda sin PII (§7.6) |

Roles legales: el **negocio es responsable** de los datos de sus clientes y de su
servicio; la **plataforma es encargada** respecto de ellos y **responsable** de los
datos de usuarios del panel/prospectos. Mercado Pago es proveedor de pagos **del
negocio**, no subprocesador de la plataforma. La plataforma no usa datos de clientes
para fines propios ni para entrenar modelos.

Validaciones externas **bloqueantes de release** (no son código, son abogado/contador/
Mercado Pago): V-01 textos de avisos · V-02 procedimiento ARCO y persona de datos ·
V-03 plazo de retención · V-04 términos y art. 56 LFPC · V-05 tratamiento fiscal/CFDI ·
V-06 modelo marketplace MP y no-autorización CNBV · V-07 notificación de
vulneraciones · V-08 reglamento LFPDPPP · V-09 menores de edad · V-10 contratos de
encargo. El software ya está diseñado para versionar textos, bloquear publicación
sin ellos y registrar aceptaciones/plazos/evidencia.

---

## 9. Flujos críticos (`docs/05`, 11 diagramas)

1. Reserva pública sin pago (+ gestión por enlace seguro).
2. Concurrencia por el mismo horario (garantía GiST, 23P01 → 409).
3. Reserva con pago en línea: hold + preferencia de checkout + redirección.
4. Webhook: firma, idempotencia, aprobación atómica y aprobación tardía.
5. Reembolsos totales (job `process_refunds`) y contracargos.
6. Cobro/cierre de citas: cobrar manual, completar pagada (+propina), cancelar
   transacción/gasto (solo dueño).
7. Cuenta MP: OAuth con `state` de un solo uso, activación y desconexión bloqueada.
8. Alta asistida: operador crea negocio + invitación (72 h), dueño acepta documentos
   de plataforma por separado y publica solo si cumple la puerta legal (§7.6).
9. Solicitud ARCO/revocación con plazos y alertas.
10. Vulneración de seguridad y notificación en cadena plataforma → negocio → titular.
11. Baja del negocio: 12 meses de acceso → anonimización → bóveda restringida.

Convenciones de implementación que se derivan de los diagramas: toda operación muta
en **una transacción BD** junto con historial (`appointment_status_history`), auditoría
y efectos internos (transacción/pago/reembolso/correo en cola); las llamadas externas
ocurren tras el `COMMIT` o son idempotentes/reintentables. Jobs con
`FOR UPDATE SKIP LOCKED` para no duplicar efectos con varias instancias.

---

## 10. Metas no funcionales clave (`docs/02`)

| Área | Meta MVP |
|---|---|
| Rendimiento | Página pública LCP ≤ 2.5 s en 4G móvil (INP ≤ 200 ms, CLS ≤ 0.1); disponibilidad p95 ≤ 500 ms; crear cita p95 ≤ 800 ms; dashboard p95 ≤ 2 s con 2 años de datos. Contenido público visible **sin JavaScript** (SSR + hidratación solo de lo interactivo) |
| Disponibilidad | 99.5 % mensual; respaldo diario (retención ≥14 días, PITR ≥7 días si el proveedor permite); RPO ≤ 24 h (objetivo ≤ 15 min con PITR); RTO ≤ 4 h; despliegues sin 5xx y rollback de app ≤ 15 min |
| Seguridad | OWASP Top 10 cubierto y verificado; RLS probada en CI; HTTPS/HSTS/CSP sin `unsafe-inline`; límites de abuso compartidos entre instancias (fail-closed en login/escrituras); escaneo de secretos en cada PR |
| Escala | Inicio: 50 negocios, 1 000 citas/día. Objetivo sin reescribir: 500 negocios, 5 000 citas/día, app sin estado en memoria (sesiones/colas/límites fuera del proceso) |
| UX/accesibilidad | Mobile-first desde 360 px, táctil ≥ 44×44 px; reserva ≤ 4 pasos y < 2 min; **WCAG 2.1 AA** (contraste, teclado, foco visible, no depender solo del color); hold de pago anunciado en texto |
| Calidad | TypeScript estricto, CI obligatorio en cada PR (tipos, lint, unitarias de dominio, integración contra Postgres real, build, e2e de humo); cobertura ≥ 80 % en dominio y **100 % de reglas críticas**; migraciones versionadas expand–migrate–contract |

Datos de referencia para pruebas de rendimiento: 1 negocio con 24 meses de historia
(8 profesionales, 30 servicios, 10 000 clientes, 24 000 citas, 20 000 transacciones,
1 500 gastos), siempre en *staging* con Postgres real y reloj simulado donde aplique.

---

## 11. Decisiones abiertas y bloqueos (no inventar respuestas)

### Decisiones de producto (`docs/01` §11)
- **Resueltas (D-16…D-19, D-21, D-22):** pago en línea dentro del MVP como último
  bloque; dinero directo a la cuenta MP del negocio (la plataforma nunca lo toca);
  pago completo 100 % (anticipos a v1.1); la comisión MP la absorbe el negocio y solo
  resta en utilidad estimada; solo tarjeta Checkout Pro; política de reembolso fija
  del MVP (§7.5) — solo la ventana en horas es configurable.
- **Pendientes de validar con pilotos/socios (D-01…D-15):** IVA incluido en precios,
  comisión después del descuento y como costo directo, propina fuera de ingresos,
  auto-confirmación por defecto, ventana 24 h, efecto de cancelar transacción de cita
  completada (vuelve a `confirmada`), completar desde la fecha del negocio, gastos
  solo dueño, reprogramación sin límite en ventana, venta directa/recordatorio/
  directorio como Should, visibilidad para recepción, operador sin acceso a datos.
- **Pendientes de validar externa (D-20, D-23…D-26):** criterio contable del ingreso
  en línea (D-20), quién atiende ARCO y persona de datos (D-23), plazo de retención
  5 vs 10 años (D-24), comprobante vs CFDI (D-25), no-aplicabilidad del art. 56 LFPC
  (D-26). Si cambian, se actualizan `docs/01`–`03` y este archivo.

### Decisiones de modelo (`docs/03` §12)
MD-02 (pago tardío/contracargo), MD-03 (venta directa sin tabla propia) y MD-04
(snapshots) están **cerradas**. Abiertas: MD-01 auth gestionada vs propia (depende de
DA-01), MD-05 momento en que MP informa su comisión, MD-06 token de gestión por HMAC
vs aleatorio cifrado, MD-07 plazo de bóveda, MD-08 calendario de días hábiles ARCO.

### Decisiones de arquitectura — **todas abiertas (DA-01…DA-08, `docs/02` §16)**
DA-01 hosting app+BD (p. ej. Vercel/Supabase/Neon/Railway) · DA-02 proveedor de correo
transaccional (Resend/Postmark/SES…) · DA-03 colas y jobs (cron/Redis/Postgres) ·
DA-04 almacén de rate-limit y tiempo real · DA-05 almacenamiento de imágenes/CDN ·
DA-06 error tracking y monitoreo sintético · DA-07 cifrado/KMS de credenciales MP ·
DA-08 región de datos, respaldos y lista de subprocesadores. El documento de
arquitectura (`docs/06-arquitectura.md`) **aún no existe** (ver §13).

### Otros huecos conocidos
- **Nombre del producto por definir** en todos los documentos (repo: Sommi-Total).
- El `README.md` raíz es solo portada: enlaza a este `CONTEXT.md` y a `docs/`.
- No existen aún: esquema SQL/migraciones, seed de datos de referencia, ADRs,
  runbooks, `.env.example`, pipeline CI.

---

## 12. Referencia visual / UI (`inspo_imgs/ui_kit_example.jpg`)

Imagen de inspiración (**no** sistema de diseño oficial): kit "Soft UI" claro y
suave sobre fondo hueso `#F4F2ED`, tarjetas blancas con radio amplio y sombra difusa,
tipografía **Inter**, botones pill (primario cobalt `#2563EB`, secundario lavanda),
paleta `Sky #60A5FA · Mist #E0E7FF · Ivory #F4F2ED · Charcoal #1F2937`, formularios
con borde suave y foco cobalt, iconos finos de línea. Útil como norte para el panel
de plataforma/proveedor.

Ojo: cada negocio tiene **su propia marca** (`tenants.logo_url`, `primary_color`,
colores por servicio/profesional en agenda) que gobierna su sitio público
`/b/{slug}`. Nunca apliques la paleta del kit a la fuerza sobre la identidad de un
tenant. Requisitos duros de UI: mobile-first 360 px, WCAG 2.1 AA, estados
carga/vacío/error siempre en español, es-MX con `$1,250.00` y horas 12 h con a. m./p. m.

---

## 13. Cómo leer el proyecto rápido (orden recomendado)

1. Este `CONTEXT.md` (panorama + invariantes).
2. `docs/01` §1–6 (objetivo, supuestos, actores/permisos, alcance, glosario, reglas
   RN) y §9–11 (prioridades, criterios de release, decisiones D).
3. `docs/03` §1–2 (convenciones y módulos), §6 (restricciones/triggers), §9 (RLS y
   funciones), §5 solo la tabla que toque implementar.
4. `docs/02` §2 (metas clave) y la sección del área afectada (PERF/SEC/PRIV…).
5. `docs/05` solo el flujo que se vaya a implementar.
6. `docs/04` cuando la tarea toque datos personales, textos legales, pagos o retención.

**Referencias rotas a tener en cuenta:** `docs/05` dice que las decisiones de
arquitectura están en `docs/06-arquitectura.md`, pero ese archivo **no existe** aún;
`docs/01` §13 y `docs/02` §16 citan el documento de arquitectura como `docs/05-*`.
Traducción: la arquitectura está pendiente de escribirse y de numerarse. No trates
ningún nombre de ruta/función/job de `docs/05` como contrato final: lo vinculante es
el comportamiento, las reglas RN y el modelo de `docs/03`.

---

## 14. Guardarraíles para futuras IAs y desarrolladores

- **Primero el alcance MoSCoW**: 40 Must bloquean el release; lo Should/Could o fuera
  de alcance (§4) no se implementa sin orden explícita. Toda historia nueva va a
  v1.1/v2 salvo que sustituya una Must por decisión explícita.
- **Nunca** confíes en precio, duración, disponibilidad ni montos del navegador;
  recalcula en servidor/BD. Nunca uses float para dinero; nunca borres historial
  (desactiva/cancela con motivo); nunca guardes secretos/PII/tokens en claro ni en logs.
- Toda query de negocio lleva `tenant_id` y contexto RLS (`SET LOCAL`); toda mutación
  del panel verifica sesión + membresía + rol + pertenencia en el servidor.
- Dinero y tiempo: centavos `bigint`, instantes UTC `timestamptz`, cálculo/presentación
  en la zona del negocio. Las reglas críticas (exclusión de horarios, RLS, máquina de
  estados, idempotencia de webhooks/correo, expiración de holds, reembolsos) exigen
  prueba de integración contra Postgres real en CI.
- Antes de tocar pagos: confirmar especificación vigente de Mercado Pago (sandbox en
  dev/CI, producción solo en gestor de secretos) y que la plataforma jamás reciba
  datos de tarjeta ni fondos de clientes finales.
- Si una tarea exige datos sensibles, WhatsApp, CFDI, multi-sucursal o autoregistro:
  es v2 — detente y propón actualizar primero `docs/01` y `docs/04`.
- Al cerrar cualquier decisión de §11, actualiza el documento dueño (D/MD/DA) y este
  `CONTEXT.md` en el mismo cambio.

---

## 15. Glosario mínimo

| Término | Significado |
|---|---|
| Tenant / negocio | Cliente SaaS; unidad de aislamiento, configuración e identidad legal |
| Slug | Identificador público único (`/b/{slug}`), minúsculas/números/guiones |
| Servicio / profesional | Lo reservable / quien lo atiende (horario semanal, comisión, color) |
| Cita | Bloque cliente+profesional+servicio con estado y origen; atómica con snapshots |
| Hold | Retención del horario en `pendiente_pago` mientras dura el checkout (def. 15 min) |
| Transacción / gasto | Cobro (de cita o venta directa) inmutable / salida de dinero del negocio |
| Costo directo | Insumos + comisión del profesional, congelado al cobrar |
| Margen / utilidad estimada | (cobrado − costo directo)/cobrado · ingresos − costo directo − gastos − comisiones MP |
| Aviso integral/simplificado | Texto legal completo (art. 15) / extracto I–IV visible en la reserva (art. 16) |
| ARCO | Acceso, rectificación, cancelación, oposición (+ revocación del consentimiento) |
| Responsable / encargado | Quien decide el tratamiento (negocio o plataforma según datos) / quien trata por su cuenta |
| Bóveda restringida | Registros financieros sin PII tras la baja, solo lectura para `vault_reader` |
| Snapshot | Copia congelada de precio/costo/comisión/duración en cita y transacción |
...[truncated 8527 chars]