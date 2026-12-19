import { notFound } from 'next/navigation'
import { sitio, type Ruta } from '../../../../lib/sitio'
import Reserva from './reserva'

export const metadata = {title:'Reserva tu cita',robots:{index:false}}

export default async function Reservar({params,searchParams}:Ruta & {searchParams:Promise<{servicio?:string}>}) {
  const n = await sitio((await params).slug)
  const id = (await searchParams).servicio
  const servicio = n.services.find(s=>s.id===id)
  const equipo = n.professionals.filter(p=>p.service_ids.includes(id??''))
  if (!servicio || !equipo.length) notFound()
  return <Reserva servicio={servicio} equipo={equipo.map(p=>({id:p.id,nombre:p.display_name}))}
    negocio={{slug:n.slug,name:n.name,hoy:n.hoy,limite:n.limite,timezone:n.timezone,manual_approval:n.manual_approval,
      online_payment_enabled:n.online_payment_enabled,payment_hold_minutes:n.payment_hold_minutes,
      legal_name:n.legal_name,address_text:n.address_text,
      cancellation_window_hours:n.cancellation_window_hours,privacy_notice_version:n.privacy_notice_version,
      terms_version:n.terms_version,privacy_summary_md:n.privacy_summary_md}}/>
}
