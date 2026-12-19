import type { CSSProperties, ReactNode } from 'react'
import { sitio, contraste, type Ruta } from '../../../lib/sitio'
import { politica } from '../../../lib/formato'
import '../sitio.css'

export default async function Local({ params, children }: Ruta & {children:ReactNode}) {
  const n = await sitio((await params).slug)
  const base = `/b/${n.slug}`
  const color = n.primary_color || '#294ddb'
  return <main className="sitio" style={{'--marca':color,'--tinta':contraste(color)} as CSSProperties}>
    <header className="cabecera">
      <a className="firma" href={base}>
        {n.logo_url ? <img src={n.logo_url} alt="" width="42" height="42"/> :
          <span aria-hidden="true">{n.name[0]}</span>}{n.name}
      </a>
      <nav><a href={`${base}#servicios`}>Servicios</a><a href="#contacto">Contacto</a></nav>
      <a className="boton" href={`${base}#servicios`}>Reservar cita <span aria-hidden="true">↗</span></a>
    </header>
    {children}
    <footer id="contacto">
      <div>
        <h2>{n.name}</h2>
        <p>{n.legal_name} · RFC {n.rfc}<br/>{n.address_text}</p>
        {n.map_url && <a href={n.map_url} rel="noopener noreferrer" target="_blank">Ver ubicación ↗</a>}
        <p>{n.public_hours.join('\n')}</p>
        {n.closures.map((c,i) => <p key={i}>Cerrado: {c.start_date.split('-').reverse().join('/')}
          {c.end_date!==c.start_date && ` al ${c.end_date.split('-').reverse().join('/')}`}</p>)}
        <a href={`tel:${n.phone.replace(/[^\d+]/g,'')}`}>{n.phone}</a><br/><a href={`mailto:${n.contact_email}`}>{n.contact_email}</a>
        <p>Atención y reclamaciones sin costo en horario de servicio. Respuesta en {n.complaint_response_days} días hábiles.</p>
        {Object.entries(n.social_links).map(([red,url]) => url && <a key={red} href={url} rel="noopener noreferrer" target="_blank">{red} ↗ </a>)}
      </div>
      <div id="politica"><h3>Cancelaciones y reembolsos</h3><p>{politica(n.cancellation_window_hours)}</p>
        <a href={`${base}/terminos`}>Términos y condiciones</a>
        <h3>Privacidad</h3><p>{n.privacy_summary_md}</p><a href={`${base}/aviso-de-privacidad`}>Aviso integral de privacidad</a>
      </div>
    </footer>
  </main>
}
