'use client'

import { useEffect, useRef, useState, type FormEvent } from 'react'

type Accion = 'entrar' | 'recuperar' | 'restablecer' | 'invitacion'
const textos = {
  invitacion: ['Crea tu cuenta', 'Elige una contraseña de al menos 10 caracteres.', 'Aceptar invitación'],
  entrar: ['Iniciar sesión', 'Ingresa a tu panel de negocio.', 'Iniciar sesión'],
  recuperar: ['Recupera tu acceso', 'Te enviaremos un enlace para cambiar tu contraseña.', 'Enviar enlace'],
  restablecer: ['Nueva contraseña', 'Usa entre 10 y 128 caracteres. Evita claves comunes y tu correo.', 'Guardar contraseña']
}

type Documento = { doc_type: string; title: string; body_md: string; version: string }
export default function Formulario({ accion, actualizada, documentos }: { accion: Accion; actualizada?: boolean; documentos?: Documento[] }) {
  const [titulo, descripcion, boton] = textos[accion]
  const [error, cambiarError] = useState('')
  const [visible, mostrar] = useState(false)
  const [ocupado, esperar] = useState(false)
  const [enviado, confirmar] = useState(false)
  const token = useRef('')
  useEffect(() => {
    if ((accion === 'restablecer' || accion === 'invitacion') && location.hash) {
      token.current = location.hash.slice(1)
      history.replaceState(null, '', location.pathname)
    }
  }, [accion])

  async function enviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (ocupado) return
    esperar(true)
    cambiarError('')
    const datos = new FormData(e.currentTarget)
    if (token.current) datos.set('token', token.current)
    try {
      const respuesta = await fetch(`/api/acceso/${accion}`, { method: 'POST', body: datos })
      const resultado = await respuesta.json()
      if (!respuesta.ok) cambiarError(resultado.mensaje)
      else if (resultado.enviado) confirmar(true)
      else location.replace(resultado.destino)
    } catch {
      cambiarError('No pudimos conectar. Revisa tu conexión e inténtalo de nuevo.')
    } finally { esperar(false) }
  }

  if (enviado) return <div role="status"><h1>Revisa tu correo</h1>
    <p>Si el correo está registrado, recibirás un enlace válido por 30 minutos.</p>
    <a href="/">Volver al inicio de sesión</a></div>
  return <form method="post" action={`/api/acceso/${accion}`} onSubmit={enviar}>
    <h1>{titulo}</h1><p>{descripcion}</p>
    {actualizada && <p className="aviso" role="status">Contraseña actualizada. Ya puedes iniciar sesión.</p>}
    {accion === 'invitacion' && <label>Nombre completo<input name="nombre" autoComplete="name" maxLength={120} required/></label>}
    {(accion === 'entrar' || accion === 'recuperar') && <>
      <label htmlFor="correo">Correo electrónico</label>
      <input id="correo" name="correo" autoComplete="username" type="email" placeholder="nombre@ejemplo.com" maxLength={254} required/>
    </>}
    {accion !== 'recuperar' && <>
      <label htmlFor="clave">{accion === 'entrar' ? 'Contraseña' : 'Nueva contraseña'}</label>
      <div className="clave">
        <input id="clave" name="clave" type={visible ? 'text' : 'password'} placeholder="••••••••••"
          autoComplete={accion === 'entrar' ? 'current-password' : 'new-password'}
          minLength={accion === 'entrar' ? 1 : 10} maxLength={128} required/>
        <button type="button" aria-label={visible ? 'Ocultar contraseña' : 'Mostrar contraseña'} onClick={() => mostrar(!visible)}>
          <svg width="21" height="21" fill="none" stroke="currentColor" strokeWidth="1.8" viewBox="0 0 24 24" aria-hidden="true">
            <path d="M2 12Q12 -3 22 12Q12 27 2 12Z"/><circle cx="12" cy="12" r="3"/>
            {visible && <path d="M3 3L21 21"/>}
          </svg>
        </button>
      </div>
    </>}
    {documentos?.map(doc => <div key={doc.doc_type}>
      <details><summary>{doc.title}</summary><p>{doc.body_md}</p></details>
      <label className="check"><input type="checkbox" name={doc.doc_type} value={doc.version} required/>
        {doc.doc_type === 'aviso_privacidad' ? 'Acepto el aviso de privacidad' : 'Acepto los términos de uso'}</label>
    </div>)}
    {accion === 'entrar' && <a className="olvido" href="/recuperar">¿Olvidaste tu contraseña?</a>}
    <div role="alert">{error}</div>
    <button className="primario" disabled={ocupado}>{ocupado ? 'Un momento…' : boton}
      <svg width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2" viewBox="0 0 24 24" aria-hidden="true"><path d="M3 12H20M13 5L20 12L13 19"/></svg>
    </button>
    {accion !== 'entrar' && <a href="/">Volver al inicio de sesión</a>}
  </form>
}
