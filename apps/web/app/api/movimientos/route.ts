import { NextRequest } from 'next/server'
import { withTenant } from '@sommi/db'
import { db, cookie } from '../../../lib/sesion'
import { huella } from '../../../lib/claves'
import { movimientos } from '../../../lib/libro'

const pesos = (v:string|null)=>v==null?'':v.padStart(3,'0').slice(0,-2)+'.'+v.padStart(3,'0').slice(-2)
function linea(datos:unknown[]) {
  return datos.map(v=>{
    const texto = String(v??'').replace(/"/g,'""')
    return `"${/^\s*[=+@-]/.test(texto)?"'":''}${texto}"`
  }).join(',')
}
export async function GET(req:NextRequest) {
  const token = req.cookies.get(cookie)?.value
  const denegado = ()=>new Response('Sin acceso',{status:401})
  if (!token) return denegado()
  return await withTenant(db,huella(token),async (cliente,s)=>{
    if (s.rol!=='dueno') return new Response('Solo el dueño puede exportar.',{status:403})
    const {rows:[n]} = await cliente.query('SELECT slug,timezone FROM tenants WHERE id=$1',[s.negocio])
    const {rows,desde,hasta} = await movimientos(cliente,req.nextUrl.searchParams,n.timezone,true,true)
    const csv = [linea(['Fecha local','Tipo','Concepto','Cliente','Profesional','Método','Monto MXN','Propina MXN',
      'Estado','Registró','Motivo','Canceló','Fecha de cancelación','Referencia','Comisión de procesamiento MXN','Neto tras procesamiento MXN']),
      ...rows.map(r=>linea([r.momento,r.tipo,r.concepto,r.cliente,r.profesional,r.metodo,pesos(r.monto),pesos(r.propina),
        r.estado,r.autor,r.motivo,r.cancelo,r.cancelacion,r.referencia,pesos(r.tarifa),
        r.tarifa==null?'':pesos(String(BigInt(r.monto)-BigInt(r.tarifa)))]))]
    await cliente.query(`SELECT write_audit_log($1,'usuario',$2,'panel.exportar','movimientos',NULL,NULL,$3)`,
      [s.negocio,s.usuario,{desde,hasta,filas:rows.length}])
    return new Response('\ufeff'+csv.join('\r\n'),{headers:{'Content-Type':'text/csv; charset=utf-8',
      'Content-Disposition':`attachment; filename="movimientos_${n.slug}_${desde}_${hasta}.csv"`,'Cache-Control':'private, no-store'}})
  }) ?? denegado()
}
