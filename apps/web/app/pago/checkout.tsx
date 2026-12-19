'use client'
import { useEffect, useRef, useState } from 'react'
import { consultar, mensaje } from '../b/horarios'
import { fechaHora, pesos } from '../../lib/formato'

type Estado={estado:string;pago:string|null;negocio:string;inicio:string;zona:string;slug:string;servicio:string;
  profesional:string;vence:string|null;monto:number;referencia?:string;devolucion?:string;reembolso?:string;
  reembolso_monto?:number;motivo?:string;cancelacion?:string;local?:boolean;agotado?:boolean;
  duplicados?:{referencia:string;estado:string;devolucion?:string}[]}

const seguir=(r:Estado) => r.estado==='pendiente_pago'||r.pago==='pendiente'||r.pago==='reembolso_pendiente'
  ||r.duplicados?.some(d=>d.estado==='reembolso_pendiente')
const tituloReembolso=(motivo?:string) => motivo==='cobro_duplicado'
  ? 'El cobro duplicado fue reembolsado en su totalidad.'
  : motivo==='aprobacion_tardia'
    ? 'El horario ya no estaba disponible. Reembolsamos tu pago en su totalidad.'
    : 'Tu pago fue reembolsado en su totalidad.'

export default function Checkout() {
  const [token,fijar]=useState('')
  const [datos,mostrar]=useState<Estado>()
  const [error,avisar]=useState('')
  const [local,simular]=useState(false)
  const [ocupado,esperar]=useState(false)
  const [ahora,reloj]=useState(Date.now)
  const [revision,revisar]=useState(0)
  const nuevo=useRef(false)

  useEffect(()=>{
    const hash=location.hash.slice(1)
    const guardado=sessionStorage.getItem('pago')||''
    const t=hash||guardado
    if (!t) {avisar('Vuelve al enlace de tu reserva.');return}
    nuevo.current=Boolean(hash)
    sessionStorage.setItem('pago',t)
    fijar(t)
    history.replaceState(null,'','/pago')
    const tiempo=setInterval(()=>reloj(Date.now()),1000)
    return ()=>clearInterval(tiempo)
  },[])

  async function abrir(t:string) {
    esperar(true)
    avisar('')
    try {
      const {destino}=await consultar({accion:'checkout',token:t})
      if (destino==='local') {simular(true);revisar(v=>v+1)}
      else location.assign(destino)
    } catch(e) {avisar(mensaje(e))}
    finally {esperar(false)}
  }

  useEffect(()=>{
    if (!token) return
    let vigente=true
    let timer:ReturnType<typeof setTimeout>
    async function consultarEstado() {
      try {
        const r:Estado=await consultar({accion:'estado_pago',token})
        if (!vigente) return
        mostrar(r)
        simular(Boolean(r.local))
        avisar('')
        if (nuevo.current && r.estado==='pendiente_pago' && !r.pago) {
          nuevo.current=false
          await abrir(token)
        }
        if (!seguir(r)) {sessionStorage.removeItem('pago');return}
      } catch(e) {
        if (!vigente) return
        avisar(mensaje(e))
      }
      if (vigente) timer=setTimeout(consultarEstado,local?2000:5000)
    }
    consultarEstado()
    return ()=>{vigente=false;clearTimeout(timer)}
  },[token,revision,local])

  async function resultado(valor:string) {
    esperar(true)
    avisar('')
    try {
      const {destino}=await consultar({accion:'checkout',token})
      if (destino!=='local') {location.assign(destino);return}
      await consultar({accion:'simular',token,resultado:valor})
      revisar(v=>v+1)
    } catch(e) {avisar(mensaje(e))}
    finally {esperar(false)}
  }

  if (!datos) return <p role="status">{error||'Consultando tu pago…'}</p>
  const segundos=datos.vence?Math.max(0,Math.floor((Date.parse(datos.vence)-ahora)/1000)):null
  const pagada=datos.pago==='aprobado' && ['confirmada','completada','no_show'].includes(datos.estado)
  const reembolsado=datos.pago==='reembolsado'
  const contracargo=datos.pago==='contracargo'
  const reembolsoPendiente=datos.pago==='reembolso_pendiente'
  const rechazado=datos.pago==='rechazado'
  const pendientePago=datos.estado==='pendiente_pago'
  const cancelada=datos.estado==='cancelada'
  const encabezado=pagada?'Pago confirmado':reembolsado?'Reembolso confirmado':contracargo?'Contracargo registrado':
    reembolsoPendiente?'Reembolso en proceso':rechazado&&pendientePago?'Pago rechazado':cancelada?'Cita cancelada':
    local?'Simulador local':'Estamos confirmando tu pago'
  return <>
    <strong>{datos.negocio}</strong>
    <h1>{encabezado}</h1>
    <p>{datos.servicio} · {datos.profesional}<br/>{fechaHora(datos.inicio,datos.zona)} · {datos.zona}</p>
    <p>{pesos(datos.monto)} MXN · IVA incluido</p>
    {(pagada||reembolsado||contracargo) && datos.referencia &&
      <p><small>Referencia del pago: {datos.referencia}</small></p>}
    {error && <p role="alert">{error}</p>}
    {datos.duplicados?.map(d=><p key={d.referencia}>Cobro duplicado · {d.referencia}: {
      d.estado==='reembolsado'?`reembolso total confirmado (${d.devolucion}).`:
      d.estado==='contracargo'?'contracargo registrado.':'reembolso total en proceso.'}</p>)}

    {pagada && <>
      <p>{datos.estado==='no_show'
        ? 'La cita se marcó como inasistencia. Conforme a la política, no corresponde reembolso.'
        : datos.estado==='completada'
          ? 'Tu pago fue aprobado y la cita quedó completada.'
          : 'Tu pago fue aprobado. Recibirás tu comprobante por correo.'}</p>
      {datos.estado==='confirmada' && <a className="boton" href={`/cita#${token}`}>Gestionar cita</a>}
    </>}

    {reembolsado && <>
      <p>{tituloReembolso(datos.motivo)} Monto: {pesos(datos.reembolso_monto??datos.monto)} MXN al mismo medio de pago.</p>
      {datos.devolucion && <p><small>Referencia del reembolso: {datos.devolucion}</small></p>}
      <p><a href={`/b/${datos.slug}#politica`}>Consulta la política de cancelación</a>.</p>
      <a href={`/b/${datos.slug}`}>Volver al negocio</a>
    </>}

    {contracargo && <>
      <p>Mercado Pago revirtió este pago mediante un contracargo.
        {datos.estado==='completada'?' La cita ya completada conserva su historial.':' La cita quedó cancelada.'}</p>
      <a href={`/b/${datos.slug}`}>Volver al negocio</a>
    </>}

    {reembolsoPendiente && <>
      <p>Estamos procesando el reembolso total de {pesos(datos.reembolso_monto??datos.monto)} MXN al mismo medio de pago.
        Esta página se actualizará automáticamente.</p>
      {datos.agotado?<p role="status">Contacta al negocio para revisar el reembolso.</p>:
        datos.reembolso==='fallido' && <p role="status">El proveedor aún no confirma el reembolso; se reintentará automáticamente.</p>}
      {datos.motivo==='aprobacion_tardia' && <p>El horario ya no estaba disponible cuando se aprobó el pago.</p>}
      {datos.motivo==='cobro_duplicado' && <p>Se detectó un cobro duplicado de esta cita.</p>}
      <p><a href={`/b/${datos.slug}#politica`}>Consulta la política de cancelación</a>.</p>
    </>}

    {pendientePago && <>
      {rechazado && <p>El pago fue rechazado. Puedes intentarlo de nuevo mientras el horario siga apartado.</p>}
      {segundos!=null && segundos>0
        ? <p>Tiempo restante: {Math.floor(segundos/60)}:{String(segundos%60).padStart(2,'0')}</p>
        : <p>El tiempo del apartado venció. Estamos actualizando el estado.</p>}
      {local?<><p>Modo local: prueba sin dinero real. Elige una respuesta del proveedor.</p>
        <div className="opciones"><button disabled={ocupado} className="boton" onClick={()=>resultado('approved')}>Aprobar</button>
          <button disabled={ocupado} onClick={()=>resultado('rejected')}>Rechazar</button>
          <button disabled={ocupado} onClick={()=>resultado('pending')}>Pendiente</button></div></>:
        <><p>{datos.pago==='pendiente'?'Tu cita se confirma cuando el proveedor aprueba el pago.':'Tu cita se confirma cuando el proveedor aprueba el pago.'}</p>
          <button disabled={ocupado} className="boton" onClick={()=>abrir(token)}>Volver al pago</button></>}
    </>}

    {cancelada && !reembolsoPendiente && !reembolsado && !contracargo && !pagada && <>
      <p>{datos.cancelacion==='pago_no_completado'
        ? 'El tiempo para pagar terminó y el horario quedó libre.'
        : 'La cita fue cancelada.'}
        {datos.pago==='pendiente'?' Si el pago se aprueba después, confirmaremos la cita si el horario sigue disponible. De lo contrario, recibirás un reembolso total.':''}</p>
      <a href={`/b/${datos.slug}`}>Volver al negocio</a>
    </>}
  </>
}
