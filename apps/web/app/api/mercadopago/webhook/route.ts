import type { NextRequest } from 'next/server'
import { verificar, verificarNegocio } from '../../../../lib/mercado'
import { db } from '../../../../lib/sesion'

export async function POST(req:NextRequest) {
  const id=req.nextUrl.searchParams.get('data.id')||''
  const negocio=req.nextUrl.searchParams.get('negocio')||''
  const firmaNegocio=req.nextUrl.searchParams.get('firma')||''
  if (!verificar(id,req.headers.get('x-request-id')||'',req.headers.get('x-signature')||'')) return new Response(null,{status:401})
  if (!verificarNegocio(negocio,firmaNegocio)) return new Response(null,{status:403})
  const aviso=await req.json().catch(()=>null)
  if (aviso?.type!=='payment'||String(aviso.data?.id)!==id) return new Response(null,{status:400})
  await db.query('SELECT app.notificar_mp($1,$2)',[negocio,id])
  return new Response(null,{status:200})
}
