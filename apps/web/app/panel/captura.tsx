'use client'
import { useEffect, useState } from 'react'
import { useRouter } from 'next/navigation'
import { centavos, comision, metodos } from '../../lib/importes'
import { pesos } from '../../lib/formato'
import { Edicion } from './edicion'

export function Actualizar() {
  const router = useRouter()
  useEffect(()=>{
    const reloj = setInterval(()=>{
      if (!document.hidden && !document.querySelector('form:focus-within')) router.refresh()
    },15000)
    return ()=>clearInterval(reloj)
  },[router])
  return null
}

type Servicio = {id:string;name:string;equipo:{id:string;nombre:string}[]}
export function Captura({id,fecha,servicios=[],manual=false}:{id?:string;fecha:string;servicios?:Servicio[];manual?:boolean}) {
  const [dia,cambiarDia] = useState(fecha)
  const [servicio,cambiarServicio] = useState('')
  const [persona,elegir] = useState('')
  const [hora,cambiarHora] = useState('')
  const [lista,mostrar] = useState<{hora:string;nombre:string}[]>([])
  const [mensaje,avisar] = useState('')
  const [telefono,llamar] = useState('')
  const [nombre,nombrar] = useState('')
  const [correo,escribir] = useState('')
  const [abierto,abrir] = useState(false)
  useEffect(()=>{
    mostrar([])
    cambiarHora('')
    avisar('')
    if (!abierto || !dia || (!servicio&&!id)) return
    const c = new AbortController()
    fetch('/api/panel',{method:'POST',signal:c.signal,body:new URLSearchParams({
      accion:'turnos',servicio,profesional:persona,fecha:dia,id:id||''
    })}).then(r=>r.json()).then(r=>{
      if (c.signal.aborted) return
      mostrar(r.turnos??[])
      avisar(r.mensaje || (!r.turnos?.length?'Sin sugerencias para este día.':''))
    }).catch(()=>{if (!c.signal.aborted) avisar('No se pudieron consultar horarios.')})
    return ()=>c.abort()
  },[id,abierto,dia,servicio,persona])
  useEffect(()=>{
    if (id || !/^(521?)?\d{10}$/.test(telefono.replace(/\D/g,''))) return
    const c = new AbortController()
    fetch('/api/panel',{method:'POST',signal:c.signal,body:new URLSearchParams({accion:'buscar_cliente',telefono})})
      .then(r=>r.json()).then(({cliente})=>{
        if (cliente && !c.signal.aborted) { nombrar(cliente.name); escribir(cliente.email??'') }
      }).catch(()=>{if (!c.signal.aborted) avisar('No se encontró el contacto. Captura los datos.')})
    return ()=>c.abort()
  },[telefono,id])
  return <details className={id?'':'tarjeta'} onToggle={e=>abrir(e.currentTarget.open)}>
    <summary>{id?'Reprogramar':'＋ Nueva cita'}</summary>
    <Edicion id={id} accion={id?'mover':'nueva_cita'} boton={id?'Mover cita':'Agendar cita'}>
      {!id && <>
        <label>Servicio<select name="servicio" required value={servicio} onChange={e=>{cambiarServicio(e.target.value);elegir('')}}>
          <option value="">Selecciona un servicio</option>
          {servicios.map(s=><option key={s.id} value={s.id}>{s.name}</option>)}
        </select></label>
        <label>Profesional<select name="profesional" value={persona} onChange={e=>elegir(e.target.value)}>
          <option value="">Sin preferencia</option>
          {servicios.find(s=>s.id===servicio)?.equipo.map(p=><option key={p.id} value={p.id}>{p.nombre}</option>)}
        </select></label>
      </>}
      <label>Fecha<input type="date" name="fecha" required value={dia} onChange={e=>cambiarDia(e.target.value)}/></label>
      <label>Hora local<input type="time" name="hora" required value={hora} onChange={e=>cambiarHora(e.target.value)}/></label>
      <div className="ancho sugerencias" role="status">{mensaje}
        {lista.map(t=><button key={t.hora} type="button" aria-pressed={hora===t.hora}
          onClick={()=>cambiarHora(t.hora)}>{t.hora} · {t.nombre}</button>)}</div>
      {!id && <>
        <label>Teléfono<input type="tel" name="telefono" required value={telefono} onChange={e=>{llamar(e.target.value);nombrar('');escribir('')}}/></label>
        <label>Nombre<input name="nombre" required value={nombre} onChange={e=>nombrar(e.target.value)}/></label>
        <label className="ancho">Correo opcional<input type="email" name="correo" value={correo} onChange={e=>escribir(e.target.value)}/></label>
        {manual && <label className="check ancho"><input type="checkbox" name="pendiente"/>Dejar pendiente de aprobación</label>}
        <label className="check ancho"><input type="checkbox" name="informado" required/>Informé al cliente sobre el aviso de privacidad y los términos.</label>
      </>}
    </Edicion>
  </details>
}

export function Cobro({id,precio=0,costo=0,puntos=0,equipo=[]}:{id?:string;precio?:number;costo?:number;puntos?:number;equipo?:{id:string;display_name:string}[]}) {
  const [lista,fijar] = useState(precio)
  const [descuento,rebajar] = useState(0)
  const [propina,agregar] = useState(0)
  const neto = lista-descuento
  const importe = (v:string) => { try {return centavos(v)} catch {return 0} }
  return <details className={id?'':'tarjeta'}><summary>{id?'Cobrar y completar':'＋ Venta directa'}</summary>
    <Edicion id={id} accion={id?'cobrar':'venta'} boton={id?'Cobrar y completar':'Registrar venta'}>
      {id?<strong className="ancho">Lista: {pesos(precio)} · Insumos: {pesos(costo)}</strong>:<>
        <label>Concepto<input name="concepto" required/></label>
        <label>Precio MXN<input name="precio" inputMode="decimal" required onChange={e=>fijar(importe(e.target.value))}/></label>
        <label>Costo directo<input name="costo" inputMode="decimal" defaultValue="0"/></label>
        <label>Profesional<select name="profesional"><option value="">Sin asignar</option>
          {equipo.map(p=><option key={p.id} value={p.id}>{p.display_name}</option>)}</select></label>
      </>}
      <label>Descuento<input name="descuento" defaultValue="0" inputMode="decimal" onChange={e=>rebajar(importe(e.target.value))}/></label>
      <label>Propina<input name="propina" defaultValue="0" inputMode="decimal" onChange={e=>agregar(importe(e.target.value))}/></label>
      <label>Método<select name="metodo" required><option value="">Elige un método</option>
        {metodos.map(m=><option key={m}>{m}</option>)}</select></label>
      <output className="ancho">{neto<0?'El descuento supera el precio.':<>
        {id && <small>Comisión ({puntos/100} %): {pesos(comision(neto,puntos))}</small>}
        Subtotal {pesos(neto)} · Total con propina <strong>{pesos(neto+propina)}</strong>
      </>}</output>
    </Edicion>
  </details>
}
