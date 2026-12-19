import { NextRequest, NextResponse } from 'next/server'
import { withTenant } from '@sommi/db'
import { cookie, db } from '../../../lib/sesion'
import { huella } from '../../../lib/claves'
import { ErrorPanel, modificar } from '../../../lib/panel'
import { reservar } from '../../../lib/limites'

export async function POST(req: NextRequest) {
  const error = (mensaje: string, status: number) => NextResponse.json({ mensaje }, { status })
  const origen = process.env.APP_ORIGIN
  if (!origen || req.headers.get('origin') !== origen || req.headers.get('host') !== new URL(origen).host)
    return error('Origen no permitido.',403)
  const token = req.cookies.get(cookie)?.value
  if (!token) return error('Inicia sesión.',401)
  if (Number(req.headers.get('content-length')) > 2400000) return error('El archivo es demasiado grande.',413)
  try {
    const intento = await reservar('panel',token,120,60)
    if (intento.espera) return error('Espera un minuto e intenta nuevamente.',429)
    const datos = await req.formData()
    const resultado = await withTenant(db,huella(token),(cliente,acceso) => modificar(cliente,acceso,datos,huella(token)))
    if (!resultado) return error('Tu sesión venció.',401)
    return NextResponse.json(resultado)
  } catch (e) {
    if (e instanceof ErrorPanel) return error(e.message,e.status)
    const { code, constraint } = e as { code?: string; constraint?: string }
    if (code === '42501') return error('Tu rol no permite esta acción.',403)
    if (code === 'P0006') return error('Hay pagos o reembolsos pendientes. Revisa los totales en Pagos.',409)
    if (code === 'P0002') return error('El registro ya no está disponible.',404)
    if (code === 'P0004') return error('El estado de la cita ya cambió.',409)
    if (code === '23P01') return error('El horario coincide con otro bloque. Revisa las horas.',409)
    if (code === '23505') return error('Ya existe ese enlace, versión o cuenta. Usa otro valor.',409)
    if (code === '23503') return error('Referencia no disponible o con historial. Si es un servicio, desactívalo.',409)
    if (constraint === 'tenants_rfc_format') return error('Revisa el formato del RFC mexicano.',422)
    if (constraint === 'tenants_slug_format') return error('Enlace inválido o reservado. Usa letras minúsculas, números y guiones.',422)
    if (code?.startsWith('22') || code === '23514') return error('Revisa los datos obligatorios, los rangos y los requisitos de publicación.',422)
    console.error(JSON.stringify({evento:'panel.error',code}))
    return error('No pudimos guardar los cambios. Intenta de nuevo.',503)
  }
}
