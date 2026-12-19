import Formulario from '../formulario'
import { db } from '../../lib/sesion'

export default async function Invitacion() {
  const { rows } = await db.query(`SELECT doc_type,title,version,body_md FROM platform_public_documents
    WHERE doc_type IN ('aviso_privacidad','terminos_plataforma') ORDER BY doc_type`)
  if (rows.length !== 2) return <p>Faltan los documentos de la plataforma. Contacta al administrador.</p>
  return <Formulario accion="invitacion" documentos={rows}/>
}
