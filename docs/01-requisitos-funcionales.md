# 01 · Requisitos funcionales — MVP

| Campo | Valor |
|---|---|
| Producto | SaaS multi-inquilino de agenda y analítica para negocios locales (nombre por definir) |
| Documento | Requisitos funcionales del MVP |
| Versión | 0.4 — borrador para revisión, validación con pilotos y revisión legal (incluye pagos en línea y alineación legal mexicana) |
| Fecha | 2026-12-18 |
| Rama | `Documentation` |
| Depende de | `docs/04-marco-legal.md` v0.1 |
| Estado | Borrador; el alcance queda congelado cuando se validen las decisiones abiertas de la sección 11 y las validaciones legales/contables de `docs/04` (sección 6) |

---

## 1. Objetivo y contexto

Construimos **un solo producto multi-inquilino** (una base de código, un despliegue, muchos negocios) con un núcleo de agenda, servicios, transacciones y analítica. Cada negocio (en adelante *inquilino* o *tenant*) personaliza identidad, servicios, profesionales, horarios y dominio público; los datos de cada negocio están estrictamente aislados del resto.

Este documento traduce el plan de negocio a **requisitos funcionales verificables** para el MVP: lo mínimo que un salón puede usar en su operación diaria durante un piloto real. El modelo de datos, la arquitectura y los diagramas de secuencia se derivan de este documento (`docs/02-*` en adelante), no al revés.

**Resultado esperado del MVP:** un salón piloto opera dos semanas completas sin ayuda del equipo: recibe reservas en línea (con opción de cobro en línea con tarjeta), administra su agenda desde el panel, cobra las citas completadas, registra gastos y consulta sus indicadores del mes.

### Cómo leer este documento

- **Prioridad (MoSCoW):**
  - **Must** — obligatorio para el MVP; sin ello no se lanza.
  - **Should** — deseable en el MVP; si el tiempo aprieta se pospone a v1.1 sin romper el flujo principal.
  - **Could** — v1.1.
  - **Won't (este release)** — explícitamente fuera del MVP; vive en el backlog de v2.
- **Historias:** `HU-<módulo>-<n>`. **Reglas de negocio:** `RN-<módulo>-<n>`. Los criterios de aceptación se escriben como lista verificable; cada uno debe poder convertirse en una prueba automatizada o en un paso de prueba manual documentado.
- Un criterio solo se considera cumplido si pasa en el ambiente de *staging* con datos de prueba, y las reglas críticas (reservas, márgenes, aislamiento) tienen prueba automatizada en CI.

---

## 2. Supuestos y restricciones

1. **Un negocio = una sucursal** en el MVP. Multi-sucursal queda para v2.
2. **Idioma:** todo el producto (sitio público, panel, correos) en español de México (`es-MX`). Sin internacionalización en el MVP.
3. **Moneda e impuestos:** MXN. Los montos se almacenan como enteros en centavos; se muestran con formato `$1,250.00`. Los precios capturados son **precios finales al público con IVA incluido** y así se muestra en el sitio y en el checkout (“IVA incluido”, monto total sin cargos ocultos, LFPC art. 7 BIS). No hay desglose fiscal en el MVP. El comprobante de la transacción del MVP es el correo de confirmación con los datos de la operación (LFPC art. 12); el CFDI queda fuera del MVP y es obligación del negocio emitirlo por su cuenta (D-25, validar con contador).
4. **Zona horaria:** cada negocio tiene una zona horaria (por defecto `America/Mexico_City`). Las fechas se almacenan en UTC y se calculan y muestran en la zona del negocio. “El día”, “el mes” y “la hora” de un negocio se definen en su zona horaria.
5. **Dispositivo:** experiencia *mobile-first*; el cliente final reserva principalmente desde el celular. El panel del dueño debe ser usable en celular y escritorio.
6. **Pagos en línea:** el negocio puede activar o desactivar el cobro en línea con tarjeta para sus reservas. Cada negocio conecta su propia cuenta de Mercado Pago (modelo marketplace/OAuth): el dinero entra directo a la cuenta del negocio y la plataforma nunca lo recibe ni lo dispersa. El cobro usa el checkout hospedado por el proveedor (Checkout Pro): la plataforma nunca ve, transmite ni almacena datos de tarjeta (solo guarda referencias, montos, estado y comisión del pago). En el MVP el pago en línea es siempre por el **100 % del precio del servicio**; anticipos, depósitos, OXXO y SPEI quedan para v1.1/v2. El cobro manual en el panel (efectivo, terminal física o transferencia) sigue existiendo para los negocios que no activen el pago en línea o para citas agendadas manualmente. Verificar las condiciones vigentes del modelo marketplace de Mercado Pago México antes de implementar.
7. **Canales, correo y cookies:** WhatsApp queda fuera del MVP. Las notificaciones transaccionales del MVP son por correo electrónico (sin píxeles de seguimiento) y el diseño de notificaciones debe permitir agregar WhatsApp como canal en v2 sin reescribir la lógica de negocio. El sitio público y el panel solo usan cookies esenciales de primera parte; no hay analítica, publicidad, perfilamiento ni rastreadores de terceros (RNF-PRIV-09); si se incorporan, se actualiza el aviso y se pide consentimiento.
8. **Datos sensibles:** el MVP **no captura** alergias, condiciones de piel ni cualquier dato de salud. Las notas libres sobre clientes quedan fuera del MVP para evitar el manejo de datos sensibles sin consentimiento expreso.
9. **Operación:** el alta de negocios en el MVP es asistida por el equipo de plataforma (sección 6, RN-ONB). El autoregistro público de negocios es v2.
10. **Equipo:** 1–3 personas; el alcance Must está pensado para un MVP de 10–12 semanas con desarrollo de medio tiempo a tiempo completo según el equipo.
11. **Marco legal:** el diseño se alinea con la LFPDPPP 2025, la LFPC (incluido el comercio electrónico), la NMX-COE-001-SCFI-2018 y las obligaciones de conservación fiscal y mercantil (CFF y Código de Comercio). El análisis, las brechas y las validaciones pendientes con abogado y contador están en `docs/04-marco-legal.md`; este documento no sustituye asesoría legal. El negocio es responsable de los datos de sus clientes y de su servicio; la plataforma es encargada del tratamiento de esos datos y proveedora intermediaria del sistema de información.
12. **Edad:** el MVP no captura fecha de nacimiento ni verifica la mayoría de edad; los términos y condiciones indican que el servicio se contrata por personas mayores de edad o con su representante legal. Los mecanismos para reservas de menores se validan con abogado (V-09 de `docs/04`).

---

## 3. Actores y roles

### 3.1 Actores

| Actor | Descripción |
|---|---|
| **Cliente final** | Persona que visita el sitio público, reserva y, si el negocio lo tiene activo, paga en línea. No tiene cuenta ni inicia sesión. |
| **Proveedor de pagos (Mercado Pago)** | Servicio externo que hospeda el checkout, procesa el pago con tarjeta, cobra su comisión y notifica el resultado por webhook a la cuenta del negocio. |
| **Dueño** | Propietario o responsable del negocio. Tiene control total dentro de su negocio. |
| **Recepción** | Persona que atiende mostrador/teléfono: administra la agenda y cobra. No configura el negocio ni ve analítica. |
| **Profesional (estilista)** | Persona que atiende citas. Ve únicamente su propia agenda. Puede o no tener usuario en el panel. |
| **Operador de plataforma** | Equipo interno que da de alta negocios y presta soporte. No participa en la operación diaria del negocio. |
| **Sistema** | Procesos automáticos: envío de correos, cálculo de disponibilidad, registro de auditoría. |

Un **usuario** del panel es una persona con credenciales que pertenece a un negocio mediante una **membresía** con un rol (`dueño`, `recepción`, `profesional`). Un usuario puede pertenecer a más de un negocio en el futuro; en el MVP cada usuario pertenece a un solo negocio (ver RN-SEC-04).

### 3.2 Matriz de permisos (RN-ADM-03)

| Acción | Dueño | Recepción | Profesional |
|---|:---:|:---:|:---:|
| Ver la agenda completa del negocio | ✅ | ✅ | ❌ |
| Ver únicamente su propia agenda | — | — | ✅ |
| Crear, reprogramar y cancelar citas de cualquier profesional | ✅ | ✅ | ❌ |
| Crear, reprogramar y cancelar citas propias | ✅ | ✅ | ❌ |
| Marcar inasistencia (*no-show*) de una cita | ✅ | ✅ | ✅ (solo propias) |
| Completar una cita cobrando (crear transacción) | ✅ | ✅ | ❌ |
| Cancelar una transacción o un gasto | ✅ | ❌ | ❌ |
| Ver nombre y teléfono del cliente en sus propias citas | — | — | ✅ |
| Ver directorio e historial de clientes | ✅ | ✅ | ❌ |
| Configurar negocio, marca, horarios, datos legales (razón social, RFC, domicilio), avisos y términos | ✅ | ❌ | ❌ |
| Gestionar servicios, precios y costos | ✅ | ❌ | ❌ |
| Gestionar profesionales, horarios y comisiones | ✅ | ❌ | ❌ |
| Gestionar bloqueos y excepciones de horario | ✅ | ✅ | ❌ |
| Registrar gastos y verlos | ✅ | ❌ | ❌ |
| Ver analítica y exportaciones | ✅ | ❌ | ❌ |
| Gestionar usuarios y roles del negocio | ✅ | ❌ | ❌ |
| Ver el registro de auditoría | ✅ | ❌ | ❌ |
| Conectar/desconectar la cuenta de pagos y activar el pago en línea | ✅ | ❌ | ❌ |
| Ver el estado de pago de una cita (sin pago, pendiente de pago, pagada, reembolsada, contracargo) | ✅ | ✅ | ✅ (solo propias, sin importes) |
| Reembolsar manualmente o reintentar un reembolso fallido | ✅ | ❌ | ❌ |
| Registrar y dar trámite a solicitudes ARCO y revocación; exportar o anonimizar clientes | ✅ | ❌ | ❌ |

Regla general: **todo lo no listado se deniega por defecto**. Los permisos se verifican en el servidor en cada lectura y cada mutación, nunca solo ocultando botones en la interfaz.

---

## 4. Alcance del MVP

### 4.1 Dentro del MVP

- Sitio público por negocio (identidad, servicios, contacto, ubicación, horarios, SEO local).
- Pagos en línea: conexión de la cuenta de Mercado Pago del negocio, pago completo con tarjeta mediante checkout hospedado, retención temporal del horario (hold), confirmación por webhook, reembolsos automáticos por cancelación y conciliación en el panel.
- Motor de disponibilidad y reserva en línea sin registro, con prevención de dobles reservas en base de datos.
- Confirmación y avisos transaccionales por correo; cancelación y reprogramación en línea con política configurable.
- Panel del negocio: configuración, servicios con costos, profesionales con horarios y comisiones, bloqueos, agenda diaria/semanal, cita manual, gestión de estados, usuarios y roles, directorio de clientes.
- Transacciones: cobro de cita completada, venta directa sin cita, gastos, cancelación con motivo (sin borrado).
- Analítica básica: resumen del mes, ganancia y margen por servicio, citas e ingresos por profesional; exportación CSV (Should).
- Seguridad: aislamiento por inquilino con RLS activo y probado, autenticación, autorización por rol, auditoría (Should).
- Cumplimiento legal: aviso de privacidad integral y simplificado por negocio (arts. 15 y 16 LFPDPPP), aviso de privacidad propio de la plataforma y lista de encargados, consentimiento separado del aviso y de los términos y condiciones, consentimiento expreso para datos financieros en el pago en línea, registro y trámite de solicitudes ARCO con plazos legales, política de retención y bloqueo, notificación de vulneraciones y deberes de información del comercio electrónico (LFPC arts. 7, 7 BIS, 12 y 76 BIS; NMX-COE-001-SCFI-2018).

### 4.2 Fuera del MVP (v2 o posterior)

Anticipos y depósitos configurables (v1.1); pagos con OXXO, SPEI u otros métodos distintos de tarjeta; pago de propinas en línea; cobro de la mensualidad del SaaS dentro de la plataforma; otras pasarelas además de Mercado Pago; recordatorios y confirmaciones por WhatsApp; programa de lealtad; inventario y catálogo de productos; facturación/CFDI y proveedor PAC; app móvil nativa; multi-sucursal; dominio propio y subdominios personalizados; autoregistro de negocios; 2FA obligatorio; reseñas, lista de espera, paquetes, membresías y cupones; captura de datos de salud; multi-idioma; integración con Google Calendar; exportación a PDF; analítica avanzada (ocupación, retención, LTV, horas pico); portal público de ARCO para el consumidor final; gestión de consentimiento para cookies de analítica, marketing o WhatsApp; registro de contratos de adhesión ante PROFECO si una NOM lo exige — ver sección 12.

---

## 5. Glosario

| Término | Definición |
|---|---|
| **Negocio (tenant)** | Cliente de la plataforma. Unidad de aislamiento de datos y de configuración. |
| **Slug** | Identificador legible y único del negocio en la URL pública (p. ej. `/b/salon-aurora`). |
| **Servicio** | Lo que el cliente reserva y paga: nombre, descripción, duración (minutos), precio, costo directo de insumos, activo/inactivo. |
| **Profesional** | Miembro del equipo que atiende citas; tiene horario semanal, comisiones, color en agenda y estado activo/inactivo. |
| **Cliente** | Persona que recibe el servicio. Único por negocio según su teléfono normalizado. |
| **Cita** | Bloque de tiempo reservado para un cliente con un profesional y un servicio. Tiene estado y origen (`en línea` o `manual`). |
| **Transacción** | Venta registrada: cobro de una cita completada o venta directa sin cita. Tiene líneas, monto cobrado, propina, descuento, método de pago y estado (`activa` / `cancelada`). |
| **Gasto** | Salida de dinero del negocio (renta, insumos, nómina, etc.). |
| **Costo directo** | Costo de insumos del servicio más la comisión del profesional. Se congela en la transacción al momento del cobro. |
| **Margen** | `(precio cobrado − costo directo) / precio cobrado`. |
| **Pago en línea** | Cobro con tarjeta procesado por Mercado Pago en la cuenta del negocio. Tiene estado propio (`pendiente`, `aprobado`, `rechazado`, `reembolsado`, `reembolso_pendiente`, `contracargo`) y se vincula a una cita y a una transacción. |
| **Hold (retención de horario)** | Bloqueo temporal del horario mientras el cliente paga en línea (15 minutos por defecto). Si el pago no se aprueba a tiempo, la cita se cancela y el horario se libera. |
| **Cuenta de pagos del negocio** | Conexión OAuth del negocio con su propia cuenta de Mercado Pago. La plataforma guarda solo las credenciales cifradas necesarias para iniciar cobros, consultar pagos y reembolsar. |
| **Comisión de procesamiento** | Comisión que cobra Mercado Pago por el pago en línea. Se registra como snapshot del pago, la absorbe el negocio y se resta en la utilidad estimada; no forma parte del costo directo ni del margen por servicio. |
| **Tiempo de anticipación** | Tiempo mínimo entre “ahora” y el inicio de una cita para poder reservar en línea. |
| **Horizonte de reserva** | Número máximo de días hacia el futuro que el cliente puede reservar en línea. |
| **Aviso de privacidad integral** | Documento del negocio con los seis elementos del artículo 15 de la LFPDPPP 2025 (identidad y domicilio del responsable, datos, finalidades, opciones para limitar uso o divulgación, mecanismos ARCO y procedimiento de cambios), versionado y publicado en URL permanente. |
| **Aviso de privacidad simplificado** | Extracto con las fracciones I–IV del aviso integral y la indicación del sitio donde se consulta el integral (art. 16 LFPDPPP); se muestra en el paso de datos de la reserva. |
| **ARCO** | Derechos de acceso, rectificación, cancelación y oposición; la revocación del consentimiento se tramita por el mismo procedimiento. |
| **Revocación del consentimiento** | Solicitud del titular para que cese el tratamiento de sus datos para una finalidad; no tiene efectos retroactivos y puede no proceder cuando el tratamiento es necesario para el contrato o una obligación legal. |
| **Responsable / Encargado / Subprocesador** | El responsable decide el tratamiento (el negocio para los datos de sus clientes; la plataforma para los datos de usuarios del panel); el encargado trata por cuenta del responsable (la plataforma respecto de los clientes del negocio; sus proveedores de infraestructura como subencargados). |
| **Términos y condiciones** | Contrato de adhesión del negocio con el consumidor (LFPC arts. 85 y 90; NMX-COE 5.2.1), versionado, aceptado por separado del aviso de privacidad. |
| **Comprobante de la transacción** | Correo de confirmación con los datos de la operación (folio, negocio, servicio, fecha/hora, monto, método, política, canal de reclamaciones) que satisface el art. 12 de la LFPC y el numeral 7.4 de la NMX-COE; no sustituye al CFDI. |
| **Bloqueo / bóveda restringida** | Conservación de registros financieros sin datos personales, una vez anonimizados los datos de clientes, por el plazo legal aplicable (CFF/Código de Comercio), sin acceso del negocio (RN-LEG-04; MD-07). |
| **Vulneración de seguridad** | Incidente que afecte la confidencialidad, integridad o disponibilidad de datos personales; el responsable debe informar de forma inmediata a los titulares afectados (art. 19 LFPDPPP). |
| **Persona o departamento de datos** | Responsable designado por el responsable para atender solicitudes ARCO (art. 29 LFPDPPP); la plataforma lo designa formalmente y sus datos se publican en el aviso (V-02 de `docs/04`). |
| **Días hábiles** | Días de lunes a viernes excluyendo festivos oficiales; así se computan los plazos ARCO (art. 2 LFPDPPP). |

---

## 6. Reglas de negocio

### 6.1 Agenda y reservas (RN-AGE)

- **RN-AGE-01 · Cálculo de disponibilidad.** Un horario es reservable para un servicio y un profesional si y solo si: (a) cae dentro de un bloque de horario semanal del profesional; (b) el servicio completo (inicio + duración) cabe dentro del bloque; (c) no se traslapa con un descanso, una excepción/bloqueo ni una cita activa del profesional (son activas `pendiente_pago`, `pendiente` y `confirmada`, incluidos los holds de pago vigentes); (d) no cae en un cierre del negocio; (e) respeta el tiempo de anticipación mínimo (por defecto 60 minutos, configurable); (f) está dentro del horizonte de reserva (por defecto 60 días, configurable). Los horarios se ofrecen en intervalos de 15 minutos a partir de la apertura del bloque, solo si el servicio cabe completo. El cálculo se hace siempre en la zona horaria del negocio.
- **RN-AGE-02 · Estados de la cita y transiciones.**
  - Estados: `pendiente_pago`, `pendiente`, `confirmada`, `completada`, `cancelada`, `no_show`. Terminales: `completada`, `cancelada`, `no_show`.
  - `(nueva) → pendiente_pago`: al confirmar una reserva en línea en un negocio con pago en línea activo. La cita retiene el horario con `hold_expires_at` = ahora + 15 minutos (configurable entre 10 y 30) mientras el cliente paga en el checkout del proveedor (RN-PAY-02/03). El estado `pendiente` (aprobación manual) solo aplica cuando el negocio no tiene pago en línea activo.
  - `pendiente_pago → confirmada`: únicamente cuando el proveedor notifica el pago aprobado por webhook (RN-PAY-04). No basta con la URL de retorno del navegador.
  - `pendiente_pago → cancelada`: automática al vencer el hold sin pago aprobado (motivo `pago_no_completado`) o por cancelación del negocio (motivo indicado).
  - `cancelada (pago_no_completado) → confirmada`: **única excepción a la terminalidad**. Solo la ejecuta el sistema cuando el proveedor aprueba un pago tardío de una cita cancelada por vencimiento del hold; exige que el horario siga libre (la restricción de exclusión se reevalúa) y que exista un pago aprobado de esa cita en la misma transacción de base de datos (RN-PAY-04). Si el horario ya fue ocupado, el pago se reembolsa al 100 % y la cita permanece `cancelada`.
  - `pendiente → confirmada`: automática al crear la cita en línea si el negocio no exige aprobación manual; si la exige, la confirma el dueño o recepción desde el panel.
  - `pendiente | confirmada | pendiente_pago → cancelada`: por el cliente desde su enlace de gestión dentro de la ventana permitida (no aplica a `pendiente_pago`), o por dueño/recepción en cualquier momento, siempre con motivo. Si la cita tenía pago en línea aprobado, la cancelación dispara el reembolso según RN-PAY-05.
  - `confirmada → completada`: si la cita no está pagada en línea, solo mediante “Cobrar y completar”, que registra la transacción (RN-TRX-01). Si ya está pagada en línea, mediante “Completar cita”, que exige que la transacción del pago siga activa (RN-PAY-06).
  - `confirmada → no_show`: por dueño, recepción o el profesional dueño de la cita. Solo aplica a citas cuya hora de inicio ya pasó (con tolerancia configurable, por defecto 15 minutos). Si la cita estaba pagada en línea, no hay reembolso y la transacción permanece activa (RN-PAY-05).
  - **Contracargo:** si el proveedor notifica un contracargo de una cita ya `completada`, la cita **permanece `completada`** (no existe transición `completada → cancelada`); solo se cancela la transacción con motivo `contracargo` y actor `sistema`. Si la cita estaba `confirmada`, el contracargo la pasa a `cancelada` y cancela la transacción (RN-PAY-05).
  - Cualquier otra transición se rechaza. Reprogramar = cambiar `inicio`/`fin` de la misma cita (no cambia el estado ni crea otra cita) y exige que el nuevo horario sea reservable; queda en auditoría. Reprogramar una cita pagada en línea conserva el pago y no genera un nuevo cobro.
- **RN-AGE-03 · Lo que reserva es lo que se guarda.** El servidor nunca confía en precio, duración ni disponibilidad enviados por el cliente: recalcula la duración desde el servicio, valida que el servicio y el profesional pertenezcan al negocio, que el profesional esté activo y ofrezca ese servicio, que el inicio esté en el futuro y que el horario sea reservable.
- **RN-AGE-04 · Sin dobles reservas.** Dos citas activas (`pendiente_pago`, `pendiente` o `confirmada`) del mismo profesional no pueden traslaparse. La garantía es una restricción de exclusión en Postgres sobre `(profesional, rango [inicio, fin))` limitada a los estados activos; incluye los holds de pago vigentes, que se liberan al vencer mediante el proceso de RN-PAY-03. Si dos solicitudes compiten por el mismo horario, exactamente una se confirma y la otra recibe un error de “horario no disponible” (HTTP 409 en la API). La validación en aplicación es solo para dar mejor UX, no la garantía.
- **RN-AGE-05 · Política de cancelación y reprogramación.** Cada negocio configura una ventana de cancelación/reprogramación por parte del cliente (por defecto 24 horas antes del inicio). Dentro de la ventana, el cliente puede hacerlo desde el enlace seguro de su correo; fuera de ella, solo el negocio puede. El negocio puede cancelar siempre, con motivo obligatorio. Cancelar o reprogramar nunca borra la cita: cambia su estado y queda en el historial de actividad. Si la cita tenía pago en línea aprobado, la cancelación por el cliente dentro de la ventana o por el negocio en cualquier momento genera reembolso total automático (RN-PAY-05); fuera de la ventana el cliente no puede cancelar en línea y la inasistencia no genera reembolso. La ventana de cancelación y la política de reembolso vigente se publican en los términos y condiciones del negocio y se muestran al cliente antes de pagar (RN-LEG-05).
- **RN-AGE-06 · Cliente único por negocio.** El cliente se identifica por su teléfono normalizado (10 dígitos en México; se guarda también el formato capturado). Si al reservar o al crear una cita manual ya existe un cliente con ese teléfono en el negocio, se reutiliza su registro (actualizando correo solo si estaba vacío); nunca se crea un duplicado. El mismo teléfono en dos negocios distintos son dos clientes distintos.
- **RN-AGE-07 · Reserva en línea en máximo 4 pasos.** (1) Servicio → (2) Profesional (con opción “sin preferencia”, que el sistema asigna al profesional disponible) → (3) Fecha y hora → (4) Datos y confirmación; si el negocio tiene el pago en línea activo, después del paso 4 el cliente es redirigido al checkout hospedado del proveedor para pagar el 100 % del servicio (RN-PAY-02). Datos obligatorios: nombre, teléfono, correo electrónico, aceptación del aviso de privacidad (casilla no premarcada, con el aviso simplificado y enlace al integral; LFPDPPP arts. 15–16) y aceptación de los términos y condiciones del servicio (casilla **distinta** de la del aviso; NMX-COE-001-SCFI-2018, 5.2.2). Se registran fecha/hora, versión e IP de ambas aceptaciones. Cuando el pago en línea está activo, antes del checkout el cliente acepta además las condiciones de pago (monto total con IVA incluido y política de cancelación/reembolso) y otorga su **consentimiento expreso** para el tratamiento de sus datos financieros o patrimoniales por el proveedor de pagos (art. 7 LFPDPPP). Sin campos de salud ni notas libres.
- **RN-AGE-08 · Cita manual.** Dueño y recepción pueden crear citas sin pasar por el flujo público (teléfono o walk-in). Se aplican las mismas reglas de disponibilidad y de no traslape, y el origen se registra como `manual`. El profesional debe ofrecer el servicio.

### 6.2 Panel y configuración (RN-ADM)

- **RN-ADM-01 · Completar es cobrar (o cerrar una cita ya pagada).** Una cita sin pago en línea solo pasa a `completada` en la misma operación en que se registra su transacción. Al iniciar “Cobrar y completar”, el formulario se precarga con el precio vigente del servicio, el descuento en 0 y el método de pago vacío. Si la cita fue pagada en línea, no se vuelve a cobrar: se usa “Completar cita”, que exige que la transacción creada al aprobarse el pago siga activa y permite opcionalmente registrar una propina pagada en el salón (RN-PAY-06). Una cita completada tiene exactamente una transacción activa; no se puede completar dos veces.
- **RN-ADM-02 · Comisión del profesional.** Se configura como porcentaje por profesional y servicio; si no existe para ese par, aplica el porcentaje general del profesional; si tampoco existe, 0 %. Se calcula sobre el monto del servicio menos descuento (sin propina), se redondea a centavos y se congela en la línea de la transacción al cobrar. Cambiar la comisión después no altera transacciones pasadas.
- **RN-ADM-03 · Permisos.** Los de la matriz 3.2, aplicados en el servidor en cada lectura y mutación.
- **RN-ADM-04 · Nada con historial se borra.** Servicios, profesionales y usuarios con citas o transacciones asociadas no se eliminan: se desactivan. Un servicio o profesional inactivo no aparece en el sitio público ni se ofrece en nuevas reservas, pero su historial y su nombre en citas pasadas se conservan. Un profesional no se desactiva si tiene citas activas futuras sin reasignar o cancelar.
- **RN-ADM-05 · Bloqueos y excepciones.** El negocio puede registrar: (a) **cierres del negocio** (fecha o rango de fechas, p. ej. días festivos) que afectan a todos los profesionales y se muestran en el sitio público; (b) **ausencias/bloqueos por profesional** (fecha o rango con hora de inicio y fin, con motivo), p. ej. comida, capacitación o vacaciones. Ambos reducen la disponibilidad de inmediato. Las citas ya existentes no se cancelan solas: el sistema advierte al usuario y él decide cancelar y avisar. Un bloqueo capturado por error se puede eliminar si no tiene efecto en citas ya reservadas.
- **RN-ADM-06 · Horario semanal.** Cada profesional define sus bloques de trabajo por día de la semana (puede haber más de un bloque por día, p. ej. 09:00–14:00 y 16:00–20:00). Los descansos dentro de un bloque se modelan como bloques separados o como ausencia recurrente; en el MVP el descanso se logra partiendo el bloque en dos.

### 6.3 Transacciones y gastos (RN-TRX)

- **RN-TRX-01 · Vínculo cita–transacción.** Una transacción de servicio se crea únicamente al completar una cita y queda ligada a ella (relación 1 a 1). Una venta directa no tiene cita. Toda transacción guarda como *snapshot*: nombre del servicio/concepto, precio de lista, descuento, monto cobrado, costo directo de insumos, porcentaje y monto de comisión, propina, método de pago, profesional (si aplica), fecha de cobro y usuario que cobró.
- **RN-TRX-02 · Ingresos y propina.** El **monto cobrado** = precio de lista − descuento (≥ 0 y ≤ precio de lista). La **propina** se guarda aparte: no es ingreso del negocio, no paga comisión y no entra en márgenes. Los métodos de pago válidos son `efectivo`, `tarjeta`, `transferencia`, `otro` y `pago_en_linea`; el cobro manual en el panel solo ofrece los cuatro primeros, mientras que `pago_en_linea` lo asigna el sistema al crear la transacción de un pago aprobado (RN-PAY-06).
- **RN-TRX-03 · Inmutabilidad.** Transacciones y gastos nunca se eliminan ni se editan —no hay `DELETE` ni `UPDATE` de montos en el modelo—. Se **cancelan** con motivo obligatorio, usuario y fecha. Una transacción cancelada deja de contar en toda la analítica. Cancelar manualmente la transacción de una cita completada solo lo puede hacer el dueño, y devuelve la cita a `confirmada` (sin borrarla) para que pueda cobrarse de nuevo. Excepción automática: cuando el proveedor de pagos confirma el reembolso total de una cita pagada en línea (RN-PAY-05), el sistema cancela la transacción con motivo `reembolso` y actor `sistema`; la cita queda `cancelada` (o permanece `completada` si el reembolso deriva de un contracargo notificado después de completarla, en cuyo caso el motivo es `contracargo`). La cancelación de una transacción no borra el registro: montos, fechas y snapshots se conservan para contabilidad y auditoría. Una transacción con monto cobrado 0 (cortesía o descuento total) es válida y se excluye del ticket promedio. La transacción de un cobro en línea no se cancela manualmente: solo el sistema la cancela al confirmarse un reembolso o un contracargo del proveedor (RN-PAY-05); para devolver el dinero de una cita pagada en línea se cancela la cita conforme a la política.
- **RN-TRX-04 · Venta directa.** Venta sin cita (p. ej. un producto): concepto libre, precio de lista, descuento, costo directo opcional (por defecto 0), método de pago, propina opcional, profesional opcional. No requiere cita ni descuenta inventario (no hay inventario en el MVP).
- **RN-TRX-05 · Gastos.** Categoría (`renta`, `insumos`, `nómina`, `servicios`, `publicidad`, `otro`), fecha del gasto (en la zona del negocio, no puede ser futura), monto > 0, descripción opcional. Solo el dueño los registra, ve y cancela. Se cancelan con motivo; no se editan (se cancela y se captura de nuevo).
- **RN-TRX-06 · Dinero.** Todos los montos se manejan en centavos enteros (MXN); prohibido usar punto flotante para dinero. Los porcentajes se calculan con aritmética decimal y se redondean a centavos (medio hacia arriba).

### 6.4 Analítica (RN-ANA)

- **RN-ANA-01 · Periodo y zona horaria.** El “mes” es el mes calendario en la zona horaria del negocio. Una transacción pertenece al periodo según su fecha de cobro; un gasto, según su fecha. El comparativo (Should) es contra el mes calendario inmediato anterior completo.
- **RN-ANA-02 · Cálculos.** Solo cuentan transacciones y gastos en estado activo (no cancelados).
  - **Ingresos** = Σ monto cobrado de transacciones activas del periodo (servicios + ventas directas + citas pagadas en línea; sin propinas). Una cita pagada en línea registra su transacción al aprobarse el pago, así que su ingreso se reconoce en la fecha de cobro (fecha de aprobación), aunque la cita sea en otro mes. Si la transacción se cancela por reembolso o contracargo, el ingreso y la comisión de procesamiento se revierten en el periodo de su fecha de cobro original.
  - **Ticket promedio** = ingresos de transacciones con monto cobrado > 0 ÷ número de esas transacciones.
  - **Costo directo por línea** = costo de insumos (snapshot) + comisión del profesional (snapshot). En ventas directas = costo directo capturado. No incluye la comisión del proveedor de pagos.
  - **Ganancia** = monto cobrado − costo directo (por línea, por servicio, por profesional o total).
  - **Margen** = ganancia ÷ monto cobrado (o `—` si el denominador es 0).
  - **Gastos del periodo** = Σ gastos activos del periodo (no se prorratean por servicio).
  - **Comisiones de procesamiento** = Σ comisión del proveedor registrada en los pagos en línea aprobados del periodo que no hayan sido reembolsados en su totalidad. La absorbe el negocio: no se suma al precio del cliente.
  - **Utilidad estimada** = ingresos − costo directo total − gastos del periodo − comisiones de procesamiento.
  - **Citas completadas por profesional** = conteo de citas en estado `completada` con inicio dentro del periodo, agrupadas por profesional.
- **RN-ANA-03 · Historial inmutable.** La analítica se calcula siempre sobre los *snapshots* de las transacciones, nunca sobre precios o comisiones vigentes. Cambiar el precio de un servicio hoy no altera los ingresos de ayer.
- **RN-ANA-04 · Toda consulta va filtrada por negocio.** No existe consulta analítica sin `tenant_id`; el aislamiento se garantiza igual que en el resto del sistema (RN-SEC-01). Los objetivos de rendimiento están en `docs/02` (no funcionales): el dashboard responde en menos de 2 s con dos años de datos.

### 6.5 Pagos en línea (RN-PAY)

- **RN-PAY-01 · Proveedor y modelo de cobro.** El cobro en línea usa Mercado Pago con checkout hospedado (Checkout Pro) y el modelo de marketplace: cada negocio conecta su propia cuenta de Mercado Pago mediante OAuth y el dinero entra directamente a esa cuenta. La plataforma nunca recibe, retiene ni dispersa fondos de los clientes finales y no cobra comisión sobre las ventas en el MVP. Las credenciales de la conexión (access token, refresh token) se guardan cifradas en reposo, nunca se envían al navegador ni se escriben en logs, y se invalidan al desconectar la cuenta. La plataforma no guarda datos de tarjeta: ni número de tarjeta (PAN), ni CVV, ni fecha de vencimiento. Solo persiste identificadores del proveedor, monto, método, estado, comisión y, si el proveedor lo devuelve, marca y últimos cuatro dígitos.
- **RN-PAY-02 · Pago completo del servicio.** El pago en línea es una opción que el dueño activa o desactiva por negocio; para activarla debe conectar primero su cuenta de Mercado Pago. Cuando está activa, toda reserva hecha desde el sitio público crea la cita en `pendiente_pago` y redirige al cliente al checkout del proveedor por el 100 % del precio vigente del servicio (sin propina). Si el pago en línea está desactivado, la reserva sigue el flujo normal sin pago. Con el pago en línea activo no aplica la aprobación manual de reservas: la cita queda `confirmada` al aprobarse el pago. El precio y la comisión del profesional se congelan al aprobarse el pago.
- **RN-PAY-03 · Hold y expiración.** La cita en `pendiente_pago` retiene el horario (bloquea traslapes como una cita activa) durante 15 minutos por defecto (configurable entre 10 y 30 por el dueño). Si el hold vence sin pago aprobado, un proceso programado cancela la cita con motivo `pago_no_completado` y libera el horario; el proceso es idempotente y se ejecuta al menos cada minuto. Mientras el hold esté vigente el cliente puede reintentar el pago desde la misma cita. Un pago rechazado no cancela la cita: queda registrado como `rechazado` y el cliente puede volver a intentar hasta que venza el hold.
- **RN-PAY-04 · Confirmación por webhook.** La única fuente de verdad del resultado de un pago son las notificaciones (webhook) del proveedor, verificadas con su firma; la URL de retorno del navegador solo sirve para mostrar “estamos confirmando tu pago”. El procesamiento es idempotente: un mismo evento o un pago ya procesado no se aplica dos veces, y una aprobación tardía (después de vencer el hold) se resuelve así: si el horario sigue libre, la cita se reconfirma; si ya fue tomado, el sistema reembolsa el 100 % automáticamente al cliente. Los eventos de reembolso y contracargo actualizan el pago y la transacción asociados.
- **RN-PAY-05 · Reembolsos y contracargos.** Se reembolsa el 100 % por el mismo medio cuando: (a) el cliente cancela dentro de la ventana permitida; (b) el negocio cancela la cita; (c) una aprobación tardía ya no tiene horario. No hay reembolso cuando el cliente marca inasistencia (no-show), cuando cancela fuera de la ventana (el enlace no se lo permite) ni cuando el hold vence sin pago. La política de reembolso del MVP es fija para todos los negocios (lo único configurable por negocio es la ventana de cancelación en horas) y debe mostrarse al cliente antes de pagar, en la confirmación de la cita y en los términos del servicio; políticas configurables por negocio (reembolsos parciales, reembolso en no-show, cargos por cancelación tardía) quedan para v1.1/v2 (D-22). El reembolso se ejecuta por la API del proveedor; si falla, el pago queda en `reembolso_pendiente`, se reintenta automáticamente y el dueño ve una alerta. Un contracargo se registra como estado `contracargo` del pago; el sistema cancela la transacción con motivo `contracargo` y actor `sistema` y revierte el ingreso. Si la cita ya estaba `completada`, permanece `completada` (no existe transición `completada → cancelada`); si estaba `confirmada`, pasa a `cancelada`. La evidencia se gestiona en el panel del proveedor.
- **RN-PAY-06 · Efecto en cita, transacción y analítica.** Al aprobarse el pago, en una sola transacción de base de datos: se marca el pago como `aprobado`, la cita pasa a `confirmada` y se crea la transacción de venta ligada a la cita (una sola por cita; única activa), con fecha de cobro = fecha de aprobación, método `pago_en_linea`, monto cobrado = monto pagado, propina 0, y snapshots de precio, costo de insumos y comisión del profesional. Al completar la cita se marca `completada` sin volver a cobrar; opcionalmente se registra una propina pagada en el salón, que se suma solo al campo de propina. Si el pago se reembolsa por cancelación, la transacción se cancela con motivo `reembolso` y la cita queda `cancelada`; si el reembolso deriva de un contracargo de una cita ya completada, la transacción se cancela con motivo `contracargo` y la cita permanece `completada`. Si la cita pagada se marca `no_show`, la transacción permanece activa. La comisión del proveedor se guarda en el pago y se resta en la utilidad estimada (RN-ANA-02), no en el margen por servicio.
- **RN-PAY-07 · Operación y conciliación.** El panel muestra el estado de pago de cada cita (sin pago, pendiente de pago, pagada, reembolsada, contracargo) y el libro de movimientos incluye los pagos en línea con su comisión de procesamiento y referencia del proveedor. El dueño puede desconectar su cuenta de Mercado Pago: si hay citas en `pendiente_pago` o reembolsos pendientes, la desconexión se bloquea hasta resolverlos; al desconectarla, el pago en línea se desactiva y las citas ya pagadas conservan su historial. Las pruebas usan las credenciales de prueba (sandbox) del proveedor; las de producción solo existen en el gestor de secretos del ambiente correspondiente.

### 6.6 Seguridad, privacidad y alta de negocios (RN-SEC / RN-LEG / RN-ONB)

- **RN-SEC-01 · Aislamiento por inquilino.** Toda tabla con datos de negocio tiene `tenant_id` no nulo y **Row Level Security activa** en Postgres, con políticas que comparan contra el negocio de la sesión (`app.tenant_id`). La aplicación fija ese contexto por transacción; el rol de base de datos de la aplicación no puede saltarse RLS. Un usuario del negocio A no puede leer ni modificar datos del negocio B cambiando IDs en URLs, parámetros, *server actions* o llamadas a la API. Existe una prueba automatizada de aislamiento que falla si esto se rompe. Las credenciales de la cuenta de pagos del negocio y los registros de pagos están sujetos a las mismas reglas; los tokens nunca salen del servidor.
- **RN-SEC-02 · Autenticación.** Contraseñas con hash argon2 o bcrypt (costo adecuado), nunca en texto plano ni reversibles. Longitud mínima 10 caracteres. Sesiones en cookies `HttpOnly`, `Secure` y `SameSite=Lax`, con expiración. Límite de intentos de inicio de sesión (por IP y por correo) con bloqueo temporal. Recuperación de contraseña con token de un solo uso, aleatorio, con expiración de 30 minutos, que no revela si un correo existe.
- **RN-SEC-03 · Autorización.** Cada lectura y mutación del panel verifica sesión + membresía + rol + pertenencia del recurso al negocio. Las acciones públicas (reserva, enlace de gestión de cita) usan tokens no adivinables y de alcance limitado a esa cita.
- **RN-SEC-04 · Membresía y sesión.** En el MVP cada usuario pertenece a un solo negocio. Si un usuario tuviera más de una membresía, el sistema debe pedirle elegir negocio explícitamente; nunca tomar “la primera” de forma arbitraria.
- **RN-SEC-05 · Auditoría.** Las acciones sensibles (crear/reprogramar/cancelar citas, cambios de estado, cobros, cancelaciones, cambios de precios, comisiones, roles y configuración) registran quién, qué, cuándo, sobre qué entidad y, cuando aplica, motivo y valores antes/después. El registro es de solo lectura desde el panel.
- **RN-LEG-01 · Aviso de privacidad, consentimiento y términos separados.** (a) El negocio es el responsable de los datos personales de sus clientes y publica: un **aviso de privacidad integral** en URL permanente con los seis elementos del artículo 15 de la LFPDPPP 2025 —I. identidad y domicilio del responsable; II. datos tratados, identificando los sensibles (en el MVP no se capturan); III. finalidades, distinguiendo las que requieren consentimiento; IV. opciones y medios para limitar el uso o divulgación; V. mecanismos para ejercer los derechos ARCO; VI. procedimiento y medio para comunicar cambios del aviso— y un **aviso simplificado** en el paso de datos de la reserva con las fracciones I–IV y la indicación del sitio donde se consulta el integral (art. 16). La plataforma actúa como encargada y provee plantillas; un negocio no puede publicarse sin aviso vigente. (b) La plataforma es responsable de los datos de dueños, recepcionistas, profesionales y prospectos, y publica su propio aviso de privacidad integral con la lista de encargados/subprocesadores, la ubicación de los datos y la política de cookies; cada usuario lo acepta por separado en su primer acceso. (c) La aceptación del aviso es una casilla no premarcada, obligatoria y **distinta** de la aceptación de los términos y condiciones (NMX-COE-001-SCFI-2018, 5.2.2) y de las condiciones de pago; se registra fecha/hora UTC, versión e IP de cada una. (d) Los datos capturados se limitan a los necesarios: cliente (nombre, teléfono y correo), usuario del panel (nombre, correo y contraseña) y negocio (contacto, marca e identidad legal). No se capturan datos sensibles en el MVP; si se agregan, exigirán consentimiento expreso y por escrito (art. 8 LFPDPPP). Una nueva finalidad exige actualizar el aviso y, si aplica, recabar nuevo consentimiento (art. 11). Los avisos y términos están versionados: publicar una nueva versión conserva las anteriores y solo aplica a aceptaciones nuevas.
- **RN-LEG-02 · Derechos ARCO, revocación y plazos legales.** El titular o su representante legal puede ejercer en cualquier momento sus derechos de acceso, rectificación, cancelación y oposición, así como revocar su consentimiento (art. 7 LFPDPPP). El dueño, desde el panel, puede: rectificar nombre, teléfono o correo de un cliente; exportar en JSON/CSV sus datos personales e historial (acceso); anonimizar a un cliente (cancelación: sustituye nombre, teléfono y correo por valores no identificables, conserva montos, fechas y estados de citas y transacciones y cancela correos pendientes); y registrar oposición o revocación. Toda solicitud —recibida por el panel, el correo del negocio o el canal de soporte de la plataforma— se registra en `arco_requests` con fecha de recepción, tipo, canal, verificación de identidad, responsable, evidencia y plazos: **determinación en 20 días hábiles**, prorrogable por una sola vez y por un periodo igual con aviso al titular, y **hacer efectiva la determinación en 15 días hábiles** siguientes (arts. 29–31 LFPDPPP; “días” = hábiles, art. 2). La atención es gratuita (art. 34). El panel alerta antes del vencimiento. La revocación no tiene efectos retroactivos y no procede cuando el tratamiento es necesario para el cumplimiento de una obligación legal o contractual (p. ej. registros financieros en bloqueo). La plataforma, como encargada, canaliza al negocio las solicitudes sobre datos de sus clientes y, como responsable, atiende las de sus propios usuarios. La anonimización y supresión de datos de deudores por incumplimiento contractual observa el plazo de 72 meses del art. 10 LFPDPPP. Toda acción queda en auditoría.
- **RN-LEG-03 · Encargados, subprocesadores y transferencias.** La plataforma suscribe con cada encargado (hosting, base de datos, correo, almacenamiento, monitoreo, colas) un contrato que lo obliga a tratar los datos solo por instrucciones, guardar confidencialidad —que subsiste después de terminar la relación (art. 20)—, aplicar medidas de seguridad, no subcontratar sin autorización, apoyar en ARCO y vulneraciones y devolver o suprimir los datos al terminar. La lista de subprocesadores y la ubicación de los datos se publican en el aviso de la plataforma y en el contrato con los negocios (RNF-PRIV-06; DA-08); cualquier cambio se comunica antes de entrar en operación. No se realizan transferencias a terceros ajenos al servicio sin consentimiento (arts. 35–36 LFPDPPP). Mercado Pago es el proveedor de pagos del negocio, no un subprocesador de la plataforma.
- **RN-LEG-04 · Retención, bloqueo y baja del negocio.** Los datos del negocio se conservan mientras la cuenta esté activa y hasta 12 meses después de la terminación para consulta/exportación; al terminar ese periodo, los datos personales de clientes se anonimizan y los de usuarios se eliminan o anonimizan, mientras que los **registros financieros** (transacciones, líneas, pagos, reembolsos, gastos y folios, sin datos personales de clientes) se conservan en una bóveda restringida sin acceso del negocio por el plazo legal que confirme el contador —CFF: 5 años; Código de Comercio: 10 años (MD-07, D-24, V-03)—. Ningún dato contable se elimina físicamente antes de ese plazo. Los datos de deudores por incumplimiento contractual se eliminan a los 72 meses (art. 10 LFPDPPP). Los respaldos expiran a los 14 días (PITR 7 días) y no se restauran datos personales ya suprimidos a un ambiente activo. Antes de la baja se ofrece una exportación completa en JSON/CSV.
- **RN-LEG-05 · Información al consumidor, términos y condiciones y comprobante.** El sitio público, los términos y condiciones y el checkout cumplen la LFPC (arts. 7, 7 BIS, 12, 76 BIS, 76 BIS 1, 85, 90) y la NMX-COE-001-SCFI-2018: (a) el negocio publica nombre comercial, marca, **razón social**, **RFC**, domicilio físico en México, teléfono, correo de contacto y sitio, y no puede publicarse si faltan; (b) los **términos y condiciones** versionados indican vigencia y condiciones, responsabilidad por indisponibilidad o interrupción, procedimiento de adquisición, derechos del consumidor, medios de notificación, mecanismos de devolución, cambio y reembolso (política del MVP, D-22), mecanismos de reclamación con días, horarios y plazo de resolución, legislación aplicable y facultades de la PROFECO, restricciones de edad, requisitos de acceso (sin cuenta, enlace de gestión), mecanismos de seguridad, condiciones de pago y forma de obtener el comprobante, y no contienen cláusulas abusivas; (c) antes de pagar se muestra un resumen con servicio, profesional, fecha, hora, duración, monto total en MXN **con IVA incluido** y sin cargos ocultos, política de cancelación y reembolso, y el tiempo restringido del hold; el consumidor puede revisar, modificar o cancelar la transacción antes de pagar; la comisión de Mercado Pago la absorbe el negocio y no se traslada al cliente; (d) el correo de confirmación es el **comprobante de la transacción** con folio, datos legales del negocio, servicio, fecha y hora, duración, profesional, monto total, método de pago, referencia del proveedor si aplica, política de cancelación/reembolso, enlace de gestión y canal de reclamaciones; el CFDI queda fuera del MVP y es obligación del negocio emitirlo (D-25, V-05); (e) el canal de reclamaciones del negocio (teléfono y correo) se muestra en el sitio y en la confirmación; el soporte de la plataforma atiende fallas técnicas. La aplicabilidad del derecho de revocación de 5 días hábiles del art. 56 LFPC a reservas de servicios presenciales se valida con abogado (D-26, V-04).
- **RN-LEG-06 · Vulneraciones de seguridad, confidencialidad y cookies.** Existe un runbook y un registro de incidentes (`security_incidents` y `security_incident_tenants`). Ante una vulneración que afecte datos personales, la plataforma, como encargada, notifica **sin dilación indebida** a los negocios afectados con los hechos y datos necesarios para que el responsable informe **de forma inmediata** a los titulares cuyos derechos patrimoniales o morales se vean significativamente afectados (art. 19 LFPDPPP; V-07); cuando la plataforma es responsable (usuarios del panel), notifica directamente a sus titulares. La notificación se envía por correo con plantilla versionada y se registra destinatario, fecha y evidencia. Las obligaciones de confidencialidad de quienes intervienen en el tratamiento subsisten después de terminar la relación (art. 20). En el MVP solo se usan cookies esenciales de primera parte; no hay analítica, publicidad, perfilamiento ni rastreadores de terceros (RNF-PRIV-09); si se incorporan, se actualiza el aviso y se pide consentimiento. Los textos legales (avisos, términos, política de cookies y contratos modelo) se revisan con abogado antes del lanzamiento (V-01 a V-10 de `docs/04`).
- **RN-ONB-01 · Alta de negocio (tenant).** En el MVP el operador de plataforma crea el negocio con: nombre comercial, slug único (minúsculas, números y guiones, no reservado), zona horaria, moneda MXN, teléfono, correo del dueño y, cuando el dueño los proporciona, razón social, RFC y domicilio físico. El sistema envía al dueño una invitación para establecer su contraseña, crea la membresía `dueño` y le presenta el aviso de privacidad y los términos de la plataforma para su aceptación. El dueño completa después marca, identidad legal, avisos, términos, servicios, profesionales y horarios; la plataforma parte de plantillas legales que el dueño revisa y publica. Meta: un negocio nuevo queda operando en menos de 4 horas de trabajo del dueño con acompañamiento.

---

## 7. Historias de usuario y criterios de aceptación

### 7.1 Sitio público (PUB)

#### HU-PUB-01 · Página pública del negocio con identidad y contacto
**Prioridad:** Must · **Como** visitante, **quiero** ver la página pública del negocio con su identidad, contacto, ubicación y horarios, **para** conocerlo y decidir reservar.

- [ ] `GET /b/{slug}` de un negocio activo responde 200, se renderiza en el servidor e incluye nombre, logo, colores de marca, descripción, teléfono, dirección con enlace a mapa (Google Maps), horario de atención y redes sociales configuradas.
- [ ] Un slug inexistente o un negocio inactivo responde 404 con página amigable en español.
- [ ] La página tiene un llamado a la acción visible “Reservar cita” que lleva al flujo de reserva; es usable y legible en pantallas de 360 px de ancho.
- [ ] El documento declara `lang="es-MX"`; horas en la zona horaria del negocio; precios en MXN (`$1,250.00`).
- [ ] El pie de página y la sección de contacto muestran la **identidad legal** del negocio: nombre comercial, razón social, RFC, domicilio físico en México, teléfono y correo de contacto (NMX-COE 5.2.1.1; LFPC art. 76 BIS); enlazan a los términos y condiciones, al aviso de privacidad integral y a la política de cancelación/reembolso vigente.
- [ ] El pie de página muestra el enlace al aviso de privacidad integral del negocio y el texto del simplificado; el aviso integral se renderiza en una URL pública permanente (`/b/{slug}/aviso-de-privacidad`) y los términos en `/b/{slug}/terminos` (RN-LEG-01/05).
- [ ] Se muestra el canal de reclamaciones del negocio (teléfono y correo) con días y horarios de atención y plazo de respuesta, sin costo para el consumidor (LFPC art. 76 BIS-III; NMX-COE 10.1–10.3).
- [ ] Un negocio no puede publicarse (`is_published = true`) si falta alguno de los datos legales obligatorios, el aviso de privacidad vigente (integral y simplificado) o los términos y condiciones vigentes; el panel indica qué falta.
- [ ] Los campos opcionales vacíos (logo, redes, descripción) no rompen el diseño ni muestran textos de ejemplo.

#### HU-PUB-02 · Catálogo público de servicios
**Prioridad:** Must · **Como** visitante, **quiero** ver los servicios activos con su descripción, duración y precio, **para** elegir el que necesito.

- [ ] La página lista únicamente servicios activos del negocio con nombre, descripción (si existe), duración legible (“45 min”) y precio en MXN.
- [ ] El precio se muestra como precio total al público en MXN con la leyenda “IVA incluido” y sin cargos adicionales ocultos; la información es veraz, comprobable, clara y en español (LFPC art. 7 BIS; NMX-COE 5.1.1–5.1.2, 9.1).
- [ ] Cada servicio indica restricciones o requisitos relevantes (duración, si lo presta un profesional específico) y enlaza a los términos y condiciones; el precio mostrado es el que se cobra en el checkout (LFPC art. 7).
- [ ] Los servicios inactivos no aparecen ni son reservables aunque se conozca su ID.
- [ ] El catálogo se renderiza en el servidor (visible sin JavaScript) y el botón de cada servicio inicia la reserva con ese servicio preseleccionado.

#### HU-PUB-03 · SEO local y datos estructurados
**Prioridad:** Must · **Como** dueño, **quiero** que mi página aparezca bien en buscadores locales, **para** recibir más reservas desde Google.

- [ ] Cada negocio genera `title`, `description`, Open Graph e imagen social con su nombre y ciudad.
- [ ] La página incluye JSON-LD `LocalBusiness` (o subtipo `HairSalon`/`HealthAndBeautyBusiness` según categoría) con nombre, dirección, teléfono, horario y URL.
- [ ] Existen `sitemap.xml` (con las páginas públicas de todos los negocios activos) y `robots.txt` correctos; la página de reserva y el panel no se indexan.
- [ ] La URL canónica de cada negocio es estable y no depende de parámetros de sesión.
- [ ] En Lighthouse móvil (build de producción) la página obtiene SEO ≥ 95 y el contenido principal es visible sin ejecutar JavaScript.

---

### 7.2 Agenda y reservas en línea (AGE)

#### HU-AGE-01 · Elegir servicio, profesional, fecha y hora disponibles
**Prioridad:** Must · **Como** cliente final, **quiero** ver solo horarios realmente disponibles, **para** reservar sin llamar por teléfono.

- [ ] El flujo muestra primero los servicios activos; al elegir uno, el profesional (solo los activos que ofrecen ese servicio) más la opción “Sin preferencia”.
- [ ] Al elegir fecha, se muestran los horarios disponibles en la zona horaria del negocio, calculados según RN-AGE-01.
- [ ] No se muestran horarios en el pasado, fuera del horario del profesional, en cierres del negocio, en bloqueos del profesional, dentro del tiempo de anticipación mínimo ni más allá del horizonte de reserva.
- [ ] Un horario ocupado por una cita activa (`pendiente_pago`, `pendiente` o `confirmada`) no aparece. Un horario ocupado por una cita cancelada, completada o no-show sí está disponible. Un hold de pago vencido deja de bloquear el horario en cuanto el proceso de expiración lo libera.
- [ ] Con “Sin preferencia” se muestran los horarios disponibles de cualquier profesional que ofrezca el servicio y la reserva se asigna a uno disponible.
- [ ] La API de disponibilidad valida que el servicio y el profesional pertenezcan al negocio y que el profesional ofrezca el servicio; responde 400/404 en caso contrario.
- [ ] La disponibilidad de una fecha se calcula consultando solo citas del rango de esa fecha (no todo el historial) y responde en < 500 ms con 10,000 citas en la base.

#### HU-AGE-02 · Confirmar reserva con datos del cliente
**Prioridad:** Must · **Como** cliente final, **quiero** dejar mis datos y confirmar la cita en pocos pasos, **para** asegurar mi lugar.

- [ ] El flujo completo tiene máximo 4 pasos: servicio → profesional → fecha y hora → datos y confirmación.
- [ ] Los campos nombre, teléfono y correo son obligatorios; el servidor valida formato de correo y teléfono (10 dígitos MX, aceptando lada y separadores comunes). Hay dos casillas obligatorias, **no premarcadas y distintas**: (a) aceptación del aviso de privacidad, con el aviso simplificado visible (identidad y domicilio del responsable, datos tratados, finalidades y opciones/medios para limitar el uso o divulgación) y enlace al integral; (b) aceptación de los términos y condiciones del servicio. El servidor rechaza el envío si falta cualquiera.
- [ ] Antes de confirmar se muestra un **resumen revisable** del servicio, profesional, fecha, hora, duración, monto total en MXN con “IVA incluido”, política de cancelación y reembolso y tiempo restringido del hold; el cliente puede volver a modificar su selección (NMX-COE 5.3.4, 6.1–6.2, 7.1).
- [ ] Al confirmar, el servidor revalida disponibilidad y datos del servicio (RN-AGE-03); si el horario ya no está disponible responde 409 con mensaje “Ese horario ya no está disponible” y muestra de nuevo los horarios actualizados sin perder lo capturado.
- [ ] Se registran por separado la versión, fecha/hora UTC e IP de la aceptación del aviso y de los términos; la cita manual registra que el usuario declaró haber informado al cliente del aviso y los términos.
- [ ] Si el negocio no tiene pago en línea activo y no exige aprobación manual, la cita se crea en estado `confirmada`; si exige aprobación manual, en `pendiente`. Si tiene pago en línea activo, antes de redirigir al checkout el cliente ve el monto total (IVA incluido), la política de cancelación/reembolso y el tiempo del hold, y acepta en casilla separada las condiciones de pago y otorga su **consentimiento expreso** al tratamiento de sus datos financieros o patrimoniales por el proveedor; sin ambas aceptaciones no se crea la preferencia ni se redirige. Se registra versión, fecha/hora e IP de esas aceptaciones. Después la cita se crea en `pendiente_pago` con hold y el cliente es redirigido al checkout del proveedor (HU-PAY-02); la confirmación en pantalla y el correo de confirmación solo ocurren cuando el pago se aprueba.
- [ ] Si el teléfono ya existe como cliente del negocio, se reutiliza el registro (RN-AGE-06) y no se duplica.
- [ ] La cita se guarda en UTC; la confirmación en pantalla muestra fecha y hora en la zona del negocio.
- [ ] Al confirmarse la cita (de inmediato sin pago en línea, o tras aprobarse el pago), la respuesta de éxito muestra la fecha, hora, servicio, profesional y negocio, y el enlace para gestionar la cita (el mismo del correo).
- [ ] Si el envío del correo de confirmación falla, la cita permanece confirmada y el fallo queda registrado para reintento.
- [ ] La prueba e2e del flujo público pasa en CI contra una base real y verifica que el horario desaparece de la disponibilidad y que existe la fila de la cita.

#### HU-AGE-03 · Evitar dobles reservas a nivel base de datos
**Prioridad:** Must · **Como** dueño, **quiero** que sea imposible agendar dos citas al mismo profesional a la misma hora, **para** no perder clientes ni tener conflictos en el salón.

- [ ] La base de datos rechaza con el código `23P01` cualquier inserción o actualización que cree dos citas activas (`pendiente_pago`, `pendiente` o `confirmada`) traslapadas para el mismo profesional, aunque la aplicación no haya hecho la comprobación previa.
- [ ] Con dos solicitudes concurrentes para el mismo profesional y horario, exactamente una se confirma y la otra recibe 409 “Ese horario ya no está disponible” (o el mensaje equivalente de la acción de reserva); nunca se crean dos citas ni una cita “fantasma”.
- [ ] Las citas `cancelada`, `completada` y `no_show` no bloquean el horario; una cita cancelada puede volver a reservarse. Un hold `pendiente_pago` vigente sí bloquea el horario y compite igual que una cita confirmada.
- [ ] Reprogramar una cita a un horario que se traslapa con otra activa del mismo profesional se rechaza y deja intacta la cita original.
- [ ] Existe una prueba de integración en CI que corre contra Postgres con las migraciones aplicadas y falla si la restricción se elimina.

#### HU-AGE-04 · Confirmación por correo electrónico
**Prioridad:** Must · **Como** cliente final, **quiero** recibir la confirmación de mi cita por correo, **para** tener comprobante y poder gestionarla.

- [ ] Al confirmarse una cita (en línea sin pago, manual, o en línea cuando el pago es aprobado) se envía un correo al cliente en español que funciona como **comprobante de la transacción** (LFPC art. 12; NMX-COE 7.4) con: folio de la cita, nombre comercial, razón social, RFC y domicilio del negocio, servicio, profesional, fecha y hora en la zona del negocio con la zona indicada, duración, dirección y enlace al mapa, monto total pagado o por pagar en MXN con “IVA incluido”, método de pago, referencia del proveedor si es pago en línea, política de cancelación y reembolso aplicable, enlace seguro para gestionar la cita, enlace al aviso de privacidad y canal de reclamaciones del negocio. Una cita en `pendiente_pago` no envía correo de confirmación hasta que el pago se aprueba.
- [ ] El correo sale desde un dominio propio de la plataforma con SPF, DKIM y DMARC configurados; el nombre visible es el del negocio y el responder-a apunta al correo del negocio.
- [ ] Los envíos son idempotentes por cita y tipo de aviso: un reintento no manda correos duplicados al cliente.
- [ ] Los fallos de envío se reintentan con retroceso exponencial (mínimo 3 intentos) y quedan en un registro consultable; un fallo nunca revierte la cita.
- [ ] En desarrollo y pruebas se usa un proveedor de correo de pruebas o un buzón capturado; nunca se envían correos reales a clientes desde esos ambientes.

#### HU-AGE-05 · Cancelar o reprogramar desde el enlace seguro
**Prioridad:** Must · **Como** cliente final, **quiero** cancelar o mover mi cita sin llamar, **para** hacerlo cuando me surja un imprevisto.

- [ ] El enlace del correo contiene un token aleatorio de alcance limitado a esa cita; con él se puede ver la cita, cancelarla o reprogramarla, y nada más del negocio.
- [ ] Se permite cancelar o reprogramar hasta el límite configurado (por defecto 24 h antes del inicio). Después de ese límite la acción se rechaza con un mensaje que indica llamar al negocio.
- [ ] Reprogramar muestra la disponibilidad real del servicio/profesional y aplica las mismas reglas y la misma garantía de no traslape que una reserva nueva; la cita conserva su identidad y su token.
- [ ] Cancelar exige elegir o escribir un motivo, pasa la cita a `cancelada`, libera el horario, envía correo de confirmación de cancelación y registra la acción en auditoría.
- [ ] Si la cita estaba pagada en línea, cancelar dentro de la ventana ejecuta el reembolso total automático (RN-PAY-05); reprogramar conserva el pago y no genera un nuevo cobro. La pantalla informa que el reembolso se procesará por el mismo medio de pago.
- [ ] El token no se puede adivinar, expira (por defecto 30 días después de la cita), no aparece en logs y no da acceso a otras citas ni al panel.
- [ ] El enlace de una cita ya cancelada o expirada muestra un mensaje claro y no permite operaciones.

#### HU-AGE-06 · Recordatorio por correo antes de la cita *(Should)*
**Prioridad:** Should · **Como** negocio, **quiero** que el cliente reciba un recordatorio antes de su cita, **para** reducir las inasistencias.

- [ ] Se envía un recordatorio 24 h antes (configurable) a las citas `confirmada` con correo del cliente.
- [ ] Si la cita se cancela o reprograma antes del envío, el recordatorio anterior no se envía y, si se reprograma, se agenda uno nuevo para la nueva fecha.
- [ ] El recordatorio no se envía si la cita ya ocurrió o si faltan menos de 2 h para su inicio cuando se creó.
- [ ] El envío es idempotente y los fallos se reintentan y registran como en HU-AGE-04.

#### HU-AGE-07 · Protección contra abuso de la reserva pública
**Prioridad:** Must · **Como** operador de la plataforma, **quiero** limitar las reservas automatizadas o maliciosas, **para** proteger la agenda de los negocios y mi reputación de correo.

- [ ] La creación de citas y el envío de correos asociados están limitados por tasa: máximo 5 citas activas por teléfono y 20 por IP por hora (valores configurables); al exceder se responde 429 con mensaje claro.
- [ ] Los intentos de reserva con datos inválidos o en horarios inexistentes se limitan por IP y no generan registros basura.
- [ ] La API pública de disponibilidad no permite enumerar clientes, citas ni datos personales: solo devuelve horarios.
- [ ] El límite se implementa en infraestructura compartida (no en memoria del proceso) para que funcione con múltiples instancias.

---

### 7.3 Panel del negocio (ADM)

#### HU-ADM-01 · Configurar el negocio
**Prioridad:** Must · **Como** dueño, **quiero** configurar los datos y la identidad de mi negocio, **para** que mi página pública y mis documentos reflejen mi marca.

- [ ] Puedo editar: nombre comercial, slug, descripción, logo (JPG/PNG/WebP ≤ 2 MB), color primario, teléfono, correo de contacto, dirección, enlace de mapa, redes sociales, zona horaria, horario de atención visible, política de cancelación (ventana en horas), tiempo de anticipación mínimo, horizonte de reserva, si las reservas en línea requieren aprobación manual y la duración del hold de pago (10–30 min).
- [ ] Puedo capturar y editar la **identidad legal**: razón social, RFC (12 o 13 caracteres con formato de RFC mexicano) y domicilio físico en México; son obligatorios para publicar el negocio y para activar el pago en línea, y se muestran en la página pública, los términos y los comprobantes (RN-LEG-05; NMX-COE 5.2.1.1).
- [ ] Puedo revisar, editar y publicar versiones del **aviso de privacidad integral** (del que se deriva el simplificado) y de los **términos y condiciones** a partir de las plantillas de la plataforma; cada publicación crea una versión inmutable y conserva las anteriores. El sistema impide publicar el negocio o activar el pago en línea sin identidad legal completa, aviso vigente y términos vigentes, e indica qué falta (RN-LEG-01/05).
- [ ] El aviso y los términos muestran fecha de última actualización, responsable, domicilio y medio para comunicar cambios; el aviso integral y simplificado y los términos se publican en las URLs públicas del negocio.
- [ ] El slug se valida único, con formato `[a-z0-9-]`, sin palabras reservadas; cambiarlo no rompe citas existentes y muestra advertencia de que los enlaces anteriores dejan de funcionar.
- [ ] Los cambios se reflejan en el sitio público al guardar; no se permiten valores inválidos (por ejemplo, ventana de cancelación negativa).
- [ ] Solo el dueño ve y modifica esta sección; una petición de otro rol recibe 403.
- [ ] El logo se valida por tipo real de archivo y tamaño, se almacena con nombre no adivinable y se sirve por HTTPS.

#### HU-ADM-02 · Gestionar servicios, precios y costos
**Prioridad:** Must · **Como** dueño, **quiero** administrar mis servicios con su precio, duración y costo directo, **para** vender lo correcto y calcular mi ganancia real.

- [ ] Puedo crear, editar, activar y desactivar servicios con: nombre, descripción corta, duración en minutos (múltiplo de 5, entre 5 y 480), precio ≥ 0, costo directo de insumos ≥ 0 y color en agenda.
- [ ] Los costos y precios se capturan en pesos con dos decimales y se guardan en centavos; no se aceptan valores negativos ni con más de dos decimales.
- [ ] Cambiar precio, duración o costo no altera citas ya creadas ni transacciones pasadas; las citas futuras conservan la duración con la que se agendaron y muestran una advertencia si el servicio cambió.
- [ ] Un servicio con citas o transacciones no se puede eliminar, solo desactivar; uno sin historial puede eliminarse si no tiene citas futuras.
- [ ] Desactivar un servicio lo quita del sitio público y de nuevas reservas, sin afectar citas ya agendadas.
- [ ] Solo el dueño accede a esta sección.

#### HU-ADM-03 · Gestionar profesionales, horarios y comisiones
**Prioridad:** Must · **Como** dueño, **quiero** registrar a mis profesionales con sus horarios y comisiones, **para** que la agenda y la nómina reflejen cómo opera mi salón.

- [ ] Puedo crear, editar, desactivar y reactivar profesionales con: nombre visible, color, servicios que ofrece (al menos uno activo para aparecer en el sitio público), comisión general (%) y comisión específica (%) por servicio.
- [ ] Un profesional puede tener uno o varios bloques de horario por día de la semana; los bloques de un mismo día no pueden traslaparse y deben tener fin > inicio. Un día sin bloques es día libre.
- [ ] La comisión específica por servicio (si existe) prevalece sobre la general; ambas se capturan con un decimal como máximo, entre 0 % y 100 %.
- [ ] Desactivar un profesional con citas activas futuras se bloquea hasta cancelar o reasignar esas citas; sin citas activas, deja de ofrecerse en el sitio público de inmediato.
- [ ] Solo el dueño accede a esta sección; el profesional no puede modificar sus propios horarios ni comisiones.

#### HU-ADM-04 · Bloqueos, ausencias y cierres
**Prioridad:** Must · **Como** dueño o recepción, **quiero** bloquear horarios, registrar ausencias y cerrar días completos, **para** que nadie reserve cuando el salón o el profesional no están disponibles.

- [ ] Dueño y recepción pueden crear un cierre del negocio (fecha o rango de fechas, motivo) y una ausencia o bloqueo por profesional (fecha o rango, con hora de inicio y fin, motivo).
- [ ] Al guardar un bloqueo que se traslapa con citas activas existentes, el sistema muestra cuántas citas se afectan con nombre, hora y cliente, y pide confirmación explícita; no cancela citas automáticamente.
- [ ] Los bloqueos y cierres se reflejan de inmediato en la disponibilidad pública y en la agenda; el sitio público muestra los cierres del negocio.
- [ ] Un bloqueo o cierre pasado o futuro se puede eliminar si no fue creado por un error que afecte citas ya grabadas; la eliminación queda en auditoría.
- [ ] El profesional ve sus bloqueos y ausencias en su propia agenda pero no los modifica.

#### HU-ADM-05 · Agenda diaria y semanal
**Prioridad:** Must · **Como** dueño o recepción, **quiero** ver la agenda del día y de la semana por profesional, **para** operar el salón sin conflictos.

- [ ] La agenda muestra las citas en la zona horaria del negocio, en vista de día (por profesional, en columnas) y de semana; se puede navegar a cualquier fecha y filtrar por uno o varios profesionales y por estado.
- [ ] Cada cita muestra hora de inicio y fin, cliente, servicio, profesional y estado con un color consistente.
- [ ] Cada cita muestra además su estado de pago cuando el pago en línea está activo (sin pago, pendiente de pago con tiempo restante del hold, pagada, reembolsada, contracargo).
- [ ] Las citas se actualizan en el panel sin recargar la página cuando otro usuario crea, mueve o cambia el estado de una cita del mismo negocio (actualización en tiempo real o sondeo corto; nunca eventos de otro negocio).
- [ ] Desde la tarjeta de la cita se pueden ejecutar las acciones permitidas al rol: confirmar (si está pendiente), reprogramar, cobrar y completar, marcar no-show, cancelar con motivo.
- [ ] La agenda no muestra datos de otros negocios bajo ninguna circunstancia; un filtro por profesional de otro negocio devuelve vacío o error, nunca datos.
- [ ] En pantallas de 360 px la vista de día sigue siendo usable (lista por profesional o desplazamiento horizontal controlado).

#### HU-ADM-06 · Agendar cita manual
**Prioridad:** Must · **Como** recepción, **quiero** agendar una cita a un cliente que llama o llega al salón, **para** no depender de que el cliente use internet.

- [ ] Desde la agenda puedo abrir “Nueva cita” y elegir servicio, profesional (o “sin preferencia”), fecha, horario disponible, nombre y teléfono del cliente (correo opcional), y confirmar la cita.
- [ ] Aplican las mismas reglas de disponibilidad, no traslape y cliente único (RN-AGE-01/03/04/06); el origen queda como `manual` y el estado inicial como `confirmada` (o `pendiente` si el negocio exige aprobación y el usuario decide dejarla pendiente).
- [ ] Puedo crear una cita en un horario que el cliente pidió aunque no aparezca como sugerencia, siempre que cumpla las reglas de disponibilidad; si no las cumple, el sistema lo explica y no la crea.
- [ ] Si el cliente existe por teléfono, se autocompleta y reutiliza su registro; si no, se crea.
- [ ] Si el cliente dio correo, recibe la confirmación con su enlace de gestión; si no, la cita queda confirmada sin correo y se indica en pantalla.
- [ ] El usuario que crea la cita queda registrado en auditoría.

#### HU-ADM-07 · Gestionar el ciclo de vida de una cita
**Prioridad:** Must · **Como** dueño o recepción, **quiero** confirmar, reprogramar, cancelar o marcar inasistencia, **para** que la agenda refleje lo que realmente pasó.

- [ ] Las transiciones permitidas son solo las de RN-AGE-02; cualquier otra (por ejemplo `completada → cancelada`, `cancelada → confirmada` solicitada por un usuario) se rechaza con mensaje claro. La única excepción es la reconfirmación automática por pago tardío aprobado (`cancelada (pago_no_completado) → confirmada`), que solo ejecuta el sistema (RN-AGE-02, RN-PAY-04).
- [ ] Cancelar exige motivo (lista predefinida + “otro” con texto libre), libera el horario, envía correo de cancelación al cliente si tiene correo y registra la acción.
- [ ] Cancelar una cita pagada en línea (por dueño o recepción) o marcarla no-show aplica la política de reembolso de RN-PAY-05: cancelar reembolsa el 100 % automáticamente; no-show no reembolsa y conserva el ingreso. Una cita en `pendiente_pago` también puede cancelarse desde el panel, sin reembolso porque no hay pago aprobado.
- [ ] Reprogramar exige un nuevo horario reservable, conserva cliente, servicio y token de gestión, y envía correo con la nueva fecha y hora; si el horario no está disponible, la cita original queda intacta.
- [ ] Marcar no-show solo aplica a citas `confirmada` cuya hora de inicio ya pasó (más la tolerancia configurada); libera el horario y registra la acción.
- [ ] Una cita cancelada o no-show no se puede cobrar ni completar; una cita completada no se puede reprogramar ni cancelar.
- [ ] Todas las transiciones quedan en el historial de actividad con usuario, fecha/hora, estado anterior y nuevo, y motivo cuando aplica.

#### HU-ADM-08 · Usuarios, roles e invitaciones
**Prioridad:** Must · **Como** dueño, **quiero** dar acceso a mi recepcionista y a mis profesionales con el rol correcto, **para** que cada quien haga solo lo suyo.

- [ ] El dueño puede invitar usuarios por correo con rol `recepción` o `profesional` (y opcionalmente otro `dueño`); la invitación expira en 72 h y es de un solo uso; el invitado establece su contraseña al aceptarla.
- [ ] Puedo revocar una invitación pendiente y desactivar a un usuario activo; un usuario desactivado pierde acceso de inmediato y no puede iniciar sesión.
- [ ] No puedo quitarme a mí mismo el rol de dueño si soy el último dueño activo del negocio.
- [ ] Un profesional solo puede vincularse a un registro de profesional del mismo negocio; si no está vinculado, solo ve una agenda vacía, nunca la de otro profesional.
- [ ] Los permisos efectivos después de cada cambio coinciden con la matriz 3.2, verificado por pruebas de autorización para cada rol.

#### HU-ADM-09 · Directorio e historial de clientes *(Should)*
**Prioridad:** Should · **Como** dueño o recepción, **quiero** consultar a mis clientes y su historial, **para** atenderlos mejor y conocer su valor.

- [ ] Listado con búsqueda por nombre o teléfono (parcial) y paginación; muestra nombre, teléfono, correo, número de citas completadas, última visita y total gastado (sin propinas).
- [ ] La ficha del cliente muestra sus citas pasadas y futuras con servicio, profesional, estado y monto cobrado, y sus transacciones activas y canceladas.
- [ ] Un cliente anonimizado (RN-LEG-02) aparece como “Cliente eliminado” sin datos personales y conserva sus montos.
- [ ] Solo dueño y recepción acceden; recepción no ve las opciones de exportar, anonimizar ni registrar solicitudes ARCO (solo el dueño).
- [ ] La ficha permite al dueño abrir una solicitud ARCO o de revocación del cliente (HU-LEG-04) y muestra el estado y los plazos de las solicitudes abiertas.
- [ ] No se muestran clientes de otros negocios ni siquiera si coinciden nombre o teléfono.

---

### 7.4 Transacciones y gastos (TRX)

#### HU-TRX-01 · Cobrar y completar una cita
**Prioridad:** Must · **Como** recepción o dueño, **quiero** registrar el cobro al terminar una cita, **para** llevar el control real de mis ventas.

- [ ] Desde una cita `confirmada` cuya hora de inicio ya pasó (o en la fecha de la cita, según regla configurable) se abre “Cobrar y completar” con precio de lista del servicio, descuento (por defecto 0), monto cobrado calculado, costo de insumos, comisión calculada, propina (por defecto 0) y método de pago obligatorio.
- [ ] El descuento debe ser ≥ 0 y ≤ precio de lista; propina ≥ 0; el monto cobrado no puede ser negativo; método de pago en `efectivo`, `tarjeta`, `transferencia`, `otro`.
- [ ] Al confirmar se crea, en una sola transacción de base de datos, la transacción con sus snapshots y la cita pasa a `completada`; si algo falla no se guarda ni la una ni la otra.
- [ ] Una cita `completada` no se puede volver a cobrar; una cita pagada en línea no usa este flujo (se completa con HU-PAY-06) y tampoco puede generar una segunda transacción de servicio. El intento devuelve error claro.
- [ ] La comisión se calcula según RN-ADM-02 y se muestra antes de confirmar; el usuario puede ver el desglose pero no editar el porcentaje en esta pantalla.
- [ ] La operación queda en auditoría (usuario, monto, cita).

#### HU-TRX-02 · Registrar venta directa sin cita *(Should)*
**Prioridad:** Should · **Como** dueño o recepción, **quiero** registrar ventas de productos o servicios sin cita, **para** no perder ingresos que no pasan por la agenda.

- [ ] Formulario con concepto, precio de lista, descuento, costo directo opcional, propina opcional, profesional opcional y método de pago.
- [ ] Se aplican las mismas validaciones de montos que HU-TRX-01 y la transacción queda activa con origen `venta_directa`.
- [ ] La venta directa aparece en el libro de movimientos y suma a ingresos; no aparece en “ganancia por servicio” salvo que tenga costo directo, en cuyo caso se muestra como concepto propio.
- [ ] No se puede asociar una venta directa a una cita desde la interfaz.

#### HU-TRX-03 · Registrar gastos del negocio
**Prioridad:** Must · **Como** dueño, **quiero** registrar mis gastos por categoría, **para** conocer mi utilidad real y no solo mis ingresos.

- [ ] Puedo crear un gasto con categoría (`renta`, `insumos`, `nómina`, `servicios`, `publicidad`, `otro`), fecha (no futura), monto > 0 y descripción opcional.
- [ ] El gasto queda activo, cuenta en los gastos del periodo según su fecha en la zona del negocio y aparece en el libro de movimientos.
- [ ] Recepción y profesional no ven esta sección ni pueden invocar la acción (403).
- [ ] Los gastos nunca se borran ni se editan; se cancelan con motivo (RN-TRX-05).

#### HU-TRX-04 · Cancelar transacciones y gastos con motivo
**Prioridad:** Must · **Como** dueño, **quiero** corregir un cobro o gasto equivocado sin borrar evidencia, **para** mantener trazabilidad para mi contador.

- [ ] Solo el dueño puede cancelar manualmente una transacción o un gasto; la acción exige motivo de texto obligatorio (mínimo 5 caracteres). La transacción de un cobro en línea (`pago_en_linea`) no se cancela desde este flujo: se revierte cancelando la cita (reembolso) o cuando el proveedor notifica un contracargo; el sistema la cancela automáticamente con motivo `reembolso` o `contracargo` y actor `sistema` (RN-PAY-05).
- [ ] Cancelar manualmente una transacción de servicio devuelve la cita a `confirmada` (sin borrarla) y permite volver a cobrarla; cancelar un gasto lo marca como cancelado. La cancelación automática por reembolso deja la cita en `cancelada`; la cancelación automática por contracargo deja la cita en `cancelada` si estaba `confirmada` y la conserva `completada` si ya se había completado.
- [ ] El registro cancelado permanece visible en el libro de movimientos con estado `cancelada`, motivo, usuario y fecha/hora de cancelación, y deja de contar en toda la analítica.
- [ ] No existe ningún camino en la aplicación (interfaz, acción o API) que ejecute borrado físico o edición de montos de una transacción o gasto; una prueba lo verifica.
- [ ] La cancelación queda en auditoría.

#### HU-TRX-05 · Libro de movimientos
**Prioridad:** Must · **Como** dueño, **quiero** ver y filtrar todas las transacciones y gastos, **para** revisar el día, cuadrar caja y encontrar errores.

- [ ] Listado cronológico (más reciente primero) con paginación que muestra tipo (cobro de cita, venta directa, gasto), fecha en zona del negocio, concepto/servicio, cliente (si aplica), profesional (si aplica), método de pago, monto cobrado, propina, estado y usuario que registró.
- [ ] Filtros por rango de fechas (en zona del negocio), tipo, estado, método de pago y profesional; totales del filtro: ingresos (sin propinas) y gastos.
- [ ] Las transacciones y gastos cancelados se muestran atenuados o etiquetados como `cancelada` y se pueden incluir o excluir con un filtro.
- [ ] Los pagos en línea aparecen con método `pago_en_linea`, referencia del proveedor y comisión de procesamiento; los totales del filtro muestran también la suma de comisiones de procesamiento.
- [ ] Solo dueño y recepción acceden al libro; recepción no ve el botón ni puede ejecutar la cancelación.

---

### 7.5 Analítica (ANA)

#### HU-ANA-01 · Resumen del mes
**Prioridad:** Must · **Como** dueño, **quiero** ver al entrar al panel los números del mes, **para** saber cómo va mi negocio sin armar cuentas a mano.

- [ ] El dashboard (solo dueño) muestra para el mes en curso, en la zona horaria del negocio: ingresos, ticket promedio, número de transacciones con monto > 0, citas completadas, gastos del periodo, comisiones de procesamiento y utilidad estimada (RN-ANA-02).
- [ ] Se puede cambiar el periodo a un mes calendario específico; los cálculos corresponden exactamente a ese mes según RN-ANA-01.
- [ ] Una cita pagada en línea cuenta como ingreso en el mes de aprobación del pago (fecha de cobro), aunque la cita se realice en otro mes; si se reembolsa o hay contracargo, el ingreso y su comisión de procesamiento dejan de contar en el periodo de la fecha de cobro original.
- [ ] Las transacciones y gastos cancelados no alteran ningún indicador; una transacción con monto 0 no cuenta en el ticket promedio.
- [ ] Los importes se muestran en MXN con formato `$12,345.67`; los cálculos cuadran al centavo con una prueba de integración con datos conocidos (incluyendo descuentos, propinas, cancelaciones, ventas directas y citas pagadas en línea con su comisión de procesamiento y reembolsos).
- [ ] El dashboard responde en < 2 s con dos años de datos simulados para un negocio (ver requisitos no funcionales).

#### HU-ANA-02 · Ganancia y margen por servicio
**Prioridad:** Must · **Como** dueño, **quiero** ver cuánto gano realmente con cada servicio, **para** decidir precios y promociones con datos y no con intuición.

- [ ] Para el periodo seleccionado se lista cada servicio vendido (vía citas completadas y activas, incluidas las pagadas en línea) con: veces vendido, monto cobrado total, costo directo total (insumos + comisiones del profesional), ganancia y margen %.
- [ ] Las citas pagadas en línea se incluyen con el monto pagado y los snapshots tomados al aprobarse el pago; si el pago se reembolsa o hay contracargo, la transacción se excluye. La comisión de Mercado Pago no reduce el margen por servicio (se resta en la utilidad estimada).
- [ ] Los cálculos usan los snapshots de cada transacción (RN-ANA-03): cambiar el precio o costo de un servicio hoy no modifica los periodos pasados.
- [ ] Los servicios con monto cobrado 0 muestran margen `—` (no se divide entre cero).
- [ ] Se puede ordenar por ganancia y por margen; los servicios sin ventas en el periodo no aparecen.
- [ ] Cualquier negocio B no puede ver estas cifras desde el negocio A (cubierto por la prueba de aislamiento, pero incluido en la prueba de la historia).

#### HU-ANA-03 · Citas e ingresos por profesional
**Prioridad:** Must · **Como** dueño, **quiero** ver cuántas citas atiende y cuánto genera cada profesional, **para** evaluar desempeño y comisiones.

- [ ] Para el periodo seleccionado se lista cada profesional activo o con actividad en el periodo con: citas completadas, citas canceladas, no-shows, ingresos de sus servicios (sin propinas), comisiones generadas y ticket promedio.
- [ ] Las citas se asignan al periodo por su hora de inicio y los ingresos por su fecha de cobro (RN-ANA-01); si una cita se cobra en otro mes, cada indicador lo refleja según su regla.
- [ ] Las citas canceladas y no-shows no generan ingresos por sí mismos; excepción: una cita pagada en línea marcada como no-show conserva su ingreso porque no se reembolsa (RN-PAY-05). Las citas pagadas en línea cuentan su ingreso en el mes de aprobación del pago (fecha de cobro), aunque la cita sea en otro mes. Los profesionales sin actividad en el periodo aparecen con ceros o no aparecen, de forma consistente.
- [ ] El profesional no puede ver esta vista ni los ingresos de otros; solo dueño accede.

#### HU-ANA-04 · Servicios más vendidos y más rentables *(Should)*
**Prioridad:** Should · **Como** dueño, **quiero** identificar qué servicios se venden más y cuáles dejan más dinero, **para** enfocar mi oferta.

- [ ] El dashboard muestra dos rankings independientes del periodo (top 5): por veces vendido y por ganancia total, cada uno con su valor principal y el margen.
- [ ] Un servicio puede aparecer distinto en ambos rankings; no se fuerza a que coincidan.
- [ ] Los rankings respetan las mismas reglas de snapshots, cancelaciones y monto 0 de HU-ANA-02.

#### HU-ANA-05 · Comparativo mensual y tasas de cancelación e inasistencia *(Should)*
**Prioridad:** Should · **Como** dueño, **quiero** comparar el mes contra el anterior y ver cuántas citas se pierden, **para** detectar tendencias y problemas de operación.

- [ ] El resumen muestra la variación porcentual de ingresos, ticket promedio y citas completadas contra el mes calendario anterior completo (o `—` si el mes anterior fue 0).
- [ ] Se muestran tasa de cancelación = citas canceladas ÷ (citas completadas + canceladas + no-show) y tasa de no-show = no-show ÷ mismo denominador, calculadas con citas cuya hora de inicio cae en el periodo; si el denominador es 0 se muestra `—`.
- [ ] Las cifras coinciden con el conteo de citas por estado del periodo y están cubiertas por pruebas de integración.

#### HU-ANA-06 · Exportación a CSV *(Should)*
**Prioridad:** Should · **Como** dueño, **quiero** exportar mis movimientos del periodo, **para** entregárselos a mi contador.

- [ ] Se puede exportar a CSV (UTF-8 con BOM, separado por comas, importes en pesos con dos decimales) el libro de movimientos filtrado por rango de fechas, incluyendo transacciones activas y canceladas con su estado y motivo, método de pago (incluido `pago_en_linea`), referencia del proveedor de pagos y comisión de procesamiento cuando aplique.
- [ ] La exportación respeta el negocio y la zona horaria de la sesión, y nunca incluye datos de otro negocio.
- [ ] El archivo se descarga con un nombre descriptivo (`movimientos_{slug}_{desde}_{hasta}.csv`) y la acción queda en auditoría.
- [ ] Solo dueño puede exportar; recepción no ve la opción ni puede invocar la acción.

#### HU-ANA-07 · KPIs avanzados *(Could — v1.1/v2)*
**Prioridad:** Could · Ocupación de agenda, clientes nuevos vs. recurrentes, tasa de retención, valor de vida del cliente, ingresos por hora del día (horas pico y muertas) y exportación a PDF. Se especifican en el backlog de v2; el modelo de datos del MVP debe permitir calcularlos sin reescribir (fechas de cobro, cliente único, citas con inicio/fin y estados).

---

### 7.6 Seguridad, acceso y cumplimiento (SEC / LEG)

#### HU-SEC-01 · Aislamiento de datos entre negocios
**Prioridad:** Must · **Como** operador de la plataforma, **quiero** que los datos de cada negocio estén aislados en la base de datos, **para** que un error de código no filtre información entre clientes.

- [ ] Todas las tablas con datos de negocio tienen `tenant_id NOT NULL` y RLS activa con políticas de aislamiento; las tablas hijas (líneas de transacción, servicios por profesional, etc.) quedan cubiertas por política propia o por su relación con la tabla padre.
- [ ] La aplicación fija el negocio de la sesión en la base de datos por transacción (`SET LOCAL`); el rol de conexión de la aplicación no tiene `BYPASSRLS` ni es superusuario.
- [ ] Existe una prueba automatizada de aislamiento que, con dos negocios A y B sembrados, verifica que una sesión de A no puede leer ni modificar clientes, citas, servicios, profesionales, transacciones, gastos, pagos, cuentas de pagos ni configuración de B por ninguno de estos vectores: cambiar IDs en URL, parámetros de API, *server actions*, filtros de agenda o exportaciones.
- [ ] Las acciones públicas (reserva y enlace de gestión) solo acceden al negocio resuelto por slug o token y no pueden leer datos de otro negocio.
- [ ] Las credenciales de la cuenta de pagos del negocio se guardan cifradas, nunca se incluyen en respuestas al navegador, logs ni exportaciones, y una prueba verifica que no aparecen en claro en la base de datos ni en la salida de la aplicación.
- [ ] Si RLS se desactiva o una política se elimina, la prueba de aislamiento falla en CI.

#### HU-SEC-02 · Autenticación, sesiones y recuperación de contraseña
**Prioridad:** Must · **Como** usuario del panel, **quiero** iniciar sesión de forma segura y recuperar mi contraseña, **para** proteger la información de mi negocio.

- [ ] Login con correo y contraseña; contraseñas almacenadas con argon2 o bcrypt; error genérico “Correo o contraseña incorrectos” tanto si el correo no existe como si la contraseña es incorrecta.
- [ ] Contraseña mínima de 10 caracteres; no se permiten contraseñas iguales al correo ni las más comunes de una lista local.
- [ ] Límite de intentos: tras 5 fallos por correo o 20 por IP en 15 minutos, los intentos se bloquean temporalmente (429 con tiempo de espera) aunque la contraseña sea correcta después.
- [ ] “Olvidé mi contraseña” envía un enlace con token aleatorio de un solo uso que expira en 30 minutos; la respuesta es la misma exista o no el correo. Al usarlo, la contraseña cambia y se cierran las demás sesiones.
- [ ] Cookies de sesión `HttpOnly`, `Secure` y `SameSite=Lax`; cerrar sesión invalida la sesión en el servidor.
- [ ] Todas las rutas del panel exigen sesión; sin sesión redirigen a login (o 401 en API), nunca renderizan datos.
- [ ] Todo el flujo está cubierto por pruebas (login válido/inválido, bloqueo por intentos, recuperación con token de un solo uso).

#### HU-SEC-03 · Autorización por rol en cada acción
**Prioridad:** Must · **Como** dueño, **quiero** que cada usuario solo pueda hacer lo que le corresponde, **para** evitar cambios accidentales o malintencionados.

- [ ] Existe una prueba de autorización por cada acción sensible del panel que verifica, para cada rol, permitido vs. 403, según la matriz 3.2 (incluyendo recepción intentando cancelar transacción o cambiar configuración, y profesional intentando ver la agenda completa o cobrar).
- [ ] Las comprobaciones se hacen en el servidor; ocultar un botón no cuenta como control.
- [ ] Un usuario desactivado o sin membresía en el negocio recibe 401/403 en todas las acciones aunque conserve una cookie válida de antes.
- [ ] Las acciones públicas no aceptan parámetros de negocio distintos al slug o token resueltos en el servidor.

#### HU-SEC-04 · Segundo factor de autenticación para dueños *(Should)*
**Prioridad:** Should · **Como** dueño, **quiero** activar 2FA con una app autenticadora, **para** proteger mi cuenta aunque alguien conozca mi contraseña.

- [ ] El dueño puede activar TOTP (app autenticadora) desde su perfil, con códigos de recuperación de un solo uso; puede desactivarlo ingresando su contraseña y un código vigente.
- [ ] Con 2FA activo, el login pide el código después de la contraseña; códigos incorrectos cuentan para el límite de intentos.
- [ ] No es obligatorio para el MVP; si no se implementa, no debe aparecer como opción a medias.

#### HU-SEC-05 · Registro de auditoría *(Should)*
**Prioridad:** Should · **Como** dueño, **quiero** revisar quién hizo qué en mi negocio, **para** resolver dudas y disputas internas.

- [ ] Las acciones sensibles de RN-SEC-05 generan un registro con negocio, usuario, acción, entidad, valores relevantes (antes/después o motivo), fecha/hora UTC; el registro es inmutable desde la aplicación y solo lo consulta el dueño.
- [ ] La vista de auditoría permite filtrar por rango de fechas, usuario y tipo de acción, con paginación.
- [ ] La auditoría de un negocio no es accesible desde otro (RLS); no guarda contraseñas, tokens ni datos de tarjeta.

#### HU-LEG-01 · Aviso de privacidad integral y simplificado por negocio
**Prioridad:** Must · **Como** responsable del negocio, **quiero** publicar un aviso de privacidad completo y obtener un consentimiento separado y evidenciado, **para** cumplir la LFPDPPP 2025 y operar sin exponerme a sanciones.

- [ ] El sitio público tiene una página de **aviso de privacidad integral** por negocio (`/b/{slug}/aviso-de-privacidad`) con los seis elementos del artículo 15 de la LFPDPPP 2025: I. identidad y domicilio del responsable (razón social, RFC, domicilio físico y contacto); II. datos personales tratados, identificando los sensibles (el MVP no captura ninguno); III. finalidades del tratamiento, distinguiendo las que requieren consentimiento; IV. opciones y medios para limitar el uso o divulgación; V. mecanismos y medios para ejercer los derechos ARCO; VI. procedimiento y medio para comunicar cambios del aviso; además fecha de última actualización y versión.
- [ ] El paso de datos de la reserva muestra el **aviso simplificado** con las fracciones I–IV del artículo 15 y la indicación del sitio donde se consulta el integral (art. 16), visible antes de la casilla de aceptación.
- [ ] El formulario tiene una casilla de aceptación del aviso **no premarcada y separada** de la de términos y condiciones; sin marcarla, el servidor rechaza la creación de la cita. Se guarda evidencia: versión del aviso, fecha/hora UTC, IP y origen; la cita manual registra que el usuario declaró haber informado al cliente.
- [ ] El aviso está versionado; publicar una nueva versión conserva la anterior (inmutable) y solo aplica a citas nuevas; el procedimiento y medio para comunicar cambios se describe en el propio aviso.
- [ ] Cuando el negocio tiene el pago en línea activo, el aviso integral y el simplificado informan que el cobro con tarjeta lo procesa Mercado Pago en la cuenta del negocio mediante checkout hospedado, qué datos se comparten con él y que ni el negocio ni la plataforma almacenan datos de tarjeta; el consentimiento expreso para datos financieros se recaba por separado antes del checkout (HU-PAY-02).
- [ ] El negocio puede partir de la plantilla de la plataforma, editarla y publicarla; un negocio no puede publicarse sin aviso vigente (integral y simplificado).
- [ ] El MVP no captura campos de salud, alergias ni notas libres sobre el cliente; el modelo de datos no los incluye en este release. Una nueva finalidad exige actualizar el aviso y, si aplica, nuevo consentimiento.
- [ ] Los textos legales se revisan con un abogado antes del lanzamiento (V-01 de `docs/04`; tarea de negocio, no de software: el software soporta publicación, versionado y evidencia).

#### HU-LEG-02 · Rectificación, acceso y anonimización de un cliente (ARCO)
**Prioridad:** Must · **Como** dueño, **quiero** atender la rectificación, el acceso y la cancelación de mis clientes desde el panel, **para** cumplir sus derechos sin depender de soporte.

- [ ] El dueño puede editar nombre, teléfono y correo de un cliente (rectificación) desde su ficha; los cambios quedan en auditoría y no rompen la unicidad por teléfono (si el nuevo teléfono ya existe, el sistema lo indica y no duplica).
- [ ] El dueño puede exportar los datos personales y el historial de un cliente en JSON o CSV desde la ficha del cliente (acceso), en ≤ 1 minuto para un cliente con hasta 500 citas; la descarga queda en auditoría y no incluye datos de otros clientes ni secretos.
- [ ] El dueño puede anonimizar a un cliente con doble confirmación (cancelación): se reemplazan nombre, teléfono y correo por valores no identificables, se desvincula de cualquier usuario, la ficha pasa a “Cliente eliminado” y se cancelan los correos pendientes; las citas y transacciones conservan montos, fechas y estados.
- [ ] La anonimización es irreversible en las tablas operativas y no borra los registros financieros sin datos personales que deben conservarse en bloqueo por el plazo legal (RN-LEG-04; MD-07); el sistema lo explica al dueño antes de confirmar.
- [ ] Un cliente anonimizado no puede ser reutilizado para reservar con los datos anteriores ni aparecer en búsquedas; si vuelve a reservar con un nuevo teléfono, se crea un cliente nuevo.
- [ ] Las solicitudes de oposición o revocación del consentimiento no se resuelven editando la ficha: se registran y atienden con el flujo de HU-LEG-04.
- [ ] Solo el dueño puede rectificar, exportar o anonimizar; recepción recibe 403.

#### HU-LEG-03 · Aviso de privacidad de la plataforma, subprocesadores y cookies
**Prioridad:** Must · **Como** usuario del panel o visitante, **quiero** conocer cómo la plataforma trata mis datos y cuáles son sus subprocesadores y cookies, **para** ejercer mis derechos y confiar en el servicio.

- [ ] La plataforma publica, en URLs permanentes enlazadas desde el inicio de sesión, el panel y el sitio, y versionadas en `platform_documents`: su **aviso de privacidad integral** como responsable de los datos de dueños, recepcionistas, profesionales y prospectos (elementos I–VI del art. 15), sus **términos de la plataforma**, su **política de cookies** y la **lista de encargados/subprocesadores** con finalidad, datos tratados y país de ubicación (RN-LEG-03; RNF-PRIV-06).
- [ ] En el primer acceso (aceptación de invitación o primer inicio de sesión), el usuario ve y acepta por separado el aviso de privacidad de la plataforma y los términos de la plataforma, con casillas no premarcadas; se registran versión, fecha/hora e IP en su usuario. Sin aceptarlas no puede usar el panel.
- [ ] La política de cookies declara que solo se usan cookies esenciales de primera parte (sesión, seguridad/CSRF y preferencias mínimas) y que no hay analítica, publicidad, perfilamiento, píxeles ni rastreadores de terceros en el MVP; no hay píxeles de seguimiento en correos.
- [ ] Cualquier alta o cambio de subprocesador o de país de alojamiento se publica con antelación en la lista y en el aviso, y se comunica a los negocios mediante el procedimiento de cambios del aviso; cada encargado tiene contrato firmado (V-10).
- [ ] La plataforma no usa datos de clientes finales para fines propios ni para entrenar modelos.
- [ ] Existe una prueba automatizada del inventario de cookies y de la ausencia de cookies no esenciales y de orígenes de terceros en la carga inicial; los textos se revisan con abogado antes del lanzamiento (V-01, V-10).

#### HU-LEG-04 · Registrar y dar trámite a solicitudes ARCO y de revocación
**Prioridad:** Must · **Como** dueño, **quiero** registrar y atender solicitudes ARCO y de revocación con plazos y evidencia, **para** cumplir los artículos 7 y 24–34 de la LFPDPPP sin perder fechas.

- [ ] El dueño puede registrar una solicitud desde la ficha del cliente o desde el módulo de cumplimiento con: tipo (`acceso`, `rectificacion`, `cancelacion`, `oposicion`, `revocacion`), canal (`panel`, `correo`, `telefono`, `presencial`, `soporte_plataforma`), fecha de recepción, descripción y cliente relacionado (si aplica). La plataforma, como encargada, registra o canaliza al negocio el mismo día toda solicitud recibida por su canal de soporte sobre datos de clientes de un negocio; para sus propios usuarios actúa como responsable.
- [ ] Antes de atender, se registra la verificación de identidad del titular o representante legal (correo registrado, enlace de gestión, identificación presencial u otro medio documentado); si no se puede verificar, el sistema permite rechazar motivadamente y deja constancia.
- [ ] El sistema calcula y muestra: fecha límite de determinación = recepción + **20 días hábiles**, prórroga única por un periodo igual con aviso al titular registrado en la solicitud, y fecha límite para hacer efectiva la determinación = resolución + **15 días hábiles** (arts. 29–31 LFPDPPP; días hábiles según el calendario configurado que excluye sábados, domingos y festivos oficiales).
- [ ] El panel muestra el listado de solicitudes con su estado (`recibida`, `en_verificacion`, `en_proceso`, `prorrogada`, `resuelta`, `rechazada`), plazos y semáforo; alerta al dueño a los 5 y 2 días hábiles del vencimiento y marca las vencidas; la atención es gratuita.
- [ ] Al resolver, el dueño registra tipo de resolución, resumen y evidencia, y el sistema ejecuta o enlaza la acción correspondiente: exportar (acceso), editar ficha (rectificación), anonimizar o bloquear con explicación (cancelación), o dejar de tratar la finalidad objetada (oposición/revocación). La revocación no tiene efectos retroactivos y puede rechazarse motivadamente cuando el tratamiento sea necesario para el contrato o una obligación legal (p. ej., registros financieros).
- [ ] La respuesta al titular se registra con fecha, medio y evidencia (correo o entrega presencial); cuando la cancelación no puede eliminar un registro por obligación legal, la respuesta lo explica.
- [ ] Existen pruebas de integración con reloj y calendario de días hábiles simulados: viernes, festivo, prórroga única, vencimiento de 20 y 15 días y alertas.

#### HU-LEG-05 · Vulneraciones de seguridad y notificación a titulares
**Prioridad:** Must · **Como** operador de la plataforma, **quiero** registrar incidentes de seguridad y notificar a los negocios y usuarios afectados, **para** que el responsable informe de inmediato a los titulares según el artículo 19 de la LFPDPPP.

- [ ] Existe un runbook interno y un registro de incidentes (`security_incidents`) con código, severidad, fechas de ocurrencia y detección, descripción, medidas de contención, estado y cierre, y la relación de negocios afectados (`security_incident_tenants`) con datos afectados y fecha de notificación.
- [ ] Ante una vulneración confirmada que afecte datos personales, la plataforma, como encargada, notifica **sin dilación indebida** a cada negocio afectado (y solo a los afectados) por correo al dueño y alerta en el panel, con los hechos, datos afectados, medidas adoptadas, recomendaciones y contacto; el negocio puede consultar la plantilla para informar a sus clientes.
- [ ] Cuando la plataforma es responsable (usuarios del panel), notifica directamente a los usuarios afectados con el mismo contenido; registra destinatario, fecha y evidencia de cada notificación.
- [ ] El negocio marca como atendida la notificación a sus clientes y el sistema conserva fecha, canal y evidencia; los incidentes cerrados guardan el análisis posterior y las acciones correctivas.
- [ ] Una prueba crea un incidente con dos negocios afectados y verifica que solo se notifica a los afectados y que quedan fechas, destinatarios y evidencia; se realiza un simulacro de mesa antes del lanzamiento (RNF-PRIV-08; V-07 de `docs/04`).

---

### 7.7 Pagos en línea (PAY)

> Contexto: pago completo con tarjeta, checkout hospedado de Mercado Pago en la cuenta del negocio, opción que el dueño activa o desactiva. Reglas en RN-PAY-01 a RN-PAY-07.

#### HU-PAY-01 · Conectar la cuenta de Mercado Pago y activar el pago en línea
**Prioridad:** Must · **Como** dueño, **quiero** conectar mi cuenta de Mercado Pago y decidir si pido pago en línea, **para** cobrar las reservas por adelantado sin compartir datos de tarjeta.

- [ ] El dueño ve en el panel el estado de la conexión (“Cuenta de Mercado Pago conectada: {nombre o correo parcial}”) y puede conectarla mediante el flujo OAuth del proveedor o desconectarla.
- [ ] La conexión OAuth usa el parámetro `state` firmado y de un solo uso (protección CSRF) y solo pide los permisos necesarios para crear cobros, consultar pagos y reembolsar.
- [ ] El access token y el refresh token del negocio se guardan cifrados en reposo, nunca se muestran en la interfaz ni se envían al navegador, y se invalidan al desconectar la cuenta.
- [ ] El interruptor “Pago en línea” solo se puede activar si la cuenta está conectada, la identidad legal del negocio está completa (razón social, RFC y domicilio físico), el aviso de privacidad vigente menciona el pago en línea con Mercado Pago y los términos y condiciones vigentes incluyen la política de cancelación/reembolso; si falta algo, el panel lo indica y no permite activarlo (RN-LEG-05). Al desactivarlo, las reservas nuevas siguen el flujo sin pago y las citas ya pagadas no se afectan.
- [ ] La pantalla explica que la comisión de Mercado Pago la absorbe el negocio y no se suma al precio del cliente (D-19).
- [ ] Se configura la duración del hold de pago entre 10 y 30 minutos (por defecto 15).
- [ ] La desconexión se bloquea mientras existan citas en `pendiente_pago` o reembolsos pendientes, con un mensaje que indica cuántos hay.
- [ ] Solo el dueño ve y opera esta sección; cualquier otro rol recibe 403.
- [ ] La prueba de integración usa las credenciales sandbox del proveedor; nunca se usan credenciales de producción en desarrollo ni en CI.

#### HU-PAY-02 · Pagar una reserva en línea con tarjeta
**Prioridad:** Must · **Como** cliente final, **quiero** pagar mi cita con tarjeta al reservar, **para** asegurar mi lugar sin dar datos de tarjeta al negocio.

- [ ] Antes de crear la preferencia y redirigir, la pantalla muestra el resumen: servicio, profesional, fecha, hora, duración, nombre comercial y razón social del negocio con su domicilio, monto total en MXN con “IVA incluido” (100 % del precio vigente, sin cargos adicionales ocultos), tiempo restringido del hold y política de cancelación y reembolso; el cliente puede revisar, modificar o cancelar antes de pagar (LFPC art. 7 BIS; NMX-COE 5.3.4, 6.2, 7.1, 9.1).
- [ ] El cliente acepta en casilla separada y no premarcada las condiciones de pago y otorga su **consentimiento expreso** para el tratamiento de sus datos financieros o patrimoniales por el proveedor; se registran versión, fecha/hora e IP. Sin ambas aceptaciones no se crea la preferencia ni se redirige (art. 7 LFPDPPP; RN-AGE-07).
- [ ] Con el pago en línea activo, al confirmar el paso 4 del flujo de reserva se crea la cita en `pendiente_pago` con hold (15 min por defecto) y se redirige al cliente al checkout hospedado de Mercado Pago de la cuenta del negocio, por el 100 % del precio vigente del servicio, con la cita como referencia externa y la URL de notificación (webhook) configurada.
- [ ] La plataforma nunca muestra, transmite ni almacena datos de tarjeta: el formulario de tarjeta vive únicamente en el dominio del proveedor, que aplica su mecanismo de prevención de fraude.
- [ ] La plataforma recibe y comunica al cliente el resultado del proveedor (aprobado, rechazado o pendiente) sin alterar el estado de la cita hasta el webhook; nunca muestra el pago como aprobado por el retorno del navegador (NMX-COE 9.1.2).
- [ ] Mientras el hold está vigente, la pantalla de pago muestra el tiempo restante, permite reintentar el pago si fue rechazado o abandonado, y muestra “Estamos confirmando tu pago” al volver desde el checkout; nunca muestra la cita como confirmada por el solo retorno del navegador.
- [ ] El correo de confirmación con el enlace de gestión se envía solo cuando el webhook reporta el pago aprobado; en ese momento la pantalla muestra la cita confirmada con fecha, hora, servicio, profesional e importe pagado.
- [ ] Si el hold vence sin pago aprobado, la cita se cancela automáticamente (motivo `pago_no_completado`), el horario se libera y la pantalla explica que el tiempo expiró y permite iniciar una reserva nueva.
- [ ] Si el negocio tiene el pago en línea desactivado, este paso no existe y el flujo termina como en HU-AGE-02.

#### HU-PAY-03 · Confirmar el pago por webhook (idempotente y firmado)
**Prioridad:** Must · **Como** operador de la plataforma, **quiero** que solo los avisos auténticos del proveedor confirmen pagos, **para** no confirmar citas sin dinero ni cobrar dos veces.

- [ ] Existe un endpoint público de webhook que valida la firma del proveedor (según su especificación vigente) y rechaza con 401/403 los avisos sin firma válida o con firma incorrecta; los parámetros de la URL nunca son fuente de verdad del pago.
- [ ] El endpoint responde 200 rápido y procesa el evento en una transacción corta; un fallo interno devuelve error para que el proveedor reintente.
- [ ] Cada pago del proveedor se guarda con su identificador único; un evento duplicado o fuera de orden no crea dos pagos, no crea dos transacciones y no confirma dos veces la misma cita (idempotencia probada con el mismo evento repetido y con eventos en orden invertido).
- [ ] Con pago aprobado, en una sola transacción de base de datos: se guarda el pago con monto, comisión y referencia, la cita pasa de `pendiente_pago` a `confirmada` y se crea su transacción activa con método `pago_en_linea` y fecha de cobro = fecha de aprobación (RN-PAY-06).
- [ ] Con pago rechazado, el pago se registra como `rechazado` y la cita sigue en `pendiente_pago` hasta que el cliente reintente o venza el hold.
- [ ] Una aprobación tardía de una cita ya cancelada por vencimiento del hold se resuelve así: si el horario sigue libre, la cita se reconfirma y el cliente recibe su confirmación; si el horario ya fue ocupado, se inicia automáticamente el reembolso total del pago (RN-PAY-05).
- [ ] Existen pruebas automatizadas de todos estos casos usando eventos y credenciales sandbox del proveedor.

#### HU-PAY-04 · Liberar automáticamente los horarios de pagos abandonados
**Prioridad:** Must · **Como** dueño, **quiero** que un horario no quede bloqueado por alguien que nunca pagó, **para** no perder reservas.

- [ ] Un proceso programado (al menos cada minuto) cancela las citas en `pendiente_pago` cuyo hold venció sin pago aprobado, con motivo `pago_no_completado`, y libera el horario.
- [ ] El proceso es idempotente y seguro ante ejecuciones simultáneas: cada cita se cancela y se registra en auditoría una sola vez.
- [ ] Al cancelarse por vencimiento no se envía correo de cancelación (nunca hubo confirmación) y no se crea transacción.
- [ ] La disponibilidad pública y la agenda del panel reflejan la liberación en el siguiente cálculo; un cliente puede reservar ese horario de inmediato.
- [ ] Si el pago se aprueba después de la liberación, aplica la regla de aprobación tardía de HU-PAY-03.

#### HU-PAY-05 · Reembolsos automáticos por cancelación y contracargos
**Prioridad:** Must · **Como** dueño, **quiero** que los reembolsos de citas pagadas en línea ocurran solos cuando corresponde, **para** no deber dinero ni quedar mal con el cliente.

- [ ] Cancelar una cita pagada en línea desde el enlace del cliente dentro de la ventana permitida, o desde el panel por dueño/recepción, ejecuta el reembolso total por la API del proveedor; la cita queda `cancelada`, el pago pasa a `reembolsado` y la transacción se cancela con motivo `reembolso` y actor `sistema`.
- [ ] Marcar `no_show` una cita pagada no genera reembolso y deja la transacción activa. La política del MVP se muestra al cliente antes de ir al checkout, en la confirmación y en los términos del servicio: reembolso total si cancela dentro de la ventana o si cancela el negocio; sin reembolso fuera de la ventana ni en caso de no-show.
- [ ] Si la llamada de reembolso falla, el pago queda en `reembolso_pendiente`, se reintenta automáticamente con retroceso y el dueño ve una alerta con la referencia del pago; el reintento exitoso completa la transacción.
- [ ] Un evento de contracargo del proveedor marca el pago como `contracargo`, cancela la transacción con motivo `contracargo` y actor `sistema` y revierte el ingreso en la analítica; si la cita estaba `confirmada` pasa a `cancelada` y si ya estaba `completada` permanece `completada`. El dueño ve el aviso en la cita y en el libro de movimientos.
- [ ] El cliente que cancela dentro de la ventana ve confirmación de que el reembolso se procesará por el mismo medio de pago y recibe correo de cancelación con el monto reembolsado, la referencia del reembolso cuando existe y el enlace a la política de cancelación.
- [ ] Existen pruebas automatizadas de: cancelación en ventana (reembolso total), cancelación por el negocio (reembolso total), no-show (sin reembolso), fallo y reintento de reembolso, y contracargo.

#### HU-PAY-06 · Completar una cita pagada en línea sin cobrar dos veces
**Prioridad:** Must · **Como** recepción o dueño, **quiero** cerrar una cita que ya se pagó en línea sin volver a cobrarla, **para** que la agenda y las ventas cuadren.

- [ ] Una cita `confirmada` con pago en línea aprobado muestra la etiqueta “Pagada en línea” y el botón “Completar cita”; no muestra “Cobrar y completar”.
- [ ] Completar exige que la cita siga `confirmada` y que la transacción creada al aprobarse el pago siga activa; si la transacción fue cancelada (por ejemplo, porque un contracargo pasó la cita a `cancelada`) la cita no puede completarse como pagada y se indica el motivo.
- [ ] Al completar se marca la cita como `completada` sin pedir método de pago ni monto; opcionalmente se puede capturar una propina pagada en el salón (efectivo o terminal) que se suma solo al campo propina de la transacción, sin alterar el monto cobrado, la comisión del profesional ni el margen.
- [ ] El intento de crear otra transacción de servicio para una cita con pago en línea aprobado se rechaza en el servidor.
- [ ] La transacción aparece en el libro de movimientos con método `pago_en_linea`, la referencia del proveedor y la comisión de procesamiento; el dashboard la incluye en los ingresos del periodo de aprobación y en la ganancia del servicio.
- [ ] Todo el flujo se prueba de punta a punta en sandbox: reservar → pagar con tarjeta de prueba → webhook aprobado → completar → verificar ingreso y margen.

#### HU-PAY-07 · Ver pagos y conciliar en el panel
**Prioridad:** Must · **Como** dueño, **quiero** ver el estado y el detalle de los pagos en línea, **para** cuadrar lo que recibí en Mercado Pago contra lo que registró la plataforma.

- [ ] El libro de movimientos muestra para cada pago en línea: fecha de aprobación, monto cobrado, comisión de procesamiento, monto neto, estado del pago y referencia del proveedor; los totales del filtro suman comisiones de procesamiento.
- [ ] El detalle de una cita pagada muestra su pago (estado, monto, comisión, fecha, referencia), sin ningún dato de tarjeta más allá de marca y últimos cuatro dígitos si el proveedor los devuelve.
- [ ] Dueño y recepción ven el estado de pago de las citas que pueden ver; el profesional solo ve el estado de pago de sus propias citas, sin importes.
- [ ] Ningún endpoint, vista o exportación del panel devuelve tokens de la cuenta de pagos ni datos de tarjeta.
- [ ] La exportación CSV (HU-ANA-06), si está implementada, incluye las columnas de pago en línea y comisión de procesamiento.

---

### 7.8 Alta de negocios (ONB)

#### HU-ONB-01 · Alta asistida de un negocio nuevo
**Prioridad:** Must · **Como** operador de plataforma, **quiero** dar de alta un negocio con su dueño en minutos, **para** que empiece a operar el mismo día.

- [ ] Existe una herramienta interna (comando o pantalla de administración de plataforma protegida) que crea el negocio con nombre comercial, slug único validado, zona horaria (por defecto `America/Mexico_City`), moneda MXN, teléfono, correo del dueño y, opcionalmente, razón social, RFC, domicilio físico y dirección; el operador no captura ni acepta textos legales en nombre del dueño.
- [ ] El alta crea el negocio y una invitación al dueño (token de un solo uso, 72 h); el dueño establece su contraseña, inicia sesión, **acepta por separado el aviso de privacidad de la plataforma y los términos de la plataforma** (se registran versión, fecha/hora e IP) y entra a un panel con estado vacío guiado (marca → identidad legal → aviso de privacidad y términos del negocio → servicios → profesionales y horarios → publica).
- [ ] La plataforma parte de plantillas legales para el aviso de privacidad integral/simplificado y los términos y condiciones del negocio, prellenadas con su identidad legal; el dueño las revisa, edita y publica (versiones inmutables). No puede publicar ni activar el pago en línea sin identidad legal completa, aviso vigente y términos vigentes.
- [ ] La invitación enviada por correo usa el mismo proveedor transaccional de HU-AGE-04 y su fallo no deja el negocio en estado inconsistente: la invitación se puede reenviar.
- [ ] El slug no puede repetirse ni usar palabras reservadas (`admin`, `api`, `panel`, `login`, `b`, `www`, etc.); si está ocupado, la herramienta lo indica antes de crear.
- [ ] El operador de plataforma no puede ver transacciones, clientes ni analítica de los negocios creados con su herramienta (mínimo privilegio); cualquier acceso de soporte queda documentado y auditado.
- [ ] Un negocio recién creado no aparece en el sitio público ni es reservable hasta que tenga al menos un servicio activo, un profesional activo con horario, identidad legal completa, aviso vigente, términos vigentes y la sección publicada por el dueño.

---

## 8. Requisitos no funcionales que condicionan lo funcional

El detalle y las métricas verificables viven en `docs/02-requisitos-no-funcionales.md`; estos son los que ya condicionan el diseño funcional de este documento:

- **Aislamiento:** RLS activo + prueba automatizada de aislamiento (HU-SEC-01).
- **Concurrencia:** restricción de exclusión en Postgres para citas (HU-AGE-03).
- **Rendimiento:** página pública con LCP < 2.5 s en 4G móvil (build de producción); disponibilidad por fecha < 500 ms con 10,000 citas; dashboard < 2 s con dos años de datos; reserva completa < 1 s en servidor (p95).
- **Zona horaria y moneda:** UTC en almacenamiento, zona del negocio en cálculo y presentación; MXN en centavos.
- **Seguridad:** HTTPS obligatorio, validación de entrada en servidor, protección XSS/CSRF (acciones con verificación de origen), límite de intentos, sin secretos en el repositorio.
- **Accesibilidad:** flujo de reserva y panel con navegación por teclado, foco visible, etiquetas asociadas y contraste WCAG 2.1 AA.
- **Observabilidad:** errores del servidor y de envío de correos registrados con identificador de correlación; alertas de caída; sin datos personales en logs.
- **Respaldos:** respaldo diario automático de la base de datos y prueba de restauración documentada antes del lanzamiento.

---

## 9. Resumen de prioridades

| Módulo | Must | Should | Could |
|---|---:|---:|---:|
| Sitio público (PUB) | 3 | 0 | 0 |
| Agenda y reservas (AGE) | 6 | 1 | 0 |
| Panel del negocio (ADM) | 8 | 1 | 0 |
| Transacciones y gastos (TRX) | 4 | 1 | 0 |
| Analítica (ANA) | 3 | 3 | 1 |
| Seguridad y cumplimiento (SEC/LEG) | 8 | 2 | 0 |
| Alta de negocios (ONB) | 1 | 0 | 0 |
| Pagos en línea (PAY) | 7 | 0 | 0 |
| **Total** | **40** | **8** | **1** |

**Regla de corte del MVP:** se lanza cuando las 40 historias Must cumplen sus criterios de aceptación y los criterios de la sección 10. Las Should se completan si el tiempo lo permite y, si no, pasan a v1.1 sin reabrir el alcance. Cualquier historia nueva que surja durante el desarrollo entra al backlog de v1.1/v2 salvo que sustituya a una Must por decisión explícita del dueño del producto (sección 13).

**Orden de implementación recomendado:** el módulo PAY (pagos en línea) se construye como **último bloque del MVP**, después de que agenda, transacciones y analítica básica estén estables: depende de la máquina de estados de la cita, de la restricción de no traslape, de la creación de transacciones y de los snapshots. El modelo de datos debe prever desde el primer sprint las tablas de pagos y cuentas de pagos, y la restricción de exclusión debe incluir `pendiente_pago` desde su primera versión. Si el tiempo del MVP no alcanza, PAY se mueve completo a v1.1 sin cambiar el modelo (ver D-16).

---

## 10. Criterios de aceptación del MVP (release)

El MVP se considera listo para piloto cuando:

1. Las 40 historias Must pasan sus criterios en *staging* y las pruebas automatizadas de reservas (incluida concurrencia y holds), márgenes, permisos, aislamiento entre negocios, pagos en línea (webhook firmado e idempotente, expiración de holds, reembolsos, contracargo, sin datos de tarjeta en base de datos ni logs) y cumplimiento legal (identidad legal publicada, aceptaciones separadas y consentimiento financiero, exportación/anonimización, plazos ARCO con reloj simulado, retención y bloqueo, notificación de vulneraciones, solo cookies esenciales) están verdes en CI.
2. Un negocio piloto opera **dos semanas consecutivas** con citas reales, cobros (incluidos pagos en línea si activa la opción) y gastos registrados, y el dueño consulta su dashboard sin ayuda del equipo.
3. El tiempo de alta de un negocio nuevo (desde que el dueño entrega sus datos hasta que su página pública recibe la primera reserva) es menor a 4 horas de trabajo del dueño con acompañamiento.
4. La restauración de un respaldo se probó al menos una vez con éxito y quedó documentada.
5. Los avisos de privacidad (integral y simplificado) de los negocios y de la plataforma, los términos y condiciones del servicio y de la plataforma, la política de cookies, la lista de subprocesadores y los contratos modelo (encargo, confidencialidad y marketplace) fueron revisados por un abogado y están publicados (V-01 a V-10 de `docs/04`), incluyendo la mención de Mercado Pago como proveedor de pagos del negocio. Se designó formalmente a la persona o departamento de datos de la plataforma, se validaron con contador el plazo de retención y el comprobante de la transacción, se verificaron las condiciones vigentes del modelo marketplace de Mercado Pago México y la cuenta de la plataforma quedó dada de alta como integrador.
6. Los objetivos de rendimiento de la sección 8 se midieron en un ambiente equivalente a producción (Lighthouse móvil para la página pública; prueba de carga con dos años de datos para el dashboard).
7. No hay vulnerabilidades críticas o altas abiertas en la revisión OWASP Top 10 del MVP; el alcance PCI se documentó como SAQ A (checkout hospedado, sin datos de tarjeta en la plataforma).

---

## 11. Decisiones abiertas y supuestos a validar con pilotos

Estas decisiones están tomadas como **supuesto** en este documento para poder avanzar; se confirman o ajustan antes de congelar el alcance y, si cambian, se actualizan las reglas correspondientes:

| # | Decisión | Supuesto actual | Impacto si cambia |
|---|---|---|---|
| D-01 | ¿Los precios capturados incluyen IVA? | Sí: son precios finales al público; la analítica usa el monto cobrado sin desglose fiscal. | Cambiaría el modelo de impuestos y los cálculos de ingresos. |
| D-02 | ¿La comisión se calcula antes o después del descuento? | Después del descuento, sin propina. | Afecta costo directo, margen y expectativa del profesional. |
| D-03 | ¿La comisión es costo directo para el margen? | Sí: costo directo = insumos + comisión. | Cambiaría el KPI de margen por servicio. |
| D-04 | ¿La propina es ingreso del negocio? | No: se registra aparte y no entra en ingresos, comisiones ni márgenes. | Afecta ingresos y ticket promedio. |
| D-05 | ¿Las reservas en línea se confirman solas? | Sí por defecto; el dueño puede activar aprobación manual (`pendiente`). | Afecta correos y flujo de confirmación. |
| D-06 | ¿Ventana de cancelación del cliente? | 24 h por defecto, configurable por negocio. | Afecta enlaces de gestión y política publicada. |
| D-07 | ¿Qué pasa si se cancela la transacción de una cita completada? | La cita vuelve a `confirmada` y puede recobrarse. | Alternativa: dejarla completada con nota de “sin cobro”. |
| D-08 | ¿Se permite completar una cita antes de su fecha? | Sí, a partir de la fecha del negocio (o de la hora de inicio, configurable por negocio). | Afecta validación de “Cobrar y completar”. |
| D-09 | ¿Los gastos los captura solo el dueño? | Sí. | Podría abrirse a recepción con permiso. |
| D-10 | ¿El cliente puede reprogramar cuántas veces? | Sin límite dentro de la ventana. | Podría limitarse por negocio. |
| D-11 | ¿La venta directa entra al MVP? | Marcada Should; el modelo de datos la soporta desde el día uno. | Si no se implementa, el libro y la analítica solo muestran servicios. |
| D-12 | ¿Recordatorio 24 h por correo? | Should; el diseño de colas y plantillas lo soporta. | Si no se implementa, no hay recordatorios en el MVP (solo confirmación). |
| D-13 | ¿Quién puede ver el directorio de clientes? | Dueño y recepción (historial); exportar/anonimizar solo dueño. | Ajuste de matriz de permisos. |
| D-14 | ¿El operador de plataforma puede ver datos del negocio? | No en el MVP; solo crea negocios y reenvía invitaciones. | Si se requiere soporte con acceso, debe ser auditado y consentido contractualmente. |
| D-15 | ¿Métricas “Should” de analítica entran al MVP? | Se implementan solo si las Must terminan con margen. | Se posponen a v1.1 sin reabrir alcance. |
| D-16 | ¿Pago en línea en el MVP o en v1.1? | **Resuelto:** dentro del MVP como último bloque (después de agenda, transacciones y analítica básica). | — |
| D-17 | ¿Quién recibe el dinero del cliente final? | **Resuelto:** cada negocio conecta su propia cuenta de Mercado Pago (marketplace/OAuth); la plataforma nunca recibe ni dispersa fondos. | — |
| D-18 | ¿Pago completo o anticipo? | **Resuelto:** pago completo del servicio como opción que el negocio activa o desactiva; anticipos y depósitos en v1.1. | — |
| D-19 | ¿Quién absorbe la comisión de Mercado Pago? | **Resuelto:** la absorbe el negocio; se registra como comisión de procesamiento y se resta en la utilidad estimada. No se suma al precio del cliente ni reduce el margen por servicio. | — |
| D-20 | ¿Cuándo se reconoce el ingreso de una cita pagada en línea? | Al aprobarse el pago (fecha de cobro), aunque la cita sea en otro mes. Un reembolso o contracargo cancela la transacción y revierte el ingreso en el periodo de la fecha de cobro original. Un no-show pagado conserva el ingreso porque la política no lo reembolsa. | Validar el criterio contable con el contador; un criterio de devengo o de “ajuste en el mes del reembolso” cambiaría las consultas de analítica. |
| D-21 | ¿Qué métodos de pago en línea entran al MVP? | **Resuelto:** solo tarjeta con checkout hospedado; SPEI, OXXO y otros en v1.1/v2 (OXXO deja el pago pendiente y complica el hold). | — |
| D-22 | ¿Las políticas de cancelación y reembolso son configurables por negocio? | **En el MVP no:** la política de reembolso es fija (reembolso total si el cliente cancela dentro de la ventana configurada o si cancela el negocio; sin reembolso fuera de la ventana ni en no-show) y se muestra antes de pagar y en los términos. Solo la ventana de cancelación en horas es configurable por negocio. Políticas configurables (reembolsos parciales, reembolso en no-show, cargos por cancelación tardía) quedan para v1.1/v2. | Cuando se implementen, cada negocio define su política y la analítica y los correos deben tratarla por negocio. |
| D-23 | ¿Quién atiende las solicitudes ARCO de los clientes finales y quién es la persona o departamento de datos? | El negocio (responsable) las atiende desde el panel; la plataforma actúa como encargada, canaliza las recibidas por su canal de soporte y designa formalmente persona o departamento de datos para sus propios datos y como apoyo (art. 29 LFPDPPP). | Validar con abogado (V-02 de `docs/04`); si el negocio delega la atención total en la plataforma, cambian el contrato de encargo y el flujo. |
| D-24 | ¿Qué se conserva y por cuánto tiempo al dar de baja un negocio? | 12 meses de acceso para consulta/exportación; luego anonimización de los datos personales de clientes y retención restringida (sin acceso del negocio) de los registros financieros sin PII por el plazo legal que confirme el contador (5 años CFF y/o 10 años Código de Comercio); los datos de deudores por incumplimiento se eliminan a los 72 meses (art. 10 LFPDPPP). | Validar con contador y abogado (V-03); si el plazo aplicable es solo 5 años, la bóveda expira antes; si cambia el criterio contable, se ajusta MD-07 de `docs/03`. |
| D-25 | ¿Cuál es el comprobante de la transacción en el MVP? | El correo de confirmación con los datos de la operación y folio (LFPC art. 12; NMX-COE 7.4); el CFDI queda fuera del MVP y es obligación del negocio emitirlo por su cuenta. | Validar con contador (V-05); si se exige CFDI en el MVP, cambia el alcance de facturación. |
| D-26 | ¿Aplica la revocación de 5 días hábiles del art. 56 LFPC a las reservas en línea de servicios presenciales? | No: el servicio se presta en el establecimiento mercantil y no es venta a domicilio ni fuera del establecimiento; los términos no ofrecen ese derecho y sí la política de cancelación D-22. | Validar con abogado (V-04); si aplicara, se agrega un flujo de revocación con reembolso total dentro de 5 días hábiles y se actualiza el modelo (ventana adicional). |

---

## 12. Backlog de v2 (fuera de alcance del MVP)

- Importes: anticipos y depósitos configurables (v1.1), políticas de cancelación y reembolso configurables por negocio (reembolsos parciales, reembolso en no-show, cargos por cancelación tardía), pagos con OXXO, SPEI u otros métodos, pago de propinas en línea, cobro con terminal integrado, otras pasarelas además de Mercado Pago, cobro de la mensualidad del SaaS dentro de la plataforma.
- Notificaciones: WhatsApp Business API (confirmación y recordatorios), SMS, plantillas editables por el negocio.
- Analítica avanzada: ocupación de agenda, clientes nuevos vs. recurrentes, retención, LTV, horas pico y muertas, cohortes, exportación a PDF.
- Catálogo de productos e inventario; programa de lealtad; paquetes, membresías y cupones; lista de espera; reseñas.
- Facturación CFDI con PAC y datos fiscales del negocio.
- Multi-sucursal, subdominios/dominio propio, autoregistro de negocios, app móvil nativa, integración con Google Calendar, multi-idioma.
- Captura de datos sensibles (alergias, condiciones de piel) con consentimiento expreso y controles adicionales.
- 2FA obligatorio por política, SSO, iniciar sesión con Google/Apple.

---

## 13. Control de cambios y próximos pasos

**Control de cambios:** este documento es la línea base funcional del MVP. Todo cambio posterior se registra al final con fecha, historia/regla afectada, motivo y aprobación. Los cambios que agreguen alcance nuevo van al backlog de v1.1/v2 salvo que sustituyan una historia Must aprobada explícitamente.

**Próximos pasos (en orden):**

1. Validar este documento con los socios y 2–3 dueños piloto; cerrar las decisiones D-01 a D-15, D-20, D-23 a D-26 (criterio contable/legal con contador y abogado). D-16 a D-19, D-21 y D-22 están resueltas; las validaciones V-01 a V-10 se detallan en `docs/04-marco-legal.md` (sección 6).
2. `docs/02-requisitos-no-funcionales.md` v0.2 con las métricas, verificaciones legales y decisiones de arquitectura. **Hecho.**
3. `docs/03-modelo-datos.md` v0.2 (completo): modelo lógico/físico, RLS, restricción de exclusión con `pendiente_pago`, snapshots, pagos, cuentas de pagos y tablas de cumplimiento legal. **Hecho.**
4. `docs/04-marco-legal.md` v0.1: matriz de cumplimiento (LFPDPPP 2025, LFPC, NMX-COE-001-SCFI-2018, CFF/Código de Comercio) y validaciones pendientes con abogado y contador. **Hecho.**
5. Diagramas de secuencia de los flujos críticos: reserva pública con concurrencia, cobro y completar cita, alta de negocio e invitación, pago en línea (preferencia, webhook, reembolso) y solicitud ARCO.
6. Arquitectura de componentes y plan de sprints (`docs/06-arquitectura.md`). **Hecho.**
7. Esquema SQL (migraciones) alineado con `docs/03` y con RLS, restricciones de exclusión y triggers probados.

### Historial de versiones

| Versión | Fecha | Cambio | Autor |
|---|---|---|---|
| 0.1 | 2026-12-18 | Versión inicial: alcance, actores, reglas, 39 historias (30 Must, 8 Should, 1 Could) y decisiones abiertas | Equipo de producto e ingeniería |
| 0.2 | 2026-12-18 | Se incorpora el módulo de pagos en línea (PAY): Mercado Pago Checkout Pro en la cuenta de cada negocio, pago completo opcional por negocio, hold con expiración, webhook firmado e idempotente, reembolsos y contracargos, efecto en citas, transacciones y analítica; se agregan reglas RN-PAY-01 a RN-PAY-07, el estado `pendiente_pago` y las decisiones D-16 a D-21. Total: 46 historias (37 Must, 8 Should, 1 Could) | Equipo de producto e ingeniería |
| 0.3 | 2026-12-18 | Decisiones cerradas: pago en línea dentro del MVP (D-16), la comisión de Mercado Pago la absorbe el negocio (D-19) y solo tarjeta en el MVP (D-21). Se fija la política de reembolso del MVP (reembolso total dentro de la ventana de cancelación o si cancela el negocio; sin reembolso fuera de la ventana ni en no-show, visible antes de pagar y en los términos) y se posponen las políticas configurables por negocio a v1.1/v2 (D-22). D-20 queda pendiente solo de validación contable | Equipo de producto e ingeniería |
| 0.4 | 2026-12-18 | Alineación con la legislación mexicana (`docs/04-marco-legal.md`): aviso de privacidad integral/simplificado con los arts. 15–16 LFPDPPP, consentimiento separado del aviso y de los términos (NMX-COE 5.2.2) y expreso para datos financieros (art. 7), ARCO y revocación con plazos legales (arts. 29–31), retención y bloqueo fiscal (CFF/Código de Comercio), vulneraciones (art. 19), confidencialidad (art. 20), encargados (RN-LEG-01 a 06); identidad legal del negocio y deberes de comercio electrónico (LFPC arts. 7, 7 BIS, 12, 76 BIS; NMX-COE); comprobante de la transacción; alineación de contracargo y pago tardío con el modelo de datos. Nuevas HU-LEG-03, HU-LEG-04 y HU-LEG-05, RN-LEG-03 a 06 y decisiones D-23 a D-26. Total: 49 historias (40 Must, 8 Should, 1 Could) | Equipo de producto e ingeniería |
