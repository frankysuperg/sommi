# 04 · Marco legal y matriz de cumplimiento — MVP

| Campo | Valor |
|---|---|
| Producto | SaaS multi-inquilino de agenda y analítica para negocios locales (nombre por definir) |
| Documento | Marco legal aplicable (México), matriz de cumplimiento y brechas |
| Versión | 0.1 — borrador para revisión legal |
| Fecha | 2026-12-18 |
| Rama | `Documentation` |
| Depende de | `docs/01-requisitos-funcionales.md` v0.4 · `docs/02-requisitos-no-funcionales.md` v0.2 · `docs/03-modelo-datos.md` v0.2 |
| Estado | Borrador informativo. **No sustituye asesoría legal ni contable.** Las validaciones externas obligatorias están en la sección 6 |

---

## 1. Propósito, alcance y método

Este documento responde a la pregunta “¿los requisitos de dominio cumplen con las leyes mexicanas?”. Organiza las obligaciones legales que aplican al MVP, las mapea a los requisitos funcionales (`01`), no funcionales (`02`) y al modelo de datos (`03`), registra las brechas encontradas y lo que queda pendiente de validación con abogado y contador.

**Cómo se elaboró:** se descargaron y consultaron los textos oficiales vigentes al **18 de diciembre de 2026** (sección 8), se extrajeron los artículos aplicables y se contrastaron uno por uno contra los documentos 01, 02 y 03. No es un dictamen jurídico: es una lista de trabajo verificable para la revisión legal.

### 1.1 Actores y responsabilidades legales

| Actor | Papel frente a datos personales | Papel frente al consumidor | Observaciones |
|---|---|---|---|
| **Negocio (salón/barbería)** | **Responsable** de los datos personales de sus clientes finales (agenda, contacto, historial de citas y pagos). | **Proveedor** del servicio de belleza. | Define y publica su aviso de privacidad y sus términos y condiciones; contrata su propia cuenta de Mercado Pago; responde por el servicio prestado y por su contabilidad. |
| **Plataforma** | **Encargada** del tratamiento respecto de los datos de clientes del negocio (trata por cuenta e instrucciones del negocio). **Responsable** respecto de los datos de dueños, recepcionistas, profesionales (usuarios del panel) y prospectos. | Opera el sistema de información y el flujo de reserva/pago; actúa como **proveedor intermediario** en el sentido de la NMX-COE-001-SCFI-2018. | No recibe ni dispersa fondos de clientes finales, no presta el servicio de belleza y no almacena datos de tarjeta. Sus términos deben delimitar obligaciones y responsabilidades frente al negocio (numeral 4.4 de la NMX). |
| **Mercado Pago** | Trata los datos de pago como proveedor del negocio; la plataforma solo le envía lo mínimo para crear la preferencia y consultar el pago. | Procesador del pago en la cuenta del negocio. | El checkout es del proveedor; el negocio es el titular de la cuenta que recibe el dinero. |
| **Proveedores de infraestructura** (hosting, base de datos, correo, monitoreo) | Encargados/subprocesadores de la plataforma. | — | Requieren contrato de encargo y aparecer en el aviso de la plataforma (sección 5). |

**Consecuencia de diseño:** como la plataforma no capta, recibe ni dispersa fondos de los consumidores finales (cada negocio cobra en su propia cuenta de Mercado Pago), el diseño evita funciones de agregador/fintech; esto debe confirmarse con el contrato vigente de Mercado Pago y con asesoría legal (V-06).

---

## 2. Resumen ejecutivo

**Lo que ya estaba bien encaminado:** minimización de datos (sin datos de salud ni notas libres), negocio como responsable y plataforma como encargada, aviso de privacidad versionado por negocio, consentimiento registrado en la reserva, checkout hospedado sin datos de tarjeta, precios finales con IVA incluido, política de reembolso visible antes de pagar y pago directo a la cuenta del negocio.

**Brechas encontradas en la revisión (todas corregidas o registradas en la sección 4, que además incluye dos ajustes de consistencia y metadatos):**

1. **Aviso de privacidad genérico**: no exigía los seis elementos del artículo 15 de la LFPDPPP 2025 ni el aviso simplificado con las fracciones I–IV y enlace al integral del artículo 16; el modelo no tenía identidad legal ni domicilio del responsable.
2. **ARCO incompleto**: solo cubría exportar y anonimizar; faltaban rectificación formal, oposición, revocación del consentimiento, verificación de identidad, designación de persona/departamento de datos (art. 29) y los plazos de 20 días hábiles para la determinación y 15 días hábiles para hacerla efectiva (art. 31; “días” = hábiles según el art. 2), con prórroga única por un periodo igual.
3. **Sin aviso de privacidad propio de la plataforma** (dueños, recepcionistas, profesionales), sin lista de encargados/subprocesadores ni política de cookies.
4. **Consentimiento insuficiente**: el consentimiento de la reserva mezclaba aviso de privacidad y aceptación de la transacción; la LFPDPPP exige consentimiento **expreso** para datos financieros o patrimoniales (art. 7) y la NMX-COE-001-SCFI-2018 exige que la aceptación de términos sea **distinta** de la del aviso de privacidad (numeral 5.2.2).
5. **Revocación del consentimiento y vulneraciones**: no había mecanismo de revocación ni obligación explícita de informar de forma inmediata las vulneraciones de seguridad a los titulares (art. 19) ni deber de confidencialidad (art. 20).
6. **Conflicto de retención**: se planeaba eliminar o anonimizar los datos 12 meses después de la baja del negocio, pero el CFF obliga a conservar la contabilidad 5 años (arts. 28-III y 30), el Código de Comercio 10 años (art. 46) y la LFPDPPP permite el bloqueo para responsabilidades (arts. 24–25); además exige eliminar datos de deudores a los 72 meses (art. 10).
7. **Deberes de comercio electrónico incompletos**: faltaba mostrar razón social, RFC, domicilio físico, teléfono, correo y medios de reclamación antes de la transacción (LFPC art. 76 BIS III; NMX 5.2.1.1), hacer explícito el comprobante de la transacción (LFPC art. 12; NMX 7.4) y la aceptación separada de términos (NMX 5.2.2); tampoco estaba documentado el análisis del artículo 56 de la LFPC (revocación de 5 días hábiles).
8. **Inconsistencia funcional/modelo**: la reconfirmación por pago tardío y el efecto de un contracargo sobre una cita ya completada no estaban alineados entre `01` y `03`.

**Lo que queda pendiente de validación externa:** plantillas legales, retención fiscal, NMX/profeco, artículo 56, tratamiento fiscal (IVA/CFDI) y modelo de pagos (sección 6). El diseño deja estos puntos parametrizables (documentos versionados, plazos calculados, retención separada) para absorber cambios sin rehacer el modelo.

---

## 3. Matriz de cumplimiento

Estados: **Cubierto** = requisito explícito y verificable en los documentos; **Parcial** = requisito existe pero requiere precisión, texto legal o validación; **Pendiente externo** = depende de abogado, contador o del proveedor de pagos.

### 3.1 Protección de datos personales — LFPDPPP 2025 y Reglamento

| # | Obligación y fundamento | Dónde se cumple | Estado y observación |
|---|---|---|---|
| P-01 | **Principios** de licitud, finalidad, lealtad, consentimiento, calidad, proporcionalidad, información y responsabilidad (art. 5). | `01` RN-LEG-01/02; `02` RNF-PRIV-01 a 09; `03` sección 1 y tablas de cumplimiento. | **Cubierto** con la revisión de textos pendiente. |
| P-02 | **Consentimiento**; puede ser expreso o tácito; **expreso** para datos financieros o patrimoniales; **revocable** en cualquier momento sin efectos retroactivos (art. 7). | `01` RN-AGE-07, RN-LEG-01/02, HU-LEG-01/02/04; `02` RNF-PRIV-02; `03` `appointments.consent_*`, `payment_terms_*`, `terms_*`, `arco_requests`. | **Parcial**: diseño y evidencia listos; falta texto legal y validar el mecanismo de revocación (no puede afectar el tratamiento necesario para un contrato ya celebrado). |
| P-03 | **Datos personales sensibles**: consentimiento expreso y por escrito (art. 8). | `01` supuesto 8 y RN-LEG-01; `02` RNF-PRIV-01; `03` sin columnas de salud, alergias ni notas libres. | **Cubierto por exclusión** en el MVP. Si v1.1 captura datos de salud, requiere nuevo análisis y consentimiento expreso por escrito. |
| P-04 | **Aviso de privacidad integral** con: I. identidad y domicilio del responsable; II. datos tratados; III. finalidades; IV. opciones y medios para limitar uso o divulgación; V. mecanismos para derechos ARCO; VI. procedimiento y medio para comunicar cambios (art. 15). | `01` RN-LEG-01, HU-LEG-01, HU-ADM-01; `03` `privacy_notice_versions` (`body_md`), `tenants.legal_name`, `tenants.address_text`; plantilla en `04` (V-01). | **Parcial** (plantilla y texto revisados por abogado). El modelo ya exige los elementos. |
| P-05 | **Aviso simplificado** cuando los datos se obtienen por medios electrónicos: fracciones I–IV del art. 15 y señalamiento del sitio donde se consulta el integral (art. 16-II). | `01` RN-LEG-01, HU-AGE-02, HU-LEG-01; `03` `privacy_notice_versions.summary_md`; flujo de reserva. | **Parcial** (texto). La aceptación es casilla no premarcada y se versiona junto con el integral. |
| P-06 | **Limitación de uso o divulgación** (art. 15-IV); nueva finalidad exige nuevo consentimiento (art. 11). | `01` RN-LEG-01/05, supuesto 7 (sin marketing); `02` RNF-PRIV-06, RNF-PRIV-09, RNF-INT-01; sin cookies de analítica ni píxeles publicitarios. | **Cubierto** en el MVP. Si se agregan analíticas, marketing o WhatsApp, se actualiza el aviso y se pide consentimiento. |
| P-07 | **Derechos ARCO**: acceso, rectificación, cancelación y oposición; la ley exige designar persona o departamento de datos (art. 29), resolver en **20 días** (hábiles) y hacer efectivo en **15 días** (art. 31), con una prórroga única igual; el acceso requiere acreditar identidad; gratuito (art. 34). | `01` RN-LEG-02, HU-LEG-02, HU-LEG-04; `02` RNF-PRIV-03; `03` `arco_requests` con `response_due_at`, `extended_due_at`, `effective_due_at`. | **Parcial**: diseño y plazos listos. Falta que la plataforma designe formalmente a su persona/departamento de datos (no es software) y validar el calendario de días hábiles (V-02). |
| P-08 | **Cancelación, bloqueo y supresión** (arts. 24–25; bloqueo art. 2-III); datos de deudores por incumplimiento se eliminan a los **72 meses** (art. 10). | `01` RN-LEG-02/04; `02` RNF-PRIV-03/04; `03` anonimización de `clients`, retención de registros financieros (MD-07). | **Parcial**: validar con abogado y contador la retención de registros contables con datos anonimizados (V-03). |
| P-09 | **Transferencias** (arts. 35–36) y **encargados**: el encargado no es “transferencia” y debe estar contractualmente obligado; sede de los datos y transferencias internacionales deben informarse. | `01` RN-LEG-01/03; `02` RNF-PRIV-06; `04` sección 5; DA-08 en `02`. | **Parcial**: falta firmar contratos de encargo y publicar la lista de subprocesadores/ubicaciones; depende de DA-01 a DA-08. |
| P-10 | **Medidas de seguridad** administrativas, técnicas y físicas (art. 18). | `02` RNF-SEC-01 a 13, RNF-PRIV-07; `01` RN-SEC-01/05, HU-SEC-01/02. | **Cubierto** en diseño; la verificación está en la matriz de `02`. |
| P-11 | **Confidencialidad** del personal y terceros que intervienen en el tratamiento, que subsiste después de terminar la relación (art. 20). | `02` RNF-PRIV-07; contratos laborales/NDA y contratos con encargados (no es software). | **Parcial**: obligación documentada; falta firmar contratos. |
| P-12 | **Vulneraciones de seguridad** que afecten de forma significativa los derechos patrimoniales o morales de los titulares deben informarse **de forma inmediata** por el responsable (art. 19). | `01` RN-LEG-06, HU-LEG-05; `02` RNF-PRIV-08; `03` `security_incidents`, `security_incident_tenants`. | **Parcial**: procedimiento y registro listos; validar contenido, plazos internos y obligaciones ante autoridad (V-07). |
| P-13 | **Aviso de privacidad de la plataforma** como responsable de datos de usuarios del panel y prospectos. | `01` HU-LEG-03; `02` RNF-PRIV-06; sección 5 de este documento. | **Parcial** (texto). |
| P-14 | **Reglamento de la LFPDPPP**: al 18-12-2026 no se localizó un reglamento nuevo publicado en el DOF; la Cámara de Diputados sigue listando el de 2011, cuyas remisiones apuntan a la ley abrogada. | `02` §15 riesgo 9; sección 6 (V-08). | **Pendiente externo**. Prudencia: cumplir el texto de la ley 2025 y usar el Reglamento 2011 solo como referencia en lo que no contradiga la ley. |
| P-15 | **Menores de edad y población vulnerable** (NMX-COE 5.1.4 y 8.1-l): consentimiento de padres o tutores cuando aplique. | `01` supuesto 12; términos y condiciones. | **Pendiente externo**: el MVP no captura fecha de nacimiento; validar si se requiere declaración de mayoría de edad o mecanismo para menores (V-09). |

### 3.2 Protección al consumidor y comercio electrónico — LFPC y NMX-COE-001-SCFI-2018

| # | Obligación y fundamento | Dónde se cumple | Estado y observación |
|---|---|---|---|
| C-01 | Respetar precios, tarifas, términos, restricciones, condiciones y **reservaciones** ofrecidas (LFPC art. 7). | `01` RN-AGE-03, HU-PUB-02, snapshots en `03` (`appointments.list_price_cents`, `transaction_lines`). | **Cubierto**. El precio ofrecido es el que se cobra. |
| C-02 | Informar de forma **notoria y visible el monto total** a pagar, incluyendo impuestos, comisiones y cualquier cargo adicional (LFPC art. 7 BIS; NMX 9.1). | `01` supuesto 3, RN-PAY-02, RN-LEG-05, HU-PUB-02, HU-PAY-02; D-19 (la comisión de Mercado Pago la absorbe el negocio). | **Cubierto** en diseño. En UI debe mostrarse “IVA incluido” y el monto total sin cargos ocultos; la comisión del proveedor no se traslada al cliente. |
| C-03 | Cláusulas y cargos abusivos son nulos; el contrato de adhesión va en español, legible y sin prestaciones desproporcionales (arts. 10, 85 y 90). | `01` RN-LEG-05; plantillas de términos en `04` (§5 y V-04). | **Parcial** (textos legales). La política de reembolso no debe eximir la responsabilidad del negocio ni trasladar cargos indebidos al consumidor. |
| C-04 | Entregar **factura, recibo o comprobante** con los datos específicos de la operación (LFPC art. 12; NMX 7.4: número de transacción, detalles, seguimiento, ayuda, medio del comprobante). | `01` RN-LEG-05, HU-AGE-04 (correo de confirmación con folio, negocio, RFC, domicilio, servicio, fecha/hora, monto total, método y política); D-25. | **Parcial**: el correo de confirmación sirve como comprobante de la transacción; el CFDI queda fuera del MVP y es obligación del negocio emitirlo (V-05). |
| C-05 | Antes de la transacción: domicilio físico, teléfonos y medios de reclamación (76 BIS-III); términos, costos, cargos y formas de pago (76 BIS-V); características de seguridad (76 BIS-II); publicidad veraz (76 BIS-IV/VII); no avisos comerciales no solicitados (76 BIS-VI); NMX 5.2.1.1 (nombre comercial, marca, razón social, domicilio, RFC, teléfono, correo y sitio). | `01` RN-LEG-05, HU-PUB-01, HU-PUB-02, HU-LEG-01; `03` `tenants.legal_name`, `tenants.rfc`, `tenants.address_text`, `tenants.phone`, `tenants.contact_email`, `terms_versions`; bloqueo de publicación si faltan. | **Cubierto** en diseño y modelo; falta el texto de términos y la validación de la plantilla. |
| C-06 | Cobros automáticos recurrentes: información clara y consentimiento expreso; cancelación inmediata de servicios, suscripciones o membresías (fracciones VIII y IX del art. 76 BIS, adicionadas el 12-12-2025). | No aplica a la reserva de un servicio único; la suscripción SaaS de la plataforma no se cobra dentro del producto en el MVP (`01` §4.2). | **No aplica** en el MVP. Si se cobra la mensualidad dentro del producto o se lanzan paquetes/membresías recurrentes, debe cumplirse y actualizar el modelo. |
| C-07 | **Norma Mexicana** del art. 76 BIS 1: el proveedor se guía por la NMX-COE-001-SCFI-2018 (información y publicidad, términos y condiciones, características del servicio, verificación de la transacción, aceptación, prueba de la transacción, seguridad, protección de datos, pagos, quejas y cancelaciones). | `01` RN-LEG-05, HU-PUB-01/02, HU-AGE-02/04, HU-PAY-02/05, HU-LEG-01; `03` `terms_versions`, `privacy_notice_versions`, `appointments.terms_*`; detalle en §3.2.1. | **Parcial**: cubierto en diseño; verificar numeral por numeral con abogado antes de publicar (V-04). El registro del contrato de adhesión ante PROFECO (LFPC art. 86) solo procede si una NOM lo exige para el giro; no se identificó para salones/barberías — confirmar. |
| C-08 | **Revocación de 5 días hábiles** (LFPC art. 56) para ventas a domicilio o fuera del establecimiento mercantil; no aplica a servicios si se prestan dentro de los 10 días hábiles siguientes a la orden. | `01` RN-LEG-05; D-26. | **Pendiente externo**: la reserva en línea de un servicio presencial en el establecimiento no parece encuadrar en el art. 56, pero debe confirmarlo el abogado (V-04). |
| C-09 | Mecanismos de atención de dudas, reclamaciones o aclaraciones sin costo, con domicilio, teléfono y correo, días y horarios de atención y plazo de resolución (76 BIS-III; NMX 10.1–10.3; 5.2.1.7). | `01` RN-LEG-05, HU-PUB-01; plantilla de términos con el plazo de respuesta y datos de contacto del negocio; el canal de soporte de la plataforma atiende fallas técnicas. | **Parcial** (texto y datos del negocio). No hay libro de reclamaciones electrónico en el MVP. |
| C-10 | Flujo de compra sin registro obligatorio; el consumidor puede revisar, aceptar, modificar o cancelar la transacción antes de pagar; se informa el tiempo restringido del hold (NMX 6.1, 6.2, 7.1, 7.3-a, 5.3.4). | `01` HU-AGE-01/02/05, HU-AGE-07 (4 pasos, sin cuenta), RN-PAY-03, RNF-UX-04 (cuenta regresiva accesible); `03` `checkout_sessions`. | **Cubierto**. La reserva no exige crear cuenta; el hold se informa en texto. |
| C-11 | Uso confidencial de la información del consumidor; no transmitirla a proveedores ajenos a la transacción salvo autorización (76 BIS-I; NMX 8.1). | `01` RN-LEG-01; `02` RNF-PRIV-06; sin venta de datos ni marketing; Mercado Pago solo recibe lo mínimo para el pago. | **Cubierto**. |

#### 3.2.1 Mapa con los numerales de la NMX-COE-001-SCFI-2018

| Numeral | Requisito de la NMX | Dónde se cumple en el MVP |
|---|---|---|
| 4.4 | Los términos delimitan obligaciones y responsabilidades del proveedor intermediario y del tercero proveedor. | Términos de la plataforma + términos del negocio (plantilla); sección 1.1. |
| 5.1.1–5.1.2 | Información veraz, comprobable, clara, en español y precio en moneda nacional. | `01` HU-PUB-01/02; RNF-LOC-03; precios MXN con IVA incluido. |
| 5.2.1.1 | Identificación: nombre comercial, marca, razón social, domicilio físico, RFC, teléfono, correo, página y portales. | `03` `tenants.legal_name`, `rfc`, `address_text`, `phone`, `contact_email`; `01` HU-ADM-01, HU-PUB-01. |
| 5.2.1.2–5.2.1.9 | Responsabilidades por interrupción, procedimiento de adquisición, derechos del consumidor, notificaciones, devoluciones/reembolsos, reclamaciones (días, horarios y plazo), normativa aplicable y PROFECO, restricciones de edad. | Plantilla de términos y condiciones versionada (`terms_versions`); `01` RN-LEG-05. |
| 5.2.1.10–5.2.1.12 | Requisitos de acceso, mecanismos de seguridad, condiciones de pago y comprobante de la transacción. | Reserva sin cuenta; HTTPS/TLS (`02` RNF-SEC-01); checkout hospedado; correo de confirmación con datos de la transacción. |
| 5.2.2 | Mecanismo de aceptación de términos **distinto** de la aceptación del aviso de privacidad. | `01` HU-AGE-02; `03` `appointments.terms_*` separados de `privacy_notice_version`/`consent_*`. |
| 5.3.1–5.3.2.2 | Descripción del servicio: fecha, lugar, hora, duración, quién lo presta, restricciones, monto total, cargos y cancelación. | Catálogo público y flujo de reserva (`01` HU-PUB-02, HU-AGE-01); términos. |
| 5.3.4 | Informar si existe tiempo restringido para completar la transacción. | Hold de pago informado en texto y anunciado (`RNF-UX-04`). |
| 6.1–6.2 | El consumidor puede cambiar su selección y revisar el resumen antes de aceptar (servicio, profesional, fecha/hora, precio total, política). | Paso 4 de la reserva + pantalla previa al checkout (`01` HU-PAY-02). |
| 7.1–7.2 | Revisar, aceptar, modificar o cancelar la transacción; autenticación; HTTPS y cifrado. | Enlace de gestión (`HU-AGE-05`); TLS (`RNF-SEC-01`); checkout del proveedor. |
| 7.3 | Mecanismo de identidad tipo “A” (consumidor anónimo, sin autenticación) es válido. | Reserva sin cuenta. |
| 7.4 | Soporte de la prueba de la transacción: número de identificación, detalles, seguimiento, ayuda y comprobante. | Correo de confirmación con folio y enlace de gestión; detalle de la cita y del pago en el panel. |
| 8.1 | Medidas de protección y confidencialidad; suprimir datos financieros innecesarios; la plataforma no almacena datos de pago (preferencia de la NMX: no almacenar). | `02` RNF-PRIV-01/07, RNF-SEC-07; `03` `payments` solo guarda referencias, monto, estado, comisión y, si acaso, marca/últimos 4. |
| 9.1, 9.1.1–9.1.6 | Costo total, medios de pago, respuesta autorizada/rechazada, seguridad, reembolsos y prevención de fraude. | Checkout hospedado (Mercado Pago); `01` HU-PAY-02/03/05, RN-PAY-05. |
| 10.1–10.4 | Quejas y aclaraciones sin costo, con domicilio, teléfono/correo, resolución en los plazos publicados. | `01` RN-LEG-05, HU-PUB-01; plantilla de términos. |
| 11.1–11.2 | Condiciones generales de cancelación y reembolso en los términos (plazos, restricciones, penalizaciones). | `01` RN-PAY-05, D-22; términos versionados; visible antes del checkout. |

---

### 3.3 Conservación fiscal y mercantil

| # | Obligación y fundamento | Dónde se cumple | Estado y observación |
|---|---|---|---|
| F-01 | Conservar la contabilidad y la documentación relacionada con el cumplimiento de obligaciones fiscales **5 años** (CFF arts. 28-III y 30; el plazo corre desde la presentación o exigibilidad). | `02` RNF-PRIV-04; `03` MD-07 (retención separada de registros financieros); `01` RN-LEG-04. | **Parcial**: validar con contador el alcance de los registros que deben conservarse y durante cuánto tiempo (V-03, V-05). |
| F-02 | Conservar libros, registros y documentos del negocio **10 años** (Código de Comercio art. 46); la conservación en medios electrónicos debe observar la NOM-151-SCFI-2016 (art. 46 bis). | `02` RNF-PRIV-04; `03` MD-07. | **Parcial**: el MVP no es un sistema contable ni de digitalización certificada; se conservan transacciones, pagos y gastos en la base con exportación CSV para el contador. Validar si la NOM-151 aplica a estos registros (V-03). |
| F-03 | Precios al público con impuestos incluidos; el contribuyente (negocio) es quien emite el CFDI por sus ventas. | `01` supuesto 3, D-01, D-25; `03` montos en centavos; CFDI fuera del MVP (§4.2 de `01`). | **Pendiente externo (contador)**: confirmar que el correo de confirmación con datos de la operación basta como comprobante de la transacción (LFPC art. 12) mientras el negocio emite el CFDI por su cuenta. |
| F-04 | Los datos personales se suprimen previo bloqueo cuando termina la finalidad o el plazo de conservación; los datos de deudores por incumplimiento contractual se eliminan a los 72 meses (LFPDPPP arts. 10 y 24–25). | `01` RN-LEG-02/04; `02` RNF-PRIV-03/04; `03` anonimización de `clients` y bóveda restringida (MD-07). | **Parcial**: la anonimización de datos personales convive con la conservación de montos, fechas y estados para contabilidad; validar con abogado y contador. |
| F-05 | Entrega de información contable al contador. | `01` HU-ANA-06 (CSV con movimientos activos y cancelados, métodos, referencias y comisiones). | **Cubierto** en el MVP. |

### 3.4 Pagos y servicios financieros

| # | Tema | Dónde se cumple | Estado y observación |
|---|---|---|---|
| G-01 | **La plataforma no capta, recibe ni dispersa fondos** de consumidores finales: cada negocio conecta su propia cuenta de Mercado Pago vía OAuth (marketplace) y el dinero entra directo a esa cuenta; sin saldos ni cuentas de pago propias. | `01` supuesto 6, RN-PAY-01, D-17; `02` RNF-SEC-06/07; `03` `payment_accounts`, `payment_account_secrets`, `payments`. | **Parcial (validación externa)**: confirmar con abogado y con Mercado Pago que este modelo no requiere autorización de la CNBV como agregador/fintech y que se cumplen los términos vigentes del modelo marketplace (V-06). |
| G-02 | **PCI DSS / datos de tarjeta**: checkout hospedado, sin PAN, CVV ni vencimiento; alcance SAQ A. | `01` RN-PAY-01, HU-PAY-02; `02` RNF-SEC-07; `03` `payments` sin columnas de tarjeta. | **Cubierto** en diseño; checklist SAQ A antes de lanzar. |
| G-03 | **Consentimiento expreso** para datos financieros o patrimoniales del titular (LFPDPPP art. 7) y transparencia sobre el proveedor de pagos. | `01` RN-AGE-07, RN-LEG-01, HU-LEG-01, HU-AGE-02, HU-PAY-02; `02` RNF-PRIV-02; `03` `appointments.payment_policy_version`, `payment_terms_accepted_at`, `payment_terms_ip`, `financial_consent_at`, `financial_consent_ip` (separados de `privacy_notice_version`/`consent_*` y `terms_version`/`terms_*`). | **Parcial**: el diseño lo registra; el texto debe explicar el tratamiento y el consentimiento expreso de forma separada antes del checkout. |
| G-04 | Reembolsos, contracargos y soporte de disputas. | `01` RN-PAY-05/07, HU-PAY-05/07; `02` RNF-INT-04; `03` `payment_refunds`, `payments`. | **Cubierto** en diseño; validar plazos y responsabilidades frente al consumidor en los términos. |

### 3.5 Cookies, analítica y comunicaciones

| # | Tema | Dónde se cumple | Estado y observación |
|---|---|---|---|
| T-01 | **Cookies**: solo esenciales (sesión y seguridad). Si se agregan analítica, publicidad o perfilamiento, se requiere informar y obtener consentimiento y actualizar el aviso (LFPDPPP arts. 7 y 15; NMX-COE 5.4.1). | `01` supuesto 7; `02` RNF-PRIV-09, RNF-INT-05, RNF-PERF-10; `03` `platform_documents` (`politica_cookies`); sección 5. | **Cubierto por alcance**; el aviso y la política de cookies de la plataforma deben informar las cookies esenciales. |
| T-02 | **Comunicaciones**: solo transaccionales; sin avisos comerciales ni marketing en el MVP (LFPC art. 76 BIS-VI). | `02` RNF-INT-01; `03` `email_outbox` (plantillas transaccionales). | **Cubierto**. Cualquier campaña futura exige opt-in, aviso de privacidad y mecanismo de baja. |
| T-03 | **WhatsApp / SMS**: fuera del MVP. | `01` supuesto 7, §4.2. | **No aplica**; al incorporarse, revisar aviso, opt-in y proveedor. |

---

## 4. Brechas encontradas y cambios aplicados en los documentos

La tabla registra las 8 brechas de la sección 2 (filas 1–8) y dos ajustes adicionales de consistencia y metadatos (filas 9–10).

| # | Brecha original | Riesgo | Cambio aplicado |
|---|---|---|---|
| 1 | Aviso de privacidad descrito de forma genérica; sin identidad legal ni domicilio del responsable en el modelo. | Aviso incompleto (art. 15 LFPDPPP); imposibilidad de publicar un aviso válido. | `01` v0.4: RN-LEG-01 y HU-LEG-01 reescritos con las fracciones I–VI del art. 15 y el art. 16-II; `03` `tenants.legal_name`, `tenants.rfc`, `privacy_notice_versions.summary_md`; bloqueo de publicación sin aviso y términos vigentes. |
| 2 | ARCO limitado a exportar y anonimizar; sin rectificación formal, oposición, revocación, plazos ni verificación de identidad. | Incumplimiento de arts. 7, 21–31 y 34 LFPDPPP. | `01` RN-LEG-02 y HU-LEG-02 reescritos; nueva HU-LEG-04 (registro y trámite de solicitudes ARCO) y RNF-PRIV-03; `03` tabla `arco_requests` con `response_due_at`, `extended_due_at` y `effective_due_at`. |
| 3 | Sin aviso de privacidad propio de la plataforma, ni lista de subencargados, ni política de cookies. | Titulares (dueños/staff) sin aviso; transferencias no informadas (arts. 15, 16, 35). | `01` nueva HU-LEG-03; `02` RNF-PRIV-06 y RNF-PRIV-09; `03` `platform_documents`; este documento §5; DA-08 actualizado. |
| 4 | Consentimiento de la reserva mezclaba aviso de privacidad y aceptación de la transacción; sin consentimiento expreso para datos financieros. | Arts. 7 LFPDPPP; numeral 5.2.2 NMX-COE; art. 76 BIS-V LFPC. | `01` RN-AGE-07, HU-AGE-02 y HU-PAY-02: casillas separadas (aviso, términos, condiciones de pago) y consentimiento expreso; `03` `terms_versions` y columnas `appointments.terms_*`; RNF-PRIV-02. |
| 5 | Sin mecanismo de revocación del consentimiento ni de atención de solicitudes fuera del panel. | Art. 7 (revocación) y art. 29 (persona/departamento de datos). | `01` RN-LEG-02 y HU-LEG-04: revocación registrada como solicitud, plazos y respuesta; canal de soporte de la plataforma como apoyo al encargado; V-02 para designación formal. |
| 6 | Sin notificación de vulneraciones ni confidencialidad explícita. | Arts. 18–20 LFPDPPP. | `01` RN-LEG-06 y HU-LEG-05; `02` RNF-PRIV-07/08; `03` `security_incidents`. |
| 7 | Retención de 12 meses y borrado/anonimización chocaba con obligaciones contables y con el bloqueo legal. | Posible destrucción de registros exigibles (CFF, CCom) o conservación indefinida de datos personales. | `01` RN-LEG-04 y D-24; `02` RNF-PRIV-04; `03` MD-07 y `tenants.terminated_at`: 12 meses de acceso, anonimización de datos personales y retención restringida de registros financieros por el plazo legal. |
| 8 | Sin identidad legal ni deberes de información de comercio electrónico en página pública, términos y comprobante. | LFPC arts. 7 BIS, 12, 76 BIS; NMX-COE 5.2, 7.4, 9, 10 y 11. | `01` RN-LEG-05, HU-PUB-01/02, HU-ADM-01, HU-AGE-04, HU-ONB-01; `03` `terms_versions`, `tenants.legal_name/rfc`, `appointments.terms_*`. |
| 9 | Inconsistencia entre `01` y `03`: pago tardío y contracargo sobre citas completadas. | Ambigüedad en la máquina de estados y en la reversión de ingresos. | `01` RN-AGE-02, RN-TRX-03, RN-PAY-05/06, HU-ADM-07 y HU-TRX-04 alineados con `03` (sección 5.3 y MD-02). |
| 10 | Metadatos de rama desactualizados (`main`). | Trazabilidad de la documentación. | `01`, `02` y `03` actualizados a la rama `Documentation`. |

---

## 5. Encargados, subprocesadores y ubicación de datos

La plataforma debe suscribir con cada encargado un contrato que lo obligue a: tratar los datos solo conforme a instrucciones, guardar confidencialidad, aplicar medidas de seguridad, no subcontratar sin autorización, apoyar en la atención de ARCO y vulneraciones, y devolver o suprimir los datos al terminar. La lista y las ubicaciones deben publicarse en el aviso de privacidad de la plataforma y en el contrato con los negocios (RNF-PRIV-06); la lista concreta depende de las decisiones DA-01 a DA-08 de `02`.

| Encargado / subprocesador | Finalidad | Datos que trata | Ubicación | Estado |
|---|---|---|---|---|
| Hosting de aplicación y base de datos gestionada (DA-01) | Alojamiento, cómputo, base de datos y respaldos | Todos los datos del servicio (incluidos datos personales de clientes y usuarios) | Por definir (preferencia: región con latencia razonable para México y cláusulas contractuales de transferencia) | Pendiente de elección y contrato |
| Almacenamiento de objetos / CDN (DA-05) | Logos y recursos públicos del negocio | Logo e imágenes públicas; sin datos de clientes | Por definir | Pendiente de elección y contrato |
| Proveedor de correo transaccional (DA-02) | Envío de confirmaciones, recordatorios, invitaciones y recuperación de contraseña | Nombre del destinatario, correo, datos de la cita o del negocio | Por definir (normalmente EE. UU.) | Pendiente de elección y contrato |
| Mercado Pago | Checkout hospedado, procesamiento del pago y reembolsos en la cuenta del negocio | Datos de tarjeta (los capta directamente el proveedor; la plataforma no los ve), correo del pagador si se envía, monto, referencia, estado | México | Relación negocio–Mercado Pago; la plataforma solo envía lo mínimo para crear la preferencia y consultar el pago. Confirmar si se requiere enviar el correo del cliente o puede omitirse (minimización) |
| Seguimiento de errores y monitoreo sintético (DA-06) | Diagnóstico de errores y disponibilidad | Telemetría técnica sin PII; `tenant_id` y `request_id` | Por definir | Pendiente de elección y contrato; debe configurarse el filtrado de PII |
| Colas, caché y límites de tasa (DA-03/DA-04) | Coordinación de tareas, límites de abuso y tiempo real | Datos efímeros; no debe almacenar PII | Por definir | Pendiente de elección y contrato |

**Reglas de diseño asociadas:**

- Los proveedores de la plataforma son encargados; no se les permite usar los datos para fines propios ni para entrenar modelos (RNF-PRIV-06).
- Mercado Pago no es encargado de la plataforma: es el proveedor de pagos del negocio. La plataforma no guarda datos de tarjeta y solo conserva referencias, montos, estado, comisión y, si el proveedor los devuelve, marca y últimos cuatro dígitos.
- Cualquier cambio de subprocesador o de país de alojamiento se refleja en el aviso de privacidad de la plataforma antes de entrar en operación; los negocios son informados por ser una modificación al aviso que la plataforma pone a su disposición (procedimiento de cambios del aviso, art. 15-VI LFPDPPP).
- La plataforma no realizará transferencias de datos de clientes a terceros ajenos al servicio (art. 35 LFPDPPP); si en el futuro se requiere, se pedirá consentimiento en el aviso y se documentará.

---

## 6. Validaciones externas requeridas antes del piloto

Ninguna de estas actividades es de software; el software debe soportarlas (textos versionados, plazos, retención). Se registran como decisiones abiertas D-23 a D-26 en `01` y como pendientes en `02`.

| # | Tema | Quién valida | Qué debe confirmarse | Documentos afectados |
|---|---|---|---|---|
| V-01 | Aviso de privacidad integral y simplificado (negocio y plataforma) | Abogado | Texto completo con las fracciones I–VI del art. 15 y el simplificado del art. 16-II; lenguaje claro; fecha de última actualización; procedimiento de cambios; identificación de la persona/departamento de datos. | `01` HU-LEG-01/03, `04` §5 |
| V-02 | Procedimiento ARCO y revocación | Abogado | Plazos en días hábiles (calendario), verificación de identidad, contenido de la respuesta, prórroga única, gratuidad; papel de la plataforma como encargada y como responsable de datos de usuarios; designación formal de la persona/departamento de datos (art. 29). | `01` RN-LEG-02, HU-LEG-02/04; `03` `arco_requests` |
| V-03 | Retención, bloqueo y supresión | Contador + abogado | Plazo aplicable (5 años CFF y/o 10 años Código de Comercio), conservación de registros financieros con datos anonimizados, 72 meses de deuda (art. 10 LFPDPPP), respaldos y NOM-151. | `02` RNF-PRIV-04; `03` MD-07; D-24 |
| V-04 | Términos y condiciones (contrato de adhesión) y términos de la plataforma | Abogado | LFPC arts. 85, 86 y 90; numerales de la NMX-COE-001-SCFI-2018; cláusulas abusivas; delimitación de responsabilidades negocio/plataforma; registro ante PROFECO si una NOM lo exige; aplicabilidad del art. 56 (revocación de 5 días hábiles). | `01` RN-LEG-05, HU-PUB-01, HU-ADM-01; `03` `terms_versions`; D-26 |
| V-05 | Tratamiento fiscal | Contador | Precios con IVA incluido; comprobante de la transacción (correo de confirmación) vs. CFDI; obligación del negocio de emitir CFDI; retención de registros; reconocimiento de ingresos de D-20. | `01` D-01, D-20, D-25; `02` RNF-PRIV-04 |
| V-06 | Modelo de pagos | Abogado + Mercado Pago | Condiciones vigentes del modelo marketplace/OAuth en México; que la plataforma no requiera autorización CNBV al no recibir ni dispersar fondos; contrato negocio–Mercado Pago; tratamiento de datos; alcance PCI SAQ A. | `01` RN-PAY-01; `02` RNF-SEC-07, RNF-INT-03 |
| V-07 | Vulneraciones de seguridad | Abogado | Contenido y plazos de la notificación “inmediata” a titulares (art. 19); autoridad competente y avisos aplicables; registro de incidentes. | `01` RN-LEG-06, HU-LEG-05; `02` RNF-PRIV-08; `03` `security_incidents` |
| V-08 | Reglamento de la LFPDPPP | Abogado | Vigencia e interpretación del Reglamento de 2011 mientras no se publique la adecuación; revisión al publicarse un nuevo reglamento. | `02` §15 riesgo 9; este documento |
| V-09 | Menores de edad y población vulnerable | Abogado | Declaración de mayoría de edad o mecanismo para reservas de menores en los términos; restricciones de edad (NMX-COE 5.2.1.9 y 8.1-l). | `01` supuesto 12; términos |
| V-10 | Contratos de encargo y transferencias internacionales | Abogado + proveedores | Contratos con cada encargado, ubicación de datos, cláusulas de confidencialidad, seguridad, subcontratación y supresión; lista publicada en el aviso. | `02` RNF-PRIV-06; `04` §5; DA-01 a DA-08 |

---

## 7. Fuera de alcance del MVP y seguimiento legal (v1.1 / v2)

- **CFDI con PAC** y datos fiscales completos del negocio (el comprobante de la transacción del MVP es el correo de confirmación; el negocio emite el CFDI por su cuenta).
- **Portal público de ARCO** para que el titular ejerza sus derechos sin pasar por el negocio (en el MVP lo tramita el dueño desde el panel y la plataforma apoya como encargada).
- **Gestión de consentimiento** para cookies de analítica, publicidad, marketing y WhatsApp (requiere actualizar aviso y opt-in).
- **Datos sensibles** (alergias, condiciones de piel): solo con consentimiento expreso y por escrito y medidas reforzadas (art. 8 LFPDPPP).
- **Cobros recurrentes/membresías** del SaaS o de los negocios: revisar fracciones VIII y IX del art. 76 BIS (reforma 12-12-2025).
- **Registro de contratos de adhesión ante PROFECO** si una NOM lo exige para el giro.
- **Cualquier nueva finalidad** de tratamiento exige actualizar el aviso y, si aplica, recabar nuevo consentimiento (art. 11 LFPDPPP).

---

## 8. Fuentes oficiales consultadas

Consulta y descarga: **18 de diciembre de 2026**. Los textos oficiales se usaron para verificar los artículos citados; antes de la revisión legal debe confirmarse la vigencia de cada ordenamiento.

| Ordenamiento | Publicación / última reforma | Fuente | Uso en este documento |
|---|---|---|---|
| Ley Federal de Protección de Datos Personales en Posesión de los Particulares (LFPDPPP) | DOF 20-03-2025; última reforma DOF 14-11-2025 | Cámara de Diputados: `https://www.diputados.gob.mx/LeyesBiblio/pdf/LFPDPPP.pdf` | Arts. 2, 5–8, 10–11, 15–16, 18–20, 24–26, 29–31, 34–36 |
| Reglamento de la LFPDPPP | DOF 21-12-2011 (sin adecuación publicada al 18-12-2026) | Cámara de Diputados: `https://www.diputados.gob.mx/LeyesBiblio/regley/Reg_LFPDPPP.pdf` | Referencia para contenido del aviso y de la notificación de incidentes; se aplica solo en lo que no contradiga la ley de 2025 |
| Ley Federal de Protección al Consumidor (LFPC) | Última reforma DOF 12-12-2025 | Cámara de Diputados: `https://www.diputados.gob.mx/LeyesBiblio/pdf/LFPC.pdf` | Arts. 7, 7 BIS, 12, 56, 76 BIS, 76 BIS 1, 85, 86, 90 |
| Norma Mexicana NMX-COE-001-SCFI-2018 | DOF 30-04-2019; vigente desde 01-05-2019 | Secretaría de Economía: `https://platiica.economia.gob.mx/normalizacion/nmx-coe-001-scfi-2018/` | Numerales 4.4, 5.1–5.4, 6, 7, 8.1, 9.1, 10, 11 |
| Código Fiscal de la Federación (CFF) | Última reforma DOF 09-04-2026 | Cámara de Diputados: `https://www.diputados.gob.mx/LeyesBiblio/pdf/CFF.pdf` | Arts. 28-III y 30 (conservación 5 años) |
| Código de Comercio | Última reforma DOF 14-11-2025 | Cámara de Diputados: `https://www.diputados.gob.mx/LeyesBiblio/pdf/CCom.pdf` | Arts. 46 y 46 bis (conservación 10 años; digitalización) |
| NOM-151-SCFI-2016 | DOF 30-03-2017; vigente desde 26-09-2017 | Secretaría de Economía: `https://platiica.economia.gob.mx/normalizacion/nom-151-scfi-2016/` | Referencia para conservación de mensajes de datos (art. 46 bis CCom) |

**Nota de vigencia:** al 18-12-2026 no se localizó en el DOF un reglamento nuevo de la LFPDPPP 2025 y la Cámara de Diputados sigue publicando el Reglamento de 2011. La autoridad en materia de protección de datos es la Secretaría Anticorrupción y Buen Gobierno (art. 2-XV LFPDPPP). Esta situación se revisa trimestralmente (riesgo 9 de `02`).

---

## Historial de versiones

| Versión | Fecha | Cambio | Autor |
|---|---|---|---|
| 0.1 | 2026-12-18 | Versión inicial: actores y responsabilidades, matriz LFPDPPP/LFPC/NMX-COE-001-SCFI-2018/retención fiscal/pagos, mapa de numerales de la NMX, brechas y cambios aplicados, encargados, validaciones externas y fuentes oficiales | Equipo de producto e ingeniería |
