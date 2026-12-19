# 06 · Arquitectura de la plataforma — MVP

| Campo | Valor |
|---|---|
| Producto | SaaS multi-inquilino de agenda y analítica para negocios locales (nombre por definir) |
| Documento | Arquitectura de componentes, despliegue, seguridad, operación y plan de sprints |
| Versión | 0.2 — borrador para revisión (perfil de desarrollo 100 % gratuito y local) |
| Fecha | 2026-12-18 |
| Rama | `Documentation` |
| Depende de | `docs/01-requisitos-funcionales.md` v0.4 · `docs/02-requisitos-no-funcionales.md` v0.2 · `docs/03-modelo-datos.md` v0.2 · `docs/04-marco-legal.md` v0.1 · `docs/05-diagramas-secuencia.md` v0.1 |
| Estado | Borrador. Resuelve en diseño las decisiones DA-01 a DA-08 de `02` y MD-01, MD-05, MD-06 y MD-08 de `03`. **El desarrollo y las pruebas no requieren contratar nada:** el perfil gratuito de la sección 2.4 es el que se implementa ahora; los proveedores gestionados de la sección 3 son el objetivo de producción y se difieren hasta el despliegue. Las validaciones legales y contables (V-01 a V-10 de `04`) siguen siendo criterios de release |

---

## 1. Propósito, alcance y principios

Este documento fija **cómo se construye y opera** el MVP descrito en `docs/01`–`docs/05`: componentes, tecnologías, modelo de despliegue, manejo de secretos, trabajos programados, respaldos, observabilidad y orden de entrega. Las decisiones con consecuencias duraderas se registran como ADRs (sección 11). Es la fuente de verdad para la implementación y el README; el comportamiento funcional y el esquema de datos viven en `01`–`03`.

Principios que guían todas las decisiones:

1. **Monolito modular antes que microservicios.** Una sola aplicación Next.js con módulos de dominio delimitados, una base PostgreSQL y adaptadores para proveedores externos. Menos piezas móviles, transacciones locales y despliegues atómicos; suficiente para 50 negocios y diseñado para 500 sin reescribir (RNF-SCL-02).
2. **La base de datos es la última línea de defensa.** RLS forzada, restricciones de exclusión GiST, índices únicos parciales, triggers de inmutabilidad y funciones `SECURITY DEFINER` acotadas (sección 9 de `docs/03`). La aplicación valida para dar buena experiencia, pero no es la única garantía.
3. **Sin estado en el proceso.** Sesiones en base de datos, límites de tasa en Redis, colas y trabajos en tablas de Postgres, archivos en almacenamiento de objetos. Cualquier instancia puede atender cualquier solicitud y los jobs son idempotentes con `FOR UPDATE SKIP LOCKED` (RNF-SCL-03).
4. **Seguridad y privacidad por diseño.** Minimización de datos, solo cookies esenciales, sin scripts de terceros en la carga inicial, sin datos de tarjeta (SAQ A), tokens y credenciales siempre cifrados o hasheados, y trazabilidad de auditoría separada de los logs técnicos.
5. **Cumplimiento legal verificable.** Los bloqueos de publicación y pago en línea, las aceptaciones separadas, los plazos ARCO, la retención con bóveda restringida y la notificación de vulneraciones son parte de la arquitectura y de las pruebas de CI, no anexos posteriores.
6. **Costo proporcional al uso.** Servicios gestionados con planes bajos y escala a cero o bajo demanda; sin clústeres dedicados ni infraestructura ociosa en el MVP (RNF-OPS-01/02).
7. **Portabilidad de proveedores.** Dominio puro y adaptadores delgados (`PaymentsProvider`, `EmailProvider`, `ObjectStorage`, `KeyCipher`, `RateLimiter`). Cambiar de proveedor de correo, almacenamiento o cifrado no debe tocar las reglas de negocio.
8. **Costo cero para desarrollar.** Todo el entorno de desarrollo y las pruebas corren en la computadora del equipo con software libre y servicios locales (PostgreSQL, Redis, Mailpit, sistema de archivos), sin tarjetas ni cuentas de pago. Los proveedores gestionados se usan solo cuando se decida desplegar; las decisiones de la sección 3 no son un requisito para avanzar.

Alcance de esta versión: MVP con los 40 Must de `docs/01`, los 8 Should solo si el margen lo permite, y las validaciones externas pendientes antes del lanzamiento. No incluye multi-sucursal, CFDI, WhatsApp, inventario ni analítica avanzada.

---

## 2. Vista general de componentes

> **Cómo leer esta sección:** el diagrama y los componentes describen el **objetivo de producción**. El **perfil que se implementa ahora es gratuito y local** (sección 2.4): misma aplicación, mismo esquema y mismos adaptadores, pero con PostgreSQL, Redis, correo, archivos y cifrado locales. Ningún componente de pago es necesario para desarrollar, probar o completar el MVP.

```mermaid
flowchart TB
    subgraph NAV["Navegador (móvil primero, es-MX)"]
        PUB["Sitio público SSR<br/>/b/{slug}, reserva, gestión de cita"]
        PANEL["Panel del negocio<br/>dueño, recepción, profesional"]
        OPSUI["Consola de operador<br/>alta de negocios, incidentes, documentos"]
    end

    subgraph VERCEL["Vercel Pro · us-east-1 (iad1) · app monolítica modular"]
        NEXT["Next.js App Router + TypeScript estricto"]
        CASES["Casos de uso y dominio puro<br/>disponibilidad, precios, comisiones, estados"]
        ADAPTERS["Adaptadores<br/>Mercado Pago, Resend, R2, KMS, rate limit"]
        CRON["Route handlers /api/jobs/*<br/>invocados por Vercel Cron"]
    end

    subgraph DATA["Datos gestionados · us-east-1"]
        PG[("Neon PostgreSQL 16<br/>RLS forzada, btree_gist, citext")]
        REDIS[("Upstash Redis<br/>límites de tasa y heartbeats")]
        R2[("Cloudflare R2 + CDN<br/>logos optimizados y respaldos")]
    end

    subgraph EXT["Proveedores externos"]
        MP["Mercado Pago<br/>Checkout Pro, OAuth, pagos, reembolsos"]
        RESEND["Resend<br/>correo transaccional"]
        KMS["AWS KMS<br/>claves de cifrado"]
        OBS["Sentry + Better Stack<br/>errores, logs, sonda sintética"]
    end

    PUB --> NEXT
    PANEL --> NEXT
    OPSUI --> NEXT
    NEXT --> CASES
    CASES --> PG
    NEXT --> ADAPTERS
    ADAPTERS --> MP
    ADAPTERS --> RESEND
    ADAPTERS --> R2
    ADAPTERS --> KMS
    ADAPTERS --> REDIS
    NEXT --> REDIS
    CRON --> PG
    CRON --> ADAPTERS
    NEXT -.->|logs JSON y trazas| OBS
    CRON -.->|logs y check-ins| OBS
    OBS -.->|sonda HTTPS cada 60 s| PUB
    MP -.->|webhook firmado| NEXT
    RESEND -.->|webhooks de rebote y queja| NEXT
```

### 2.1 Componentes lógicos y responsabilidades

| Componente | Responsabilidad | Dónde vive | Referencias |
|---|---|---|---|
| Sitio público | Renderizado en servidor de la página del negocio, catálogo, disponibilidad, reserva en 4 pasos, páginas legales, gestión por token, estado de pago | Next.js App Router (RSC) en `localhost` (producción: Vercel); HTML inicial sin JS para contenido principal | HU-PUB, HU-AGE, HU-LEG-01, HU-LEG-03 |
| Panel del negocio | Agenda, citas, cobro y cierre, libro de movimientos, gastos, analítica, catálogo y configuración, clientes, cumplimiento ARCO, pagos y conciliación | Next.js App Router con sesión y autorización por rol en servidor | HU-ADM, HU-TRX, HU-ANA, HU-PAY, HU-LEG |
| Consola de operador | Alta de negocios e invitaciones, publicación de documentos de plataforma, registro y notificación de incidentes, canalización de ARCO recibidas por soporte; sin acceso general a datos de negocio (D-14) | Rutas `/ops` con `requirePlatformOperator` y contexto `app.is_platform_operator` | HU-ONB-01, HU-LEG-03/05 |
| Dominio puro | Disponibilidad, máquina de estados, cálculo de comisión y redondeo, márgenes, normalización de teléfono, días hábiles, derivación de tokens | `packages/domain`, sin I/O ni dependencias de framework; 100 % de reglas críticas probadas | RNF-MNT-01/02, RN-* |
| Acceso a datos | Migraciones SQL, consultas tipadas, helper de transacción con `SET LOCAL`, pruebas de RLS y restricciones | `packages/db` con Drizzle ORM + `pg` y SQL versionado | `docs/03` §9, RNF-SEC-05/11 |
| Adaptador de pagos | OAuth de marketplace, preferencias de Checkout Pro, consulta de pagos, reembolsos, verificación de firma de webhook, cifrado de tokens | `packages/integrations/mercadopago` + `packages/integrations/crypto` | HU-PAY, RN-PAY, RNF-SEC-07, RNF-INT-03 |
| Outbox y correo | Encolar correos dentro de la transacción de negocio, enviar con idempotencia, reintentos y supresión | Tabla `email_outbox` + worker `/api/jobs/emails` + Mailpit en local / Resend en producción | RNF-INT-01/02, RNF-UX-06 |
| Jobs programados | Expiración de holds, reintentos de webhooks, reembolsos, conciliación, alertas ARCO, retención y purgas | Route handlers `/api/jobs/*` invocados por `pnpm jobs:loop` en local o Vercel Cron en producción, protegidos con `CRON_SECRET` | RNF-AVL-06, RNF-OBS-04, RN-PAY-03/05 |
| Observabilidad | Logs JSON centralizados, errores con release y `request_id`, sonda sintética, alertas y tablero operativo | Consola en local; Sentry + Better Stack + Vercel Log Drains en producción | RNF-OBS-01 a 07 |

### 2.2 Estructura del repositorio

```text
/
├─ apps/
│  └─ web/                 # Next.js App Router: rutas públicas, panel, ops, API y jobs
├─ packages/
│  ├─ domain/              # funciones puras de negocio (sin I/O)
│  ├─ db/                  # migraciones SQL, cliente Drizzle/pg, helpers de transacción y RLS
│  ├─ integrations/        # adaptadores: pagos, correo, almacenamiento, cifrado, rate limit
│  ├─ ui/                  # componentes accesibles (Radix + Tailwind), formularios y layout
│  └─ config/              # ESLint, TypeScript, Tailwind, Vitest, Playwright
├─ docs/                   # 01–06 y ADRs
├─ scripts/                # seed, generador de datos de referencia, verificación de respaldos
├─ tests/                  # integración, e2e, carga k6, aislamiento
└─ .github/workflows/      # CI, migraciones, despliegue y tareas nocturnas
```

El monorepo usa **pnpm workspaces**. `packages/domain` no importa Next.js, base de datos ni SDKs de proveedores; si una regla de negocio necesita I/O, se orquesta en un caso de uso de `apps/web` o en una función de base de datos cuando la atomicidad lo exige (`docs/03` §9.3).

### 2.3 Ciclo de una solicitud

1. **Entrega:** en local, `next start` sirve la aplicación contra PostgreSQL local; en producción, el **CDN de Vercel** sirve estáticos y variantes de imagen y las rutas dinámicas se ejecutan en Functions en `iad1` (Node.js LTS) para minimizar la latencia contra Neon en `us-east-1`.
2. **Autenticación:** el servidor lee la cookie de sesión, calcula su hash y valida la sesión en base de datos; nunca confía en un `tenant_id` enviado por el navegador.
3. **Contexto de base de datos:** toda operación de negocio corre dentro de `withTenant(tenantId, userId, fn)`, que abre una transacción, ejecuta `SET LOCAL app.tenant_id` / `app.user_id` y llama a la consulta o función; al terminar la transacción el contexto se limpia solo.
4. **Acciones públicas y webhooks:** entran por funciones `SECURITY DEFINER` acotadas (`create_public_booking`, `process_webhook_event`, etc.) que resuelven el negocio por slug, token o cuenta de cobro; el rol de aplicación no recibe privilegios generales sobre tablas de plataforma.
5. **Efectos externos:** las llamadas a Mercado Pago, Resend o R2 ocurren después del `COMMIT` cuando es posible, o son idempotentes y reintentables. Un fallo del proveedor de correo o de pagos no revierte la reserva ya confirmada ni bloquea la operación principal (RNF-AVL-04).
6. **Respuesta:** HTML renderizado en servidor para páginas públicas y panel; JSON para endpoints de API y webhooks. Cabeceras de seguridad, `Cache-Control` explícito y sin PII en URLs ni logs.

### 2.4 Perfil gratuito de desarrollo (el que se implementa ahora)

Todo el stack de desarrollo corre en la computadora del equipo con Docker y software libre. No se necesita dominio, tarjeta, cuenta de Vercel, Neon, AWS ni Resend para construir y probar el MVP. Los adaptadores permiten que el mismo código use el proveedor local o el de producción sin cambiar el dominio.

| Capacidad | Perfil gratuito local (ahora) | Objetivo de producción (diferido) | Notas |
|---|---|---|---|
| Base de datos | **PostgreSQL 16 en Docker** con `btree_gist` y `citext`, volumen persistente y `pgAdmin`/`psql` opcional | Neon PostgreSQL 16 (ADR-01) | Mismo motor, mismas migraciones y RLS; no hay diferencias de SQL |
| Caché y límites de tasa | **Redis 7 en Docker** o adaptador en memoria para pruebas de una instancia | Upstash Redis (ADR-05) | La interfaz `RateLimiter` oculta el proveedor; las pruebas de concurrencia usan Redis real |
| Correo | **Mailpit** local (SMTP + interfaz web) que captura todos los correos | Resend con dominio propio (ADR-06) | No se envía correo real; los enlaces se abren desde Mailpit |
| Archivos e imágenes | **Sistema de archivos local** (`./.data/uploads`) servido por la app; `sharp` para variantes | Cloudflare R2 + CDN (ADR-07) | La interfaz `ObjectStorage` cambia de implementación sin tocar la UI |
| Cifrado de credenciales | **`LocalKeyCipher`** con clave AES-256-GCM en `.env` local y `key_version=1` | AWS KMS (ADR-08) | Prohibido en producción; sirve para probar el flujo completo de pagos en sandbox |
| Pagos | **Mercado Pago sandbox** (gratuito) con credenciales de prueba | Mercado Pago de cada negocio (producción) | Se prueban preferencias, webhooks simulados, reembolsos y contracargos |
| Jobs y cron | **Script local** `pnpm jobs:run` que invoca los mismos route handlers en bucle o por única vez | Vercel Cron / GitHub Actions (ADR-04) | Los jobs son idempotentes y se prueban con reloj simulado |
| Observabilidad | **Consola + logs JSON** y, opcionalmente, Sentry plan gratuito | Sentry + Better Stack (ADR-09) | No se requiere cuenta para desarrollar; las alertas se prueban con stubs |
| CI | **Scripts locales** (`pnpm check`, `pnpm test`, `pnpm test:e2e`) y GitHub Actions con minutos gratuitos | CI de GitHub Actions | El pipeline completo se puede ejecutar sin conexión salvo la instalación de dependencias |
| Hosting | **`localhost:3000`** | Vercel Pro (ADR-01) | El despliegue se decide después; el código no depende de Vercel para correr |

**Reglas del perfil gratuito:**

- `docker compose up -d` levanta PostgreSQL y Redis (y Mailpit) con las extensiones y roles del esquema; `pnpm db:migrate` aplica las migraciones y `pnpm db:seed` carga dos negocios sintéticos.
- Las variables de `.env.example` tienen valores locales funcionales (sin secretos reales); el arranque falla si se intenta usar `LocalKeyCipher` con `NODE_ENV=production`.
- Las pruebas de integración usan el PostgreSQL local, no mocks de base; las de correo usan Mailpit y las de pagos usan el sandbox gratuito de Mercado Pago o un stub firmado.
- No se guardan datos reales de clientes en el entorno local; los datos semilla son ficticios.
- Cuando se decida desplegar, se sustituyen los adaptadores y se contratan los servicios de la sección 3; el esquema, las reglas y las pruebas no cambian.

---

## 3. Decisiones de arquitectura (DA y MD)

| ID | Decisión | Elección para el MVP | Por qué encaja | Alternativas descartadas | ADR |
|---|---|---|---|---|---|
| DA-01 | Hosting de aplicación y base de datos | **Vercel Pro** (Next.js, Functions Node.js en `iad1`) + **Neon PostgreSQL 16** en `aws-us-east-1` con pooler, PITR y roles separados + **Cloudflare R2/CDN** para objetos + **Upstash Redis** en `us-east-1` | Despliegue atómico, previews por PR, CDN global, Postgres gestionado con RLS real, ramas de base para CI/staging y costo bajo; todo en una región | Supabase (auth/storage acoplados y RLS con rol propietario), Railway/Fly.io (más operación de infraestructura), RDS/Aurora (costo fijo mayor), VPS propio (parches y disponibilidad) | ADR-01, ADR-02 |
| DA-02 | Correo transaccional | **Resend** con dominio propio, SPF/DKIM/DMARC, clave de idempotencia por mensaje, webhooks de rebote/queja y modo sandbox con lista de destinatarios permitidos en desarrollo/staging | Buena entregabilidad, API simple, idempotencia nativa y webhooks; sin marketing ni rastreo | Postmark (válido, mayor costo por volumen), Amazon SES (más configuración y salida de sandbox), SMTP propio (reputación y operación) | ADR-06 |
| DA-03 | Colas y tareas programadas | **Outbox en PostgreSQL** (`email_outbox`, `webhook_events`, `payment_refunds`, holds) + **Vercel Cron** cada minuto o menos frecuente según el job + `FOR UPDATE SKIP LOCKED`, reintentos con retroceso y **Sentry Cron Monitors** para latido | Sin infraestructura extra; transaccional con los datos; idempotente y observable; cumple RNF-AVL-06 y SCL-03 | Redis Queue/BullMQ (requiere worker persistente), SQS (otro proveedor y DLQ), Trigger.dev/Inngest (poderoso pero innecesario para el volumen del MVP) | ADR-04 |
| DA-04 | Límites de tasa y tiempo real | **Upstash Redis** (`@upstash/ratelimit`) para límites por IP/correo compartidos entre instancias, con fallo seguro: login y escrituras se cierran si Redis no responde, la lectura pública se degrada. **Tiempo real:** sin bus dedicado en el MVP; el panel refresca por sondeo cada 5 s y al recuperar foco o tras cada mutación | Cumple RNF-SEC-04 y RNF-AVL-05 sin un proveedor de tiempo real ni conexiones largas en funciones serverless; el sondeo es el mecanismo de respaldo siempre activo | Pusher/Ably (otro subprocesador y costo), SSE sobre Postgres (conexiones largas al pooler), WebSockets (no encaja con funciones serverless) | ADR-05, ADR-10 |
| DA-05 | Almacenamiento de imágenes | **Cloudflare R2** (bucket privado para originales, bucket público con variantes optimizadas) + **Cloudflare CDN**; re-codificación en servidor con `sharp` a WebP/AVIF (logo ≤ 60 KB, `srcset`), nombre aleatorio y sin SVG | Egress barato, CDN global, original nunca público, imágenes fuera de la base (RNF-SCL-05, RNF-PERF-09, RNF-SEC-08) | Vercel Blob (sencillo pero sin procesamiento propio), Supabase Storage (no aplica), disco local (no sirve en serverless) | ADR-07 |
| DA-06 | Seguimiento de errores y monitoreo | **Sentry** (errores de servidor/cliente con release, `request_id`, `tenant_id`, scrubbing de PII y Cron Monitors) + **Better Stack** (sonda sintética cada 60 s desde ≥ 2 regiones, logs centralizados ≥ 30 días, alertas y canal de guardia) | Cubre RNF-OBS-01 a 06 con proveedores maduros y bajo costo; logs separados de la auditoría funcional | Solo Vercel Observability (retención corta y alertas limitadas), Datadog (costo alto para el MVP), monitoreo propio (no confiable ante caída del mismo proveedor) | ADR-09 |
| DA-07 | Cifrado de credenciales de pago | **AWS KMS** (clave simétrica en `us-east-1`) + cifrado de sobre **AES-256-GCM** en la aplicación: cada token se cifra con una DEK aleatoria que se envuelve con KMS; `payment_account_secrets.key_version` identifica la clave; acceso a AWS por OIDC de Vercel a un rol IAM de privilegio mínimo | La clave nunca vive en la base ni en el repositorio; rotación por versión sin re-desplegar; descifrado solo en memoria y solo en funciones de pagos (RNF-SEC-07) | Clave AES en variable de entorno (rotación con redeploy y riesgo de fuga), pgcrypto en base (clave dentro de la base), HashiCorp Vault (más operación) | ADR-08 |
| DA-08 | Región, respaldos y subprocesadores | **Región primaria `us-east-1`** (Vercel `iad1`, Neon `aws-us-east-1`, Upstash/R2/KMS/Sentry/Better Stack/Resend en EE. UU.). Respaldo diario lógico a R2 con retención de 14 días + PITR de Neon de 7 días; restauración documentada con RTO ≤ 4 h. Lista de subprocesadores publicada en `platform_documents` y contratos de encargo antes del lanzamiento | Una sola región reduce latencia y costo; los respaldos y la bóveda cumplen RNF-AVL-02/03 y RNF-PRIV-04/06; la transferencia internacional desde México se informa en el aviso y se contrata (V-10) | Multirregión activa (fuera de alcance y costo), región en México (sin proveedor gestionado equivalente de bajo costo), respaldos solo del proveedor (retención insuficiente) | ADR-01, ADR-11 |
| MD-01 | Autenticación gestionada vs. propia | **Propia**, con tablas `users`, `sessions` y `password_reset_tokens`, hash **argon2id**, tokens de sesión aleatorios de ≥ 128 bits hasheados con SHA-256 en base, cookie `HttpOnly; Secure; SameSite=Lax; Path=/`, expiración absoluta ≤ 7 días, invalidación en servidor y límites de intentos | Mantiene el modelo de `docs/03`, el control de evidencias y aceptaciones, y evita acoplar el RLS y los roles a un proveedor de identidad; portable entre proveedores de Postgres | Supabase Auth/Auth0/Clerk (sincronización de usuarios y RLS adicional, costo por usuario, menor control de sesiones y aceptaciones) | ADR-03 |
| MD-05 | Comisión del proveedor y conciliación | Se guarda `processing_fee_cents` desde el recurso de pago al aprobar; si el proveedor no la informa, se registra 0 y se marca alerta de conciliación manual. Job `reconcile-payments` cada 10 min consulta pagos pendientes de holds vigentes o vencidos y pagos aprobados no registrados; reporte diario de discrepancias (objetivo cero). La analítica sigue la regla de `docs/03` §8 y excluye comisiones de pagos reembolsados, en contracargo o sin transacción | Cierra la implementación de MD-05 sin depender de una conciliación bancaria que el MVP no hace; el momento exacto de la comisión y su devolución en reembolsos se validan con el proveedor y el contador (V-06) | Conciliación contable automática contra estado de cuenta (fuera de alcance), prorratear comisión por línea (contradice D-19/RN-ANA-02) | ADR-12 |
| MD-06 | Token de gestión de citas | **HMAC-SHA-256** con anillo de claves del servidor: `token = base64url(HMAC-SHA-256(clave_version, appointment_id))`, y en `appointments.manage_token_hash` se guarda `SHA-256(token)`. El worker prueba las versiones aceptadas hasta encontrar la que coincide con el hash almacenado y arma el enlace; nunca guarda el token en `payload` ni en logs. La validación solo compara `SHA-256(token)` contra el hash; rotación con versiones anteriores aceptadas hasta 30 días después de la última cita creada con esa clave | Cumple RNF-SEC-12 y RNF-PRIV-05 sin columnas nuevas; el token es determinista para el worker y no recuperable de la base; rotación sin romper enlaces vigentes | Token aleatorio cifrado en `email_outbox.payload` (requiere clave y amplía la superficie de fuga), token en claro en la base (prohibido) | ADR-13 |
| MD-08 | Días hábiles y festivos ARCO | Calendario oficial en configuración versionada del repositorio (`packages/domain/src/calendar/mx-holidays.ts`): lunes a viernes excluyendo festivos oficiales publicados en el DOF; función pura `addBusinessDays` con zona `America/Mexico_City` y reloj inyectable; actualización anual revisada por el equipo legal. No es configurable por negocio en el MVP | Determinista, testeable con reloj simulado y suficiente para los plazos legales; el calendario concreto se valida con abogado (V-02) | Tabla de festivos administrable por negocio (complejidad sin requisito), cálculo con días naturales (incumple LFPDPPP) | ADR-14 |

> **Estas decisiones no obligan a pagar nada para avanzar.** La columna “Elección para el MVP” describe el objetivo cuando se despliegue; el desarrollo usa el perfil gratuito de la sección 2.4 (ADR-15). DA-01, DA-02, DA-05, DA-06, DA-07 y DA-08 se confirman al contratar producción; DA-03 y DA-04 se implementan primero con equivalentes locales (script de jobs y Redis en Docker) detrás de los mismos adaptadores. La decisión de gratuidad total del despliegue se pospone explícitamente.

---

## 4. Aplicación, módulos y controles de acceso

### 4.1 Módulos funcionales

| Módulo | Rutas orientativas | Roles con acceso | Historias |
|---|---|---|---|
| Sitio público | `/b/[slug]`, `/b/[slug]/reservar`, `/b/[slug]/aviso-de-privacidad`, `/b/[slug]/terminos`, `/g/[token]` (gestión y estado de pago), `/sitemap.xml`, `/robots.txt` | Público; gestión solo con token de la cita | HU-PUB-01 a 03, HU-AGE-01 a 06, HU-LEG-01 |
| Autenticación y cuenta | `/ingresar`, `/recuperar`, `/invitacion/[token]`, `/panel/perfil` | Público con límites de tasa; panel autenticado | HU-SEC-02, HU-SEC-03, HU-LEG-03 |
| Agenda y citas | `/panel/agenda`, `/panel/citas`, `/panel/citas/nueva` | Dueño, recepción (todas); profesional (solo sus citas, lectura y cierre permitido) | HU-AGE-06, HU-ADM-07, HU-ADM-08 |
| Catálogo y configuración | `/panel/servicios`, `/panel/profesionales`, `/panel/horarios`, `/panel/bloqueos`, `/panel/configuracion`, `/panel/legal` | Dueño; recepción solo lectura si la matriz lo permite | HU-ADM-01 a 06, HU-ONB-01, HU-LEG-01 |
| Transacciones y gastos | `/panel/movimientos`, `/panel/gastos`, acciones de cobro y cierre | Dueño y recepción (sin gastos ni cancelaciones); profesional solo “Completar cita” de sus citas pagadas | HU-TRX-01 a 05, HU-PAY-06 |
| Analítica | `/panel/analitica` (dashboard y reportes) | Solo dueño | HU-ANA-01 a 06 |
| Clientes | `/panel/clientes`, `/panel/clientes/[id]` | Dueño y recepción; exportar/anonimizar/ARCO solo dueño | HU-ADM-09, HU-LEG-02, HU-LEG-04 |
| Pagos en línea | `/panel/pagos` (conexión OAuth, estado, libro y conciliación) | Solo dueño para conectar/activar/desconectar; dueño y recepción para consultar | HU-PAY-01, HU-PAY-07 |
| Cumplimiento | `/panel/cumplimiento` (ARCO, avisos, términos, incidentes que afectan al negocio) | Solo dueño | HU-LEG-01, HU-LEG-02, HU-LEG-04, HU-LEG-05 |
| Consola de operador | `/ops/negocios`, `/ops/documentos`, `/ops/incidentes`, `/ops/arco` (canalización) | Solo operador de plataforma (`users.is_platform_operator`) | HU-ONB-01, HU-LEG-03, HU-LEG-05 |
| API y webhooks | `/api/availability`, `/api/public/*`, `/api/webhooks/mercadopago`, `/api/webhooks/resend`, `/api/jobs/*`, `/api/health` | Público con límites; webhooks con firma; jobs con `CRON_SECRET` | RN-AGE-01, RNF-INT-01/03, RNF-OBS-05 |

### 4.2 Autenticación y sesiones (MD-01, ADR-03)

- **Contraseñas:** argon2id con parámetros calibrados para ~150–250 ms en el hardware de producción (referencia OWASP: memoria ≥ 19 MiB, iteraciones y paralelismo ajustados; se revisan anualmente). Mínimo 10 caracteres, sin igual al correo ni en la lista local de contraseñas comunes. El hash nunca se registra ni se devuelve.
- **Sesiones:** token aleatorio de 32 bytes (256 bits) en cookie `__Host-sommi_session` con `HttpOnly; Secure; SameSite=Lax; Path=/`, sin `Domain`. En `sessions` solo se guarda `SHA-256(token)`, `user_id`, `created_at`, `expires_at` (≤ 7 días absolutos), `revoked_at` y metadatos mínimos. Cada solicitud valida la sesión en base de datos, que el usuario siga activo y que su membresía esté activa; cerrar sesión o cambiar contraseña revoca las sesiones en servidor.
- **Recuperación de contraseña:** el token se deriva con HMAC-SHA-256 y contexto `reset` sobre `password_reset_tokens.id` (sección 7.3); en la base solo se guarda su SHA-256, es de un solo uso y expira en 30 minutos. El correo se encola en `email_outbox` con `payload` que solo contiene `password_reset_token_id`; el worker deriva el token al renderizar el enlace y lo envía de inmediato. La respuesta es idéntica exista o no el correo; al cambiar la contraseña se revocan las demás sesiones. El token nunca se escribe en `email_outbox.payload`, logs ni auditoría.
- **Invitaciones:** el token se deriva con HMAC-SHA-256 y contexto `invite` sobre `invitations.id`; en `invitations.token_hash` solo se guarda su SHA-256, con expiración de 72 horas y un solo uso. La invitación y el correo `invitacion_usuario` se encolan en la misma transacción (`idempotency_key = invitation:{id}`; el `payload` solo referencia `invitation_id`); el worker deriva el enlace al enviar y los reintentos emiten el mismo token, sin regenerarlo ni invalidar el anterior. El acceso a la invitación no crea sesión hasta establecer la contraseña y aceptar los documentos de plataforma.
- **Límites de intentos (Upstash Redis):** 5 fallos por correo y 20 por IP en 15 minutos con bloqueo temporal (HTTP 429 y `Retry-After`); recuperación limitada a 3 solicitudes por correo por hora; respuestas genéricas. Si Redis no está disponible, login y escrituras fallan cerrados; la lectura pública puede seguir sirviéndose desde CDN o degradarse (RNF-SEC-04).
- **Re-autenticación (Should):** acciones sensibles (cambiar contraseña o correo, conectar/desconectar pagos, anonimizar un cliente) exigen contraseña actual o sesión reciente ≤ 15 minutos. Si no se implementa en el MVP, no se muestra como opción a medias; se prioriza como primer Should del sprint 7.
- **2FA (Should, HU-SEC-04):** TOTP con códigos de recuperación si el tiempo lo permite; si no, queda fuera del MVP sin UI incompleta.

### 4.3 Autorización y contexto de base de datos

La autorización es **siempre del servidor** y ocurre en dos capas que no se sustituyen:

1. **Aplicación:** cada layout y cada acción/route handler llama a `requireSession()`, `requireRole(...)` y `requireTenantResource(...)`; la matriz de permisos de `docs/01` §3.2 se implementa como una tabla declarativa `permissions[role][action]` con pruebas exhaustivas por rol y acción. Ocultar botones no cuenta como control. Los usuarios con `is_platform_operator` no obtienen acceso a datos de negocio: solo usan las funciones de plataforma permitidas.
2. **PostgreSQL:** todas las transacciones de negocio fijan `SET LOCAL app.tenant_id` y `app.user_id` (o `app.is_platform_operator = 'on'` en el backend de plataforma). Las políticas RLS y los privilegios de rol restringen filas y operaciones aunque la capa de aplicación tenga un error. Las funciones de escritura que exigen atomicidad o privilegios especiales son `SECURITY DEFINER` acotadas (`docs/03` §9.3).

Reglas de implementación:

- Prohibido construir SQL con concatenación o `Prisma.raw`/`sql.raw` con entrada de usuario; Drizzle y `pg` con parámetros enlazados. Las funciones de analytics y reportes son SQL parametrizado revisado y con `tenant_id` obligatorio.
- Los identificadores públicos son UUID; nunca se confía en `tenant_id` de URL, formulario o cabecera.
- Las acciones de servidor y route handlers mutables verifican `Origin`/`Host` (protección CSRF adicional a `SameSite=Lax`); los formularios usan tokens de sesión, no tokens CSRF en URL.
- La consola de operador usa el mismo login, con `is_platform_operator` no editable por el rol de aplicación (`REVOKE UPDATE` + trigger) y auditoría de cada acción.

### 4.4 Cabeceras, contenido y accesibilidad

- **HTTPS y cabeceras** (en `next.config` y middleware, verificadas por prueba automatizada): HSTS `max-age=31536000; includeSubDomains` (sin `preload` hasta validar todos los subdominios), `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin` y `no-referrer` en páginas con token, `Permissions-Policy` mínima, `frame-ancestors 'none'`, `Cross-Origin-Opener-Policy: same-origin`.
- **CSP en modo enforcing** con nonce por solicitud para scripts de Next.js; sin `unsafe-inline` en scripts; `form-action 'self' https://www.mercadopago.com.mx https://*.mercadopago.com.mx` (los dominios exactos se fijan con la documentación vigente del proveedor); `img-src 'self' data: <CDN de imágenes>`; sin orígenes de terceros en la carga inicial.
- **Renderizado:** HTML semántico en servidor; componentes cliente solo para interacción (selector de horarios, cuenta regresiva del hold, agenda). Las páginas públicas funcionan sin JavaScript para contenido y SEO; `lang="es-MX"`; metadatos, Open Graph, JSON-LD y sitemap.
- **Contenido legal:** Markdown de avisos y términos renderizado en servidor con sanitización estricta; sin `dangerouslySetInnerHTML` con datos de usuario. Los enlaces a Google Maps son `<a>` sin iframe ni script.
- **Accesibilidad WCAG 2.1 AA:** Radix UI para diálogos/menús con foco atrapado y devuelto; formularios con etiquetas asociadas, errores anunciados (`aria-live`) y resumen de errores; foco visible; contraste; objetivos táctiles ≥ 44 px; cuenta regresiva del hold anunciada en texto a los 2 minutos restantes; pruebas axe-core en CI y auditoría manual con teclado y lector de pantalla antes del lanzamiento.

### 4.5 Imágenes y archivos

- Solo el dueño sube logo (JPEG/PNG/WebP, ≤ 2 MB). El route handler verifica tipo real por firma de bytes (no extensión ni `Content-Type`), rechaza SVG y archivos que no sean imagen, y limita dimensiones para evitar bombas de descompresión.
- `sharp` re-codifica a WebP/AVIF en variantes (p. ej. 64, 128, 256, 512 px), elimina EXIF/metadatos y genera `srcset`. El original se guarda en R2 privado; las variantes públicas usan nombre aleatorio con hash y `Cache-Control: immutable`, servidas por CDN con `Content-Type` correcto y sin ejecución. Límite de cuota por negocio y limpieza de variantes anteriores al reemplazar el logo.

---

## 5. Datos, RLS y migraciones

### 5.1 Topología y roles de PostgreSQL

**Desarrollo (gratuito):** PostgreSQL 16 en Docker con `btree_gist` y `citext`, volumen persistente y los mismos roles de la tabla; conexión local por `localhost:5432` y TLS opcional en desarrollo. **Producción (diferida):** Neon PostgreSQL 16 en `aws-us-east-1`, con las mismas extensiones, conexiones TLS (`sslmode=verify-full`) a través del pooler en modo transacción; el extremo se restringe con la lista de IP permitidas de Neon a las IP estáticas de salida de Vercel y a los runners de CI (o conexión privada equivalente). No hay acceso público abierto con credenciales de la aplicación. El esquema, las políticas y las pruebas son idénticos en ambos entornos.

| Rol | Login | Privilegios | Uso |
|---|---|---|---|
| `app_migrator` | Sí, solo CI/CD | Dueño del esquema; DDL; ejecuta migraciones con bloqueo consultivo | Migraciones versionadas; nunca se usa en runtime |
| `app_runtime` | Sí, vía pooler | `SELECT/INSERT/UPDATE/DELETE` solo en tablas permitidas; `EXECUTE` en funciones concedidas; **sin** `BYPASSRLS`, sin ser dueño, sin DDL | Aplicación web (peticiones del panel, sitio, webhooks) |
| `app_worker` | Sí, vía pooler | Solo `EXECUTE` en funciones de trabajos y claim; acceso mínimo a tablas | Jobs de correo, holds, reembolsos, webhooks, retención |
| `app_definer` | No | `NOLOGIN`, dueño de las funciones `SECURITY DEFINER`; `BYPASSRLS` solo para que las funciones puedan operar sobre tablas con RLS forzada; sin acceso directo desde la aplicación | Funciones acotadas de `docs/03` §9.3, con `search_path` fijo, sin SQL dinámico y con `EXECUTE` revocado de `PUBLIC` |
| `vault_reader` | Sí, credencial separada | Solo `SELECT` en las vistas del esquema `vault`; sin acceso a tablas operativas | Contador o asesor legal, mediante sesión controlada y auditada |

Notas de seguridad:

- `app_definer` es un rol de servicio bloqueado (`NOLOGIN`), no utilizado por ninguna conexión de aplicación; cada función que posee valida parámetros, permisos y tenant, y registra auditoría. La prueba de seguridad verifica que `app_runtime` y `app_worker` no tienen `BYPASSRLS`, no son dueños de tablas y no pueden ejecutar DDL.
- El esquema `vault` se crea con vistas de solo lectura sobre columnas financieras sin PII; el acceso de `vault_reader` se entrega por credenciales efímeras tras una función que registra apertura de sesión en `audit_logs`, y la actividad de base de datos se conserva en los logs de Neon. La aplicación y los negocios no tienen privilegios sobre `vault`.
- Límites de sesión: `statement_timeout` de 5 s en web y 30 s en jobs, `idle_in_transaction_session_timeout` de 10 s, `lock_timeout` de 3 s, `application_name` por ambiente. En local se aplican los mismos valores con el cliente `pg`. En producción, el pool por instancia de función es pequeño (máx. 5 conexiones) y se libera con `attachDatabasePool` de `@vercel/functions`; el pooler de Neon multiplexa.

### 5.2 Patrón de acceso y transacciones

```text
withTenant(tenantId, userId, async (tx) => {
  await tx.execute(sql`select set_config('app.tenant_id', ${tenantId}, true)`);
  await tx.execute(sql`select set_config('app.user_id', ${userId}, true)`);
  // consultas y mutaciones del caso de uso, en la misma transacción
});
```

- Las lecturas públicas usan exclusivamente funciones `SECURITY DEFINER` (`get_storefront`, `get_public_booking_catalog`, `get_public_terms`, `get_public_privacy_notice`, `get_appointment_by_token`, `create_public_booking`, `cancel_or_reschedule_by_token`), que resuelven el negocio por slug o token y devuelven solo columnas públicas.
- Las lecturas del panel también corren en transacción con contexto de tenant (`BEGIN READ ONLY` cuando no hay escritura) para que RLS se aplique.
- Los webhooks y jobs usan sus propias funciones (`process_webhook_event`, `complete_refund`, `apply_chargeback`, `claim_email_batch`, `enforce_tenant_retention`, etc.) y nunca reciben acceso general a tablas de negocio.
- Las operaciones que llaman a un proveedor externo no mantienen transacciones abiertas durante la llamada de red: primero se confirma el estado local y el efecto externo se ejecuta como paso idempotente posterior (o al revés con clave de idempotencia y reconciliación). Excepción controlada: la creación de la preferencia de checkout se hace después de crear la cita y, si falla, se compensa cancelando la cita (flujo 3 de `docs/05`).

### 5.3 Migraciones y evolución del esquema

- Migraciones **SQL versionadas** en `packages/db/migrations/NNNN_descripcion.sql`. En desarrollo, `python packages/db/migrar.py` ejecuta `psql` dentro de Docker como `app_migrator`; `migraciones.historial`, la suma de verificación y `pg_advisory_lock` evitan reaplicaciones, cambios silenciosos y carreras. El despliegue está diferido.
- La CI levanta `postgres:16` con `btree_gist` y `citext`, aplica todas las migraciones desde cero y ejecuta la suite de integración; también aplica las migraciones nuevas sobre una copia con datos del release anterior.
- Patrón **expandir–migrar–contraer** con al menos un release de separación para cambios destructivos; las migraciones son compatibles hacia atrás con la versión anterior de la aplicación (RNF-AVL-07/08, RNF-MNT-05).
- Las vistas y funciones de analítica, RLS y `SECURITY DEFINER` viven en migraciones revisadas; los cambios de seguridad requieren revisión adicional y pruebas de aislamiento.
- Datos semilla: catálogo de prueba y negocios sintéticos para desarrollo/staging; los documentos de plataforma legales se cargan por función de publicación cuando el equipo legal los aprueba, nunca con textos de ejemplo en producción.

### 5.4 Verificación automatizada de la base

La suite de integración (Vitest contra Postgres real, con `app_runtime` y `app_worker`, no con superusuario) comprueba en cada PR:

- Que todas las tablas con `tenant_id` tienen RLS habilitada y forzada, política de aislamiento y prueba de acceso cruzado entre dos negocios (lectura y escritura).
- Que `app_runtime` no puede hacer DDL, no es dueño, no tiene `BYPASSRLS` y no puede leer `payment_account_secrets`, `webhook_events`, `platform_documents` ni `security_incidents` directamente.
- La restricción de exclusión GiST, índices únicos parciales, CHECKs, triggers de inmutabilidad y transiciones de estado; los efectos atómicos de aprobación, reembolso y contracargo; la idempotencia de webhooks y reembolsos; la expiración de holds y la aprobación tardía.
- Que las funciones `SECURITY DEFINER` tienen `search_path` fijo, `EXECUTE` revocado de `PUBLIC` y solo concedido a los roles previstos.
- Que cada tabla de negocio tiene índices que empiezan por `tenant_id` y que las consultas principales no hacen sequential scan sobre tablas grandes (RNF-SCL-04).

---

## 6. Pagos en línea, alcance PCI y conciliación

### 6.1 Modelo de integración con Mercado Pago

- **Perfil gratuito:** se usa una aplicación de prueba (sandbox) de Mercado Pago con credenciales de prueba y usuarios de prueba; no tiene costo ni requiere una cuenta de negocio real. Los webhooks se simulan con firmas de prueba o desde el panel de desarrolladores; en producción se usa la aplicación marketplace real.
- **Aplicación de plataforma (marketplace):** la plataforma registra una aplicación en Mercado Pago con `client_id`, `client_secret` y URL de redirección OAuth; cada negocio conecta su propia cuenta de cobro mediante OAuth con `state` aleatorio de un solo uso (hash en `oauth_states`, 10 minutos). El dinero entra directamente a la cuenta del negocio; la plataforma no capta, retiene ni dispersa fondos (D-17).
- **Tokens por negocio:** `access_token` y `refresh_token` se cifran con el esquema de sobre de la sección 7 y se guardan en `payment_account_secrets`. Solo las funciones de pagos (`save_payment_account_tokens`, `get_payment_account_token`) acceden a esa tabla; el token descifrado existe solo en memoria del servidor durante la llamada al proveedor y nunca se devuelve al navegador, se escribe en logs, auditoría o `email_outbox`.
- **Checkout Pro hospedado:** la plataforma crea una preferencia con `external_reference = appointment_id`, monto = `appointments.list_price_cents`, `notification_url` al webhook y `back_urls` a la página de estado. El cliente es redirigido al dominio de Mercado Pago; la plataforma no incrusta formularios de tarjeta ni carga su SDK en la página pública.
- **Webhook:** `POST /api/webhooks/mercadopago` verifica la firma según la especificación vigente (cabeceras `x-signature` y `x-request-id`, `data.id` y tolerancia de tiempo), rechaza con 401/403 firmas inválidas y responde rápido. Para eventos válidos consulta el recurso de pago con el token del negocio, normaliza los datos (id, estado, monto, comisión, marca y últimos 4 si existen, fechas) y llama a `process_webhook_event`; el efecto es atómico e idempotente por `(provider, provider_event_id)` y por `provider_payment_id`. El detalle de los flujos está en `docs/05` §6 y §7.
- **Timeouts y reintentos:** conexión ≤ 5 s y lectura ≤ 10 s (RNF-INT-03), versión de API fijada en un cliente tipado y documentada; reintentos solo en operaciones idempotentes (consulta de pagos, reembolsos con clave de idempotencia) con retroceso exponencial y límite. Una caída del proveedor no afecta agenda, cobro manual ni citas ya pagadas; en reserva nueva se muestra error claro y se libera el hold (RNF-AVL-04).

### 6.2 Reembolsos, contracargos y conciliación

- **Reembolsos:** el job `process-refunds` (cada minuto) reclama `payment_refunds` en `pendiente`/`fallido` con `next_retry_at <= now()` usando `FOR UPDATE SKIP LOCKED`, descifra el token de la cuenta, llama a la API de reembolsos con monto total y clave de idempotencia local (`payment_refund_id`), guarda `provider_refund_id` y confirma con `complete_refund`. Si el proveedor no garantiza idempotencia en la API de reembolsos, antes de reintentar se consultan los reembolsos del pago y se reutiliza el `provider_refund_id` existente; ambos caminos se prueban en sandbox (V-06). Los fallos actualizan `last_error`, `attempts` y `next_retry_at`; tras N intentos se alerta al dueño y al canal de guardia. La alerta `reembolso_pendiente > 15 min` está configurada (RNF-OBS-04).
- **Contracargos:** se registran por webhook o notificación del proveedor con `apply_chargeback`; la evidencia y la disputa se gestionan en el panel de Mercado Pago. La plataforma solo refleja el estado en `payments` y cancela la transacción cuando existe (flujo 7.2 de `docs/05`).
- **Conciliación (MD-05, RNF-INT-04):** `reconcile-payments` corre cada 10 minutos y consulta al proveedor:
  - pagos en estado pendiente asociados a holds vigentes o vencidos (incluidas citas ya canceladas por `pago_no_completado`) para detectar aprobaciones tardías que nunca llegaron por webhook;
  - pagos aprobados en el proveedor para el periodo reciente que no existan en `payments`.
  Los hallazgos se procesan con el mismo `process_webhook_event` usando un `provider_event_id` sintético determinista (`reconcile:{payment_id}:{status}`), por lo que son idempotentes; un pago aprobado sin horario disponible sigue el camino de aprobación tardía con reembolso total. Se genera un **reporte diario de discrepancias** (debe ser cero) y se alerta si aparece cualquier diferencia.
- **Comisión de procesamiento:** se toma del recurso de pago al aprobar; si el proveedor no la informa, se registra 0 y se abre una alerta operativa para revisión manual (MD-05). La analítica resta la comisión solo en la utilidad estimada y la excluye cuando el pago queda `reembolsado`, `contracargo` o sin transacción (RN-ANA-02). El momento exacto en que el proveedor informa la comisión y su tratamiento en reembolsos totales se valida con el proveedor y el contador (V-06); si el proveedor no devuelve la comisión al reembolsar, el impacto contable se documenta y se ajusta la regla con aprobación del contador.

### 6.3 Alcance PCI DSS: SAQ A

El alcance PCI del MVP es **SAQ A** (comerciante que externaliza por completo la captura de datos de tarjeta a un proveedor certificado y solo redirige al checkout hospedado):

| Control | Implementación en la plataforma |
|---|---|
| Datos de tarjeta | Nunca tocan la plataforma: no hay formularios, iframes ni SDK de tarjeta en el dominio propio; PAN, CVV y vencimiento no existen en tablas, logs, analítica ni correos |
| Checkout | Redirección de nivel superior al dominio de Mercado Pago; el retorno del navegador no confirma pagos, solo el webhook firmado |
| Tokens y secretos | Tokens OAuth cifrados con sobre AES-256-GCM y KMS; `client_secret` y secreto de webhook en el gestor de secretos; rotación documentada |
| Superficie web | CSP estricta con `form-action` limitado a la plataforma y los dominios del proveedor; sin scripts de terceros en la carga inicial; cabeceras de seguridad y TLS |
| Validación de entrada | Esquemas Zod rechazan y no registran cuerpos con apariencia de PAN/CVV; el logger y Sentry redactan campos sensibles |
| Webhooks | Verificación de firma, tolerancia de tiempo, registro saneado, idempotencia y reintentos |
| Terceros | Contrato con Mercado Pago como proveedor del negocio; la plataforma mantiene su propia evidencia SAQ A y revisa el alcance ante cualquier cambio de integración |
| Pruebas | Suite que envía cargas con PAN/CVV a endpoints propios y verifica que no se persisten ni aparecen en logs; checklist SAQ A firmado antes del lanzamiento (RNF-SEC-07) |

---

## 7. Cifrado, secretos y gestión de claves

### 7.1 Credenciales de pago (DA-07, ADR-08)

- **Perfil gratuito (ahora):** `LocalKeyCipher` con **AES-256-GCM** y una clave de 32 bytes en `.env.local` (nunca en el repositorio), `key_version=1`. Usa el mismo formato de blob y el mismo AAD que producción para no cambiar código al migrar. En desarrollo las credenciales son de Mercado Pago sandbox; no hay costo ni servicio externo. El arranque bloquea `LocalKeyCipher` con `NODE_ENV=production` hasta que se decida el mecanismo de producción.
- **Cifrado de sobre con AWS KMS (objetivo de producción):** por cada token se genera una DEK aleatoria de 256 bits; el token se cifra con **AES-256-GCM** usando nonce aleatorio de 12 bytes y datos autenticados adicionales (AAD) `tenant_id || payment_account_id || campo`; la DEK se envuelve con la clave simétrica de KMS. El blob guardado en `payment_account_secrets.access_token_enc`/`refresh_token_enc` tiene un formato versionado interno: `[versión 1][longitud y DEK envuelta][nonce][ciphertext][tag]`. `key_version` identifica la versión de clave; la clave raíz nunca sale de KMS ni vive en la base, el repositorio o variables de entorno.
- **Acceso a AWS:** cuando se despliegue con KMS, Vercel se federa con AWS mediante OIDC y asume un rol IAM de privilegio mínimo con `kms:Decrypt`, `kms:GenerateDataKey` y `kms:DescribeKey` únicamente sobre la clave de pagos; no hay claves estáticas de AWS en variables de entorno. Si al desplegar se exige costo cero, se evalúa una alternativa gratuita (clave en gestor de secretos del proveedor o variable de entorno aislada y rotada) antes de habilitar pagos reales; esa decisión queda para la etapa de despliegue.
- **Descifrado:** solo ocurre en el servidor, en memoria, dentro de las funciones/adaptador de pagos, con el AAD del negocio y cuenta correctos; el resultado no se registra ni se serializa a la respuesta. Un error de descifrado se reporta como incidente operativo sin incluir el texto cifrado ni el token.
- **Rotación:** se crea una nueva versión de clave en KMS y se incrementa `key_version`; las funciones leen la versión registrada en cada fila. Las credenciales se re-cifran de forma perezosa al usarlas o con un job administrativo de rotación; las versiones anteriores quedan deshabilitadas cuando no quedan filas que las referencien. La rotación no requiere re-desplegar la aplicación.

### 7.2 Inventario de secretos y variables

| Secreto / variable | Uso | Almacenamiento | Rotación |
|---|---|---|---|
| `DATABASE_URL_APP` | `app_runtime` vía pooler TLS | Vercel Sensitive Environment Variables por ambiente | Trimestral y ante incidente |
| `DATABASE_URL_WORKER` | `app_worker` vía pooler TLS | Vercel Sensitive Env (solo jobs) | Trimestral y ante incidente |
| `DATABASE_URL_MIGRATOR` | Migraciones DDL | GitHub Actions Secrets / entorno de despliegue; nunca en runtime | Trimestral y ante incidente |
| `VAULT_READER_URL` | Acceso de contador/asesor legal | Gestor de secretos con entrega bajo demanda y credenciales efímeras | Por sesión / semestral |
| `LINK_TOKEN_KEYS` | Anillo de claves HMAC para derivar los tokens de enlaces de gestión, invitación y recuperación (`JSON` con `version` y `secret` base64; contextos separados `manage`, `invite`, `reset`) | Vercel Sensitive Env | Cada 90 días aproximadamente; versiones anteriores se aceptan mientras existan tokens vigentes emitidos con ellas (gestión: hasta 30 días después de la última cita creada; invitación: 72 h; recuperación: 30 min) |
| `MP_CLIENT_ID`, `MP_CLIENT_SECRET`, `MP_WEBHOOK_SECRET` | OAuth marketplace, canje de código y verificación de webhooks | Vercel Sensitive Env por ambiente (sandbox en staging) | Anual o ante incidente |
| `AWS_ROLE_ARN`, `AWS_KMS_KEY_ID`, `AWS_REGION` | Acceso OIDC a KMS | Vercel Sensitive Env; sin claves estáticas | Según política de AWS |
| `RESEND_API_KEY`, `RESEND_WEBHOOK_SECRET` | Envío de correo y verificación de webhooks de rebote/queja | Vercel Sensitive Env | Anual o ante incidente |
| `UPSTASH_REDIS_REST_URL`, `UPSTASH_REDIS_REST_TOKEN` | Límites de tasa y heartbeats | Vercel Sensitive Env | Anual o ante incidente |
| `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET_PRIVATE`, `R2_BUCKET_PUBLIC` | Subida de originales, variantes y respaldos | Vercel Sensitive Env; token R2 con permisos solo sobre los buckets de la plataforma | Anual o ante incidente |
| `CRON_SECRET` | Autenticación de llamadas de Vercel Cron a `/api/jobs/*` | Vercel Sensitive Env | Cada 90 días |
| `SENTRY_DSN`, `BETTER_STACK_SOURCE_TOKEN`, `HEALTHCHECK_URLS` | Observabilidad y latidos | Vercel Sensitive Env | Anual o ante incidente |

Reglas: `.env.local` ignorado y `.env.example` documentado con valores locales no sensibles; validación de variables al arranque con Zod (el proceso falla si falta un secreto obligatorio o si se usa `LocalKeyCipher` fuera de desarrollo); escaneo de secretos con gitleaks en cada PR; credenciales distintas por ambiente; los datos de producción no se copian a ambientes inferiores; el historial de git se revisa antes del lanzamiento (RNF-SEC-06, RNF-MNT-04). En el perfil gratuito, las variables de base, Redis, correo y archivos apuntan a los servicios locales de Docker y la clave de `LocalKeyCipher` se genera con `openssl rand -base64 32`; ninguna de esas variables es un secreto de producción.

### 7.3 Tokens y enlaces

- **Derivación común:** todos los tokens de enlaces se derivan con HMAC-SHA-256 usando el anillo `LINK_TOKEN_KEYS` y un contexto que separa dominios (`manage`, `invite`, `reset`): `token = base64url(HMAC-SHA-256(clave_version, contexto || ":" || entidad_id))`. En la base solo se guarda `SHA-256(token)` en la columna correspondiente; el token se recalcula en el servidor cuando hace falta y nunca se persiste en claro en `email_outbox.payload`, logs, analítica ni auditoría. Para validar un enlace basta comparar el hash del token recibido; el worker de correo prueba las versiones de clave aceptadas y arma el enlace cuando el hash candidato coincide con el almacenado. Las versiones anteriores se aceptan mientras existan tokens vigentes emitidos con ellas.
- **Token de gestión de citas (MD-06):** contexto `manage` sobre `appointment_id`; hash en `appointments.manage_token_hash`. Las versiones anteriores de la clave se aceptan hasta 30 días después de la última cita creada con esa clave (o hasta que todas sus citas estén cerradas). La rotación se prueba con enlaces emitidos antes y después.
- **Invitaciones y recuperación de contraseña:** contextos `invite` sobre `invitations.id` y `reset` sobre `password_reset_tokens.id`; hash en `token_hash`, un solo uso y expiración de 72 horas y 30 minutos respectivamente. El correo se encola en `email_outbox` en la misma transacción que crea la invitación o el token, con un `payload` que solo contiene el identificador de la entidad; el worker deriva el enlace al enviar. Los reintentos son idempotentes y no invalidan el enlace ya emitido.
- **Estado OAuth:** aleatorio de ≥ 32 bytes, hash SHA-256 en `oauth_states`, consumo atómico y expiración de 10 minutos (no usa el anillo de derivación).
- **Páginas con token:** `Referrer-Policy: no-referrer`, sin cookies de terceros, sin inclusión en sitemap ni indexación (`robots`), sin tokens en query strings de recursos (CSS/JS/imágenes) ni en logs de acceso.

---

## 8. Correo, colas y trabajos programados

### 8.1 Canal de correo transaccional

- **Outbox transaccional:** los correos de negocio se encolan en `email_outbox` dentro de la misma transacción que su hecho de origen (confirmación de cita, cancelación, reprogramación, reembolso, invitación y recuperación de contraseña, respuesta ARCO, aviso de vulneración). La clave de idempotencia (`cita:{id}:confirmacion_cita`, `refund:{payment_id}`, `invitation:{id}`, `reset:{token_id}`, `incident:{id}:tenant:{tenant_id}`, etc.) impide duplicados ante reintentos o carreras. El `payload` solo lleva identificadores y datos de renderizado; nunca tokens, contraseñas ni credenciales.
- **Perfil gratuito:** en desarrollo el worker envía a **Mailpit** por SMTP local (interfaz en `http://localhost:8025`); no requiere dominio ni cuenta y captura todos los correos. El adaptador `EmailProvider` usa Resend solo cuando se configure su clave; si no existe, el arranque local selecciona Mailpit automáticamente.
- **Worker `send-emails`:** cada minuto reclama hasta 50 filas `pendiente`/`fallido` con `next_attempt_at <= now()` usando `FOR UPDATE SKIP LOCKED`, las pasa a `enviando`, renderiza la plantilla en servidor (componentes React Email con versión HTML y texto plano, español es-MX, ≤ 100 KB, sin píxeles de rastreo ni imágenes indispensables), deriva los enlaces con HMAC según la sección 7.3 (gestión, invitación o recuperación) y envía por el adaptador de correo (Mailpit en local, **Resend** en producción) con `Idempotency-Key` igual a `email_outbox.idempotency_key`. Al tener éxito marca `enviado` con `provider_message_id`, `sent_at` y limpia `payload`; si falla, marca `fallido`, incrementa `attempts`, programa `next_attempt_at` con retroceso exponencial y guarda un `last_error` sin PII ni secretos. Si la invitación o el token de recuperación ya no están vigentes, el correo pasa a `suprimido`.
- **Remitente y plantillas (producción):** dominio propio con SPF, DKIM y DMARC (`p=none`/`quarantine` al inicio, objetivo `reject`); nombre visible del negocio y `Reply-To` con su correo de contacto; en local Mailpit acepta cualquier remitente y no sale a Internet; `confirmacion_cita` es el comprobante de la transacción con folio, identidad legal, servicio, fecha/hora con zona, duración, monto con IVA incluido, método y referencia de pago, política de cancelación/reembolso, enlace de gestión, enlace al aviso y canal de reclamaciones (RN-LEG-05, D-25).
- **Rebotes y quejas:** `POST /api/webhooks/resend` verifica la firma del proveedor y actualiza el estado del mensaje (fallo definitivo visible para el dueño/soporte) sin bloquear la operación; el proveedor mantiene la lista de supresión. En desarrollo y staging el adaptador usa modo sandbox con lista de destinatarios permitidos (RNF-INT-02); es imposible enviar a direcciones externas arbitrarias.
- **Purga:** job diario `purge-data` elimina correos `enviado` a los 90 días y `fallido`/`suprimido` a los 30 días; al anonimizar un cliente sus correos pendientes pasan a `suprimido` con destinatario no identificable (RN-LEG-04, `docs/03` §5.6).
- **Recordatorio 24 h (Should, D-12):** si el margen del sprint 7 lo permite, un job diario encola `recordatorio_cita` para citas `confirmada` del día siguiente con clave idempotente por cita y plantilla; si no se implementa, no aparece en la interfaz ni en la configuración.

### 8.2 Trabajos programados

**Desarrollo (gratuito):** los mismos route handlers se ejecutan con `pnpm jobs:run` (un job por nombre) o `pnpm jobs:loop` (bucle local cada minuto), sin Vercel ni cuentas externas; el latido se escribe en Redis local y las alertas se imprimen en consola. **Producción (diferida):** los jobs se invocan por **Vercel Cron** (plan Pro, intervalo mínimo de un minuto) o por GitHub Actions cuando requieren utilidades del sistema. En ambos casos validan `Authorization: Bearer $CRON_SECRET` con comparación en tiempo constante y registran su ejecución con `job`, lote procesado, duración y resultado (sin PII). La programación de producción se define en `vercel.json`; cada ejecución reporta un check-in a **Sentry Cron Monitors** y/o un latido en Upstash Redis con TTL; si un job no late en 3 minutos (o en su periodo esperado) se dispara alerta al canal de guardia (RNF-AVL-06, RNF-OBS-04).

| Job / ruta | Frecuencia | Qué hace | Idempotencia y alertas |
|---|---|---|---|
| `expire-holds` · `/api/jobs/holds` | Cada minuto | Reclama citas `pendiente_pago` con `hold_expires_at <= now()`, las pasa a `cancelada` (motivo `pago_no_completado`, actor `sistema`), registra historial y auditoría, marca `checkout_sessions` como `expirada`/`abandonada`; no crea transacción ni envía cancelación | `FOR UPDATE SKIP LOCKED` + transición condicional; si no late > 3 min se alerta; el reconciliador detecta pagos aprobados tardíos |
| `process-webhooks` · `/api/jobs/webhooks` | Cada minuto | Reprocesa `webhook_events` en `recibido`/`error` con `next_retry_at <= now()`; vuelve a consultar el pago si hace falta y aplica `process_webhook_event` | Idempotente por `(provider, provider_event_id)` y estado del pago; retroceso exponencial; > 5 % de error o evento sin resolver > 15 min alerta |
| `process-refunds` · `/api/jobs/refunds` | Cada minuto | Reclama `payment_refunds` pendientes o fallidos vencidos, llama a la API de reembolsos con el token descifrado y confirma con `complete_refund` | Clave de idempotencia local + consulta previa de reembolsos; retroceso exponencial; alerta si `reembolso_pendiente` > 15 min o tras N intentos |
| `reconcile-payments` · `/api/jobs/reconcile` | Cada 10 minutos | Consulta en Mercado Pago pagos pendientes de holds vigentes/vencidos y aprobados no registrados; procesa hallazgos con `process_webhook_event` sintético | `provider_event_id` sintético determinista; reporte diario de discrepancias (objetivo cero); alerta ante cualquier diferencia |
| `send-emails` · `/api/jobs/emails` | Cada minuto | Envía lotes de `email_outbox` con Resend y clave de idempotencia; actualiza estados y limpia `payload` enviado | Lotes con `SKIP LOCKED`; retroceso; alerta por reintentos agotados, quejas o rebotes sobre umbral |
| `arco-alerts` · `/api/jobs/arco` | Cada hora | Revisa `v_arco_due`: alerta al dueño a 5 y 2 días hábiles del vencimiento, marca vencidas y vigila `effective_due_at` de resoluciones | Clave de idempotencia `arco:{id}:alerta:{umbral}`; sin PII en logs |
| `retention` · `/api/jobs/retention` | Diario (02:00 UTC) | Busca negocios con `terminated_at <= now() - 12 meses` y ejecuta `enforce_tenant_retention` por lote; también aplica purgas de bóveda al vencer el plazo legal | Transacción por negocio; reloj simulado en pruebas; check-in y alerta si falla |
| `purge-data` · `/api/jobs/purge` | Diario (03:00 UTC) | `purge_email_outbox`, `purge_webhook_events` (≥ 90 días), `purge_expired_oauth_states`, sesiones y tokens de recuperación vencidos | Funciones idempotentes; bitácora de conteos; alerta si falla |
| `backup-db` · GitHub Actions | Diario (04:00 UTC) | `pg_dump` lógico de Neon a R2 (cifrado en reposo, retención 14 días) y verificación de restauración en Postgres temporal con conteos de tablas | Credenciales de respaldo separadas; alerta si falla o si el ensayo de restauración no cuadra (RNF-AVL-02/03) |

Reglas transversales de jobs:

- Los lotes son acotados (p. ej. 100 filas) y cada fila se procesa en su propia transacción corta para no bloquear la operación; los jobs pueden correr en paralelo sin duplicar efectos gracias a `SKIP LOCKED` y a las transiciones condicionales.
- Ningún job llama a un proveedor externo manteniendo bloqueos de fila durante la llamada de red; primero reclama y marca el intento, luego llama, luego confirma con una transición condicional.
- Los fallos definitivos quedan visibles en el panel operativo y en Sentry; los runbooks de `RNF-MNT-06` describen reintento manual, reproceso de webhooks, reembolsos atascados, caída de correo/pagos y restauración de respaldo. La tabla `webhook_events` conserva ≥ 90 días para diagnóstico y conciliación.

---

## 9. Seguridad de la aplicación y modelo de amenazas

### 9.1 Controles por riesgo (OWASP Top 10)

| Riesgo | Control principal | Verificación |
|---|---|---|
| A01 Control de acceso roto | RLS forzada + autorización por rol en cada acción; IDs opacos; funciones públicas acotadas; consola de operador sin acceso general a datos de negocio | Suite de aislamiento entre dos negocios y matriz de permisos por rol en CI |
| A02 Fallos criptográficos | TLS 1.2+ (preferir 1.3), HSTS, argon2id, tokens hasheados SHA-256, AES-256-GCM con KMS, sin secretos en repositorio | Pruebas de cabeceras, escaneo de secretos, revisión de configuración TLS |
| A03 Inyección | Zod en servidor, consultas parametrizadas con Drizzle/pg, sin SQL dinámico en funciones, salida escapada por React, sanitización de Markdown legal, CSP estricta | Pruebas de inyección SQL/XSS/CSRF y mass assignment; axe-core y CSP en staging |
| A04 Diseño inseguro | Reglas críticas en la base (exclusión, unicidad, inmutabilidad, máquina de estados); modelado de abuso en reservas, webhooks y reembolsos; límites de tasa | Pruebas de integración que intentan violar cada regla directamente en la base |
| A05 Configuración incorrecta | Variables validadas al arranque, entornos separados, previews protegidos, sin directorios listables, cabeceras de seguridad, `LocalKeyCipher` prohibido fuera de desarrollo | Prueba de cabeceras, inventario de ambientes, revisión de configuración de Vercel/Neon/R2 |
| A06 Componentes vulnerables | Lockfile comprometido, Dependabot/Renovate semanal, `npm audit` en cada PR (falla alto/crítico sin excepción documentada), runtime LTS | CI y registro de excepciones con caducidad |
| A07 Fallos de identificación y autenticación | argon2id, política de contraseñas, límites de intentos, sesiones revocables en servidor, recuperación con token de un solo uso, sin enumeración de correos | Pruebas de sesión, bloqueo, recuperación y reutilización de tokens |
| A08 Fallos de integridad | Migraciones revisadas y versionadas, CI obligatorio, rama `main` protegida, release tagging en Sentry, verificación de firma en webhooks | Pipeline de CI y protección de rama; pruebas de webhook con firma inválida |
| A09 Fallos de registro y monitoreo | Logs JSON centralizados ≥ 30 días sin PII, Sentry con scrubbing, sonda sintética cada 60 s, alertas de negocio y técnicas | Prueba de fuga de PII en logs/Sentry tras un flujo completo; simulacro de alertas |
| A10 SSRF | No se consultan URLs proporcionadas por usuarios; la única salida a Internet es a endpoints fijos de proveedores (Mercado Pago, Resend, R2, KMS); subida de imágenes re-codificada localmente | Revisión de código y pruebas de carga de archivos maliciosos |

### 9.2 Registro, auditoría y datos personales

- **Logs técnicos:** JSON estructurado por solicitud y job con `timestamp` UTC, `level`, `service`, `request_id`, ruta/acción, estado, duración, `tenant_id` (UUID) y `user_id` (UUID) cuando aplique; nunca correo, teléfono, nombre, token, contraseña, PAN, CVV, cuerpo de webhook ni `payload` de correo. `request_id` se propaga a Sentry; Vercel Log Drain envía a Better Stack con retención ≥ 30 días (RNF-OBS-01, RNF-SEC-10).
- **Errores:** Sentry captura excepciones no controladas de servidor y cliente con release, entorno, `request_id` y `tenant_id`; filtros `beforeSend` eliminan campos sensibles y se prueban con un flujo completo. Los 4xx esperados no se reportan como errores (RNF-OBS-02).
- **Auditoría funcional:** `audit_logs` en base de datos, append-only, escrita solo por `write_audit_log`/funciones, saneada por diseño (sin PII de clientes), legible solo por el dueño de su negocio; no se mezcla con logs técnicos (RNF-OBS-06).
- **Minimización:** los formularios y el esquema solo contienen los datos de `docs/01`; no hay campos de salud, notas libres ni datos de tarjeta. Los logs de acceso de Vercel/Cloudflare se configuran sin query strings de páginas con token; `no-referrer` en esas páginas (RNF-PRIV-05).
- **Cookies:** solo cookies esenciales de primera parte (`__Host-sommi_session`, preferencias mínimas y token CSRF si aplica); sin analítica, publicidad, píxeles ni orígenes de terceros en la carga inicial; prueba e2e de red y cookies en CI (RNF-PRIV-09).

### 9.3 Modelo de amenazas resumido

| Amenaza | Mitigación |
|---|---|
| Abuso de reservas públicas o scraping de disponibilidad | Límites por IP y teléfono (5 citas activas por teléfono, 20 por IP/hora; 120 req/min por IP en lectura), turnstile no requerido en MVP, detección de patrones y bloqueo temporal; CDN absorbe lectura |
| Fuerza bruta de tokens de gestión o invitación | 256 bits de entropía, hash en base, expiración, límites por IP, respuestas 404/410 sin filtrar existencia |
| Falsificación de webhooks | Verificación de firma y tolerancia de tiempo, secreto de plataforma en gestor de secretos, consulta del recurso al proveedor antes de aplicar el efecto |
| Escapada entre negocios | RLS forzada, roles sin `BYPASSRLS`, pruebas automáticas por tabla y por ruta; IDs UUID; sin `tenant_id` confiado del cliente |
| Acceso indebido del operador de plataforma | Sin acceso general a tablas de negocio (D-14); solo funciones acotadas y auditadas; RLS de plataforma separada |
| Robo de tokens de pago | Cifrado de sobre AES-256-GCM con KMS, acceso OIDC de privilegio mínimo, sin logs, rotación por versión, descifrado solo en memoria |
| Doble cobro / doble reembolso / eventos duplicados | Restricciones únicas parciales, idempotencia por evento y pago, `SKIP LOCKED`, claves de idempotencia, reconciliación cada 10 min |
| Pérdida de datos o ransomware | Respaldos diarios cifrados, PITR 7 días, prueba diaria de restauración, RTO ≤ 4 h, rotación de credenciales y mínimo privilegio |
| Fuga por logs o Sentry | Redacción en origen, pruebas de fuga con flujo completo, revisión de configuración de proveedores y retención mínima |

---

## 10. Observabilidad, operación y runbooks

### 10.1 Señales, tablero y alertas

En el perfil gratuito los logs JSON se imprimen en consola con `request_id` y el tablero de revisión es local; al desplegar se activan Sentry y Better Stack (ADR-15). En producción, cada solicitud y job emite logs JSON a **Better Stack** vía Vercel Log Drain (retención ≥ 30 días) y los errores no controlados se capturan en **Sentry** con release, entorno, `request_id` y `tenant_id`, con filtros `beforeSend` que eliminan PII y secretos. La sonda sintética de **Better Stack** ejecuta cada 60 s desde al menos dos regiones: `GET /` del sitio público de un negocio de prueba, `GET /api/health` y un recorrido de lectura de disponibilidad; dos fallos consecutivos disparan alerta al canal de guardia. `/api/health` responde 200 con un JSON mínimo (estado, versión, hora) sin detalles internos; `/api/health/ready` exige `HEALTHCHECK_TOKEN` y comprueba base de datos, Redis y almacenamiento con tiempo límite de 2 s (RNF-OBS-03).

| Señal | Fuente | Umbral / regla | Respuesta | RNF |
|---|---|---|---|---|
| Errores 5xx | Sentry + Log Drain | > 1 % en 5 min | Alerta a guardia; revisar release y rollback si persiste | OBS-04a |
| Latencia y disponibilidad | Sonda sintética + Sentry Performance | 2 fallos seguidos de sonda; p95 por encima de la meta durante 10 min | Alerta a guardia; tablero público de estado interno | PERF, AVL-01 |
| Webhooks de pago | `webhook_events` + Sentry | > 5 % de rechazos/errores en 10 min; evento sin resolver > 15 min; sin eventos aprobados en 60 min de horario de reservas | Guardia; runbook de webhooks y conciliación | OBS-04b, OBS-05 |
| Jobs y latidos | Sentry Cron Monitors + latido Redis (TTL 181 s) | Job sin latido > 3 min; 3+ fallos seguidos; > 100 pendientes en una cola | Guardia; revisar worker, locks y proveedor | OBS-04d, AVL-06 |
| Reembolsos | `payments` + `payment_refunds` | Pago en `reembolso_pendiente` > 15 min o refund con reintentos agotados | Guardia; runbook de reembolsos pendientes | OBS-04e |
| Correo | `email_outbox` + webhooks de Resend | Reintentos agotados; quejas o rebotes por encima del umbral del proveedor | Operador; revisar dominio y supresión | OBS-04c, INT-01 |
| Conciliación | `reconcile-payments` | Cualquier discrepancia en el reporte diario (objetivo cero) | Alerta prioritaria; revisar webhook y proveedor | INT-04 |
| Respaldos | GitHub Actions + Neon | Respaldo diario fallido o ensayo de restauración con conteos distintos | Guardia; runbook de restauración | AVL-02, OBS-04g |
| Base de datos | Neon + Log Drain | Uso > 80 % de cuota; conexiones > 80 %; consultas > 5 s en web o > 30 s en jobs | Operador; revisar índices, planes y lotes | OBS-04h, SCL-04 |
| Seguridad | Logs + gitleaks + Sentry | Picos de 401/403/429; secreto detectado; error de descifrado | Guardia; rotación y análisis de causa | SEC-04, SEC-06/07 |
| Plazos legales | `v_arco_due` + `arco-alerts` | Solicitud a 5 y 2 días hábiles del vencimiento o vencida | Dueño del negocio en el panel y correo; operador en tablero | PRIV-03 |
| Costos | Paneles de proveedores + alertas de presupuesto | Tope duro o desviación mensual | Revisión mensual de costo por negocio activo | OPS-01 |

**Tablero operativo (RNF-OBS-07):** revisión semanal del operador con solicitudes, tasa de error, disponibilidad, latencia de flujos clave, jobs con fallos o pendientes, pagos y conciliación, correos, respaldos, solicitudes ARCO por vencer, incidentes abiertos y costo por negocio activo. Los 4xx esperados (validación, 404, 409 de horario ocupado, 429) no se reportan como errores en Sentry.

### 10.2 Runbooks operativos (RNF-MNT-06)

Los runbooks viven en `docs/runbooks/*.md` y se enlazan desde el README; cada uno incluye disparador, diagnóstico, pasos, verificación y comunicación. Se prueban en simulacro antes del lanzamiento.

| Runbook | Disparador | Pasos clave | Responsable |
|---|---|---|---|
| Restauración de respaldo | Pérdida de datos, corrupción o ensayo trimestral | Aislar escrituras; elegir PITR o respaldo lógico; restaurar en base nueva; verificar conteos y migraciones; conmutar cadenas; reaplicar anonimizaciones de `docs/05` §13; documentar tiempos (RTO ≤ 4 h) | Guardia + operador |
| Fallo de webhooks | Evento sin resolver, alerta de error o conciliación | Revisar `webhook_events` y logs saneados; verificar firma y consulta al proveedor; reprocesar desde el panel o `/api/jobs/webhooks`; confirmar que no hay pagos duplicados | Guardia |
| Reembolsos pendientes | Pago en `reembolso_pendiente` > 15 min o reintentos agotados | Revisar `payment_refunds.last_error`; verificar reembolso en Mercado Pago; reintentar o ejecutar `complete_refund` si el proveedor ya lo confirmó; avisar al negocio si se requiere acción | Guardia + soporte |
| Caída de correo | Errores de Resend, rebotes o queja | Confirmar estado del proveedor; cambiar a cola con retroceso; verificar dominio/DKIM; comunicar a negocios afectados; nunca reenviar con tokens viejos | Operador |
| Caída de Mercado Pago | Sonda o errores de integración | Mantener reserva sin pago y cobro manual; mostrar mensaje claro en checkout; pausar creación de preferencias si es necesario; al volver, ejecutar conciliación y verificar holds vencidos | Guardia |
| Rollback de despliegue | Error 5xx o regresión tras release | Volver a la deployment anterior en Vercel (≤ 15 min); no revertir migraciones destructivas, aplicar forward-fix; verificar sondeo y funciones críticas | Guardia |
| Notificación de vulneraciones | Incidente confirmado o sospecha fundada | Abrir incidente, contener, evaluar datos y negocios afectados, registrar `security_incidents` y `set_incident_tenants`, ejecutar `notify_incident_tenants`, confirmar avisos de negocios, notificar a usuarios de plataforma si aplica, cerrar con postmortem | Responsable de privacidad + guardia |
| Atención de solicitudes ARCO | Solicitud en panel o canal de soporte | Registrar con fecha de recepción; canalizar si vino por soporte; verificar identidad por el canal del negocio; atender en 20 días hábiles, prorrogar una sola vez con aviso, hacer efectiva la determinación en 15 días hábiles; documentar respuesta | Dueño + soporte |
| Baja de negocio con retención y bloqueo | Solicitud de baja o terminación | Bloquear si hay holds o reembolsos pendientes; marcar `terminated_at`; exportación de solo lectura por 12 meses; al vencer, ejecutar `enforce_tenant_retention` y confirmar bóveda y anonimización | Operador + responsable de privacidad |
| Rotación de secretos | Calendario o incidente | Rotar en el gestor de secretos; invalidar sesiones o tokens afectados; verificar conexiones; rotar versiones de clave KMS y `LINK_TOKEN_KEYS` según política | Guardia |

### 10.3 Ambientes, CI/CD y despliegue

| Ambiente | Propósito | Datos y proveedores | Acceso |
|---|---|---|---|
| Local (por defecto ahora) | Desarrollo y pruebas, **costo $0** | PostgreSQL 16 y Redis 7 en Docker, Mailpit, archivos locales, `LocalKeyCipher`, Mercado Pago sandbox; datos semilla sintéticos | Equipo de desarrollo |
| Preview (opcional, al desplegar) | Revisión de PR | Puede usar capas gratuitas (Vercel Hobby, rama Neon Free o Supabase Free) con datos semilla; nunca datos de producción; protección de acceso | Equipo y revisores |
| Staging (opcional, al desplegar) | Validación previa al lanzamiento, carga y restauración | Base separada con datos sintéticos; puede usar capas gratuitas o el mismo perfil local; credenciales sandbox de Mercado Pago; `LocalKeyCipher` o KMS de staging | Equipo, QA y pilotos invitados |
| Producción (diferida) | Negocios reales | Se decide al desplegar; el objetivo de la sección 3 es Neon `aws-us-east-1`, R2, KMS, Resend dominio propio y Mercado Pago de cada negocio; alternativa de costo cero a evaluar antes de cobrar | Solo a través de la aplicación; acceso a consola por operador autorizado |

**Perfil gratuito primero:** el flujo obligatorio de calidad corre en la máquina con `pnpm check` (typecheck, lint y unitarias), `pnpm test:integration` (PostgreSQL local), `pnpm test:e2e` (Playwright) y `pnpm audit`; no requiere cuenta ni conexión salvo instalar dependencias. Cuando el repositorio tenga remoto, los mismos comandos se ejecutan en **GitHub Actions** con los minutos gratuitos del plan (RNF-MNT-03). No hay despliegue automático mientras el perfil local sea el único activo.

**CI (GitHub Actions cuando exista remoto, obligatorio en cada PR, RNF-MNT-03):** instalación con `pnpm install --frozen-lockfile`; `typecheck` y lint; pruebas unitarias de dominio (cobertura ≥ 90 % en `packages/domain` y 100 % en reglas críticas); build; pruebas de integración contra `postgres:16` con `btree_gist` y `citext` aplicando migraciones desde cero y sobre una copia del release anterior; pruebas de aislamiento RLS, autorización por rol y restricciones; e2e con Playwright (Chromium y móvil) sobre flujos públicos y del panel; axe-core en páginas clave; gitleaks; `npm audit` (falla alto/crítico); verificación de cabeceras de seguridad. La rama `main` está protegida: sin pushes directos, checks obligatorios y al menos una revisión. Al desplegar, cada merge a `main` despliega a *staging* y ejecuta un smoke test; producción se promueve con promoción manual de la misma build y migraciones ya aplicadas.

**Orden de despliegue y rollback (RNF-AVL-07/08, RNF-MNT-05):**

1. CI aplica migraciones nuevas con `app_migrator` usando el patrón expandir–migrar–contraer; la migración debe ser compatible con la versión anterior de la aplicación.
2. Se despliega la nueva build en Vercel de forma atómica; las funciones nuevas arrancan con validación de variables y sin estado local.
3. Se ejecuta smoke test (salud, sonda pública, lectura de panel, job de prueba en staging) y se etiqueta el release en Sentry.
4. Rollback de aplicación: promoción de la deployment anterior en Vercel en ≤ 15 min; si una migración causó el problema, se aplica una migración correctiva hacia adelante (nunca se edita una migración ya aplicada). Los datos se recuperan solo desde respaldo/PITR en caso de pérdida real.

**Criterios de release (además de CI verde):** checklist SAQ A firmado; contratos de encargo y confidencialidad con subprocesadores; avisos de privacidad y términos aprobados por abogado; designación de persona/departamento de datos; validaciones V-01 a V-10 de `docs/04` resueltas o con riesgo aceptado por escrito; simulacro de restauración con RTO medido; prueba de carga con el conjunto de referencia; auditoría manual WCAG 2.1 AA; simulación de alertas y de incidente con notificación a negocios; README validado por una persona ajena al equipo en ≤ 30 min; revisión de que no hay datos de producción en ambientes inferiores.

### 10.4 Respuesta a incidentes y continuidad

- **Severidad:** SEV1 (caída total, fuga de datos o pagos incorrectos masivos), SEV2 (flujo crítico degradado para varios negocios), SEV3 (afectación acotada o sin impacto al cliente). SEV1/SEV2 activan guardia y un responsable de incidente; se abre una bitácora con hora, decisiones y comunicaciones.
- **Ciclo:** detectar → contener (aislar credenciales, pausar integración, bloquear cuenta) → evaluar alcance y datos afectados → notificar → recuperar → postmortem sin culpables con acciones y plazos.
- **Incidente con datos personales:** se registra en `security_incidents`, se vinculan solo los negocios afectados con `set_incident_tenants`, se ejecuta `notify_incident_tenants` (correo idempotente + alerta en panel) y el dueño de cada negocio confirma la notificación a sus clientes cuando le corresponde; si la plataforma es responsable (usuarios del panel), notifica directamente a sus titulares. El contenido sigue la plantilla versionada aprobada por abogado y el cierre exige postmortem (flujo 10 de `docs/05`, RNF-PRIV-08, V-07). Los plazos de notificación se ajustan a lo que confirme el abogado antes del lanzamiento.
- **Continuidad:** un fallo de región de Vercel o Neon se trata como SEV1 con restauración desde PITR o respaldo lógico en otra rama/base de Neon y redeploy de la aplicación apuntando a la nueva base (RTO ≤ 4 h, RPO ≤ 15 min con PITR; RNF-AVL-02/03). La página pública puede servirse en modo degradado desde caché de CDN si la base no responde; el panel muestra un mensaje claro y las operaciones de escritura fallan cerradas. Si Resend o Mercado Pago fallan, la agenda y el cobro manual siguen operando (RNF-AVL-04).
- **Comunicación:** estados internos en el canal de guardia; avisos a negocios afectados por correo con el mismo tono y datos verificados; no se publica información de clientes ni detalles explotables antes de contener.

---

## 11. Registro de decisiones de arquitectura (ADRs)

Cada ADR se registra también como archivo `docs/adr/ADR-XX-*.md` al iniciar la implementación, con la misma estructura: contexto, decisión, consecuencias y alternativas. Estado de todas: **Aceptada (2026-12-18)**; las dependencias legales o de proveedor se indican en cada una.

**ADR-01 · Aplicación modular Next.js en Vercel y PostgreSQL gestionado en Neon (DA-01, DA-08)**
- **Contexto:** se necesita SSR móvil, panel, API, webhooks y jobs con bajo costo operativo, despliegues atómicos y proximidad a México.
- **Decisión:** monolito modular Next.js (App Router, TypeScript estricto) en Vercel Pro con Functions Node.js LTS en `iad1` (us-east-1) y Neon PostgreSQL 16 en `aws-us-east-1` con pooler, PITR de 7 días, ramas de base para CI/preview y extensiones `btree_gist` y `citext`. Las funciones se ubican en la misma región que la base para evitar cruces de red.
- **Consecuencias:** despliegue y rollback simples; costo variable; dependencia de dos proveedores gestionados en EE. UU.; los límites de ejecución de Functions obligan a jobs por lotes cortos y a no mantener conexiones abiertas. El runtime Node.js se fija a una versión LTS y se revisa cada seis meses (RNF-MNT-07).
- **Alternativas descartadas:** Supabase (acopla auth/storage y RLS con rol propietario), Railway/Fly.io (más operación), RDS/Aurora (costo fijo), VPS propio (parches y disponibilidad).

**ADR-02 · Esquema propio con SQL versionado, roles separados y RLS forzada (DA-01, RNF-SEC-05/11, RNF-MNT-05)**
- **Contexto:** el aislamiento entre negocios y las reglas críticas (exclusión, unicidad, inmutabilidad) no pueden depender solo de la aplicación.
- **Decisión:** migraciones SQL versionadas en `packages/db/migrations` con runner propio (`pg`, `schema_migrations`, suma de verificación, `pg_advisory_lock`) y acceso tipado con Drizzle ORM + `pg`; roles `app_migrator`, `app_runtime`, `app_worker`, `app_definer` (`NOLOGIN`) y `vault_reader`; RLS habilitada y forzada en todas las tablas de negocio; funciones `SECURITY DEFINER` acotadas para escrituras atómicas y acceso público; sin Supabase.
- **Consecuencias:** el equipo controla el esquema y las funciones; las migraciones deben ser compatibles hacia atrás y probarse contra datos; las pruebas de aislamiento y de privilegios son obligatorias en CI; el `search_path` de las funciones se fija y `EXECUTE` se revoca de `PUBLIC`.
- **Alternativas descartadas:** Supabase (RLS con rol propietario y dependencia de su auth/storage), un ORM con migraciones opacas o DDL manual en producción (deriva y errores).

**ADR-03 · Autenticación propia con argon2id y sesiones en base de datos (MD-01, RNF-SEC-03/04/13)**
- **Contexto:** se requiere control de sesiones, aceptaciones legales de plataforma y autorización por rol sin acoplar el modelo a un proveedor de identidad.
- **Decisión:** autenticación propia con `users`, `sessions` y `password_reset_tokens`; hash argon2id; token de sesión aleatorio de 32 bytes en cookie `__Host-sommi_session` (`HttpOnly; Secure; SameSite=Lax; Path=/`), almacenado como SHA-256; expiración absoluta ≤ 7 días; revocación en servidor al cerrar sesión o cambiar contraseña; límites de intentos en Redis; recuperación e invitaciones con tokens aleatorios hasheados de un solo uso.
- **Consecuencias:** se implementa y prueba el flujo completo (incluidos los límites y la recuperación); no hay costo por usuario ni sincronización con un IdP; a cambio, el equipo asume la superficie de autenticación y la revisa con OWASP ASVS. La re-autenticación en acciones sensibles (RNF-SEC-13) se implementa como sesión reciente ≤ 15 minutos o contraseña actual.
- **Alternativas descartadas:** Supabase Auth/Auth0/Clerk (sincronización de usuarios, RLS adicional y costo por usuario).

**ADR-04 · Outbox en PostgreSQL y Vercel Cron con `FOR UPDATE SKIP LOCKED` (DA-03, RNF-AVL-06, RNF-SCL-03)**
- **Contexto:** los correos, webhooks, reembolsos, holds y la retención deben ejecutarse de forma fiable, idempotente y sin un worker persistente que operar.
- **Decisión:** tablas de trabajo en PostgreSQL (`email_outbox`, `webhook_events`, `payment_refunds`, citas en hold) como fuente de verdad; route handlers `/api/jobs/*` invocados por Vercel Cron cada minuto o según sección 8.2, protegidos con `CRON_SECRET`; procesamiento por lotes con `FOR UPDATE SKIP LOCKED`, transiciones condicionales, reintentos con retroceso y máximo de intentos; latido en Upstash Redis y check-in en Sentry Cron Monitors.
- **Consecuencias:** transaccionalidad con los datos y menos proveedores; cada job debe diseñarse para ejecutarse en paralelo y para durar menos que el límite de Vercel; los fallos definitivos requieren visibilidad y reproceso manual. El correo con tokens de invitación/recuperación no pasa por el outbox.
- **Alternativas descartadas:** BullMQ/Redis Queue (worker persistente), SQS (otro proveedor y DLQ), Inngest/Trigger.dev (potencia innecesaria para el volumen del MVP).

**ADR-05 · Límites de tasa en Upstash Redis con fallo cerrado (DA-04, RNF-SEC-04)**
- **Contexto:** varias instancias serverless comparten tráfico y los límites por IP/correo deben ser consistentes.
- **Decisión:** Upstash Redis en `us-east-1` con `@upstash/ratelimit` y ventanas deslizantes para login, recuperación, reservas, disponibilidad y webhooks; claves por IP, correo o teléfono con hash cuando corresponda. Si Redis no responde, login y escrituras fallan cerrados con 503/429 y la lectura pública se degrada; nunca se confía en límites en memoria de la instancia.
- **Consecuencias:** un tercer proveedor gestionado en EE. UU.; el fallo de Redis no permite autenticación ni escrituras (decisión de seguridad aceptada y documentada en el runbook); los límites se calibran con pruebas de abuso.
- **Alternativas descartadas:** límites en memoria (no compartidos entre instancias), contadores en PostgreSQL (carga y contención), Cloudflare WAF como único mecanismo (insuficiente para límites por correo/teléfono).

**ADR-06 · Correo transaccional con Resend (DA-02, RNF-INT-01/02, RNF-UX-06)**
- **Contexto:** las confirmaciones, comprobantes, avisos de reembolso, alertas ARCO y avisos de incidentes son críticos y deben ser entregables y trazables.
- **Decisión:** Resend con dominio propio, SPF, DKIM y DMARC, nombre visible del negocio y `Reply-To` del negocio; clave de idempotencia por mensaje (`email_outbox.idempotency_key`); webhooks de rebote/queja; modo sandbox con lista de destinatarios permitidos en desarrollo, preview y staging.
- **Consecuencias:** se depende de la reputación del dominio y de Resend; los rebotes y quejas se monitorean; las plantillas React Email se prueban en Gmail/Outlook móvil y con imágenes bloqueadas; no se usa para marketing ni rastreo.
- **Alternativas descartadas:** Postmark (válido, mayor costo), Amazon SES (configuración y salida de sandbox), SMTP propio (operación de reputación).

**ADR-07 · Imágenes en Cloudflare R2 con CDN y procesamiento con `sharp` (DA-05, RNF-PERF-09, RNF-SEC-08, RNF-SCL-05)**
- **Contexto:** los logos deben ser rápidos, accesibles y seguros sin guardar binarios en la base ni ejecutar SVG.
- **Decisión:** subida autenticada solo del dueño; validación por firma de bytes, rechazo de SVG, límite de 2 MB y dimensiones; re-codificación con `sharp` a WebP/AVIF en variantes y eliminación de EXIF; original en bucket R2 privado y variantes públicas con nombre aleatorio servidas por el CDN de Cloudflare; `Cache-Control: immutable`.
- **Consecuencias:** el original nunca es público; el procesamiento ocurre en la function con límite de tiempo y memoria; se debe limpiar variantes anteriores al reemplazar el logo; sin transformación sobre la marcha en el CDN.
- **Alternativas descartadas:** Vercel Blob (sin procesamiento propio), Supabase Storage (no aplica), disco local (no sirve en serverless).

**ADR-08 · Cifrado de sobre AES-256-GCM con AWS KMS para credenciales de pago (DA-07, RNF-SEC-07)**
- **Contexto:** los tokens OAuth de cada negocio permiten cobrar y reembolsar en su cuenta; una fuga en la base o en respaldos sería crítica.
- **Decisión:** cada token se cifra con una DEK aleatoria de 256 bits mediante AES-256-GCM (nonce de 12 bytes, AAD con `tenant_id`, `payment_account_id` y campo) y la DEK se envuelve con una clave simétrica de AWS KMS en `us-east-1`; el blob versionado se guarda en `payment_account_secrets` junto con `key_version`. Vercel accede por OIDC a un rol IAM de privilegio mínimo; no hay claves estáticas. Solo el adaptador de pagos descifra en memoria; `LocalKeyCipher` solo existe en desarrollo y el arranque lo bloquea en staging/producción.
- **Consecuencias:** la clave raíz no vive en la base ni en variables de entorno; rotación por versión sin redeploy; una caída de KMS impide crear preferencias y reembolsos (no afecta agenda ni cobro manual), por lo que se alerta y se documenta en runbooks; el costo de KMS es bajo para el volumen del MVP.
- **Alternativas descartadas:** clave AES en variable de entorno (rotación con redeploy y mayor exposición), `pgcrypto` (clave dentro de la base), HashiCorp Vault (más operación).

**ADR-09 · Observabilidad con Sentry y Better Stack (DA-06, RNF-OBS-01 a 07)**
- **Contexto:** se necesita detectar caídas y errores en minutos, con trazabilidad por solicitud y sin filtrar PII.
- **Decisión:** Sentry para errores de servidor y cliente con release, `request_id`, `tenant_id` y scrubbing probado; Sentry Cron Monitors para jobs; Better Stack para sonda sintética cada 60 s desde ≥ 2 regiones, logs centralizados vía Vercel Log Drain (retención ≥ 30 días) y alertas con canal de guardia.
- **Consecuencias:** logs técnicos separados de `audit_logs`; los umbrales de la sección 10.1 se versionan como código cuando el proveedor lo permita; una prueba de fuga de PII en logs/Sentry es criterio de release; el canal de guardia debe estar atendido antes del piloto.
- **Alternativas descartadas:** solo Vercel Observability (retención y alertas limitadas), Datadog (costo alto), monitoreo propio (no confiable si cae la misma región).

**ADR-10 · Tiempo real por sondeo en lugar de un bus dedicado (DA-04, RNF-AVL-05)**
- **Contexto:** la agenda debe reflejar cambios de otros usuarios (recepción, reservas públicas) sin introducir conexiones persistentes en un entorno serverless.
- **Decisión:** sin WebSocket, SSE ni proveedor de tiempo real en el MVP. El panel refresca la agenda por sondeo cada 5 s (pausado cuando la pestaña no está visible), al recuperar foco y después de cada mutación; las acciones críticas (cobrar, completar, cancelar, mover) releen el estado y usan transacciones con bloqueo para evitar carreras.
- **Consecuencias:** menor costo y complejidad; la latencia de actualización es de hasta 5 s y se comunica en la interfaz (“actualizado hace X s”); si el sondeo falla, se muestra un aviso y se reintenta con retroceso; no hay notificaciones push en tiempo real.
- **Alternativas descartadas:** Pusher/Ably (subprocesador y costo adicional), SSE sobre Postgres (conexiones largas al pooler), WebSockets (no encajan con Functions).

**ADR-11 · Región primaria `us-east-1`, respaldos y transferencia internacional (DA-08, RNF-AVL-02/03, RNF-PRIV-06, RNF-SEC-11)**
- **Contexto:** el público está en México y se buscan latencia baja y proveedores gestionados con RLS real, respaldos y PITR a costo razonable.
- **Decisión:** toda la plataforma y los subprocesadores en EE. UU. (`us-east-1` o región más cercana del proveedor); respaldo diario lógico cifrado a R2 con retención de 14 días, PITR de Neon de 7 días, RPO objetivo ≤ 15 min y RTO ≤ 4 h con simulacro trimestral; los respaldos no se restauran con datos ya anonimizados a un ambiente activo. La transferencia internacional se informa en el aviso de privacidad y se cubre con contratos de encargo (V-10); la lista de subprocesadores se publica en `platform_documents` y se actualiza antes de cualquier cambio.
- **Consecuencias:** latencia aceptable para México; no hay residencia de datos en territorio nacional (se informa y contrata); los contratos y la lista de subprocesadores son criterio de lanzamiento; cualquier alta de proveedor requiere revisión de privacidad y seguridad.
- **Alternativas descartadas:** multirregión activa (costo y complejidad fuera de alcance), región en México sin proveedor gestionado equivalente de bajo costo, respaldos solo del proveedor (retención insuficiente).

**ADR-12 · Comisión de procesamiento y conciliación de pagos (MD-05, RNF-INT-04, V-06)**
- **Contexto:** la analítica de utilidad depende de la comisión del proveedor y de detectar pagos aprobados que no llegaron por webhook.
- **Decisión:** `payments.processing_fee_cents` se toma del recurso de pago al aprobar y se guarda una sola vez (si el proveedor no la informa, 0 con alerta de revisión manual); `reconcile-payments` corre cada 10 min y procesa hallazgos con `process_webhook_event` usando un `provider_event_id` sintético determinista; reporte diario de discrepancias con objetivo cero. La analítica excluye comisiones de pagos reembolsados, en contracargo o sin transacción.
- **Consecuencias:** no se requiere conciliación bancaria en el MVP; el momento de la comisión y su devolución en reembolsos se confirman con el proveedor y el contador (V-06); si el proveedor no devuelve la comisión al reembolsar, se documenta el efecto y se ajusta la regla con aprobación contable.
- **Alternativas descartadas:** conciliación contable automática contra estado de cuenta (fuera de alcance), prorratear la comisión por línea (contradice D-19 y RN-ANA-02).

**ADR-13 · Tokens de enlaces derivados por HMAC con solo su hash en base (MD-06, RNF-SEC-12, RNF-PRIV-05)**
- **Contexto:** los correos deben incluir enlaces de gestión, invitación y recuperación sin persistir tokens en claro en la base, en `email_outbox.payload`, en logs ni en la auditoría.
- **Decisión:** `token = base64url(HMAC-SHA-256(clave_version, contexto || ":" || entidad_id))` con el anillo de claves `LINK_TOKEN_KEYS` y contextos separados `manage` (`appointment_id`), `invite` (`invitations.id`) y `reset` (`password_reset_tokens.id`); en la base solo se guarda `SHA-256(token)` (`manage_token_hash` o `token_hash`). El worker de correo recalcula el token y arma el enlace en el momento del envío; la validación solo compara el hash. Las versiones anteriores se aceptan según la vigencia de cada token (gestión: hasta 30 días después de la última cita creada con esa clave; invitación: 72 h; recuperación: 30 min); la rotación se prueba con enlaces emitidos antes y después.
- **Consecuencias:** el token es determinista para el servidor y no recuperable de la base; los reintentos de correo no invalidan el enlace; los identificadores de entidad son inmutables; el anillo de claves es un secreto crítico con rotación documentada.
- **Alternativas descartadas:** token aleatorio en claro o cifrado en `email_outbox.payload` (expone el token si se filtra el payload o su clave), token en claro en base (prohibido), envío directo fuera del outbox que pierde la trazabilidad y los reintentos.

**ADR-14 · Calendario de días hábiles y festivos versionado en el dominio (MD-08, RNF-PRIV-03, V-02)**
- **Contexto:** los plazos ARCO se cuentan en días hábiles conforme a la LFPDPPP y deben ser deterministas y auditables.
- **Decisión:** función pura `addBusinessDays` en `packages/domain` con zona `America/Mexico_City`, reloj inyectable y calendario oficial versionado en `packages/domain/src/calendar/mx-holidays.ts` (lunes a viernes excluyendo festivos publicados en el DOF); no es configurable por negocio en el MVP. El calendario se revisa cada año y antes de publicar cambios de ley; la interpretación de plazos se valida con abogado (V-02).
- **Consecuencias:** pruebas con fechas límite (viernes, festivos, fin de año) y reloj simulado; un cambio de calendario requiere release y pruebas; los plazos se guardan como timestamptz en `arco_requests`.
- **Alternativas descartadas:** tabla de festivos administrable por negocio (complejidad sin requisito), cálculo con días naturales (incumple la ley).

**ADR-15 · Desarrollo y pruebas 100 % gratuitos y locales; proveedores gestionados diferidos al despliegue (costo cero ahora)**
- **Contexto:** el equipo quiere avanzar en el MVP sin pagar hosting, base de datos, correo, cifrado ni monitoreo, y decidir el despliegue más adelante.
- **Decisión:** el entorno por defecto es local y gratuito: PostgreSQL 16 y Redis 7 en Docker, Mailpit, archivos en disco, `LocalKeyCipher` con clave en `.env.local`, jobs por script local, logs JSON a consola y CI local con `pnpm`; Mercado Pago sandbox para pagos. Los servicios gestionados de la sección 3 (Vercel, Neon, Resend, R2, KMS, Upstash, Sentry, Better Stack) quedan como objetivo de producción y se seleccionan al desplegar, preferentemente en planes gratuitos cuando existan y cumplan los requisitos. Los adaptadores (`EmailProvider`, `ObjectStorage`, `KeyCipher`, `RateLimiter`, `PaymentsProvider`) permiten el cambio sin tocar el dominio.
- **Consecuencias:** el costo de desarrollo es $0; no se depende de tarjetas ni de cuentas de terceros; el entorno local reproduce el esquema, RLS, restricciones, jobs y flujos reales. Las diferencias (TLS gestionado, dominio de correo, KMS, CDN, respaldos automáticos) se validan en *staging* antes de producción; el plan de despliegue se hace en una etapa posterior y no bloquea los sprints 0–6.
- **Alternativas descartadas:** contratar planes pagos desde el inicio (costo innecesario antes de validar), usar Supabase Free como base de desarrollo (límites de almacenamiento y acoplamiento), simular la base con SQLite o mocks (no reproduce RLS, `btree_gist` ni triggers; prohibido por RNF-MNT-02).

---

## 12. Trazabilidad de requisitos no funcionales y funcionales

### 12.1 RNF → componentes y verificación

| Área (RNF) | Componentes y decisiones | Verificación |
|---|---|---|
| Rendimiento (PERF-01 a 10) | Next.js RSC y streaming, CDN de Vercel, pooler de Neon en la misma región, índices con `tenant_id`, `sharp`/WebP/AVIF, sin scripts de terceros, presupuesto de JS y fuentes del sistema | Lighthouse/WebPageTest móvil; k6 con datos de referencia (sección 12 de `docs/02`); pruebas de presupuesto en CI; monitoreo de p95 por flujo |
| Disponibilidad y respaldo (AVL-01 a 08) | Vercel + Neon, sonda sintética, outbox y jobs con latidos, degradación por sondeo y caché, despliegue atómico, respaldo diario a R2, PITR, restore automatizado | Simulacro de restauración con RTO medido; prueba de fallo de Redis/Resend/Mercado Pago; prueba de latido de holds; revisión de rollback en ≤ 15 min |
| Seguridad (SEC-01 a 13) | Cabeceras y CSP con nonce, Zod, argon2id, Redis, RLS forzada, roles separados, gestor de secretos, SAQ A + KMS, `sharp`, Dependabot/audit, logger con redacción, TLS/IP allowlist de Neon, HMAC y hash, re-autenticación | Suite de aislamiento y privilegios; pruebas de sesión, bloqueo, tokens y re-auth; carga con PAN/CVV; gitleaks; auditoría de cabeceras; OWASP Top 10 y checklist SAQ A |
| Privacidad y cumplimiento (PRIV-01 a 09) | Esquema mínimo y aceptaciones separadas; funciones ARCO y calendario de días hábiles; retención con `vault` y `vault_reader`; HMAC/hash de tokens; contratos y avisos; `security_incidents`; solo cookies esenciales | Pruebas con reloj simulado (20/15 días hábiles, 12 meses, 5/10 años); exportación y anonimización; incidente con dos negocios; auditoría de cookies/red; revisión legal V-01 a V-10 |
| Escalabilidad (SCL-01 a 06) | Funciones sin estado, pooler, Redis, R2, índices por `tenant_id`, lotes de jobs, sin archivos en base | Prueba con dos instancias concurrentes; k6 de 500 negocios simulados; revisión de planes de consulta; prueba de 100,000 citas por negocio |
| Usabilidad y accesibilidad (UX-01 a 08) | Componentes Radix + Tailwind, flujo de reserva en 4 pasos, cuenta regresiva accesible, estados de carga/vacío/error, plantillas React Email, matriz de navegadores | axe-core en CI; auditoría manual con lector de pantalla y teclado; e2e móvil; revisión de correos en Gmail/Outlook con imágenes bloqueadas; prueba de alta guiada |
| Localización (LOC-01 a 05) | `timestamptz` + zona por negocio, centavos enteros, `Intl.NumberFormat('es-MX')`, normalización de teléfono a 10 dígitos, textos es-MX centralizados | Pruebas unitarias de formato, zona horaria y teléfono; revisión de textos; pruebas de cambio de horario |
| Mantenibilidad (MNT-01 a 07) | TypeScript estricto, dominio puro, Vitest/Playwright, CI obligatorio, tres ambientes, migraciones versionadas, runbooks y README, runtime LTS | Cobertura y mutación en reglas críticas; CI bloqueante; prueba de “bus factor” del README; revisión de dependencias |
| Observabilidad (OBS-01 a 07) | Logs JSON a Better Stack, Sentry con releases y scrubbing, sonda sintética, alertas de negocio, persistencia de webhooks, `audit_logs`, tablero semanal | Simulación de alertas; prueba de fuga de PII en logs/Sentry; revisión semanal del tablero; prueba de evento fallido y reintento |
| Integraciones (INT-01 a 05) | Resend con SPF/DKIM/DMARC, sandbox y webhooks; cliente de Mercado Pago con timeouts, idempotencia y versión fijada; conciliación; enlaces a mapas sin scripts | Revisión de dominio y entregabilidad; pruebas con sandbox; conciliación con pago sin webhook; auditoría de terceros en red |
| Costos (OPS-01/02) | **Desarrollo: $0** con Docker/Postgres/Redis/Mailpit, archivos locales y `LocalKeyCipher` (ADR-15). Producción diferida: planes gratuitos cuando cumplan requisitos o planes bajos de Vercel, Neon, Upstash, R2, Resend, Sentry, Better Stack y KMS; sin recursos ociosos; presupuestos con tope | Presupuesto local igual a $0; al desplegar, reporte mensual de costo por negocio activo y alertas de presupuesto; revisión de planes |

### 12.2 Trazabilidad funcional resumida

| Módulo | Historias (docs/01) | Componentes y flujos (docs/05) |
|---|---|---|
| Onboarding y negocio | HU-ONB-01, HU-ADM-01 a 04, HU-ADM-08, HU-LEG-01/03 | Consola de operador, invitaciones, panel de configuración, documentos de plataforma, bloqueo de publicación; flujo 8 |
| Sitio público y reserva | HU-PUB-01 a 03, HU-AGE-01 a 05, HU-AGE-07, HU-LEG-01 | Sitio SSR, disponibilidad, `create_public_booking`, exclusión GiST, outbox de correo, gestión por token; flujos 1 y 2 |
| Pagos en línea | HU-PAY-01 a 05/07, HU-AGE-02, HU-TRX-04 | OAuth y KMS, Checkout Pro, hold y expirador, webhook firmado, aprobación atómica y tardía, reembolsos, contracargo, conciliación, libro de pagos; flujos 3 a 5 y 7 |
| Agenda y operación | HU-ADM-05 a 07, HU-ADM-09, HU-TRX-01 a 05, HU-PAY-06 | Agenda con sondeo, citas manuales, cobro y cierre, venta directa, gastos, cancelaciones, propinas; flujo 6 |
| Analítica | HU-ANA-01 a 06 | Vistas y consultas SQL de `docs/03` §8, permisos solo dueño, exportación CSV; RNF-PERF-06/08 |
| Cumplimiento | HU-LEG-01 a 05, HU-ADM-09 | Avisos y términos versionados, ARCO y canalización por soporte, incidentes y notificación, retención con bóveda; flujos 8 a 11 |
| Plataforma y seguridad | HU-SEC-01 a 05, HU-AGE-06/07 | Auth, roles, RLS, auditoría, límites de tasa, 2FA y re-autenticación (Should), recordatorio 24 h (Should) |

---

## 13. Plan de sprints y puesta en marcha

**Supuestos de planeación:** 1 desarrollador full-stack senior a tiempo completo; apoyo parcial de diseño/UX y QA (≈ 0.5 persona); asesor legal y contador externos; el fundador opera la consola de plataforma y los pilotos. 8 sprints de 2 semanas (≈ 16 semanas hasta el release candidate y el piloto en perfil gratuito; el despliegue y la contratación de servicios se planean por separado). El alcance comprometido son las **40 historias Must**; las **8 Should** se priorizan en los sprints 5–7 y se recortan completas si no hay margen (nunca a medias en la interfaz). HU-ANA-07 (Could) queda fuera del MVP. Las estimaciones se recalibran al final de cada sprint.

| Sprint | Semanas | Objetivo y alcance | Historias / flujos | Criterio de salida |
|---|---|---|---|---|
| 0 · Fundaciones | 1–2 | Monorepo pnpm, Next.js con TypeScript estricto, `docker compose` con PostgreSQL 16 (`btree_gist`, `citext`), Redis 7 y Mailpit, runner de migraciones y roles, helper `withTenant`, auth/sesiones/límites, cabeceras y CSP, logs JSON a consola, scripts `pnpm check` y `pnpm jobs:run`, README y `.env.example`; sin cuentas ni servicios de pago | HU-SEC-02/03 base; RNF-MNT, RNF-SEC-01/03/04/06 | Login, logout y recuperación funcionando en local con CI local verde, RLS base probada y puesta en marcha reproducible con `docker compose up` en ≤ 30 min |
| 1 · Negocio, catálogo y equipo | 3–4 | Negocios y configuración, identidad legal, servicios/precios/costos, profesionales/horarios/comisiones, bloqueos, usuarios/roles/invitaciones, consola de operador y alta asistida, documentos de plataforma y aceptaciones | HU-ONB-01, HU-ADM-01 a 04, HU-ADM-08, HU-SEC-01/03; base de HU-LEG-03 | Un dueño invitado configura su negocio con roles y permisos; suite de aislamiento entre dos negocios en verde |
| 2 · Sitio público y reserva | 5–6 | Página pública SSR con SEO/JSON-LD, catálogo, publicación de aviso y términos con bloqueo, disponibilidad, reserva en 4 pasos sin pago, exclusión GiST, aceptaciones separadas, outbox + Resend, comprobante por correo, gestión por token, cancelación/reprogramación, límites de abuso | HU-PUB-01 a 03, HU-AGE-01/03/04/05/07, HU-LEG-01; flujos 1 y 2 | Reserva pública E2E con correo, gestión por enlace y prueba de concurrencia (una sola cita gana) |
| 3 · Agenda, clientes y movimientos | 7–8 | Agenda diaria/semanal con sondeo, cita manual, ciclo de vida de citas, cobro y completar, venta directa, gastos, cancelaciones con motivo e inmutabilidad, libro de movimientos, clientes e historial, exportación básica | HU-ADM-05 a 07, HU-ADM-09 (parcial), HU-TRX-01 a 05, HU-SEC-05 base; flujo 6 | Un negocio piloto opera un día completo en staging: citas, cobros, gastos, cancelaciones y libro |
| 4 · Pagos en línea | 9–10 | OAuth marketplace, cuentas y secretos con KMS, activar/desactivar/desconectar, hold y preferencia Checkout Pro, expirador de holds, webhook firmado e idempotente, aprobación atómica y tardía, cobro duplicado, reembolsos y contracargos, jobs de webhooks/reembolsos/conciliación, libro de pagos, completar cita pagada | HU-AGE-02, HU-PAY-01 a 07; flujos 3 a 5 y 7 | Pagos recurrentes en sandbox con pruebas de idempotencia, concurrencia, reembolso y desconexión; alertas de jobs y reembolsos configuradas |
| 5 · Analítica y cumplimiento | 11–12 | Dashboard del mes, ganancia y margen por servicio, citas e ingresos por profesional, top y comparativo, exportación CSV, ARCO del dueño y canalización por soporte, plazos con `addBusinessDays`, alertas ARCO, rectificación/anonimización, incidentes y notificación, baja con exportación a 12 meses, `enforce_tenant_retention`, bóveda y `vault_reader` | HU-ANA-01 a 06, HU-LEG-02/04/05, HU-LEG-01 (cierre); flujos 9 a 11 | Flujos legales probados con reloj simulado (días hábiles, 12 meses, 5/10 años); tablero de analítica dentro de las metas de rendimiento |
| 6 · Endurecimiento y RC | 13–14 | Auditoría WCAG 2.1 AA y correcciones, optimización de rendimiento y presupuesto JS, k6 y pruebas de abuso, revisión OWASP y checklist SAQ A, prueba de fuga de PII, simulacro de restauración con RTO medido, simulación de alertas e incidente, runbooks y README validado por persona ajena, Shoulds restantes según margen | RNF-PERF, RNF-UX-03/07, RNF-SEC-07, RNF-AVL-02/03, RNF-MNT-06; HU-AGE-06, HU-SEC-04 y re-autenticación si el margen lo permite | Release candidate con criterios de la sección 10.3 cumplidos o excepciones documentadas y aprobadas |
| 7 · Pilotos y lanzamiento | 15–16 | 2–3 negocios piloto en entorno local o staging gratuito con datos controlados o sintéticos (sin pagos reales), soporte cercano, monitoreo diario, calibración de alertas/límites, ajustes de textos y flujos, capacitación y checklist de lanzamiento; la decisión de desplegar a producción se toma al cerrar el sprint | Todas las Must en el perfil gratuito; correcciones del piloto | MVP completo y piloto estable durante el sprint, checklist de release firmado por producto, ingeniería y responsables legal/contable; despliegue a producción pendiente de decisión y presupuesto |

**Camino crítico y dependencias externas:** iniciar en el sprint 0 las validaciones legales y contables (V-01 a V-10), la designación de la persona/departamento de datos y la solicitud de credenciales **sandbox gratuitas** de Mercado Pago (los contratos con subprocesadores se firman antes del lanzamiento, no para desarrollar); el dominio y DNS solo se necesitan al desplegar; las cuentas de Vercel, Neon, AWS KMS y Resend se crean si y cuando se decide desplegar, no bloquean los sprints 0–7; los negocios piloto se reclutan durante el sprint 3. Ninguna validación legal pendiente bloquea el desarrollo, pero todas son criterio de lanzamiento.

---

## 14. Riesgos, supuestos y decisiones abiertas

### 14.1 Riesgos de arquitectura

| ID | Riesgo | Impacto | Mitigación y plan de contingencia |
|---|---|---|---|
| ARQ-R01 | Dependencia y costo de proveedores gestionados (Vercel, Neon, Resend, KMS) | Medio | Adaptadores delgados por proveedor, presupuestos con tope y revisión mensual de costo por negocio; exportación lógica diaria y SQL estándar para permitir migración |
| ARQ-R02 | Límites de ejecución de Vercel Functions/Cron (duración, concurrencia, precisión de un minuto) | Medio | Jobs por lotes cortos, idempotencia y `SKIP LOCKED`; monitoreo de latidos; plan B: ejecutar jobs en GitHub Actions o un worker gestionado sin cambiar el dominio |
| ARQ-R03 | Interacción del pooler de Neon en modo transacción con `SET LOCAL` y RLS | Alto | `withTenant` mantiene la misma conexión/transacción y fija el contexto con `set_config(..., true)`; pruebas de integración con `app_runtime` y carga concurrente; plan B: conexión directa con pool pequeño por instancia |
| ARQ-R04 | Caída o mala configuración de AWS KMS/OIDC | Alto | Validación de arranque, prueba de cifrado/descifrado en staging, alertas y runbook de rotación; si KMS falla, se pausa checkout y reembolsos, la agenda y el cobro manual siguen |
| ARQ-R05 | Cambios en la API, firma de webhooks o requisitos de marketplace de Mercado Pago | Medio | Cliente aislado con versión fijada, pruebas de contrato en sandbox, documento de referencia y responsable de actualizaciones; validar idempotencia de reembolsos y comisión (V-06) |
| ARQ-R06 | Baja entregabilidad de correo (spam, rebotes, quejas) | Medio | Dominio propio con SPF/DKIM/DMARC, calentamiento, supresión del proveedor, monitoreo semanal; plan B: cambiar de proveedor implementando `EmailProvider` |
| ARQ-R07 | PII o secretos filtrados en logs, Sentry o respaldos | Alto | Redacción en origen, `beforeSend` probado, prueba de fuga en CI, respaldos cifrados y RTO/RPO acotados; protocolo de incidentes y notificación (flujo 10) |
| ARQ-R08 | Retraso o resultado adverso de las validaciones legales/contables (V-01 a V-10) | Alto | Iniciar en el sprint 0, textos y contratos versionados, lanzamiento bloqueado hasta firma; el software ya aplica medidas conservadoras (bóveda 10 años, aviso de privacidad, días hábiles) |
| ARQ-R09 | Calendario de días festivos desactualizado o error de cómputo de plazos | Medio | Calendario versionado con fuente DOF, revisión anual programada y pruebas de fechas límite con reloj simulado; validación con abogado (V-02) |
| ARQ-R10 | Fuga o abuso de tokens de sesión, gestión, invitación o credenciales de pago | Alto | Tokens de 256 bits o HMAC, solo hash en base, expiración, límites de tasa, KMS, cifrado de sobre, rotación, detección de picos y simulacro de incidente |
| ARQ-R11 | Crecimiento de datos/respaldos por encima de cuota o RTO incumplido | Medio | Alertas al 80 % de cuota, purgas y retención definidas, respaldo lógico diario verificado, simulacro trimestral de restauración con RTO medido |
| ARQ-R12 | Dependencia de una sola persona (bus factor) y deriva de documentación | Medio | ADRs, runbooks, README con prueba de persona ajena, CI obligatorio, pruebas de reglas críticas y accesos en gestor de contraseñas compartido |
| ARQ-R13 | Límites o cambios de las capas gratuitas al desplegar (almacenamiento, correos/día, minutos de CI, suspensión por inactividad) | Medio | Diferir el despliegue hasta tener MVP validado (ADR-15); monitorear cuotas desde el primer día; adaptadores permiten cambiar de proveedor; presupuesto de contingencia |
| ARQ-R14 | Diferencia entre el entorno local y producción (TLS, dominio de correo, KMS, CDN, respaldos gestionados) | Medio | Mismo motor PostgreSQL y mismas migraciones/RLS; *staging* con las capas elegidas antes de abrir al público; checklist de paridad y criterios de release de la sección 10.3 |

### 14.2 Decisiones resueltas y pendientes

| Tema | Estado en esta versión | Pendiente / responsable |
|---|---|---|
| DA-01 a DA-08 (hosting, correo, colas, Redis, imágenes, monitoreo, cifrado, región) | Resueltas como objetivo de producción (sección 3, ADR-01 a ADR-11); en desarrollo se usa el perfil gratuito local (sección 2.4, ADR-15) | No contratar nada hasta decidir el despliegue; al desplegar, evaluar planes gratuitos o de bajo costo y firmar contratos de encargo con subprocesadores antes del lanzamiento (RNF-PRIV-06) |
| MD-01 (autenticación propia), MD-05 (comisión y conciliación), MD-06 (token HMAC), MD-08 (días hábiles) | Resueltas en el diseño (ADR-03, ADR-12, ADR-13, ADR-14) | V-02 (calendario) y V-06 (comisión/reembolsos de Mercado Pago) con abogado, contador y proveedor |
| MD-07 (retención y bóveda) | Diseño con plazo mayor de 10 años por defecto; `vault_reader` y purga al vencer | V-03: confirmación contable/legal de 5 vs. 10 años |
| V-01 a V-10 (`docs/04` §6) | Abiertas; son criterios de release | Abogado, contador y responsable de privacidad; seguimiento en el sprint 0–6 |
| Credenciales de producción de Mercado Pago (marketplace) y dominio de correo | Por gestionar | Fundador y desarrollador; iniciar en sprint 0 |
| Persona/departamento de datos y canal de soporte para ARCO | Por designar | Fundador; requisito de lanzamiento (art. 29 LFPDPPP) |
| Canal de guardia, horario de soporte y tablero público de estado | Por definir operativamente | Fundador; antes del piloto (sprint 7) |
| Planes y presupuesto de despliegue | **Desarrollo: $0** (Docker/local). El presupuesto de producción se estima y decide al desplegar; se prefieren capas gratuitas que cumplan requisitos | Decisión de despliegue al cerrar el sprint 7; después, revisión mensual de costo por negocio activo (RNF-OPS-01) |
| Despliegue, dominio y DNS | Diferido explícitamente por el equipo; no bloquea sprints 0–6 ni el piloto con datos sintéticos | Definir al final del MVP: proveedor(es), plan gratuito o pagado, dominio y TLS |

---

## 15. Historial de versiones

| Versión | Fecha | Cambio | Autor |
|---|---|---|---|
| 0.1 | 2026-12-18 | Versión inicial: principios y componentes, resolución de DA-01 a DA-08 y MD-01/MD-05/MD-06/MD-08, módulos y autorización, topología de base y migraciones, pagos y alcance PCI SAQ A, cifrado con KMS y secretos, outbox y trabajos programados, seguridad y OWASP, observabilidad y runbooks, 14 ADRs, trazabilidad de RNF, plan de sprints y riesgos | Equipo de producto e ingeniería |
| 0.2 | 2026-12-18 | Perfil de desarrollo 100 % gratuito y local (ADR-15): PostgreSQL 16 y Redis 7 en Docker, Mailpit, archivos locales, `LocalKeyCipher`, jobs por script local, logs a consola y CI local; los proveedores gestionados (Vercel, Neon, Resend, R2, KMS, Upstash, Sentry, Better Stack) quedan como objetivo de producción diferido al despliegue. Se ajustan topología, cifrado, correo, jobs, ambientes, sprints 0 y 7, riesgos y decisiones pendientes; sin costo para desarrollar ni para el piloto con datos sintéticos | Equipo de producto e ingeniería |



