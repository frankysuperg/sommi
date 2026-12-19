'use client'
import { useState, type FormEvent } from 'react'
import type { Servicio, Sitio } from '../../../../lib/sitio'
import { pesos, fechaHora, politica } from '../../../../lib/formato'
import { consultar, Fallo, Horarios, mensaje, type Turno } from '../../horarios'

type Negocio = Pick<Sitio,'slug'|'name'|'hoy'|'limite'|'timezone'|'manual_approval'|'cancellation_window_hours'|
  'online_payment_enabled'|'legal_name'|'address_text'|'payment_hold_minutes'|
  'privacy_notice_version'|'terms_version'|'privacy_summary_md'>

export default function Reserva({servicio:s,equipo,negocio:n}:{
  servicio:Servicio; equipo:{id:string;nombre:string}[]; negocio:Negocio
}) {
  const [profesional,preferir] = useState('')
  const [turno,elegir] = useState<Turno>()
  const [error,avisar] = useState('')
  const [revision,actualizar] = useState(0)
  const [ocupado,esperar] = useState(false)
  const [exito,confirmar] = useState<{estado:string;enlace:string}>()
  const base = `/b/${n.slug}`
  const persona = equipo.find(p=>p.id===turno?.profesional)?.nombre
  const resumen = <div className="resumen">
    <strong>{s.name} · {s.duration_minutes} min</strong>
    {turno && <p>{persona} · {fechaHora(turno.inicio,n.timezone)}<br/>{n.timezone.replaceAll('_',' ')}</p>}
    <p>Total: {pesos(s.price_cents)} MXN · IVA incluido<br/>{n.online_payment_enabled?
      `Pago completo con tarjeta en Mercado Pago. Tienes ${n.payment_hold_minutes} minutos para pagar.\n${n.name} · ${n.legal_name} · ${n.address_text}`:'Pago en el establecimiento'}</p>
  </div>

  async function enviar(e:FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (ocupado || !turno) return
    const datos = Object.fromEntries(new FormData(e.currentTarget)) as Record<string,string>
    esperar(true)
    avisar('')
    try {
      const r=await consultar({...datos,accion:'reservar',slug:n.slug,servicio:s.id,profesional:turno.profesional,
        inicio:turno.inicio,precio:String(s.price_cents),minutos:String(s.duration_minutes)})
      if (r.estado==='pendiente_pago') return location.assign(r.enlace)
      confirmar(r)
      window.scrollTo(0,0)
    } catch (e) {
      avisar(mensaje(e))
      if (e instanceof Fallo && e.status===409) {
        elegir(undefined)
        actualizar(revision+1)
        document.getElementById('horas')?.scrollIntoView()
      }
    } finally { esperar(false) }
  }

  if (exito) return <article className="ficha" role="status">
    <span className="rotulo">{n.name}</span>
    <h1>{exito.estado==='confirmada'?'Cita confirmada':'Solicitud recibida'}</h1>
    <p>{exito.estado==='confirmada'?'Recibirás tu comprobante por correo.':'El negocio debe confirmar tu solicitud. Recibirás por correo un enlace para consultar el estado.'}</p>
    {resumen}<a className="boton" href={exito.enlace}>Gestionar mi cita →</a>
  </article>
  return <article className="ficha">
    <a href={`${base}#servicios`}>← Cambiar servicio</a>
    <h1>Reserva tu cita</h1>
    <p>{s.name} · {s.duration_minutes} min · {pesos(s.price_cents)} MXN</p>
    <form method="post" onSubmit={enviar}>
      <fieldset disabled={ocupado}>
        <label>Profesional<select value={profesional} onChange={e=>{preferir(e.target.value);elegir(undefined);avisar('')}}>
          <option value="">Sin preferencia</option>
          {equipo.map(p=><option value={p.id} key={p.id}>{p.nombre}</option>)}
        </select></label>
        <h3 id="horas">Fecha y hora</h3>
        <div role="alert">{error && !turno && error}</div>
        <Horarios key={profesional} slug={n.slug} hoy={n.hoy} limite={n.limite} servicio={s.id}
          profesional={profesional} zona={n.timezone} turno={turno} elegir={t=>{elegir(t);avisar('')}} revision={revision}/>
        <div hidden={!turno}>
          {resumen}
          <p>{politica(n.cancellation_window_hours)}</p>
          <h3>Tus datos</h3>
          <label>Nombre<input name="nombre" autoComplete="name" required minLength={2} maxLength={100}/></label>
          <label>Teléfono de México (10 dígitos)<input name="telefono" type="tel" autoComplete="tel" required maxLength={24}/></label>
          <label>Correo electrónico<input name="correo" type="email" autoComplete="email" required maxLength={254}/></label>
          <p>{n.privacy_summary_md}</p>
          <label className="check"><input type="checkbox" required name="aviso" value={n.privacy_notice_version}/>
            <span>Acepto el <a target="_blank" href={`${base}/aviso-de-privacidad`}>aviso de privacidad</a>.</span></label>
          <label className="check"><input type="checkbox" required name="terminos" value={n.terms_version}/>
            <span>Acepto los <a target="_blank" href={`${base}/terminos`}>términos y condiciones</a>.</span></label>
          {n.online_payment_enabled && <>
            <input type="hidden" name="espera" value={n.payment_hold_minutes}/>
            <label className="check"><input type="checkbox" required name="politica" value={n.terms_version}/>
              Acepto las condiciones del pago completo y la política de cancelación y reembolso.</label>
            <label className="check"><input type="checkbox" required name="financiero" value="si"/>
              Autorizo expresamente a Mercado Pago a tratar mis datos financieros para procesar el pago.</label>
          </>}
          <div role="alert">{turno && error}</div>
          <button className="boton" disabled={!turno}>{ocupado?'Enviando…':n.online_payment_enabled?'Continuar al pago':n.manual_approval?'Solicitar cita':'Confirmar cita'}</button>
        </div>
      </fieldset>
    </form>
  </article>
}
