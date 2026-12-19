import { buscar, cuenta, procesar, reembolsar, type Base } from '../lib/mercado.ts'

const texto = (e:unknown) => e instanceof Error ? e.message : 'Error de proveedor'

export async function pagos(db:Base,conciliar=true) {
  await db.query('SELECT expire_payment_holds()')
  const avisos=await db.query(`WITH lote AS (SELECT negocio,pago,intentos FROM app.avisos_mp
    WHERE estado='pendiente' AND proximo<=now() AND intentos<6
    ORDER BY proximo LIMIT 20 FOR UPDATE SKIP LOCKED)
    UPDATE app.avisos_mp a SET intentos=a.intentos+1,proximo=now()+interval '1 minute',actualizado_at=now()
      FROM lote l WHERE a.negocio=l.negocio AND a.pago=l.pago
      RETURNING a.negocio,a.pago,a.intentos`)
  for (const a of avisos.rows) {
    try {
      const resultado=await procesar(db,a.negocio,a.pago,await cuenta(db,a.negocio,true))
      // Si el evento ya quedó persistido (aunque haya devuelto error), webhook_events
      // es quien lo reintenta; el aviso solo cubre fallos previos a su persistencia.
      await db.query('DELETE FROM app.avisos_mp WHERE negocio=$1 AND pago=$2 AND intentos=$3',[a.negocio,a.pago,a.intentos])
      if (resultado==='error') console.error(JSON.stringify({evento:'pago.aviso_derivado',intento:a.intentos}))
      else console.log(JSON.stringify({evento:'pago.aviso_procesado'}))
    } catch (e) {
      await db.query('SELECT app.fallar_aviso_mp($1,$2,$3,$4)',[a.negocio,a.pago,a.intentos,texto(e)])
      console.error(JSON.stringify({evento:'pago.aviso_pendiente',intento:a.intentos,agotado:a.intentos>=6}))
    }
  }
  const eventos=await db.query('SELECT * FROM claim_webhook_batch()')
  for (const e of eventos.rows) {
    try {
      const {rows:[r]}=await db.query('SELECT process_webhook_event($1,$2,$3,$4,$5,true) resultado',
        [e.provider,e.provider_event_id,e.event_type,e.tenant_id,e.payload])
      if (r.resultado==='error') console.error(JSON.stringify({evento:'webhook.error',tipo:e.event_type}))
      else console.log(JSON.stringify({evento:'webhook.'+r.resultado,tipo:e.event_type}))
    } catch (err) {
      await db.query('SELECT app.fallar_webhook_event($1,$2,$3)',[e.provider,e.provider_event_id,texto(err)])
      console.error(JSON.stringify({evento:'webhook.excepcion',tipo:e.event_type}))
    }
  }
  const lote=await db.query('SELECT * FROM claim_refund_batch()')
  for (const r of lote.rows) {
    try {
      const c=await cuenta(db,r.tenant_id,true)
      const {rows:[v]}=await db.query('SELECT app.vendedor_reembolso($1) vendedor',[r.payment_id])
      if (v.vendedor!==c.vendedor) throw new Error('Revisa la conexión original')
      const referencia=await reembolsar(c,r.provider_payment_id,r.payment_id,r.amount_cents)
      const {rows:[completo]}=await db.query('SELECT complete_refund($1,$2) completo',[r.payment_id,referencia])
      if (completo.completo) console.log(JSON.stringify({evento:'pago.reembolso_completado'}))
      else console.log(JSON.stringify({evento:'pago.reembolso_ya_resuelto'}))
    } catch (e) {
      const {rows:[f]}=await db.query('SELECT fail_refund($1,$2) fallo',[r.payment_id,r.intento])
      console.error(JSON.stringify({evento:'pago.reembolso_pendiente',intento:r.intento,reprogramado:Boolean(f?.fallo)}))
    }
  }
  if (!conciliar) return
  await db.query('SELECT purge_expired_oauth_states()')
  const pendientes=await db.query('SELECT * FROM app.conciliar()')
  for (const a of pendientes.rows) {
    try {
      const c=await cuenta(db,a.negocio,true)
      if (a.vendedor!==c.vendedor) continue
      for (const id of await buscar(c,a.cita)) {
        try {
          const resultado=await procesar(db,a.negocio,id,c)
          if (resultado==='error') console.error(JSON.stringify({evento:'pago.conciliacion_pendiente',motivo:'Webhook pendiente de reintento'}))
        }
        catch (e) { console.error(JSON.stringify({evento:'pago.conciliacion_pendiente',motivo:texto(e)})) }
      }
    } catch (e) {console.error(JSON.stringify({evento:'pago.conciliacion_pendiente',motivo:texto(e)}))}
  }
}
