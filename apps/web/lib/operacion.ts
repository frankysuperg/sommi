import { randomUUID } from 'node:crypto'
import type { PoolClient, Sesion } from '@sommi/db'
import { enlace, huella } from './claves'
import { centavos, comision, ErrorPanel, metodos } from './importes'

const propietarios = ['gasto','cancelar_gasto','cancelar_cobro']
export const operaciones = [...propietarios,'turnos','buscar_cliente','nueva_cita','confirmar','mover','cancelar_cita',
  'inasistencia','cobrar','venta','completar_pagada']

export async function operar(db:PoolClient,{negocio,usuario,rol}:Sesion,accion:string,campo:(k:string)=>string) {
  if ((rol==='profesional' && accion!=='inasistencia') || (rol!=='dueno' && propietarios.includes(accion)))
    throw new ErrorPanel('Tu rol no permite esta acción.',403)
  const id = campo('id')||null
  const motivo = campo('motivo')
  const telefono = campo('telefono').replace(/[\s()+.-]/g,'').replace(/^521?(?=\d{10}$)/,'')
  const persona = campo('profesional')||null
  const servicio = campo('servicio')||null
  const turnos = (hora:string|null,cita:string|null) => db.query(`SELECT profesional,nombre,
    to_char(inicio AT TIME ZONE t.timezone,'HH24:MI') hora,inicio FROM app.turnos_panel($1,$2,$3,$4,$5)
    CROSS JOIN tenants t WHERE t.id=$6`,[servicio,persona,campo('fecha'),cita,hora,negocio])
  if (accion==='turnos') return {turnos:(await turnos(null,id)).rows}
  if (accion==='buscar_cliente') {
    if (!/^\d{10}$/.test(telefono)) throw new ErrorPanel('Indica los 10 dígitos del teléfono.')
    const {rows} = await db.query('SELECT name,email FROM clients WHERE phone_normalized=$1',[telefono])
    return {cliente:rows[0]??null}
  }
  await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))',[negocio])
  const uno = async (sql:string,args:unknown[]) => {
    const {rows:[fila]} = await db.query(sql,args)
    if (!fila) throw new ErrorPanel('El registro no está disponible.',404)
    return fila
  }
  const local = await uno(`SELECT manual_approval,no_show_minutes,(now() AT TIME ZONE timezone)::date::text hoy
    FROM tenants WHERE id=$1 AND is_active`,[negocio])
  async function auditar(tipo:string,clave:string,datos:object={},antes:object|null=null) {
    await db.query(`SELECT write_audit_log($1,'usuario',$2,$3,$4,$5,$6,$7,$8)`,
      [negocio,usuario,`panel.${accion}`,tipo,clave,antes,datos,motivo||null])
  }
  async function historial(clave:string,anterior:string|null,estado:string,datos:object={}) {
    await db.query(`INSERT INTO appointment_status_history(tenant_id,appointment_id,from_status,to_status,actor,
      changed_by_user_id,reason_code,reason) VALUES($1,$2,$3,$4,'usuario',$5,$6,$7)`,
      [negocio,clave,anterior,estado,usuario,accion,motivo||null])
    await auditar('appointment',clave,{estado,...datos},{estado:anterior})
  }
  async function correo(clave:string,destino:string|null,plantilla:string) {
    if (!destino) return
    await db.query(`SELECT enqueue_email(tenant_id,id,$2,$3,jsonb_build_object('starts_at',starts_at),$4)
      FROM appointments WHERE id=$1 AND manage_token_hash IS NOT NULL
        AND (payment_policy_version IS NULL OR $3::notification_template='reprogramacion_cita')`,
      [clave,destino,plantilla,`cita:${clave}:${plantilla}:${plantilla==='reprogramacion_cita'?randomUUID():'panel'}`])
  }
  async function horario(cita:string|null) {
    if (!/^\d\d:\d\d$/.test(campo('hora'))) throw new ErrorPanel('Elige una hora válida.')
    const {rows:[t]} = await turnos(campo('hora'),cita)
    if (!t) throw new ErrorPanel('Horario no disponible. Revisa el turno, bloqueos, anticipación y duración.',409)
    return t
  }
  if (accion==='nueva_cita') {
    const email = campo('correo').toLowerCase()||null
    if (!campo('informado')) throw new ErrorPanel('Confirma que informaste al cliente del aviso y los términos.')
    if (!/^\d{10}$/.test(telefono) || !campo('nombre') || (email && !/^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$/.test(email)))
      throw new ErrorPanel('Revisa el nombre, teléfono y correo.')
    const t = await horario(null)
    const docs = await db.query(`SELECT p.version aviso,v.version terminos FROM privacy_notice_versions p
      JOIN terms_versions v USING(tenant_id) WHERE p.is_current AND v.is_current`)
    if (!docs.rowCount) throw new ErrorPanel('Publica el aviso y los términos antes de agendar.')
    const cliente = await uno(`INSERT INTO clients(tenant_id,name,phone_raw,phone_normalized,email,created_by_user_id)
      VALUES($1,$2,$3::text,$3::text::char(10),$4,$5) ON CONFLICT(tenant_id,phone_normalized) WHERE phone_normalized IS NOT NULL
      DO UPDATE SET email=coalesce(clients.email,excluded.email) RETURNING id`,
      [negocio,campo('nombre'),telefono,email,usuario])
    const clave = randomUUID()
    const estado = local.manual_approval && campo('pendiente')?'pendiente':'confirmada'
    await uno(`INSERT INTO appointments(id,tenant_id,client_id,professional_id,service_id,status,origin,starts_at,ends_at,
      service_name,duration_minutes,list_price_cents,supplies_cost_cents,privacy_notice_version,consent_at,
      terms_version,terms_accepted_at,created_by_user_id,confirmed_at,manage_token_hash,manage_token_expires_at)
      SELECT $1,tenant_id,$2,$3,id,$4::appointment_status,'manual',$5::timestamptz,$5::timestamptz+make_interval(mins=>duration_minutes),
        name,duration_minutes,price_cents,supplies_cost_cents,$6,now(),$7,now(),$8,
        CASE WHEN $4::appointment_status='confirmada' THEN now() END,$9::text,
        CASE WHEN $9::text IS NOT NULL THEN $5::timestamptz+make_interval(mins=>duration_minutes)+interval '30 days' END
      FROM services WHERE id=$10 RETURNING id`,[clave,cliente.id,t.profesional,estado,t.inicio,docs.rows[0].aviso,
        docs.rows[0].terminos,usuario,email?huella(enlace(clave,'manage')):null,servicio])
    await historial(clave,null,estado,{inicio:t.inicio,informado:true})
    await correo(clave,email,estado==='pendiente'?'solicitud_cita':'confirmacion_cita')
    return {guardado:true,fecha:campo('fecha'),sinCorreo:!email}
  }
  if (accion==='gasto') {
    const monto = centavos(campo('monto'))
    if (!monto || campo('fecha')>local.hoy) throw new ErrorPanel('Indica un gasto mayor a cero y una fecha no futura.')
    const gasto = await uno(`INSERT INTO expenses(tenant_id,category,expense_date,amount_cents,description,created_by_user_id)
      VALUES($1,$2,$3,$4,$5,$6) RETURNING id`,[negocio,campo('categoria'),campo('fecha'),monto,campo('descripcion'),usuario])
    await auditar('expense',gasto.id,{monto})
    return {guardado:true}
  }
  if (accion==='cancelar_gasto'||accion==='cancelar_cobro') {
    if (motivo.length<5) throw new ErrorPanel('Escribe un motivo de al menos cinco caracteres.')
    if (accion==='cancelar_gasto') {
      const g = await uno(`UPDATE expenses SET status='cancelado',cancelled_at=now(),cancelled_by_user_id=$2,
        cancellation_reason=$3 WHERE id=$1 AND status='activo' RETURNING id`,[id,usuario,motivo])
      await auditar('expense',g.id,{estado:'cancelado'},{estado:'activo'})
    } else {
      const tx = await uno(`UPDATE transactions SET status='cancelada',cancelled_at=now(),cancelled_by_user_id=$2,
        cancellation_actor='usuario',cancellation_reason_code='otro',cancellation_reason=$3
        WHERE id=$1 AND status='activa' AND payment_method<>'pago_en_linea' RETURNING id,appointment_id`,[id,usuario,motivo])
      if (tx.appointment_id) {
        await uno(`UPDATE appointments SET status='confirmada',completed_at=NULL WHERE id=$1 AND status='completada'
          RETURNING id`,[tx.appointment_id])
        await historial(tx.appointment_id,'completada','confirmada')
      }
      await auditar('transaction',tx.id,{estado:'cancelada'},{estado:'activa'})
    }
    return {guardado:true}
  }
  const venta = accion==='venta'
  const a = venta ? null : await uno(`SELECT a.*,c.email,now()>=a.starts_at iniciada,
    now()>=a.starts_at+make_interval(mins=>$2) tolerancia,coalesce(ps.commission_pct_bp,p.commission_pct_bp,0) puntos
    FROM appointments a JOIN clients c ON c.id=a.client_id JOIN professionals p ON p.id=a.professional_id
    LEFT JOIN professional_services ps ON ps.professional_id=p.id AND ps.service_id=a.service_id
    WHERE a.id=$1 FOR UPDATE OF a`,[id,local.no_show_minutes])
  const conflicto = () => new ErrorPanel('Esta acción no corresponde al estado u horario de la cita.',409)
  if (accion==='cobrar'||venta) {
    if (a && (a.status!=='confirmada'||!a.iniciada||a.payment_policy_version)) throw conflicto()
    if (venta && (id || campo('cita') || !campo('concepto'))) throw new ErrorPanel('La venta requiere concepto y no admite una cita.')
    if (venta && persona) await uno('SELECT id FROM professionals WHERE id=$1 AND is_active',[persona])
    if (!metodos.includes(campo('metodo'))) throw new ErrorPanel('Selecciona un método de pago presencial.')
    const precio = a?Number(a.list_price_cents):centavos(campo('precio'))
    const costo = a?Number(a.supplies_cost_cents):centavos(campo('costo')||'0')
    const descuento = centavos(campo('descuento')||'0')
    const propina = centavos(campo('propina')||'0')
    const neto = precio-descuento
    if (neto<0) throw new ErrorPanel('El descuento supera el precio de lista.')
    const puntos = a?.puntos??(persona?0:null)
    const pago = comision(neto,puntos??0)
    const tx = await uno(`INSERT INTO transactions(tenant_id,type,appointment_id,client_id,professional_id,
      payment_method,charged_at,list_amount_cents,discount_cents,charged_amount_cents,tip_cents,supplies_cost_cents,
      commission_cents,created_by_user_id) VALUES($1,$2,$3,$4,$5,$6,now(),$7,$8,$9,$10,$11,$12,$13) RETURNING id`,
      [negocio,venta?'venta_directa':'servicio',a?.id,a?.client_id,a?.professional_id??persona,campo('metodo'),
        precio,descuento,neto,propina,costo,pago,usuario])
    await db.query(`INSERT INTO transaction_lines(tenant_id,transaction_id,line_no,line_type,service_id,concept_name,
      quantity,unit_list_price_cents,discount_cents,supplies_cost_cents,professional_id,commission_pct_bp,commission_cents)
      VALUES($1,$2,1,$3,$4,$5,1,$6,$7,$8,$9,$10,$11)`,[negocio,tx.id,venta?'concepto':'servicio',a?.service_id,
        a?.service_name??campo('concepto'),precio,descuento,costo,a?.professional_id??persona,puntos,pago])
    if (a) {
      await db.query(`UPDATE appointments SET status='completada',completed_at=now() WHERE id=$1`,[a.id])
      await historial(a.id,a.status,'completada',{neto})
    }
    await auditar('transaction',tx.id,{neto,propina,cita:a?.id})
    return {guardado:true}
  }
  if (!a) throw conflicto()
  if (accion==='completar_pagada' && a.status==='confirmada' && a.iniciada && a.payment_policy_version) {
    const tx=await uno(`SELECT t.id FROM transactions t JOIN payments p ON p.transaction_id=t.id
      WHERE t.appointment_id=$1 AND t.payment_method='pago_en_linea' AND t.status='activa' AND p.status='aprobado'
      FOR UPDATE OF t`,[id])
    const propina=centavos(campo('propina')||'0')
    if (propina) await db.query('SELECT register_tip($1,$2)',[tx.id,propina])
    await db.query(`UPDATE appointments SET status='completada',completed_at=now() WHERE id=$1`,[id])
    await historial(a.id,a.status,'completada',{propina})
  } else if (accion==='inasistencia' && a.status==='confirmada' && a.tolerancia) {
    await db.query(`UPDATE appointments SET status='no_show',no_show_at=now() WHERE id=$1`,[id])
    await historial(a.id,a.status,'no_show')
  } else if (accion==='confirmar' && a.status==='pendiente') {
    await db.query(`UPDATE appointments SET status='confirmada',confirmed_at=now() WHERE id=$1`,[id])
    await historial(a.id,a.status,'confirmada')
    await correo(a.id,a.email,'confirmacion_cita')
  } else if (accion==='mover' && ['pendiente','confirmada'].includes(a.status)) {
    const t = await horario(id)
    await db.query(`UPDATE appointments SET starts_at=$2,ends_at=$2::timestamptz+make_interval(mins=>duration_minutes),
      manage_token_expires_at=CASE WHEN manage_token_hash IS NOT NULL THEN
        $2::timestamptz+make_interval(mins=>duration_minutes)+interval '30 days' END WHERE id=$1`,[id,t.inicio])
    await historial(a.id,a.status,a.status,{anterior:a.starts_at,inicio:t.inicio})
    await correo(a.id,a.email,'reprogramacion_cita')
    return {guardado:true,fecha:campo('fecha')}
  } else if (accion==='cancelar_cita') {
    if (!motivo) throw new ErrorPanel('Indica el motivo de cancelación.')
    if (a.status==='pendiente_pago') {
      await db.query(`UPDATE appointments SET status='cancelada',hold_expires_at=NULL,cancelled_at=now(),
        cancelled_by_user_id=$2,cancellation_actor='usuario',cancellation_reason_code='negocio',cancellation_reason=$3
        WHERE id=$1`,[id,usuario,motivo])
      await historial(a.id,a.status,'cancelada')
    } else {
      await db.query('SELECT cancel_appointment($1,$2,$3,$4)',[negocio,id,usuario,motivo])
      if (!a.payment_policy_version) await correo(a.id,a.email,'cancelacion_cita')
    }
  } else throw conflicto()
  return {guardado:true}
}
