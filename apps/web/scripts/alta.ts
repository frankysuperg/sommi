import { execFileSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { enlace, huella } from '../lib/claves.ts'

// Herramienta exclusiva del operador con acceso al Docker local.
const [nombre, slug, correo, telefono = '', zona = 'America/Mexico_City', razon = '', rfc = '', domicilio = ''] = process.argv.slice(2)
const reenvio = nombre === 'reenviar'
if (process.env.NODE_ENV === 'production' || !nombre || !slug || !correo || (!telefono && !reenvio)) {
  throw new Error('Uso local: pnpm negocio:alta "Nombre" slug correo teléfono [zona] [razón] [RFC] [domicilio]')
}
new Intl.DateTimeFormat('es-MX', { timeZone: zona })
const id = randomUUID()
const args = { nombre, slug, correo: correo.toLowerCase(), telefono, zona, razon, rfc, domicilio, id, hash: huella(enlace(id, 'invite')) }
const destino = reenvio
  ? `SELECT t.id AS negocio FROM tenants t WHERE t.slug=:'slug' AND t.is_active
       AND NOT EXISTS (SELECT FROM memberships m WHERE m.tenant_id=t.id)
       AND EXISTS (SELECT FROM invitations i WHERE i.tenant_id=t.id AND i.email=:'correo'
         AND i.role='dueno' AND i.accepted_at IS NULL AND i.revoked_at IS NULL)
       FOR UPDATE \\gset`
  : `INSERT INTO tenants(name,slug,contact_email,phone,timezone,legal_name,rfc,address_text)
       VALUES(:'nombre',:'slug',:'correo',:'telefono',:'zona',nullif(:'razon',''),nullif(:'rfc',''),nullif(:'domicilio',''))
       RETURNING id AS negocio \\gset`
execFileSync('docker', ['compose','exec','-T','db','psql','-Xq','-v','ON_ERROR_STOP=1','-U','postgres','-d',process.env.SOMMI_BASE_LOCAL || 'sommi',
  ...Object.entries(args).flatMap(([k,v]) => ['-v', `${k}=${v}`])], {
  stdio: ['pipe','inherit','inherit'],
  input: `BEGIN;
  ${destino}
  SELECT app.crear_invitacion(:'negocio',:'id',:'hash',:'correo','dueno',NULL,NULL);
  SELECT app.write_audit_log(:'negocio','sistema',NULL,'${reenvio?'negocio.reenvio':'negocio.alta_local'}','tenant',:'negocio');
  COMMIT;`
})
console.log('Invitación al dueño en cola.')
