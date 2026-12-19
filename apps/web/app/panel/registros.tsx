import type { Contexto } from './agenda'
import { fechaValida, movimientos, pagina } from '../../lib/libro'
import { metodos } from '../../lib/importes'
import { pesos } from '../../lib/formato'
import { Edicion } from './edicion'
import { Cobro } from './captura'

function Paginas({q,total}:{q:URLSearchParams;total:number}) {
  const actual = pagina(q)
  function url(p:number) {
    const destino = new URLSearchParams(q)
    destino.set('pagina',String(p))
    return `/panel?${destino}`
  }
  return <div className="periodo">
    {actual>1 && <a href={url(actual-1)}>← Anterior</a>}
    {total?`Página ${actual} de ${Math.ceil(total/20)}`:'Sin resultados'}
    {actual*20<total && <a href={url(actual+1)}>Siguiente →</a>}
  </div>
}

function Fechas({desde,hasta}:{desde:string;hasta:string}) {
  return <>
    <label>Desde<input type="date" name="desde" defaultValue={desde}/></label>
    <label>Hasta<input type="date" name="hasta" defaultValue={hasta}/></label>
  </>
}

export async function Libro({db,local,acceso,filtros:q}:Contexto) {
  const dueno = acceso.rol==='dueno'
  const {rows,desde,hasta,hoy} = await movimientos(db,q,local.timezone,dueno)
  const {rows:equipo} = await db.query('SELECT id,display_name,is_active FROM professionals ORDER BY display_name')
  const totales = rows[0]
  const tipos = ['servicio','venta_directa',...(dueno?['gasto']:[])]
  return <>
    <Cobro equipo={equipo.filter(p=>p.is_active)}/>
    {dueno && <details className="tarjeta"><summary>＋ Registrar gasto</summary>
      <Edicion accion="gasto" boton="Registrar gasto">
        <label>Categoría<select name="categoria">{['renta','insumos','nomina','servicios','publicidad','otro']
          .map(k=><option key={k} value={k}>{k==='nomina'?'nómina':k}</option>)}</select></label>
        <label>Fecha<input type="date" name="fecha" max={hoy} defaultValue={hoy} required/></label>
        <label>Monto MXN<input name="monto" inputMode="decimal" required/></label>
        <label>Descripción<input name="descripcion" maxLength={500}/></label>
      </Edicion>
    </details>}
    <div className="tarjeta"><form className="edicion">
      <input type="hidden" name="vista" value="movimientos"/>
      <Fechas desde={desde} hasta={hasta}/>
      {([['tipo','Tipo',tipos],['estado','Estado',['activa','cancelada']],['metodo','Método',[...metodos,'pago_en_linea']]] as const)
        .map(([k,t,opciones])=><label key={k}>{t}<select name={k} defaultValue={q.get(k)||''}><option value="">Todos</option>
          {opciones.map(v=><option key={v} value={v}>{v.replaceAll('_',' ')}</option>)}</select></label>)}
      <label>Profesional<select name="profesional" defaultValue={q.get('profesional')||''}><option value="">Todos</option>
        {equipo.map(p=><option key={p.id} value={p.id}>{p.display_name}</option>)}</select></label>
      <button className="primario">Aplicar filtros</button>
    </form>
      {dueno && <a href={`/api/movimientos?${q}`} download>Descargar CSV del filtro ↓</a>}
    </div>
    <div className="totales">
      <span>Ingresos sin propinas<strong>{pesos(Number(totales?.ingresos||0))}</strong></span>
      {dueno && <span>Gastos<strong>{pesos(Number(totales?.gastos||0))}</strong></span>}
      <span>Procesamiento<strong>{pesos(Number(totales?.tarifas||0))}</strong></span>
    </div>
    <div className="tarjeta">{rows.map(r=><div className="registro" key={r.id}>
      <small>{r.momento} · {r.tipo.replaceAll('_',' ')} · {r.autor||'Sistema'}</small>
      <strong>{r.concepto} · {pesos(Number(r.monto))}</strong>
      <small>{[r.cliente,r.profesional,r.metodo,Number(r.propina)>0?`Propina ${pesos(Number(r.propina))}`:''].filter(Boolean).join(' · ')}</small>
      {r.referencia && <small>{r.pago.replaceAll('_',' ')} · Ref. {r.referencia} · Comisión {pesos(Number(r.tarifa))}
        {' · '}Neto {pesos(Number(r.monto)-Number(r.tarifa))}</small>}
      {r.estado==='cancelada'?<p>Cancelada · {r.motivo} · {r.cancelo||'Sistema'} · {r.cancelacion}</p>:
        dueno && r.metodo!=='pago_en_linea' && <details><summary>Cancelar movimiento</summary>
          <Edicion id={r.id} accion={r.tipo==='gasto'?'cancelar_gasto':'cancelar_cobro'} boton="Confirmar cancelación"
            confirmar={r.tipo==='servicio'?'Se reabrirá la cita para cobrarla de nuevo. ¿Continuar?':'¿Cancelar este movimiento?'}>
            <label className="ancho">Motivo<input name="motivo" minLength={5} maxLength={500} required/></label>
          </Edicion></details>}
    </div>)}<Paginas q={q} total={Number(totales?.total||0)}/></div>
  </>
}

export async function Clientes({db,local,filtros:q}:Contexto) {
  const buscar = q.get('buscar')||''
  const id = q.get('cliente')||''
  if (id) {
    const {rows:[c]} = await db.query('SELECT name,email,phone_normalized FROM clients WHERE id::text=$1',[id])
    if (!c) return <p>Cliente no disponible.</p>
    const {rows} = await db.query(`SELECT a.id,a.service_name,a.status,p.display_name,
      to_char(a.starts_at AT TIME ZONE $2,'DD/MM/YYYY HH24:MI') fecha,t.status cobro,t.charged_amount_cents,
      t.payment_method,t.id tx,count(*) OVER() total FROM appointments a JOIN professionals p ON p.id=a.professional_id
      LEFT JOIN transactions t ON t.appointment_id=a.id WHERE a.client_id=$1
      ORDER BY a.starts_at DESC,t.charged_at DESC LIMIT 20 OFFSET $3`,[id,local.timezone,(pagina(q)-1)*20])
    return <div className="tarjeta"><a href="/panel?vista=clientes">← Directorio</a>
      <h2>{c.name}</h2><p>{[c.phone_normalized,c.email].filter(Boolean).join(' · ')}</p>
      {rows.map(r=><div className="registro" key={r.tx||r.id}>
        <small>{r.fecha} · {r.display_name}</small><strong>{r.service_name} · {r.status==='no_show'?'inasistencia':r.status}</strong>
        {r.tx && <small>Transacción {r.cobro} · {pesos(Number(r.charged_amount_cents))} · {r.payment_method}</small>}
      </div>)}<Paginas q={q} total={Number(rows[0]?.total||0)}/></div>
  }
  const {rows} = await db.query(`WITH directorio AS (
    SELECT id,name,email,phone_normalized,count(*) OVER() total FROM clients WHERE
      strpos(lower(name),lower($1))>0 OR strpos(phone_normalized,$1)>0 ORDER BY name,id LIMIT 20 OFFSET $2)
    SELECT c.*,v.visitas,v.ultima,
      (SELECT sum(charged_amount_cents) FROM transactions WHERE client_id=c.id AND status='activa') gastado
    FROM directorio c CROSS JOIN LATERAL (SELECT count(*) visitas,to_char(max(starts_at) AT TIME ZONE $3,'DD/MM/YYYY') ultima
      FROM appointments WHERE client_id=c.id AND status='completada') v ORDER BY c.name,c.id`,[buscar,(pagina(q)-1)*20,local.timezone])
  return <div className="tarjeta">
    <form className="edicion"><input type="hidden" name="vista" value="clientes"/>
      <label className="ancho">Nombre o teléfono<input type="search" name="buscar" defaultValue={buscar}/></label>
      <button className="primario">Buscar</button></form>
    {rows.map(c=><div key={c.id} className="registro">
      <a href={`/panel?vista=clientes&cliente=${c.id}`}>{c.name} →</a>
      <small>{[c.phone_normalized,c.email].filter(Boolean).join(' · ')}</small>
      {c.visitas} visitas · Última: {c.ultima||'—'} · {pesos(Number(c.gastado||0))}
    </div>)}<Paginas q={q} total={Number(rows[0]?.total||0)}/>
  </div>
}

export async function Auditoria({db,local,filtros:q}:Contexto) {
  const desde = fechaValida(q.get('desde')), hasta = fechaValida(q.get('hasta'))
  const {rows} = await db.query(`SELECT a.id,a.action,a.reason,a.entity_id,coalesce(u.full_name,a.actor_type::text) autor,
    to_char(a.created_at AT TIME ZONE $1,'DD/MM/YYYY HH24:MI') fecha,a.old_values,a.new_values,count(*) OVER() total
    FROM audit_logs a LEFT JOIN users u ON u.id=a.actor_user_id WHERE
      ($2::date IS NULL OR a.created_at>=($2::date::timestamp AT TIME ZONE $1)) AND
      ($3::date IS NULL OR a.created_at<(($3::date+1)::timestamp AT TIME ZONE $1)) AND
      strpos(lower(a.action),lower($4))>0 AND strpos(lower(coalesce(u.full_name,a.actor_type::text)),lower($5))>0
    ORDER BY a.created_at DESC,a.id DESC LIMIT 20 OFFSET $6`,
    [local.timezone,desde||null,hasta||null,q.get('accion')||'',q.get('autor')||'',(pagina(q)-1)*20])
  return <div className="tarjeta"><form className="edicion"><input type="hidden" name="vista" value="auditoria"/>
    <Fechas desde={desde} hasta={hasta}/>
    <label>Usuario<input name="autor" defaultValue={q.get('autor')||''}/></label>
    <label>Acción<input name="accion" defaultValue={q.get('accion')||''}/></label>
    <button className="primario">Filtrar actividad</button></form>
    {rows.map(r=><details key={r.id} className="registro"><summary>{r.fecha} · {r.autor} · {r.action}</summary>
      <small>Registro: {r.entity_id}</small>{r.reason}
      {r.old_values && <p>Antes: {JSON.stringify(r.old_values)}</p>}
      {r.new_values && <p>Después: {JSON.stringify(r.new_values)}</p>}
    </details>)}
    <Paginas q={q} total={Number(rows[0]?.total||0)}/>
  </div>
}
