import type { PoolClient } from '@sommi/db'

export function fechaValida(v:string|null) {
  return v && /^\d{4}-\d\d-\d\d$/.test(v) && +v.slice(0,4)>0 && !isNaN(Date.parse(v)) &&
    new Date(v).toISOString().startsWith(v) ? v : ''
}

export const pagina = (q:URLSearchParams)=>Math.min(1000000,Math.max(1,parseInt(q.get('pagina')||'1',10)||1))
export const hoyLocal = (zona:string)=>new Intl.DateTimeFormat('sv-SE',{timeZone:zona}).format(new Date())

export async function movimientos(db:PoolClient,q:URLSearchParams,zona:string,dueno:boolean,exportar=false) {
  const hoy = hoyLocal(zona)
  const desde = fechaValida(q.get('desde'))||hoy.slice(0,8)+'01'
  const hasta = fechaValida(q.get('hasta'))||hoy
  const {rows} = await db.query(`WITH libro AS (
    SELECT t.id,t.type::text tipo,t.charged_at AT TIME ZONE $1 fecha,l.concept_name concepto,
      t.professional_id,p.display_name profesional,c.name cliente,t.payment_method::text metodo,
      t.charged_amount_cents monto,t.tip_cents propina,t.status::text estado,t.created_by_user_id,
      t.cancelled_by_user_id,t.cancelled_at,t.cancellation_reason motivo,
      pago.provider_payment_id referencia,pago.processing_fee_cents tarifa,pago.status::text pago
    FROM transactions t JOIN transaction_lines l ON l.transaction_id=t.id AND l.line_no=1
    LEFT JOIN professionals p ON p.id=t.professional_id LEFT JOIN clients c ON c.id=t.client_id
    LEFT JOIN payments pago ON pago.transaction_id=t.id
    WHERE t.charged_at>=($2::date::timestamp AT TIME ZONE $1) AND t.charged_at<(($3::date+1)::timestamp AT TIME ZONE $1)
    ${dueno?`UNION ALL SELECT id,'gasto',expense_date::timestamp,concat_ws(' · ',category::text,nullif(description,'')),
      NULL,NULL,NULL,NULL,amount_cents,0,CASE WHEN status='activo' THEN 'activa' ELSE 'cancelada' END,
      created_by_user_id,cancelled_by_user_id,cancelled_at,cancellation_reason,NULL,NULL,NULL
      FROM expenses WHERE expense_date BETWEEN $2 AND $3`:''}
    )
    SELECT b.*,to_char(fecha,'DD/MM/YYYY HH24:MI') momento,u.full_name autor,x.full_name cancelo,
      to_char(b.cancelled_at AT TIME ZONE $1,'DD/MM/YYYY HH24:MI') cancelacion,
      sum(monto) FILTER(WHERE tipo<>'gasto' AND estado='activa') OVER() ingresos,
      sum(monto) FILTER(WHERE tipo='gasto' AND estado='activa') OVER() gastos,
      sum(tarifa) FILTER(WHERE estado='activa') OVER() tarifas,count(*) OVER() total
    FROM libro b LEFT JOIN users u ON u.id=b.created_by_user_id LEFT JOIN users x ON x.id=b.cancelled_by_user_id
    WHERE ($4='' OR tipo=$4) AND ($5='' OR estado=$5) AND ($6='' OR metodo=$6)
      AND ($7='' OR professional_id::text=$7)
    ORDER BY fecha DESC,b.id LIMIT $8 OFFSET $9`,
    [zona,desde,hasta,...['tipo','estado','metodo','profesional'].map(k=>q.get(k)||''),exportar?null:20,exportar?0:(pagina(q)-1)*20])
  return {rows,desde,hasta,hoy}
}
