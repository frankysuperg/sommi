# Sommi-Total

SaaS multi-inquilino de agenda y analítica para negocios locales (nombre por definir):
sitio público de reservas por negocio + panel de agenda, cobros y analítica, con
pago en línea opcional vía Mercado Pago en la cuenta de cada negocio.

> **Sprint 4:** pagos por negocio, devoluciones y conciliación local. Validación externa en sandbox pendiente.

## Arranque local

Requisitos: Docker con Compose, Node.js 26, pnpm 10 y Python 3.12 en el PATH.
Desde la raíz, con Docker en ejecución:

```sh
pnpm install --frozen-lockfile
pnpm local:init
docker compose up -d --wait
pnpm db:migrate
pnpm db:seed
pnpm dev
```

`local:init` genera una clave aleatoria en `apps/web/.env.local` y solo se ejecuta
una vez. Usa [localhost:3000](http://localhost:3000) para que coincidan el origen
y la cookie segura. En Windows, si PowerShell bloquea `pnpm.ps1`, usa `pnpm.cmd`.

| Negocio ficticio | Correo | Contraseña inicial |
|---|---|---|
| Estudio Luna | `luna@example.invalid` | `Demo.Sommi.2026` |
| Barbería Norte | `norte@example.invalid` | `Demo.Sommi.2026` |

La semilla conserva las contraseñas de cuentas ya creadas. Por ahora se abre la
primera membresía activa. En **Inicio**, el dueño puede seguir los pasos para
configurar el negocio, revisar los documentos de prueba y publicar el catálogo.
Desde Inicio se puede abrir el sitio publicado en `/b/{slug}`.

En otra terminal, `pnpm jobs:loop` procesa los correos de acceso y citas mientras
trabajas. También puedes ejecutar `pnpm jobs:run` una sola vez después de solicitar
el enlace. Abre [Mailpit](http://localhost:8025) y sigue el enlace en el mismo
equipo. La recuperación caduca en 30 minutos y la invitación en 72 horas. Ambas son de un solo uso.

## Probar una reserva pública

1. Ejecuta `pnpm db:demo` para agregar **Casa Oliva** con servicios y horarios ficticios.
2. Abre [Casa Oliva](http://localhost:3000/b/casa-oliva), elige servicio, profesional y horario.
3. Usa datos ficticios y un correo `@example.invalid`. Por defecto se paga en el establecimiento.
4. Con el proceso de correos activo, abre el mensaje en [Mailpit](http://localhost:8025).
   El enlace permite cambiar o cancelar la cita dentro del plazo del negocio.

El panel de la demo usa `oliva@example.invalid` y la misma contraseña inicial de la tabla.
Si activas aprobación manual, la solicitud ocupa el horario y recibe un acuse pendiente.
En **Agenda**, el dueño o recepción pueden confirmar la cita.

## Operar desde el panel

- **Agenda:** cambia de día o semana, filtra por profesional o estado y registra
  citas manuales. La hora se interpreta en la zona del negocio. El profesional
  consulta su agenda y marca inasistencias después de la tolerancia configurada.
- **Clientes:** busca por nombre o teléfono y abre una ficha para ver visitas y cobros.
- **Movimientos:** registra ventas directas o revisa cobros de citas. Las propinas
  quedan separadas de los ingresos. Solo el dueño ve gastos, cancela movimientos
  con motivo y descarga el CSV del filtro. Revertir un cobro presencial vuelve
  a confirmar la cita para corregirlo.
- **Actividad:** el dueño consulta el registro por fechas, usuario o acción.

## Probar pagos sin dinero real

1. Si ya tenías `.env.local` antes del Sprint 4, ejecuta `node scripts/pagos.mjs`
   para agregar las variables faltantes. Ejecuta `pnpm db:migrate` y reinicia web y worker.
2. Entra como `oliva@example.invalid` con `Demo.Sommi.2026`. En **Pagos**, conecta
   la cuenta simulada. Si la demo es anterior, publica nuevas versiones en **Documentos**:
   el aviso integral debe mencionar Mercado Pago y los términos, cancelación y reembolso.
3. Activa el pago total con un apartado de 10 a 30 minutos. Mantén `pnpm jobs:loop`
   activo. Reserva en `/b/casa-oliva`, acepta por separado las condiciones y el
   tratamiento financiero y elige **Aprobar**, **Rechazar** o **Pendiente** en `/pago`.
4. Revisa el comprobante en Mailpit y la comisión y el neto en **Movimientos**.
   Cancela dentro del plazo para probar la devolución total. El dueño puede reintentar
   un reembolso agotado en **Pagos**. Para desconectar, resuelve los apartados y
   reembolsos pendientes; al desconectar se eliminan las credenciales de la cuenta.

El simulador requiere `MP_MODO=local`, `APP_ORIGIN=http://localhost:3000`,
`MP_FIRMA_LOCAL` y `MP_LOCAL_KEY` (32 bytes en hexadecimal, también para sandbox).
Conserva esta última: cifra los tokens de las cuentas. En desarrollo, `MP_MODO=sandbox`
usa Checkout Pro hospedado y requiere `MP_CLIENT_ID`, `MP_CLIENT_SECRET`,
`MP_WEBHOOK_SECRET`, usuarios de prueba y URLs admitidas por Mercado Pago para
`/api/mercadopago/oauth` y `/api/mercadopago/webhook`. El proveedor no puede llamar
a localhost directamente.

## Alta asistida local

Desde la raíz, como operador con acceso al Docker local, una vez aplicada la
semilla de documentos ficticios:

```sh
pnpm negocio:alta "Estudio Mar" estudio-mar mar@example.invalid 5555555555
pnpm negocio:alta reenviar estudio-mar mar@example.invalid
```

El segundo comando es opcional: sustituye el primer enlace si el dueño no lo ha
aceptado. Solo admite el mismo correo y negocios sin membresías. Para invitar
a otros usuarios nuevos usa **Equipo** en el panel. Recepción puede gestionar
bloqueos; cada profesional consulta los suyos y los cierres generales.

## Verificación

- `pnpm check`: TypeScript y pruebas SQL sobre una base efímera en Docker.
- `pnpm build`: compilación optimizada de la web.
- `pnpm test:panel`: después de compilar, usa el puerto 3217, una base efímera y
  Mailpit para comprobar el alta, los tres roles, la reserva concurrente, los correos,
  la gestión por enlace, la disponibilidad con 10,000 citas históricas y la operación
  del panel, incluidos el cobro concurrente, la reversión y el CSV. Incluye
  `tests/pagos.mjs` con Redis, claves efímeras, webhooks firmados, vencimientos,
  duplicados, reembolsos, contracargos y alertas de reintentos.
- `pnpm test:e2e`: con la web y Docker activos, prueba por HTTP las dos cuentas,
  la cookie, la separación de negocios, la salida y la recuperación en Mailpit.
  Usa las claves iniciales y revoca las sesiones de Luna. Cada ejecución consume
  una de las tres solicitudes de recuperación permitidas por correo cada hora.

El perfil es local: el límite por dirección comparte un contador para localhost.
Antes de desplegar se requiere resolver la IP real desde la infraestructura de confianza.

## Para IAs y desarrolladores

Lee primero **[`CONTEXT.md`](CONTEXT.md)**: resumen rápido del producto, el alcance,
las reglas críticas, el modelo de datos y las decisiones abiertas. Desde ahí se
llega a la documentación detallada en `docs/01`–`docs/06`.

## Documentación

| Documento | Contenido |
|---|---|
| [`docs/01-requisitos-funcionales.md`](docs/01-requisitos-funcionales.md) | Requisitos funcionales del MVP e historias de usuario |
| [`docs/02-requisitos-no-funcionales.md`](docs/02-requisitos-no-funcionales.md) | Rendimiento, seguridad, privacidad, verificaciones |
| [`docs/03-modelo-datos.md`](docs/03-modelo-datos.md) | Modelo de datos PostgreSQL (33 tablas), RLS y restricciones |
| [`docs/04-marco-legal.md`](docs/04-marco-legal.md) | Marco legal mexicano y validaciones pendientes |
| [`docs/05-diagramas-secuencia.md`](docs/05-diagramas-secuencia.md) | Diagramas de secuencia de los flujos críticos |
| [`docs/06-arquitectura.md`](docs/06-arquitectura.md) | Arquitectura, decisiones y plan de sprints |
