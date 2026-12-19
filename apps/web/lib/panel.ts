import type { PoolClient, Sesion } from '@sommi/db'
import { randomUUID } from 'node:crypto'
import { mkdir, writeFile } from 'node:fs/promises'
import sharp from 'sharp'
import { enlace, huella } from './claves'
import { operar, operaciones } from './operacion'
import { autorizar } from './mercado'
import { ErrorPanel, centavos } from './importes'
export { ErrorPanel } from './importes'

async function guardarLogo(archivo: FormDataEntryValue | null) {
  if (!(archivo instanceof File) || !archivo.size) return null
  if (archivo.size > 2097152) throw new ErrorPanel('El logo debe pesar como máximo 2 MB.')
  const imagen = sharp(Buffer.from(await archivo.arrayBuffer()), { limitInputPixels: 16000000 })
  const info = await imagen.metadata().catch(() => null)
  if (!info || !['jpeg','png','webp'].includes(info.format)) throw new ErrorPanel('Elige una imagen JPG, PNG o WebP válida.')
  const salida = await imagen.rotate().resize(512,512,{ fit:'inside', withoutEnlargement:true }).webp().toBuffer()
  const nombre = `${randomUUID()}.webp`
  await mkdir('.data/uploads',{recursive:true})
  await writeFile(`.data/uploads/${nombre}`,salida,{flag:'wx'})
  return `/logos/${nombre}`
}

export async function modificar(db: PoolClient, acceso: Sesion, datos: FormData, sesion:string) {
  const { negocio, usuario, rol } = acceso
  const campo = (nombre: string) => String(datos.get(nombre) ?? '').trim()
  const accion = campo('accion')
  if (operaciones.includes(accion)) return operar(db,acceso,accion,campo)
  const bloqueos = ['cierre','bloqueo','quitar_cierre','quitar_bloqueo']
  if (rol !== 'dueno' && !(rol === 'recepcion' && bloqueos.includes(accion)))
    throw new ErrorPanel('Tu rol no permite esta acción.',403)
  const id = campo('id') || null
  const nombre = campo('nombre')
  const activo = datos.has('activo')
  // Serializar cambios administrativos del mismo negocio, incluidos los cambios de dueño.
  await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))',[negocio])
  const { rows: [local] } = await db.query('SELECT timezone FROM tenants WHERE id=$1',[negocio])
  if (!local) throw new ErrorPanel('El negocio no está disponible.',403)
  const escribir = async (sql: string, args: unknown[]) => {
    const { rows: [fila] } = await db.query(sql,args)
    if (!fila) throw new ErrorPanel('El registro ya no está disponible.',404)
    return fila.id as string
  }
  let entidad = id
  switch (accion) {
    case 'reintentar_reembolso': {
      const {rows:[r]}=await db.query('SELECT app.reintentar_reembolso($1) id',[id])
      if (!r.id) throw new ErrorPanel('El reembolso no está disponible para reintento.',409)
      entidad=r.id
      break
    }
    case 'conectar_mp': {
      const nonce=randomUUID()
      const state=`${nonce}.${enlace(`${nonce}:${sesion}:${negocio}`,'oauth')}`
      await db.query(`INSERT INTO oauth_states(tenant_id,user_id,state_hash,expires_at)
        VALUES($1,$2,$3,now()+interval '10 minutes')`,[negocio,usuario,huella(state)])
      return {redireccion:autorizar(state)}
    }
    case 'activar_pago':
      if (!(await db.query('SELECT app.documentos_pago($1) ok',[negocio])).rows[0].ok)
        throw new ErrorPanel('Actualiza el aviso de privacidad y la política de cancelación y reembolso.')
      if ((await db.query('SELECT FROM services WHERE is_active AND price_cents=0')).rowCount)
        throw new ErrorPanel('El pago en línea exige precios mayores a cero.')
      await db.query('SELECT activate_online_payment($1,$2,$3)',[negocio,usuario,campo('espera')])
      return {guardado:true}
    case 'desconectar_mp':
      await db.query('SELECT disconnect_payment_account($1,$2)',[negocio,usuario])
      return {guardado:true}
    case 'desactivar_pago':
      entidad=await escribir('UPDATE tenants SET online_payment_enabled=false WHERE id=$1 RETURNING id',[negocio])
      break
    case 'negocio': {
      const zona = campo('zona')
      const correo = campo('correo').toLowerCase()
      if (correo && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(correo)) throw new ErrorPanel('Revisa el correo de contacto.')
      if (!(await db.query('SELECT 1 FROM pg_timezone_names WHERE name=$1',[zona])).rowCount)
        throw new ErrorPanel('Zona horaria desconocida.')
      for (const k of ['mapa','instagram','facebook']) {
        if (campo(k) && !/^https:\/\/[^\s]+$/i.test(campo(k))) throw new ErrorPanel('Usa enlaces con https://')
      }
      const logo = await guardarLogo(datos.get('logo'))
      entidad = await escribir(`UPDATE tenants SET name=$2,slug=$3,description=$4,primary_color=$5,phone=$6,
        contact_email=$7,address_text=$8,legal_name=$9,rfc=$10,timezone=$11,map_url=$12,social_links=$13,
        public_hours=$14,cancellation_window_hours=$15,min_advance_minutes=$16,booking_horizon_days=$17,
        payment_hold_minutes=$18,manual_approval=$19,logo_url=coalesce($20,logo_url),
        city=$21,complaint_response_days=$22,no_show_minutes=coalesce($23,no_show_minutes) WHERE id=$1 RETURNING id`,
        [negocio,nombre,campo('slug'),campo('descripcion'),campo('color'),campo('telefono'),correo||null,
          campo('direccion'),campo('razon'),campo('rfc').toUpperCase()||null,zona,campo('mapa'),
          JSON.stringify({instagram:campo('instagram'),facebook:campo('facebook')}),
          JSON.stringify(campo('horario').split('\n').filter(Boolean)),campo('ventana'),campo('anticipo'),
          campo('horizonte'),campo('espera'),datos.has('manual'),logo,campo('ciudad'),campo('respuesta')||5,campo('tolerancia')||null])
      break
    }
    case 'aviso':
    case 'terminos': {
      const args = [negocio,usuario,campo('version'),campo('texto')]
      entidad = accion === 'aviso'
        ? await escribir('SELECT publish_privacy_notice($1,$2,$3,$5,$4) AS id',[...args,campo('resumen')])
        : await escribir('SELECT publish_terms($1,$2,$3,$4) AS id',args)
      break
    }
    case 'publicacion':
      entidad = await escribir('UPDATE tenants SET is_published=$2 WHERE id=$1 RETURNING id',[negocio,activo])
      if (activo && !(await db.query('SELECT app.tenant_is_public($1) AS listo',[negocio])).rows[0].listo)
        throw new ErrorPanel('Completa la identidad, publica aviso y términos y asigna un servicio activo a un profesional activo con horario.')
      break
    case 'servicio': {
      const args = [negocio,nombre,campo('descripcion'),campo('duracion'),centavos(campo('precio')),
        centavos(campo('costo')),campo('color'),activo]
      entidad = id
        ? await escribir(`UPDATE services SET name=$2,description=$3,duration_minutes=$4,price_cents=$5,
            supplies_cost_cents=$6,color=$7,is_active=$8 WHERE tenant_id=$1 AND id=$9 RETURNING id`,[...args,id])
        : await escribir(`INSERT INTO services(tenant_id,name,description,duration_minutes,price_cents,supplies_cost_cents,color,is_active)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8) RETURNING id`,args)
      break
    }
    case 'borrar_servicio':
      await db.query('DELETE FROM professional_services WHERE tenant_id=$1 AND service_id=$2',[negocio,id])
      await escribir('DELETE FROM services WHERE tenant_id=$1 AND id=$2 RETURNING id',[negocio,id])
      break
    case 'profesional': {
      if (id && !activo && (await db.query(`SELECT FROM appointments WHERE tenant_id=$1 AND professional_id=$2
        AND ends_at>now() AND status IN ('pendiente_pago','pendiente','confirmada') LIMIT 1`,[negocio,id])).rowCount)
        throw new ErrorPanel('Reasigna o cancela las citas activas antes de desactivar al profesional.')
      const args = [negocio,nombre,campo('color'),centavos(campo('comision'),true),activo]
      entidad = id
        ? await escribir(`UPDATE professionals SET display_name=$2,color=$3,commission_pct_bp=$4,is_active=$5
            WHERE tenant_id=$1 AND id=$6 RETURNING id`,[...args,id])
        : await escribir(`INSERT INTO professionals(tenant_id,display_name,color,commission_pct_bp,is_active)
            VALUES($1,$2,$3,$4,$5) RETURNING id`,args)
      await db.query('DELETE FROM professional_services WHERE tenant_id=$1 AND professional_id=$2',[negocio,entidad])
      for (const servicio of datos.getAll('servicio')) {
        const comision = campo(`porcentaje-${servicio}`)
        await db.query(`INSERT INTO professional_services(tenant_id,professional_id,service_id,commission_pct_bp)
          VALUES($1,$2,$3,$4)`,[negocio,entidad,servicio,comision ? centavos(comision,true) : null])
      }
      break
    }
    case 'horario':
      entidad = await escribir(`INSERT INTO professional_schedules(tenant_id,professional_id,weekday,start_time,end_time)
        VALUES($1,$2,$3,$4,$5) RETURNING id`,[negocio,campo('profesional'),campo('dia'),campo('inicio'),campo('fin')])
      break
    case 'quitar_horario':
      await escribir('DELETE FROM professional_schedules WHERE tenant_id=$1 AND id=$2 RETURNING id',[negocio,id])
      break
    case 'bloqueo':
    case 'cierre': {
      const cierre = accion === 'cierre'
      const profesional = cierre ? null : campo('profesional')
      const { rows: citas } = await db.query(`SELECT a.id,a.service_name AS servicio,c.name AS cliente,
          to_char(a.starts_at AT TIME ZONE $4,'DD/MM/YYYY HH24:MI') AS hora
        FROM appointments a JOIN clients c ON c.id=a.client_id
        WHERE a.tenant_id=$1 AND ($2::uuid IS NULL OR a.professional_id=$2)
          AND a.status IN ('pendiente_pago','pendiente','confirmada')
          AND a.ends_at>($3::timestamp AT TIME ZONE $4)
          AND a.starts_at<(($5::timestamp + CASE WHEN $2 IS NULL THEN interval '1 day' ELSE interval '0' END) AT TIME ZONE $4)
        ORDER BY a.starts_at,a.id`,[negocio,profesional,campo('inicio'),local.timezone,campo('fin')])
      const confirmacion = huella(JSON.stringify([citas,profesional,campo('inicio'),campo('fin')]))
      if (citas.length && campo('confirmacion') !== confirmacion) return { citas, confirmacion }
      const args = [negocio,campo('inicio'),campo('fin'),campo('motivo'),usuario]
      entidad = cierre
        ? await escribir(`INSERT INTO tenant_closures(tenant_id,start_date,end_date,reason,created_by_user_id)
            VALUES($1,$2,$3,$4,$5) RETURNING id`,args)
        : await escribir(`INSERT INTO professional_blocks(tenant_id,starts_at,ends_at,reason,created_by_user_id,professional_id)
            VALUES($1,$2::timestamp AT TIME ZONE $7,$3::timestamp AT TIME ZONE $7,$4,$5,$6) RETURNING id`,[...args,profesional,local.timezone])
      break
    }
    case 'quitar_bloqueo':
      await escribir('DELETE FROM professional_blocks WHERE tenant_id=$1 AND id=$2 RETURNING id',[negocio,id])
      break
    case 'quitar_cierre':
      await escribir('DELETE FROM tenant_closures WHERE tenant_id=$1 AND id=$2 RETURNING id',[negocio,id])
      break
    case 'invitar': {
      entidad = randomUUID()
      const perfil = campo('rol')
      await db.query('SELECT app.invitar($1,$2,$3,$4,$5)',[entidad,huella(enlace(entidad,'invite')),
        campo('correo').toLowerCase(),perfil,perfil === 'profesional' ? campo('profesional')||null : null])
      break
    }
    case 'revocar':
      await escribir(`UPDATE invitations SET revoked_at=now() WHERE tenant_id=$1 AND id=$2
        AND accepted_at IS NULL AND revoked_at IS NULL RETURNING id`,[negocio,id])
      break
    case 'desactivar':
      if ((await db.query(`SELECT FROM memberships WHERE id=$1 AND role='dueno' AND
        (SELECT count(*) FROM memberships WHERE tenant_id=$2 AND role='dueno' AND is_active)=1`,[id,negocio])).rowCount)
        throw new ErrorPanel('Debe quedar al menos un dueño activo.')
      await escribir(`UPDATE memberships SET is_active=false WHERE tenant_id=$1 AND id=$2 AND is_active RETURNING id`,[negocio,id])
      break
    default: throw new ErrorPanel('Acción desconocida.',400)
  }
  if (['aviso','terminos','servicio'].includes(accion) && (await db.query(`SELECT FROM tenants WHERE id=$1
    AND online_payment_enabled AND (NOT app.documentos_pago(id) OR EXISTS(SELECT FROM services WHERE is_active AND price_cents=0))`,[negocio])).rowCount)
    throw new ErrorPanel('Con pagos activos, conserva la política de reembolso, la mención a Mercado Pago y precios mayores a cero.')
  await db.query(`SELECT write_audit_log($1,'usuario',$2,$3,'panel',$4)`,[negocio,usuario,`panel.${accion}`,entidad])
  return { guardado: true }
}
