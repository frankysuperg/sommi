import type { PoolClient, Sesion } from '@sommi/db'
import type { Negocio } from './negocio'
import { Actualizar, Captura, Cobro } from './captura'
import { Edicion } from './edicion'
import { fechaValida, hoyLocal } from '../../lib/libro'
import { pesos } from '../../lib/formato'

export type Contexto = {db:PoolClient;acceso:Sesion;local:Negocio;filtros:URLSearchParams}
const estados = {pendiente:'Pendiente',confirmada:'Confirmada',completada:'Completada',cancelada:'Cancelada',
  pendiente_pago:'Pendiente de pago',no_show:'Inasistencia'}
const sumar = (dia:string,d:number)=>new Date(Date.parse(dia)+d*86400000).toISOString().slice(0,10)
const etiqueta = (dia:string)=>new Date(dia).toLocaleDateString('es-MX',{weekday:'short',day:'numeric',month:'short',timeZone:'UTC'})

export async function Agenda({db,acceso,local,filtros}:Contexto) {
  const propio = acceso.rol==='profesional'
  const hoy = hoyLocal(local.timezone)
  const fecha = fechaValida(filtros.get('fecha'))||hoy
  const semana = filtros.get('periodo')==='semana'
  const inicio = semana?sumar(fecha,-((new Date(fecha).getUTCDay()+6)%7)):fecha
  const dias = semana?7:1
  const seleccion = filtros.getAll('profesional')
  const estado = filtros.get('estado')||''
  const {rows:equipo} = await db.query(`SELECT p.id,p.display_name FROM professionals p
    WHERE ($1::boolean=false OR EXISTS(SELECT FROM memberships m WHERE m.user_id=app.current_user_id()
      AND m.professional_id=p.id AND m.is_active)) ORDER BY p.display_name`,[propio])
  const visibles = equipo.filter(p=>!seleccion.length||seleccion.includes(p.id))
  const {rows:citas} = await db.query(`SELECT a.id,a.professional_id,p.display_name,a.service_name,a.status,
    c.name,c.phone_normalized,to_char(a.starts_at AT TIME ZONE $1,'YYYY-MM-DD') dia,
    to_char(a.starts_at AT TIME ZONE $1,'HH24:MI')||' – '||to_char(a.ends_at AT TIME ZONE $1,'HH24:MI') horas,
    now()>=a.starts_at+make_interval(mins=>$6) falta,now()>=a.starts_at iniciada,
    ceil(extract(epoch FROM a.hold_expires_at-now())/60) espera,
    pago.status pago
    ${propio?'':`,a.list_price_cents,a.supplies_cost_cents,a.payment_policy_version,pago.provider_payment_id,
      pago.processing_fee_cents,to_char(pago.approved_at AT TIME ZONE $1,'DD/MM/YYYY HH24:MI') aprobacion,
      coalesce(ps.commission_pct_bp,p.commission_pct_bp,0) puntos`}
    FROM appointments a JOIN clients c ON c.id=a.client_id JOIN professionals p ON p.id=a.professional_id
    LEFT JOIN LATERAL (SELECT * FROM payments WHERE appointment_id=a.id
      ORDER BY transaction_id IS NOT NULL DESC,created_at DESC LIMIT 1) pago ON true
    LEFT JOIN professional_services ps ON ps.service_id=a.service_id AND ps.professional_id=p.id
    WHERE a.starts_at>=($2::date::timestamp AT TIME ZONE $1) AND a.starts_at<($3::date::timestamp AT TIME ZONE $1)
      AND a.professional_id=ANY($4::uuid[]) AND ($5='' OR a.status::text=$5) ORDER BY a.starts_at`,
    [local.timezone,inicio,sumar(inicio,dias),visibles.map(p=>p.id),estado,local.no_show_minutes])
  const servicios = propio?[]:(await db.query(`SELECT s.id,s.name,json_agg(json_build_object('id',p.id,'nombre',p.display_name)
    ORDER BY p.display_name) equipo FROM services s JOIN professional_services ps ON ps.service_id=s.id
    JOIN professionals p ON p.id=ps.professional_id WHERE s.is_active AND p.is_active GROUP BY s.id ORDER BY s.name`)).rows
  function enlace(d:string) {
    const q = new URLSearchParams(filtros)
    q.set('vista','agenda')
    q.set('fecha',d)
    return `/panel?${q}`
  }
  const columnas = semana?Array.from({length:7},(_,i)=>{
    const dia = sumar(inicio,i)
    return {id:dia,titulo:etiqueta(dia),lista:citas.filter(c=>c.dia===dia)}
  }):visibles.map(p=>({id:p.id,titulo:p.display_name,lista:citas.filter(c=>c.professional_id===p.id)}))
  return <>
    <Actualizar/>
    {!propio && <Captura fecha={fecha} servicios={servicios} manual={local.manual_approval}/>}
    <div className="tarjeta">
      <div className="periodo"><a aria-label="Periodo anterior" href={enlace(sumar(inicio,-dias))}>←</a>
        <strong>{etiqueta(inicio)}{semana && ` – ${etiqueta(sumar(inicio,6))}`}</strong>
        <a aria-label="Periodo siguiente" href={enlace(sumar(inicio,dias))}>→</a><a href={enlace(hoy)}>Hoy</a></div>
      <form className="edicion"><input type="hidden" name="vista" value="agenda"/>
        <label>Fecha<input name="fecha" type="date" defaultValue={fecha}/></label>
        <label>Vista<select name="periodo" defaultValue={semana?'semana':'dia'}><option value="dia">Día</option><option value="semana">Semana</option></select></label>
        <label>Estado<select name="estado" defaultValue={estado}><option value="">Todos</option>
          {Object.entries(estados).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label>
        {!propio && <details><summary>Profesionales ({visibles.length})</summary>
          {equipo.map(p=><label key={p.id} className="check"><input type="checkbox" name="profesional"
            defaultChecked={seleccion.includes(p.id)} value={p.id}/>{p.display_name}</label>)}</details>}
        <button className="primario">Aplicar filtros</button>
      </form>
    </div>
    <p>{citas.length} citas · {local.timezone} · Actualización cada 15 s</p>
    <div className="columnas">{columnas.map(col=><div key={col.id}>
      <h2>{col.titulo}</h2>
      {!col.lista.length && <p>Sin citas</p>}
      {col.lista.map(c=><div className="cita" key={c.id} data-estado={c.status}>
        <strong>{c.horas}</strong><small>{estados[c.status as keyof typeof estados]} · {c.display_name}</small>
        <h3>{c.service_name}</h3>{c.name}
        {c.phone_normalized && <a href={`tel:${c.phone_normalized}`}>{c.phone_normalized}</a>}
        {(local.online_payment_enabled||c.pago||c.espera) && <small>{c.pago==='aprobado'?'Pagada en línea':
          c.espera?`Pago pendiente · ${Math.max(0,c.espera)} min`:c.pago?.replaceAll('_',' ')||'Sin pago'}</small>}
        {!propio && c.aprobacion && <small>{c.aprobacion} · Ref. {c.provider_payment_id}<br/>
          {pesos(Number(c.list_price_cents))} · Comisión {pesos(Number(c.processing_fee_cents))}</small>}
        {!propio && c.iniciada && c.status==='confirmada' && c.pago==='aprobado' &&
          <Edicion accion="completar_pagada" id={c.id} boton="Completar cita">
            <label>Propina recibida en el local<input name="propina" defaultValue="0" inputMode="decimal"/></label>
          </Edicion>}
        {!propio && c.status==='pendiente' && <Edicion accion="confirmar" id={c.id} boton="Confirmar cita"/>}
        {!propio && ['pendiente','confirmada'].includes(c.status) && <Captura id={c.id} fecha={c.dia}/>}
        {!propio && c.status==='confirmada' && c.iniciada && !c.payment_policy_version &&
          <Cobro id={c.id} precio={Number(c.list_price_cents)} costo={Number(c.supplies_cost_cents)} puntos={c.puntos}/>}
        {!propio && ['pendiente','confirmada','pendiente_pago'].includes(c.status) && <details>
          <summary>Cancelar cita</summary><Edicion accion="cancelar_cita" id={c.id} boton="Confirmar cancelación">
            <label>Motivo<input name="motivo" list="motivos" required maxLength={500}/></label>
          </Edicion></details>}
        {c.falta && c.status==='confirmada' && <Edicion id={c.id} accion="inasistencia" boton="Marcar inasistencia" confirmar="¿Confirmas que el cliente no llegó?"/>}
      </div>)}
    </div>)}</div>
    <datalist id="motivos"><option>Solicitud del cliente</option><option>Ausencia del profesional</option><option>Cierre del negocio</option></datalist>
  </>
}
