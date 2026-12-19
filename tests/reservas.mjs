import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'

export async function probarReservas({sql,post,origen,servicio,profesional,guardar}) {
  const slug = 'estudio-mar'
  const base = `${origen}/b/${slug}`
  const pagina = await fetch(base)
  assert.equal(pagina.status,200)
  const html = await pagina.text()
  for (const texto of ['Corte','175.50','IVA incluido','LocalBusiness']) assert.ok(html.includes(texto),texto)
  for (const ruta of ['/terminos','/aviso-de-privacidad','/reservar?servicio='+servicio,'/social'])
    assert.equal((await fetch(base+ruta)).status,200,ruta)
  assert.equal((await fetch(`${origen}/b/no-existe`)).status,404)
  assert.ok((await (await fetch(origen+'/sitemap.xml')).text()).includes(base))
  const api = datos => post('/api/reservas',datos)
  const fecha = sql(`SELECT (date_trunc('week',now() AT TIME ZONE 'America/Mexico_City')::date + 14)::text`)
  const consulta = {accion:'horarios',slug,servicio,fecha}
  const disponibles = async () => {
    const res = await api(consulta)
    assert.equal(res.status,200)
    return (await res.json()).horarios
  }
  assert.equal((await api({...consulta,profesional:randomUUID()})).status,400)
  const turnos = await disponibles()
  assert.equal(turnos.length,15)
  assert.equal(new Date(turnos[1].inicio)-new Date(turnos[0].inicio),900000)
  await guardar('bloqueo',{profesional,inicio:`${fecha}T13:00`,fin:`${fecha}T14:00`,motivo:'Descanso'})
  assert.equal((await disponibles()).length,11)
  const correo = `${randomUUID()}@example.invalid`
  const pedido = {accion:'reservar',slug,servicio,profesional,inicio:turnos[0].inicio,
    precio:'17550',minutos:'30',nombre:'Cliente demo',correo,telefono:'+52 55 3333 2222',aviso:'1',terminos:'1'}
  assert.equal((await api({...pedido,aviso:''})).status,400)
  assert.equal((await api({...pedido,precio:'1'})).status,400)
  const intentos = await Promise.all([api(pedido),api({...pedido,telefono:'5544445555'})])
  assert.deepEqual(intentos.map(r=>r.status).sort(),[200,409])
  const exito = await intentos.find(r=>r.ok).json()
  assert.equal(exito.estado,'confirmada')
  assert.equal(sql("SELECT count(*) FROM appointments WHERE origin='en_linea'"),'1')
  assert.equal(sql("SELECT count(*) FROM email_outbox WHERE template='confirmacion_cita'"),'1')
  assert.equal((await disponibles())[0].inicio,turnos[2].inicio)
  const token = exito.enlace.split('#')[1]
  const correoCita = async (asunto,destino=correo) => {
    await import(`../apps/web/scripts/correos.ts?${randomUUID()}`)
    const buzón = 'http://localhost:8025/api/v1'
    const mensajes = (await (await fetch(`${buzón}/messages`)).json()).messages
    const aviso = mensajes.find(m=>m.To[0].Address===destino && m.Subject.startsWith(asunto))
    assert.ok(aviso,asunto)
    return (await (await fetch(`${buzón}/message/${aviso.ID}`)).json()).Text
  }
  const comprobante = await correoCita('Cita confirmada')
  assert.ok(comprobante.includes(exito.enlace))
  assert.ok(comprobante.includes('175.50'))
  assert.equal((await api({accion:'ver',token})).status,200)
  assert.equal((await api({accion:'reprogramar',token,inicio:turnos[14].inicio})).status,409)
  assert.equal((await api({accion:'reprogramar',token,inicio:turnos[5].inicio})).status,200)
  assert.equal((await disponibles())[0].inicio,turnos[0].inicio)
  assert.ok((await correoCita('Cita reprogramada')).includes(exito.enlace))
  assert.equal((await api({accion:'cancelar',token})).status,400)
  assert.equal((await api({accion:'cancelar',token,motivo:'Cambio de planes'})).status,200)
  assert.equal((await api({accion:'ver',token})).status,404)
  assert.equal((await disponibles()).length,11)
  await correoCita('Cita cancelada')
  sql(`UPDATE tenants SET manual_approval=true WHERE slug='estudio-mar'`)
  const telefono = sql("SELECT phone_normalized FROM clients WHERE name='Cliente demo'")
  const nuevoCorreo = `${randomUUID()}@example.invalid`
  const pendiente = await api({...pedido,telefono,nombre:'Otro nombre',correo:nuevoCorreo})
  assert.equal(pendiente.status,200)
  const solicitud = await pendiente.json()
  assert.equal(solicitud.estado,'pendiente')
  assert.ok((await correoCita('Solicitud recibida',nuevoCorreo)).includes(solicitud.enlace))
  assert.equal(sql("SELECT count(*) FROM clients WHERE name='Cliente demo'"),'1')
  assert.equal(sql("SELECT count(*) FROM email_outbox WHERE template='confirmacion_cita'"),'1')
  assert.equal((await api({...pedido,telefono:'+52 '+telefono,inicio:turnos[2].inicio})).status,429)
  assert.equal((await disponibles())[0].inicio,turnos[2].inicio)
  sql(`INSERT INTO appointments(tenant_id,client_id,professional_id,service_id,status,origin,starts_at,ends_at,
      service_name,duration_minutes,list_price_cents,privacy_notice_version,consent_at,terms_version,terms_accepted_at,
      created_by_user_id,confirmed_at)
    SELECT tenant_id,client_id,professional_id,service_id,status,origin,
      now()-i*interval '1 hour',now()-i*interval '1 hour'+interval '30 minutes',
      service_name,duration_minutes,list_price_cents,privacy_notice_version,consent_at,terms_version,terms_accepted_at,
      created_by_user_id,confirmed_at
    FROM appointments CROSS JOIN generate_series(1,10000) i WHERE origin='manual'`)
  sql('ANALYZE appointments')
  const inicio = performance.now()
  assert.equal((await disponibles()).length,9)
  const ms = Math.round(performance.now()-inicio)
  console.log(`Disponibilidad HTTP con 10,000 citas históricas: ${ms} ms.`)
  assert.ok(ms<500)
  const enlacePendiente = solicitud.enlace.split('#')[1]
  assert.equal((await api({accion:'reprogramar',token:enlacePendiente,inicio:turnos[3].inicio})).status,200)
  assert.ok((await correoCita('Cita reprogramada',nuevoCorreo)).includes('Pendiente de aprobación'))
  console.log('Sitio, disponibilidad, exclusión concurrente, comprobante y gestión de cita correctos.')
}
