# Sommi-Total

SaaS multi-inquilino de agenda y analítica para negocios locales (nombre por definir):
sitio público de reservas por negocio + panel de agenda, cobros y analítica, con
pago en línea opcional vía Mercado Pago en la cuenta de cada negocio.

> **Sprint 2:** sitio público por negocio, reserva sin cuenta y gestión de citas por correo.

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
3. Usa datos ficticios y un correo `@example.invalid`. El pago se realiza en el establecimiento.
4. Con el proceso de correos activo, abre el mensaje en [Mailpit](http://localhost:8025).
   El enlace permite cambiar o cancelar la cita dentro del plazo del negocio.

El panel de la demo usa `oliva@example.invalid` y la misma contraseña inicial de la tabla.
Si activas aprobación manual, la solicitud ocupa el horario y recibe un acuse pendiente;
la aprobación desde la agenda corresponde al sprint 3.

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
  la gestión por enlace y la disponibilidad con 10,000 citas históricas.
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
