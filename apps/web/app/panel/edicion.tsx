'use client'
import { useState, type FormEvent, type ReactNode } from 'react'

type Conflicto = { confirmacion: string; citas: {id:string; servicio:string; cliente:string; hora:string}[] }

export function Edicion({ accion, id, boton, children, confirmar }: {
  accion: string; id?: string; boton: string; children?: ReactNode; confirmar?: string
}) {
  const [error, avisar] = useState('')
  const [ocupado, esperar] = useState(false)
  const [conflicto, revisar] = useState<Conflicto>()
  async function guardar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (ocupado || (confirmar && !window.confirm(confirmar))) return
    const datos = new FormData(e.currentTarget)
    datos.set('accion',accion)
    if (id) datos.set('id',id)
    if (conflicto) datos.set('confirmacion',conflicto.confirmacion)
    esperar(true)
    avisar('')
    try {
      const res = await fetch('/api/panel',{method:'POST',body:datos})
      if (res.status === 401) return location.replace('/')
      const resultado = await res.json()
      if (!res.ok) avisar(resultado.mensaje)
      else if (resultado.redireccion) location.assign(resultado.redireccion)
      else if (resultado.citas) revisar(resultado)
      else {
        const url = new URL(location.href)
        url.searchParams.set('listo','1')
        url.searchParams.delete('sinCorreo')
        if (resultado.sinCorreo) url.searchParams.set('sinCorreo','1')
        if (resultado.fecha) {
          url.searchParams.set('fecha',resultado.fecha)
          url.searchParams.delete('profesional')
          url.searchParams.delete('estado')
        }
        location.replace(url)
      }
    } catch { avisar('No se pudo conectar. Inténtalo de nuevo.') }
    finally { esperar(false) }
  }
  return <form className={children ? 'edicion' : 'breve'} method="post" action="/api/panel"
    onSubmit={guardar} onChange={() => revisar(undefined)}>
    {children}
    {conflicto && <div className="advertencia" role="alert">
      Hay {conflicto.citas.length} citas en este periodo. No se cancelarán.
      <ul>{conflicto.citas.map(c => <li key={c.id}>{c.hora} · {c.servicio} · {c.cliente}</li>)}</ul>
    </div>}
    {error && <div role="alert">{error}</div>}
    <button className={children ? 'primario' : 'secundario'} disabled={ocupado}>
      {ocupado ? 'Guardando…' : conflicto ? 'Confirmar sin cancelar citas' : boton}
    </button>
  </form>
}
