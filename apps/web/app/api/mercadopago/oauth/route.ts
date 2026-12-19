import { NextResponse, type NextRequest } from 'next/server'
import { withTenant } from '@sommi/db'
import { cookie, db } from '../../../../lib/sesion'
import { enlace, huella } from '../../../../lib/claves'
import { conectarCuenta } from '../../../../lib/mercado'

export async function GET(req:NextRequest) {
  const token=req.cookies.get(cookie)?.value
  const state=req.nextUrl.searchParams.get('state')||''
  const code=req.nextUrl.searchParams.get('code')
  const volver=(estado:string)=>NextResponse.redirect(new URL(`/panel?vista=pagos&conexion=${estado}`,process.env.APP_ORIGIN))
  if (!token) return new Response('Inicia sesión',{status:401})
  const sesion=huella(token)
  const autorizado=await withTenant(db,sesion,async (cliente,s)=>{
    if (s.rol!=='dueno') return false
    const [nonce]=state.split('.')
    if (state!==`${nonce}.${enlace(`${nonce}:${sesion}:${s.negocio}`,'oauth')}`) return false
    const r=await cliente.query(`UPDATE oauth_states SET consumed_at=now() WHERE state_hash=$1
      AND tenant_id=$2 AND user_id=$3 AND expires_at>now() AND consumed_at IS NULL`,[huella(state),s.negocio,s.usuario])
    return r.rowCount===1?s.negocio:false
  })
  if (!autorizado) return new Response('Autorización vencida o utilizada.',{status:403})
  if (!code) return volver('cancelada')
  try {
    const ok=await withTenant(db,sesion,async (cliente,s)=>{
      if (s.negocio!==autorizado||s.rol!=='dueno') return false
      await conectarCuenta(cliente,s.negocio,s.usuario,code)
      return true
    })
    return volver(ok?'lista':'error')
  } catch {return volver('error')}
}
