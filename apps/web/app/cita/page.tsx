'use client'
import { useEffect, useState } from 'react'
import { consultar, Fallo, Horarios, mensaje, type Turno } from '../b/horarios'
import { fechaHora, pesos, politica } from '../../lib/formato'
import '../b/sitio.css'

type Cita = {business_name:string;business_phone:string;service_name:string;professional_name:string;
  starts_at:string;timezone:string;duration_minutes:number;list_price_cents:number;status:string;
  hoy:string;limite:string;can_cancel:boolean;cancellation_window_hours:number}

export default function Gestion() {
  const [token,fijar] = useState('')
  const [cita,ver] = useState<Cita>()
  const [accion,abrir] = useState('')
  const [motivo,cambiar] = useState('')
  const [turno,elegir] = useState<Turno>()
  const [revision,actualizar] = useState(0)
  const [error,avisar] = useState('')
  const [estado,informar] = useState('')
  const [ocupado,esperar] = useState(false)
  useEffect(()=>{
    const valor = location.hash.slice(1)
    fijar(valor)
    consultar({accion:'ver',token:valor}).then(r=>ver(r.resultado)).catch(e=>avisar(mensaje(e)))
  },[])

  async function guardar() {
    esperar(true)
    avisar('')
    try {
      const {resultado} = await consultar({accion,token,motivo,inicio:turno?.inicio??''})
      if (accion==='cancelar') {
        ver(undefined)
        informar(resultado==='cancelada_con_reembolso'?'Cita cancelada. Recibirás el reembolso por el mismo medio de pago.':'Tu cita se canceló.')
      } else {
        informar('Tu cita se reprogramó.')
        ver((await consultar({accion:'ver',token})).resultado)
      }
      abrir('')
      elegir(undefined)
    } catch(e) {
      avisar(mensaje(e))
      if (e instanceof Fallo && e.status===409) { actualizar(revision+1); elegir(undefined) }
    } finally { esperar(false) }
  }
  return <main className="sitio"><article className="ficha">
    <h1>Gestiona tu cita</h1>
    <div role="alert">{error}</div>
    <p role="status">{estado || (!error && !cita && 'Consultando tu cita…')}</p>
    {cita && <>
      <h2>{cita.business_name}</h2>
      <div className="resumen"><strong>{cita.status==='confirmada'?'Confirmada':'Pendiente de aprobación'}</strong>
        <p>{cita.service_name} · {cita.professional_name}<br/>{fechaHora(cita.starts_at,cita.timezone)} · {cita.timezone.replaceAll('_',' ')}</p>
        {cita.duration_minutes} min · {pesos(cita.list_price_cents)} MXN · IVA incluido
      </div>
      <p>{politica(cita.cancellation_window_hours)}</p>
      {cita.can_cancel ? <fieldset disabled={ocupado}>
        {!accion && <div className="opciones">
          <button className="boton" onClick={()=>abrir('reprogramar')}>Reprogramar</button>
          <button onClick={()=>abrir('cancelar')}>Cancelar cita</button>
        </div>}
        {accion==='reprogramar' && <Horarios token={token} hoy={cita.hoy} limite={cita.limite}
          zona={cita.timezone} revision={revision} turno={turno} elegir={elegir}/>}
        {accion==='cancelar' && <label>Motivo de cancelación<select value={motivo} onChange={e=>cambiar(e.target.value)}>
          <option value="">Elige un motivo</option><option>Cambio de planes</option><option>Problema de horario</option>
          <option>Ya no necesito el servicio</option><option>Otro</option>
        </select></label>}
        {accion && <div className="opciones">
          <button className="boton" disabled={accion==='cancelar'?!motivo:!turno} onClick={guardar}>
            {accion==='cancelar'?'Confirmar cancelación':'Confirmar nuevo horario'}</button>
          <button onClick={()=>{abrir('');elegir(undefined);avisar('')}}>Volver</button>
        </div>}
      </fieldset> : <p>Ya no puedes hacer cambios en línea. Llama al negocio: <a href={`tel:${cita.business_phone}`}>{cita.business_phone}</a>.</p>}
    </>}
  </article></main>
}
