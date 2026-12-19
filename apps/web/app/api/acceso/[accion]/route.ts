import { randomBytes, randomUUID } from 'node:crypto'
import { NextResponse, type NextRequest } from 'next/server'
import { aceptable, enlace, huella, proteger, verificar } from '../../../../lib/claves'
import { cookie, db } from '../../../../lib/sesion'
import { reservar } from '../../../../lib/limites'

const opciones = { httpOnly: true, secure: true, sameSite: 'lax', path: '/' } as const

export async function POST(req: NextRequest, ctx: { params: Promise<{ accion: string }> }) {
  const { accion } = await ctx.params
  const origen = process.env.APP_ORIGIN
  const error = (mensaje: string, status = 400, espera = 0) =>
    NextResponse.json({ mensaje }, { status, headers: espera ? { 'Retry-After': String(espera) } : {} })
  const limite = (espera: number) => error(`Demasiados intentos. Vuelve en ${Math.ceil(espera / 60)} min.`, 429, espera)
  if (!origen || req.headers.get('origin') !== origen || req.headers.get('host') !== new URL(origen).host)
    return error('Origen no permitido.', 403)
  try {
    if (accion === 'salir') {
      const token = req.cookies.get(cookie)?.value
      if (token) await db.query('SELECT app.cerrar_sesion($1)', [huella(token)])
      const res = NextResponse.redirect(new URL('/', origen), 303)
      res.cookies.set(cookie, '', { ...opciones, maxAge: 0 })
      return res
    }
    const datos = await req.formData()
    const correo = String(datos.get('correo') ?? '').trim().toLowerCase()
    const clave = String(datos.get('clave') ?? '')
    if (accion === 'restablecer' || accion === 'invitacion') {
      if (!aceptable(clave)) return error('Usa de 10 a 128 caracteres y evita contraseñas comunes.')
      const token = String(datos.get('token') ?? '')
      if (!/^[\w-]{43}$/.test(token)) return error('Solicita un enlace nuevo.')
      const intento = await reservar('cambio', token, 5, 900)
      if (intento.espera) return limite(intento.espera)
      if (accion === 'invitacion') {
        const nombre = String(datos.get('nombre') ?? '').trim()
        if (!nombre || nombre.length > 120 || !datos.get('aviso_privacidad') || !datos.get('terminos_plataforma'))
          return error('Escribe tu nombre y acepta ambos documentos.')
        const { rows: [fila] } = await db.query(`SELECT app.aceptar_invitacion($1,$2,$3,$4,$5,$6,'127.0.0.1') AS aceptada`,
          [huella(token), nombre, await proteger(clave), huella(clave.trim().toLowerCase()),
            datos.get('aviso_privacidad'), datos.get('terminos_plataforma')])
        if (!fila.aceptada) return error('Revisa que la clave sea distinta del correo o pide otra invitación.')
        const res = NextResponse.json({ destino: '/' })
        res.cookies.set(cookie, '', { ...opciones, maxAge: 0 })
        return res
      }
      const { rows: [fila] } = await db.query('SELECT app.restablecer($1,$2,$3) AS valido',
        [huella(token), await proteger(clave), huella(clave.trim().toLowerCase())])
      if (!fila.valido) return error('Revisa que tu contraseña sea distinta del correo o solicita un enlace nuevo.')
      const res = NextResponse.json({ destino: '/?actualizada=1' })
      res.cookies.set(cookie, '', { ...opciones, maxAge: 0 })
      return res
    }
    if (correo.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(correo)) return error('Revisa el correo electrónico.')
    if (accion === 'recuperar') {
      const intento = await reservar('recuperacion', correo, 3, 3600)
      if (intento.espera) return limite(intento.espera)
      const id = randomUUID()
      await db.query('SELECT app.solicitar_recuperacion($1,$2,$3)', [correo, id, huella(enlace(id))])
      return NextResponse.json({ enviado: true })
    }
    if (accion !== 'entrar' || !clave || clave.length > 128) return error('Revisa tus datos.')
    // Servidor de desarrollo vinculado solo a localhost, sin proxy externo.
    const ip = await reservar('ip', 'localhost', 20, 900)
    if (ip.espera) return limite(ip.espera)
    const intento = await reservar('correo', correo, 5, 900)
    if (intento.espera) { await ip.liberar(); return limite(intento.espera) }
    const { rows: [cuenta] } = await db.query('SELECT * FROM app.credencial($1)', [correo])
    if (!await verificar(clave, cuenta?.clave)) return error('El correo o la contraseña son incorrectos.', 401)
    const token = randomBytes(32).toString('base64url')
    await Promise.all([ip.liberar(), intento.liberar()])
    const { rows: [fila] } = await db.query('SELECT app.abrir_sesion($1,$2,$3) AS abierta',
      [cuenta.usuario, cuenta.clave, huella(token)])
    if (!fila.abierta) return error('Vuelve a iniciar sesión.', 401)
    const res = NextResponse.json({ destino: '/panel' })
    res.cookies.set(cookie, token, { ...opciones, maxAge: 604800 })
    console.log(JSON.stringify({ evento: 'sesion.iniciada' }))
    return res
  } catch {
    console.error(JSON.stringify({ evento: 'acceso.no_disponible' }))
    return error('El servicio no está disponible. Inténtalo de nuevo en un momento.', 503)
  }
}
