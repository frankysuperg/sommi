import assert from 'node:assert/strict'
import {execFileSync, spawn} from 'node:child_process'
import {randomBytes,randomUUID} from 'node:crypto'
import {loadEnvFile} from 'node:process'
import {createInterface} from 'node:readline'

loadEnvFile('apps/web/.env.local')
const origen = 'http://localhost:3217'
const base = `sommi_prueba_${randomUUID().replaceAll('-','')}`
const docker = (...args) => execFileSync('docker',['compose','exec','-T','db',...args],{encoding:'utf8'})
const sql = consulta => docker('psql','-XAt','-U','postgres','-d',base,'-c',consulta).trim()
const clave = 'Demo.Sommi.2026'
const post = (ruta,datos,cookie='') => fetch(origen+ruta,{method:'POST',headers:{origin:origen,cookie},body:new URLSearchParams(datos)})
async function entrar(correo) {
  const res = await post('/api/acceso/entrar',{correo,clave})
  assert.equal(res.status,200)
  return res.headers.get('set-cookie').split(';')[0]
}
async function cambiar(cookie,accion,datos,estado=200) {
  const res = await post('/api/panel',{accion,...datos},cookie)
  const respuesta = await res.json()
  assert.equal(res.status,estado,`${accion}: ${res.status} ${respuesta.mensaje}`)
  return respuesta
}
async function aceptar(correo) {
  await import(`../apps/web/scripts/correos.ts?${randomUUID()}`)
  const api = 'http://localhost:8025/api/v1'
  const mensajes = await (await fetch(`${api}/messages`)).json()
  const mensaje = mensajes.messages.find(m => m.To[0].Address === correo)
  assert.ok(mensaje,'No se encontró la invitación en Mailpit')
  const detalle = await (await fetch(`${api}/message/${mensaje.ID}`)).json()
  const token = detalle.Text.match(/invitacion#([\w-]{43})/)?.[1]
  assert.ok(token)
  const datos = {nombre:'Prueba',clave,token,aviso_privacidad:'demo-1'}
  assert.equal((await post('/api/acceso/invitacion',datos)).status,400)
  datos.terminos_plataforma = 'demo-1'
  assert.equal((await post('/api/acceso/invitacion',datos)).status,200)
  assert.equal((await post('/api/acceso/invitacion',datos)).status,400)
  return entrar(correo)
}

let servidor
docker('createdb','-U','postgres','-O','app_migrator',base)
try {
  process.env.SOMMI_BASE_LOCAL=base
  process.env.APP_ORIGIN=origen
  process.env.MP_MODO='local'
  process.env.MP_LOCAL_KEY=randomBytes(32).toString('hex')
  process.env.MP_FIRMA_LOCAL=randomBytes(32).toString('hex')
  process.env.RESERVAS_POR_HORA='1000'
  process.env.RESERVAS_ACTIVAS_POR_TELEFONO='1'
  for (const variable of ['DATABASE_URL','WORKER_DATABASE_URL']) {
    const url = new URL(process.env[variable])
    url.pathname = base
    process.env[variable] = url.href
  }
  execFileSync('python',['packages/db/migrar.py','--base',base])
  await import('../apps/web/scripts/seed.ts')
  const correo = `${randomUUID()}@example.invalid`
  execFileSync(process.execPath,['apps/web/scripts/alta.ts','Estudio Mar','estudio-mar',correo,'5555555555'])
  execFileSync(process.execPath,['apps/web/scripts/alta.ts','reenviar','estudio-mar',correo])
  assert.equal(sql('SELECT count(*) FROM invitations WHERE revoked_at IS NOT NULL'),'1')
  servidor=spawn(process.execPath,['node_modules/next/dist/bin/next','start','-H','localhost','-p','3217'],
    {cwd:'apps/web',stdio:['ignore','pipe','inherit']})
  for await (const linea of createInterface({input:servidor.stdout})) if (linea.includes('Ready')) break
  const dueno = await aceptar(correo)
  const otro = await entrar('norte@example.invalid')
  const guardar = (...args) => cambiar(dueno,...args)
  await guardar('publicacion',{activo:'on'},422)
  await guardar('negocio',{nombre:'Estudio Mar',slug:'estudio-mar',zona:'America/Mexico_City',
    color:'#112233',correo,telefono:'5555555555',razon:'Mar',rfc:'ABC010101AB1',direccion:'Local',
    ventana:'24',anticipo:'60',horizonte:'60',espera:'15'})
  await guardar('aviso',{version:'1',resumen:'Resumen',texto:'Aviso'})
  await guardar('terminos',{version:'1',texto:'Términos'})
  const corte = {nombre:'Corte',precio:'175.50',costo:'15',duracion:'30',color:'#2244aa',activo:'1'}
  await guardar('servicio',{...corte,precio:'12.345'},422)
  await guardar('servicio',corte)
  const servicio = sql("SELECT id FROM services WHERE name='Corte'")
  assert.equal(sql('SELECT price_cents FROM services'),'17550')
  await cambiar(otro,'servicio',{...corte,id:servicio},404)
  await guardar('profesional',{nombre:'Ana',color:'#112233',comision:'12.5',servicio,activo:'1',[`porcentaje-${servicio}`]:'18.5'})
  const profesional = sql('SELECT id FROM professionals')
  assert.equal(sql('SELECT commission_pct_bp FROM professional_services'),'1850')
  const turno = {profesional,dia:'1',inicio:'10:00',fin:'14:00'}
  await guardar('horario',turno)
  await guardar('horario',turno,409)
  await guardar('publicacion',{activo:'1'})
  assert.equal(sql('SELECT count(*) FROM storefront'),'1')
  sql(`WITH cliente AS (
    INSERT INTO clients(tenant_id,name,phone_normalized)
      SELECT tenant_id,'Cliente de prueba','5555555555' FROM services RETURNING id,tenant_id
    )
    INSERT INTO appointments(tenant_id,client_id,professional_id,service_id,status,origin,starts_at,ends_at,
      service_name,duration_minutes,list_price_cents,privacy_notice_version,consent_at,terms_version,terms_accepted_at,
      created_by_user_id,confirmed_at)
    SELECT c.tenant_id,c.id,p.id,s.id,'confirmada','manual','2090-06-10 10:00-06','2090-06-10 10:30-06',
      s.name,30,s.price_cents,'1',now(),'1',now(),m.user_id,now()
      FROM cliente c JOIN memberships m USING(tenant_id) JOIN professionals p USING(tenant_id) JOIN services s USING(tenant_id)`)
  const cierre = {inicio:'2090-06-10',fin:'2090-06-10',motivo:'Descanso'}
  const aviso = await guardar('cierre',cierre)
  assert.equal(aviso.citas.length,1)
  assert.equal(sql('SELECT count(*) FROM tenant_closures'),'0')
  await guardar('cierre',{...cierre,confirmacion:aviso.confirmacion})
  assert.equal(sql('SELECT status FROM appointments'),'confirmada')
  assert.equal(sql('SELECT count(*) FROM tenant_closures'),'1')
  await guardar('profesional',{id:profesional,nombre:'Ana',comision:'12',color:'#123456'},422)
  await guardar('borrar_servicio',{id:servicio},409)
  for (const vista of ['inicio','servicios','profesionales','documentos','equipo','bloqueos','negocio']) {
    const res = await fetch(`${origen}/panel?vista=${vista}`,{headers:{cookie:dueno}})
    assert.equal(res.status,200,vista)
    assert.match(await res.text(),/Estudio Mar/)
  }
  console.log('Alta asistida, documentos, catálogo, horarios y publicación correctos.')
  const { probarReservas } = await import('./reservas.mjs')
  await probarReservas({sql,post,origen,servicio,profesional,guardar})
  const { probarOperacion } = await import('./operacion.mjs')
  const probarRol = await probarOperacion({sql,origen,servicio,profesional,guardar,dueno,otro,cambiar,post})
  for (const rol of ['recepcion','profesional']) {
    const email = `${randomUUID()}@example.invalid`
    await guardar('invitar',{correo:email,rol,profesional})
    const acceso = await aceptar(email)
    await probarRol(acceso,rol)
    await cambiar(acceso,'servicio',corte,403)
    for (const accion of ['conectar_mp','activar_pago','desactivar_pago','desconectar_mp','reintentar_reembolso'])
      await cambiar(acceso,accion,{},403)
    await cambiar(acceso,'bloqueo',{profesional,inicio:'2030-04-05T10:00',fin:'2030-04-05T12:00',motivo:'Ausencia'},rol==='recepcion'?200:403)
    const id = sql(`SELECT id FROM memberships WHERE role='${rol}'`)
    await guardar('desactivar',{id})
    await cambiar(acceso,'servicio',corte,401)
  }
  console.log('Invitaciones, permisos y baja inmediata correctos.')
  const {probarPagos}=await import('./pagos.mjs')
  await probarPagos({sql,post,origen,servicio,profesional,guardar,dueno,otro})
} finally {
  servidor?.kill()
  docker('dropdb','--force','-U','postgres',base)
}
