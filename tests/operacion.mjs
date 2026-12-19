import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'

export async function probarOperacion({sql,origen,servicio,profesional,guardar,dueno,otro,cambiar,post}) {
  const fecha = sql(`SELECT (date_trunc('week',now() AT TIME ZONE 'America/Mexico_City')::date+21)::text`)
  const ver = async (vista,cookie=dueno)=>{
    const res = await fetch(`${origen}/panel?vista=${vista}`,{headers:{cookie}})
    const html = await res.text()
    assert.equal(res.status,200,vista)
    assert.ok(!html.includes('NEXT_HTTP_ERROR_FALLBACK')&&!html.includes('Error: An error occurred'),vista)
    return html
  }
  const datos = {fecha,servicio,profesional}
  const turnos = await guardar('turnos',datos)
  assert.equal(turnos.turnos.length,15)
  const correo = `${randomUUID()}@example.invalid`
  const manual = {...datos,telefono:'5530001000',nombre:'Prueba mostrador',hora:'10:07',correo,informado:'1',pendiente:'1'}
  await guardar('nueva_cita',{...manual,informado:''},422)
  await guardar('nueva_cita',{...manual,profesional:''})
  await guardar('nueva_cita',manual,409)
  const id = sql("SELECT id FROM appointments WHERE origin='manual' AND status='pendiente'")
  assert.ok(id)
  assert.equal((await guardar('buscar_cliente',{telefono:manual.telefono})).cliente.name,manual.nombre)
  await cambiar(otro,'confirmar',{id},404)
  await guardar('confirmar',{id})
  await guardar('confirmar',{id},409)
  await guardar('inasistencia',{id},409)
  await guardar('cobrar',{id,metodo:'tarjeta'},409)
  await guardar('mover',{id,fecha,hora:'14:00'},409)
  await guardar('mover',{id,fecha,hora:'11:00'})
  for (const periodo of ['dia','semana']) assert.match(await ver(`agenda&fecha=${fecha}&periodo=${periodo}`),/Prueba mostrador/)
  assert.match(await ver('clientes&buscar=553000'),/Prueba mostrador/)
  assert.match(await ver('clientes&cliente='+sql(`SELECT client_id FROM appointments WHERE id='${id}'`)),/Corte/)
  await import(`../apps/web/scripts/correos.ts?${randomUUID()}`)
  assert.equal(sql(`SELECT count(*) FROM email_outbox WHERE appointment_id='${id}' AND status='enviado'`),'1')
  await guardar('cancelar_cita',{id,motivo:'Solicitud del cliente'})
  assert.equal(sql(`SELECT status FROM appointments WHERE id='${id}'`),'cancelada')
  const pasada = sql("SELECT id FROM appointments WHERE origin='manual' AND starts_at<now() ORDER BY starts_at DESC LIMIT 1")
  const cobro = {id:pasada,metodo:'efectivo',descuento:'5.50',propina:'12.50'}
  await guardar('cobrar',{...cobro,descuento:'176'},422)
  await guardar('cobrar',{...cobro,metodo:'pago_en_linea'},422)
  const intentos = await Promise.all([1,2].map(()=>post('/api/panel',{accion:'cobrar',...cobro},dueno)))
  assert.deepEqual(intentos.map(r=>r.status).sort(),[200,409])
  assert.equal(sql('SELECT charged_amount_cents,commission_cents,tip_cents FROM transactions'),'17000|3145|1250')
  const tx = sql('SELECT id FROM transactions')
  await guardar('cancelar_cobro',{id:tx,motivo:'no'},422)
  await guardar('cancelar_cobro',{id:tx,motivo:'Error de captura'})
  assert.equal(sql(`SELECT status FROM appointments WHERE id='${pasada}'`),'confirmada')
  await guardar('cobrar',{...cobro,metodo:'tarjeta'})
  await guardar('venta',{concepto:'Champú',precio:'85.75',metodo:'tarjeta',profesional})
  const hoy = sql("SELECT (now() AT TIME ZONE 'America/Mexico_City')::date")
  const gasto = {categoria:'insumos',fecha:hoy,monto:'38.25',descripcion:'Insumo reservado'}
  await guardar('gasto',{...gasto,fecha:'2099-01-01'},422)
  await guardar('gasto',gasto)
  const libro = await ver('movimientos')
  assert.match(libro,/255\.75/)
  assert.match(libro,/Insumo reservado/)
  assert.match(await ver('auditoria&accion=cobrar'),/panel.cobrar/)
  const csv = cookie=>fetch(origen+'/api/movimientos',{headers:{cookie}})
  const archivo = await (await csv(dueno)).text()
  assert.match(archivo,/Champú/)
  assert.match(archivo,/Error de captura/)
  assert.ok(!(await (await csv(otro)).text()).includes('Champú'))
  await guardar('cancelar_gasto',{id:sql('SELECT id FROM expenses'),motivo:'Captura duplicada'})
  console.log('Agenda, cliente, cobro concurrente, reversión, ventas, gastos, actividad y CSV correctos.')
  return async (cookie,rol)=>{
    await cambiar(cookie,'gasto',gasto,403)
    await cambiar(cookie,'cancelar_cobro',{id:tx,motivo:'No autorizado'},403)
    assert.equal((await csv(cookie)).status,403)
    if (rol==='recepcion') {
      const libro = await ver('movimientos',cookie)
      assert.match(libro,/Champú/)
      assert.ok(!libro.includes('Insumo reservado'))
      const resultado = await cambiar(cookie,'nueva_cita',{...datos,hora:'12:00',nombre:'Sin correo',telefono:'5511118888',informado:'1'})
      assert.equal(resultado.sinCorreo,true)
      await cambiar(cookie,'venta',{concepto:'Jabón',precio:'22.50',metodo:'efectivo'})
    } else {
      const ajena = sql(`WITH p AS (INSERT INTO professionals(tenant_id,display_name)
        SELECT tenant_id,'Profesional independiente' FROM services RETURNING id,tenant_id),
        cita AS (INSERT INTO appointments(tenant_id,client_id,professional_id,service_id,status,origin,starts_at,ends_at,
          service_name,duration_minutes,list_price_cents,privacy_notice_version,consent_at,terms_version,terms_accepted_at,
          created_by_user_id,confirmed_at)
        SELECT p.tenant_id,a.client_id,p.id,a.service_id,'confirmada','manual',now()-interval '2 hours',
          now()-interval '90 minutes','Servicio privado',30,100,'1',now(),'1',now(),a.created_by_user_id,now()
          FROM p JOIN appointments a USING(tenant_id) WHERE a.origin='manual' LIMIT 1 RETURNING id)
        SELECT id FROM cita`)
      await cambiar(cookie,'inasistencia',{id:ajena},404)
      await cambiar(cookie,'cobrar',cobro,403)
      await cambiar(cookie,'buscar_cliente',{telefono:manual.telefono},403)
      const agenda = await ver('agenda&fecha='+fecha,cookie)
      assert.match(agenda,/Prueba mostrador/)
      assert.ok(!agenda.includes('Cobrar y completar'))
      const falta = sql("SELECT id FROM appointments WHERE status='confirmada' AND starts_at<now() LIMIT 1")
      await cambiar(cookie,'inasistencia',{id:falta})
      assert.equal(sql(`SELECT status FROM appointments WHERE id='${falta}'`),'no_show')
    }
  }
}
