import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {conectar} from '../packages/db/src/index.ts'
import {almacen,firma,urlAviso} from '../apps/web/lib/mercado.ts'
import {pagos} from '../apps/web/scripts/pagos.ts'

export async function probarPagos({sql,post,origen,servicio,profesional,guardar,dueno,otro}) {
  const slug='estudio-mar'
  const negocio=sql(`SELECT id FROM tenants WHERE slug='${slug}'`)
  const ver=async (ruta,cookie=dueno)=>{
    const res=await fetch(origen+ruta,{headers:{cookie}})
    assert.equal(res.status,200)
    return res.text()
  }
  const panel='/panel?vista=pagos'
  const {redireccion}=await guardar('conectar_mp',{})
  const conectarMP=cookie=>fetch(redireccion,{headers:{cookie},redirect:'manual'})
  assert.equal((await conectarMP(otro)).status,403)
  assert.match((await conectarMP(dueno)).headers.get('location'),/conexion=lista/)
  assert.equal((await conectarMP(dueno)).status,403)
  await guardar('activar_pago',{espera:15},422)
  await guardar('aviso',{version:'2',resumen:'Aviso',texto:'Mercado Pago procesa los datos financieros.'})
  await guardar('activar_pago',{espera:15},422)
  await guardar('terminos',{version:'2',texto:'Cancelación a tiempo con reembolso total.'})
  await guardar('activar_pago',{espera:15})
  await guardar('terminos',{version:'3',texto:'Sin política'},422)
  assert.match(await ver(panel),/Cuenta conectada/)

  async function api(accion,datos,esperado=200) {
    const res=await post('/api/reservas',{accion,...datos})
    const r=await res.json()
    assert.equal(res.status,esperado,`${accion}: ${res.status} ${r.mensaje}`)
    return r
  }
  const fecha=sql(`SELECT date_trunc('week',now() AT TIME ZONE 'America/Mexico_City')::date+28`)
  const {horarios}=await api('horarios',{slug,servicio,profesional,fecha})
  const pedido={slug,servicio,profesional,inicio:horarios[0].inicio,nombre:'Cliente de pago',precio:17550,
    minutos:30,telefono:'5580000000',correo:'pago@example.invalid',aviso:'2',terminos:'2',politica:'2',financiero:'si',espera:15}
  for (const campo of ['politica','financiero']) await api('reservar',{...pedido,[campo]:''},400)
  const estado=token=>api('estado_pago',{token})
  let numero=0
  async function reservar(i) {
    const correo=`${randomUUID()}@example.invalid`
    const r=await api('reservar',{...pedido,correo,telefono:String(5580000000+ ++numero),inicio:horarios[i].inicio})
    assert.equal(r.estado,'pendiente_pago')
    assert.match(r.enlace,/^\/pago#[\w-]{43}$/)
    const token=r.enlace.split('#')[1]
    const id=sql(`SELECT appointment_id FROM email_outbox WHERE recipient_email='${correo}'`)
    assert.ok(id)
    assert.equal((await api('checkout',{token})).destino,'local')
    return {id,token,correo}
  }
  async function avisar(id,codigo=200) {
    const url=new URL(urlAviso(negocio))
    url.searchParams.set('data.id',id)
    if (codigo===403) url.searchParams.set('negocio',randomUUID())
    const req=randomUUID(),ts=String(Date.now())
    const res=await fetch(url,{method:'POST',headers:{'x-request-id':req,
      'x-signature':codigo===401?'':`ts=${ts},v1=${firma(id,req,ts)}`},
      body:JSON.stringify({type:'payment',data:{id:codigo===400?randomUUID():id}})})
    assert.equal(res.status,codigo)
  }
  const leer=async id=>JSON.parse(await almacen(r=>r.get(`mp:pago:${id}`)))
  const escribir=p=>almacen(r=>r.set(`mp:pago:${p.id}`,JSON.stringify(p),'EX',172800))
  const db=conectar(process.env.WORKER_DATABASE_URL)
  const ciclo=()=>pagos(db,false)
  const enviar=()=>import(`../apps/web/scripts/correos.ts?${randomUUID()}`)
  async function simular({token},resultado='approved') {
    await api('simular',{token,resultado})
    await ciclo()
    const r=await estado(token)
    assert.ok(r.referencia,JSON.stringify(r))
    return r.referencia
  }
  async function cambiar(p,status) {
    await escribir({...p,status})
    await avisar(p.id)
    await ciclo()
  }
  const transaccion=id=>sql(`SELECT status,charged_amount_cents,tip_cents FROM transactions WHERE appointment_id='${id}'`)
  const iniciar=(id,dias)=>sql(`UPDATE appointments SET starts_at=now()-interval '${dias} days',
    ends_at=now()-interval '${dias} days'+interval '30 minutes' WHERE id='${id}'`)
  try {
    const a=await reservar(0)
    await guardar('desconectar_mp',{},409)
    await simular(a,'rejected')
    assert.equal((await estado(a.token)).pago,'rechazado')
    await enviar()
    assert.equal(sql(`SELECT attempts FROM email_outbox WHERE appointment_id='${a.id}'`),'0')
    await api('checkout',{token:a.token})
    const ref=await simular(a)
    const pago=await leer(ref)
    assert.equal((await estado(a.token)).estado,'confirmada')
    for (const codigo of [401,403,400,200,200]) await avisar(ref,codigo)
    await ciclo()
    await cambiar(pago,'pending')
    await escribir(pago)
    assert.equal(transaccion(a.id),'activa|17550|0')
    assert.equal(sql(`SELECT attempts FROM webhook_events WHERE provider_event_id='mp:${ref}:aprobado'`),'1')
    assert.ok(!(await ver(panel,otro)).includes(ref))
    assert.ok((await ver('/api/movimientos')).includes(`"${ref}","6.14","169.36"`))
    assert.match(await ver('/panel?vista=movimientos'),/169\.36/)
    const tx=sql(`SELECT transaction_id FROM payments WHERE provider_payment_id='${ref}'`)
    await guardar('cancelar_cobro',{id:tx,motivo:'No procede'},404)
    await enviar()
    assert.equal(sql(`SELECT status FROM email_outbox WHERE appointment_id='${a.id}'`),'enviado')
    sql(`DELETE FROM email_outbox WHERE appointment_id='${a.id}'`)
    await api('cancelar',{token:a.token,motivo:'Cambio de planes'})
    await guardar('desconectar_mp',{},409)
    await escribir({...pago,status:'pending'})
    await ciclo()
    assert.equal((await estado(a.token)).reembolso,'fallido')
    assert.match(await ver(panel),/esperan una nueva confirmación/)
    sql(`UPDATE payment_refunds SET attempts=7,next_retry_at=now() WHERE status='fallido'`)
    await ciclo()
    assert.equal((await estado(a.token)).agotado,true)
    assert.match(await ver(panel),/Reintentar reembolso/)
    assert.equal((await db.query('SELECT * FROM claim_refund_batch()')).rowCount,0)
    await escribir(pago)
    const idReembolso=sql(`SELECT id FROM payment_refunds WHERE status='fallido'`)
    await guardar('reintentar_reembolso',{id:idReembolso})
    await guardar('reintentar_reembolso',{id:idReembolso},409)
    await enviar()
    const devuelto=await estado(a.token)
    assert.equal(devuelto.pago,'reembolsado')
    assert.equal(devuelto.reembolso_monto,17550)
    await avisar(ref)
    await ciclo()
    assert.equal((await leer(ref)).refunds.length,1)
    const buzon='http://localhost:8025/api/v1'
    const mensajes=(await (await fetch(`${buzon}/messages`)).json()).messages.filter(m=>m.To[0].Address===a.correo)
    for (const asunto of ['Cita confirmada','Reembolso confirmado']) {
      const m=mensajes.find(m=>m.Subject.startsWith(asunto))
      assert.ok(m,asunto)
      const {Text}=await (await fetch(`${buzon}/message/${m.ID}`)).json()
      assert.ok(Text.includes(ref)&&Text.includes('175.50'))
      if (asunto.startsWith('Reembolso')) assert.ok(Text.includes(devuelto.devolucion))
    }
    console.log('Conexión, consentimientos, rechazo, cobro, CSV y devolución por Mailpit correctos.')

    for (const ocupado of [false,true]) {
      const b=await reservar(2)
      const pendiente=await leer(await simular(b,'pending'))
      // Adelantar el reloj de este apartado únicamente en la base efímera.
      sql(`BEGIN; SET LOCAL session_replication_role=replica;
        UPDATE appointments SET hold_expires_at=now()-interval '1 second' WHERE id='${b.id}'; COMMIT`)
      await ciclo()
      assert.equal((await estado(b.token)).cancelacion,'pago_no_completado')
      assert.equal(sql(`SELECT count(*) FROM email_outbox WHERE appointment_id='${b.id}' AND template='cancelacion_cita'`),'0')
      const reemplazo=ocupado?await reservar(2):null
      await cambiar(pendiente,'approved')
      if (reemplazo) {
        assert.equal((await estado(b.token)).pago,'reembolsado')
        assert.equal(transaccion(b.id),'')
        await simular(reemplazo)
        iniciar(reemplazo.id,501)
        await guardar('inasistencia',{id:reemplazo.id})
        assert.equal(transaccion(reemplazo.id),'activa|17550|0')
      } else {
        assert.equal((await estado(b.token)).estado,'confirmada')
        iniciar(b.id,500)
        await guardar('cobrar',{id:b.id,metodo:'efectivo'},409)
        await guardar('completar_pagada',{id:b.id,propina:'12.50'})
        assert.equal(transaccion(b.id),'activa|17550|1250')
        await cambiar(pendiente,'charged_back')
        assert.equal(transaccion(b.id),'cancelada|17550|1250')
        assert.equal((await estado(b.token)).estado,'completada')
      }
    }
    const c=await reservar(6)
    const original=await leer(await simular(c))
    const duplicado={...original,id:randomUUID()}
    await cambiar(duplicado,'approved')
    assert.equal((await leer(duplicado.id)).status,'refunded')
    assert.equal((await estado(c.token)).duplicados[0].estado,'reembolsado')
    assert.equal(transaccion(c.id),'activa|17550|0')
    await guardar('cancelar_cita',{id:c.id,motivo:'Cierre del negocio'})
    await cambiar(original,'charged_back')
    assert.equal((await estado(c.token)).pago,'contracargo')
    assert.equal((await estado(c.token)).reembolso,'fallido')
    const ausente=randomUUID(),sinOrigen={...original,id:randomUUID()}
    await avisar(ausente)
    await cambiar(sinOrigen,'charged_back')
    assert.equal(sql(`SELECT count(*) FROM app.avisos_mp WHERE pago='${sinOrigen.id}'`),'0')
    for (let i=1;i<8;i++) {
      sql(`UPDATE app.avisos_mp SET proximo=now() WHERE estado='pendiente';
        UPDATE webhook_events SET next_retry_at=now() WHERE status='error' AND attempts<8`)
      await ciclo()
    }
    assert.equal(sql(`SELECT estado,intentos,proximo IS NULL FROM app.avisos_mp WHERE pago='${ausente}'`),'agotado|6|t')
    assert.equal(sql(`SELECT status,attempts,next_retry_at IS NULL FROM webhook_events
      WHERE provider_event_id='mp:${sinOrigen.id}:contracargo'`),'error|8|t')
    const alertas=await ver(panel)
    assert.match(alertas,/sin procesar tras agotar/)
    assert.match(alertas,/error definitivo/)
    await guardar('desconectar_mp',{})
    assert.equal(sql('SELECT count(*) FROM payment_account_secrets'),'0')
    assert.equal(sql(`SELECT online_payment_enabled FROM tenants WHERE id='${negocio}'`),'f')
    await avisar(ref)
    assert.equal(sql(`SELECT status FROM webhook_events WHERE provider_event_id='mp:${ref}:sin_cuenta'`),'ignorado')
    console.log('Vencimiento, pagos tardíos, propinas, inasistencia, duplicados, contracargos y alertas correctos.')
  } finally {await db.end()}
}
