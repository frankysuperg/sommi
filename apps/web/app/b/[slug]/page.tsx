import { headers } from 'next/headers'
import { sitio, type Ruta } from '../../../lib/sitio'
import { pesos } from '../../../lib/formato'

export async function generateMetadata({params}:Ruta) {
  const n = await sitio((await params).slug)
  const title = [n.name,n.city,'Reserva tu cita'].filter(Boolean).join(' · ')
  const description = n.description || `Consulta los servicios, precios y horarios de ${n.name}.`
  const url = `${process.env.APP_ORIGIN}/b/${n.slug}`
  return { title,description,robots:{index:true,follow:true},alternates:{canonical:url},
    openGraph:{title,description,url,locale:'es_MX',images:[`${url}/social`]} }
}

function Ilustracion() {
  return <svg className="arte" viewBox="0 0 460 340" fill="none" aria-hidden="true">
    <path d="M95 340V178a137 137 0 1 1 274 0v162" fill="var(--marca)" opacity=".85"/>
    <path d="M79 340V179a153 153 0 0 1 306 0v161" stroke="var(--marca)"/>
    <circle cx="273" cy="125" r="53" fill="#fbd495"/>
    <g stroke="#fffbec" strokeWidth="2" strokeLinecap="round">
      {Array.from({length:16},(_,i)=><path key={i} d="M273 59v-9" transform={`rotate(${i*22.5} 273 125)`}/>)}
      <path d="M105 240Q165 191 231 231T369 221M99 254Q165 205 231 245T369 235M99 268Q165 219 231 259T369 249"/>
    </g>
    <path d="M0 340Q115 216 255 302Q375 243 460 327V340" fill="#e3a97d"/>
    <path d="M144 340Q288 203 460 282V340" fill="#f6d8b2"/>
    <g fill="#203e34" stroke="#203e34" strokeWidth="3">
      <path d="M164 339Q118 190 188 87M153 300Q145 220 63 174M154 275Q166 223 221 199" fill="none"/>
      <path d="M157 155Q152 111 192 79Q188 130 157 155M148 194Q111 158 121 118Q150 150 148 194M149 203Q162 152 207 142Q193 184 149 203M137 244Q123 193 44 169Q78 228 137 244M160 256Q176 201 232 195Q200 249 160 256M155 295Q116 245 67 260Q96 292 155 295M157 312Q171 262 216 257Q197 298 157 312"/>
    </g>
    <path d="M408 113q0 27 24 27-24 0-24 27 0-27-24-27 24 0 24-27M52 53q0 18 17 18-17 0-17 18 0-18-17-18 17 0 17-18" fill="var(--marca)"/>
  </svg>
}

export default async function Pagina({params}:Ruta) {
  const n = await sitio((await params).slug)
  const base = `/b/${n.slug}`
  const esquema = {'@context':'https://schema.org','@type':'LocalBusiness',name:n.name,
    address:n.address_text,telephone:n.phone,openingHours:n.public_hours,url:`${process.env.APP_ORIGIN}${base}`}
  return <>
    <script type="application/ld+json" nonce={(await headers()).get('x-nonce')??undefined}
      dangerouslySetInnerHTML={{__html:JSON.stringify(esquema).replace(/</g,'\\u003c')}}/>
    <div className="portada">
      <div>
        {n.city && <span className="rotulo">{n.city}</span>}
        <h1>{n.name}</h1>
        {n.description && <p>{n.description}</p>}
        <a href="#servicios" className="boton">Reservar cita <span aria-hidden="true">↓</span></a>
      </div>
      <Ilustracion/>
    </div>
    <div id="servicios">
      <div className="titulo"><h2>Servicios</h2><small>Precios en MXN · IVA incluido</small></div>
      {n.services.map(s => {
        const equipo = n.professionals.filter(p=>p.service_ids.includes(s.id))
        return <div key={s.id} className="servicio">
          <div><h3>{s.name}</h3>{s.description && <p>{s.description}</p>}
            <small>{s.duration_minutes} min{equipo.length===1 && ` · Con ${equipo[0].display_name}`} · <a href={`${base}/terminos`}>Condiciones</a></small>
          </div>
          <strong>{pesos(s.price_cents)}</strong>
          {equipo.length ?
            <a className="elegir" aria-label={`Reservar ${s.name}`} href={`${base}/reservar?servicio=${s.id}`}>Elegir →</a>
            : <a href="#contacto">Consultar</a>}
        </div>
      })}
    </div>
  </>
}
