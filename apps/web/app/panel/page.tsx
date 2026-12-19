import { redirect } from 'next/navigation'
import { cookies } from 'next/headers'
import { withTenant } from '@sommi/db'
import { cookie, db } from '../../lib/sesion'
import { huella } from '../../lib/claves'
import { Edicion } from './edicion'
import { Agenda } from './agenda'
import { Libro, Clientes, Auditoria } from './registros'
import { Pagos } from './pagos'
import { Configuracion, Documentos, type Negocio } from './negocio'
import { Servicios, Profesionales } from './catalogo'
import { Equipo, Bloqueos, roles } from './equipo'
import './panel.css'

export const metadata = { title:'Sommi · Panel del negocio' }
const menu = {
  inicio:['Inicio','M3 10 12 3l9 7v11H3ZM9 21v-7h6v7'],
  agenda:['Agenda','M3 5h18v16H3ZM7 3v4m10-4v4M3 10h18M8 15h2m4 0h2'],
  clientes:['Clientes','M4 3h16v18H4ZM9 10a3 3 0 1 1 6 0 3 3 0 1 1-6 0M7 18q5-8 10 0'],
  movimientos:['Movimientos','M2 5h20v14H2ZM9 12a3 3 0 1 1 6 0 3 3 0 1 1-6 0'],
  pagos:['Pagos','M2 5h20v14H2ZM2 10h20M6 15h5'],
  auditoria:['Actividad','M3 12a9 9 0 1 0 3-7L3 8m0-5v5h5m4-1v5l4 2'],
  negocio:['Mi negocio','M4 10v11h16V10M2 10l3-7h14l3 7q-3 4-6 0-4 4-8 0-3 4-6 0M9 21v-6h6v6'],
  documentos:['Documentos','M5 3h10l4 4v14H5ZM9 11h6m-6 5h6'],
  servicios:['Servicios','M8 6h13M8 12h13M8 18h13M3 6h1M3 12h1M3 18h1'],
  profesionales:['Profesionales','M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0M4 21a8 7 0 0 1 16 0'],
  bloqueos:['Bloqueos','M3 5h18v16H3ZM7 3v4m10-4v4M3 10h18M9 15h6'],
  equipo:['Equipo','M13 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0M2 21a7 7 0 0 1 14 0M18 8v6m-3-3h6']
}
type Vista = keyof typeof menu
const ruta = (vista:Vista) => `/panel?vista=${vista}`

export default async function Panel({ searchParams }: {searchParams:Promise<Record<string,string|string[]|undefined>>}) {
  const token = (await cookies()).get(cookie)?.value
  if (!token) redirect('/')
  const params = await searchParams
  const pagina = await withTenant(db,huella(token),async (cliente,acceso) => {
    const dueno = acceso.rol === 'dueno'
    const disponibles:Vista[] = dueno ? Object.keys(menu) as Vista[] : acceso.rol==='recepcion'
      ? ['agenda','clientes','movimientos','bloqueos'] : ['agenda','bloqueos']
    const vista = (params.vista || disponibles[0]) as Vista
    if (!disponibles.includes(vista)) redirect('/panel')
    const {rows:[local]} = await cliente.query<Negocio>('SELECT * FROM tenants WHERE id=$1',[acceso.negocio])
    if (!local) return null
    const filas = async (sql:string) => (await cliente.query(sql)).rows
    const personas = () => filas('SELECT id,display_name,is_active,color,commission_pct_bp FROM professionals ORDER BY display_name')
    const servicios = () => filas('SELECT * FROM services ORDER BY name')
    const filtros = new URLSearchParams()
    for (const [k,v] of Object.entries(params)) {
      if (k==='listo'||k==='sinCorreo') continue
      for (const valor of Array.isArray(v)?v:[v]) if (valor) filtros.append(k,valor)
    }
    const contexto = {db:cliente,acceso,filtros,local}
    async function contenido() {
      switch(vista) {
        case 'agenda': return Agenda(contexto)
        case 'movimientos': return Libro(contexto)
        case 'pagos': return Pagos(contexto)
        case 'clientes': return Clientes(contexto)
        case 'auditoria': return Auditoria(contexto)
        case 'negocio': return <Configuracion local={local}/>
        case 'documentos': return <Documentos local={local}
          avisos={await filas(`SELECT version,body_md,summary_md,to_char(published_at,'DD/MM/YYYY') fecha FROM privacy_notice_versions ORDER BY published_at DESC`)}
          terminos={await filas(`SELECT version,body_md,to_char(published_at,'DD/MM/YYYY') fecha FROM terms_versions ORDER BY published_at DESC`)}/>
        case 'servicios': return <Servicios lista={await servicios()}/>
        case 'profesionales': return <Profesionales lista={await personas()} servicios={await servicios()}
          turnos={await filas('SELECT * FROM professional_schedules ORDER BY weekday,start_time')}
          asignaciones={await filas('SELECT * FROM professional_services')}/>
        case 'equipo': return <Equipo personas={await personas()}
          miembros={await filas(`SELECT m.id,m.role,m.is_active,u.full_name FROM memberships m JOIN users u ON u.id=m.user_id ORDER BY u.full_name`)}
          invitaciones={await filas(`SELECT id,email,role,professional_id,to_char(expires_at,'DD/MM/YYYY') vence
            FROM invitations WHERE revoked_at IS NULL AND accepted_at IS NULL ORDER BY created_at DESC`)}/>
        case 'bloqueos': return <Bloqueos zona={local.timezone} lectura={acceso.rol==='profesional'}
          personas={acceso.rol==='profesional'?[]:await personas()}
          lista={(await cliente.query(`SELECT b.id,p.display_name nombre,b.reason,false cierre,
              to_char(starts_at AT TIME ZONE $1,'DD/MM/YYYY HH24:MI')||' – '||to_char(ends_at AT TIME ZONE $1,'DD/MM/YYYY HH24:MI') periodo
            FROM professional_blocks b JOIN professionals p ON p.id=b.professional_id
            UNION ALL SELECT id,'Todo el negocio',reason,true,to_char(start_date,'DD/MM/YYYY')||' – '||to_char(end_date,'DD/MM/YYYY')
            FROM tenant_closures`,[local.timezone])).rows}/>
        case 'inicio': {
          const [estado] = await filas(`SELECT EXISTS(SELECT FROM privacy_notice_versions WHERE is_current)
            AND EXISTS(SELECT FROM terms_versions WHERE is_current) AS documentos,
            EXISTS(SELECT FROM services WHERE is_active) AS servicios,
            EXISTS(SELECT FROM professionals p JOIN professional_services ps ON ps.professional_id=p.id
              JOIN services s ON s.id=ps.service_id JOIN professional_schedules h ON h.professional_id=p.id
              WHERE p.is_active AND s.is_active) AS equipo,app.tenant_is_public(app.current_tenant_id()) AS visible`)
          const pasos:[Vista,string,string,boolean][] = [
            ['negocio','Completa tu perfil','Marca, contacto e identidad legal',[local.phone,local.contact_email,local.legal_name,local.rfc,local.address_text].every(Boolean)],
            ['documentos','Publica tus documentos','Aviso de privacidad y términos',estado.documentos],
            ['servicios','Agrega un servicio','Precio, duración e insumos',estado.servicios],
            ['profesionales','Configura un profesional','Servicios y horario semanal',estado.equipo]
          ]
          const hechos = pasos.filter(p => p[3]).length
          return <>
            <div className="bienvenida"><div><strong>{estado.visible?'Tu negocio está publicado':'Prepara tu sitio de reservas'}</strong>
              <p>{hechos} de 4 pasos completos</p></div>
              <div className="avance" style={{background:`conic-gradient(#2856e8 ${hechos*25}%,white 0)`}}><b>{hechos*25}%</b></div>
            </div>
            <div className="tarjeta pasos">{pasos.map(([paso,titulo,detalle,hecho],i) =>
              <a href={ruta(paso)} key={paso}><b className={hecho?'hecho':''}>{hecho?'✓':i+1}</b>
                <span>{titulo}<small>{detalle}</small></span><span aria-hidden="true">→</span></a>)}
              {estado.visible && <a href={`/b/${local.slug}`} target="_blank" rel="noopener">Ver sitio público ↗</a>}
              {local.is_published && !estado.visible && <p>El sitio no está visible. Completa los requisitos pendientes.</p>}
              {(hechos===4 || local.is_published) && <Edicion accion="publicacion" boton={local.is_published?'Retirar publicación':'Publicar negocio'}>
                {!local.is_published && <input name="activo" type="hidden" value="1"/>}
              </Edicion>}
            </div>
          </>
        }
      }
    }
    return <div className="panel">
      <header><div className="marca"><span aria-hidden="true">✳</span>sommi</div>
        <div className="identidad">{local.logo_url && <img src={local.logo_url} alt="" width="42" height="42"/>}
          <strong>{local.name}</strong><small>{acceso.nombre} · {roles[acceso.rol]}</small></div>
        <nav>{disponibles.map(k => <a key={k} href={ruta(k)} aria-current={vista===k?'page':undefined}>
          <svg width="21" height="21" viewBox="0 0 24 24" stroke="currentColor" fill="none" strokeWidth="1.8" strokeLinejoin="round" strokeLinecap="round" aria-hidden="true"><path d={menu[k][1]}/></svg>{menu[k][0]}</a>)}</nav>
        <form method="post" action="/api/acceso/salir"><button className="secundario">Cerrar sesión</button></form>
      </header>
      <article><h1>{vista==='inicio'?`Hola, ${acceso.nombre}`:menu[vista][0]}</h1>
        {params.listo==='1' && <p role="status" className="aviso">Cambios guardados. {params.sinCorreo==='1' && 'La cita se registró sin correo.'}</p>}
        {await contenido()}
      </article>
    </div>
  })
  if (!pagina) redirect('/')
  return pagina
}
