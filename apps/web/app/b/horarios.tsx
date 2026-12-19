'use client'
import { useEffect, useState } from 'react'
import { fechaHora } from '../../lib/formato'

export class Fallo extends Error {
  status:number
  constructor(status:number,mensaje:string) { super(mensaje); this.status=status }
}

export async function consultar(datos:Record<string,string>,signal?:AbortSignal) {
  const res = await fetch('/api/reservas',{method:'POST',body:new URLSearchParams(datos),signal})
  const resultado = await res.json()
  if (!res.ok) throw new Fallo(res.status,resultado.mensaje)
  return resultado
}

export function mensaje(e:unknown) {
  return e instanceof Fallo ? e.message : 'No pudimos conectar. Intenta de nuevo.'
}

export type Turno = {inicio:string;profesional:string}
type Opciones = {
  hoy:string; limite:string; zona:string; turno?:Turno; elegir:(t?:Turno)=>void
  slug?:string; servicio?:string; profesional?:string; token?:string; revision:number
}

export function Horarios({hoy,limite,zona,turno,elegir,slug='',servicio='',profesional='',token='',revision}:Opciones) {
  const [fecha,cambiar] = useState(hoy)
  const [lista,mostrar] = useState<Turno[]>()
  const [error,avisar] = useState('')
  const [intento,reintentar] = useState(0)
  useEffect(()=>{
    const controlador = new AbortController()
    mostrar(undefined)
    avisar('')
    if (!fecha || fecha<hoy || fecha>limite) {
      avisar('Elige una fecha dentro del periodo de reserva.')
      return
    }
    consultar({accion:'horarios',slug,servicio,profesional,fecha,token},controlador.signal)
      .then(r=>{if (!controlador.signal.aborted) mostrar(r.horarios)})
      .catch(e=>{if (!controlador.signal.aborted) avisar(mensaje(e))})
    return ()=>controlador.abort()
  },[fecha,slug,servicio,profesional,token,revision,hoy,limite,intento])

  function seleccionar(valor:string) {
    if (valor===fecha) return
    elegir(undefined)
    mostrar(undefined)
    cambiar(valor)
  }
  function mover(dias:number) {
    const d = new Date(`${fecha||hoy}T12:00:00Z`)
    d.setUTCDate(d.getUTCDate()+dias)
    seleccionar(d.toISOString().slice(0,10))
  }
  return <div>
    <div className="fecha">
      <button type="button" disabled={!fecha||fecha<=hoy} onClick={()=>mover(-1)} aria-label="Día anterior">←</button>
      <input aria-label="Fecha de la cita" type="date" value={fecha} min={hoy} max={limite} onChange={e=>seleccionar(e.target.value)}/>
      <button type="button" disabled={!fecha||fecha>=limite} onClick={()=>mover(1)} aria-label="Día siguiente">→</button>
    </div>
    <small>Hora local · {zona.replaceAll('_',' ')}</small>
    <div role="status">
      {error ? <p>{error} <button type="button" onClick={()=>reintentar(intento+1)}>Reintentar</button></p> :
        !lista ? <p>Consultando horarios…</p> : !lista.length ? <p>Sin horarios para esta fecha. Prueba otro día.</p> :
        <div className="turnos">{lista.map(t=><button key={t.inicio} type="button"
          aria-pressed={turno?.inicio===t.inicio} onClick={()=>elegir(t)}>{fechaHora(t.inicio,zona,true)}</button>)}</div>}
    </div>
  </div>
}
