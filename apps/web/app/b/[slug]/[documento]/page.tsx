import { notFound } from 'next/navigation'
import { sitio } from '../../../../lib/sitio'
import { db } from '../../../../lib/sesion'

export async function generateMetadata({params}:{params:Promise<{slug:string;documento:string}>}) {
  const {slug,documento} = await params
  const n = await sitio(slug)
  return {title:`${documento==='terminos'?'Términos y condiciones':'Aviso de privacidad'} · ${n.name}`}
}

export default async function Documento({params}:{params:Promise<{slug:string;documento:string}>}) {
  const {slug,documento} = await params
  if (!['terminos','aviso-de-privacidad'].includes(documento)) notFound()
  const n = await sitio(slug)
  const aviso = documento==='aviso-de-privacidad'
  const {rows:[{texto}]} = await db.query(aviso?'SELECT get_public_privacy_notice($1) texto':'SELECT get_public_terms($1) texto',[slug])
  if (!texto) notFound()
  return <article className="ficha">
    <a href={`/b/${slug}`}>← Volver al negocio</a>
    <h1>{aviso?'Aviso de privacidad':'Términos y condiciones'}</h1>
    <small>Versión {texto.version} · Actualización: {new Date(texto.published_at).toLocaleDateString('es-MX',{timeZone:n.timezone})}</small>
    <p>{n.legal_name} · {n.address_text} · {n.contact_email}</p>
    <p>{texto.body_md}</p>
  </article>
}
