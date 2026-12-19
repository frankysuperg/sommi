import { Edicion } from './edicion'
import type { Contexto } from './agenda'
import { simulador } from '../../lib/mercado'
import { pesos } from '../../lib/formato'

export async function Pagos({db,local:n,filtros,acceso}:Contexto) {
  const {rows:[cuenta]}=await db.query(`SELECT provider_nickname FROM payment_accounts WHERE status='conectada'`)
  const {rows:[estado]}=await db.query(`SELECT app.documentos_pago($1) documentos,
    (SELECT count(*) FROM appointments WHERE status='pendiente_pago') pendientes,
    (SELECT count(*) FROM payments WHERE status='reembolso_pendiente') reembolsos`, [acceso.negocio])
  const {rows:[{alertas}]}=await db.query('SELECT app.alertas_pago($1) alertas',[acceso.negocio])
  const {rows}=await db.query(`SELECT p.provider_payment_id,p.status,p.amount_cents,p.processing_fee_cents,
    to_char(p.created_at AT TIME ZONE $1,'DD/MM/YYYY HH24:MI') fecha,r.id,r.attempts,r.last_error,
    r.attempts>=r.limite_intentos AND (r.next_retry_at IS NULL OR r.next_retry_at<=now()) agotado,
    r.created_at<now()-interval '15 minutes' AND p.status='reembolso_pendiente' demora
    FROM payments p LEFT JOIN payment_refunds r ON r.payment_id=p.id
    ORDER BY (p.status='reembolso_pendiente') DESC,p.created_at DESC LIMIT 50`,[n.timezone])
  return <>
    <div className="tarjeta"><h2>Mercado Pago · {simulador()?'Simulador local':'Sandbox'}</h2>
      <p>Pruebas sin dinero real. El negocio absorbe la comisión. El cliente paga el precio completo, sin recargos.</p>
      {['error','cancelada'].includes(filtros.get('conexion')||'') && <p role="alert">No se conectó la cuenta. Revisa los datos legales y la configuración de prueba.</p>}
      {!cuenta?<Edicion accion="conectar_mp" boton={simulador()?'Conectar cuenta simulada':'Autorizar Mercado Pago'}/>:
        <><strong>Cuenta conectada: {cuenta.provider_nickname}</strong>
          <p>{estado.pendientes} citas pendientes de pago · {estado.reembolsos} reembolsos pendientes</p>
          <Edicion accion="desconectar_mp" boton="Desconectar cuenta" confirmar="¿Desconectar la cuenta y desactivar nuevos pagos?"/></>}
    </div>
    <div className="tarjeta"><h2>Pago en línea · {n.online_payment_enabled?'Activo':'Inactivo'}</h2>
      {!estado.documentos && <p>Publica un aviso integral que mencione Mercado Pago y términos con política de cancelación y reembolso.
        <a href="/panel?vista=documentos">Revisar documentos →</a></p>}
      {n.online_payment_enabled?<Edicion accion="desactivar_pago" boton="Desactivar para nuevas reservas"/>:
        cuenta && estado.documentos && <Edicion accion="activar_pago" boton="Activar pago en línea">
          <label>Minutos para pagar<input type="number" min="10" max="30" name="espera" required defaultValue={n.payment_hold_minutes}/></label>
        </Edicion>}
    </div>
    <div className="tarjeta"><h2>Alertas de pagos</h2>
      {alertas.avisos_agotados>0 && <p role="alert">{alertas.avisos_agotados} aviso(s) de pago sin procesar tras agotar reintentos.
        Revisa la conexión con Mercado Pago y reconecta la cuenta para reintentarlos.</p>}
      {alertas.eventos_agotados>0 && <p role="alert">{alertas.eventos_agotados} evento(s) de Mercado Pago con error definitivo.
        Revisa la cuenta y solicita apoyo antes de reintentar.</p>}
      {alertas.reembolsos_demora>0 && <p role="alert">{alertas.reembolsos_demora} reembolso(s) pendiente(s) con demora o reintentos fallidos.
        Revisa las referencias en Pagos recientes.</p>}
      {alertas.reembolsos_fallidos>0 && <p role="alert">{alertas.reembolsos_fallidos} reembolso(s) esperan una nueva confirmación del proveedor.</p>}
      {!alertas.avisos_agotados && !alertas.eventos_agotados && !alertas.reembolsos_demora && !alertas.reembolsos_fallidos &&
        <p>Sin alertas de pagos pendientes.</p>}
      {(Number(estado.pendientes)||Number(estado.reembolsos)) ? <p>{estado.pendientes} cita(s) pendiente(s) de pago · {estado.reembolsos} reembolso(s) en proceso.</p>
        : <p>No hay citas pendientes de pago ni reembolsos en proceso.</p>}
    </div>
    <div className="tarjeta"><h2>Pagos recientes</h2>
      {!rows.length && <p>Aún no hay pagos.</p>}
      {rows.map(p=><div className="registro" key={p.provider_payment_id}>
        <strong>{pesos(Number(p.amount_cents))} · {p.status.replaceAll('_',' ')}</strong>
        <small>{p.fecha} · Ref. {p.provider_payment_id}</small>
        {p.processing_fee_cents!=null && <small>Comisión: {pesos(Number(p.processing_fee_cents))}</small>}
        {p.status==='reembolso_pendiente' && (p.agotado ? <>
          <p role="alert">Se agotaron los {p.attempts} intentos. Revisa el pago en Mercado Pago.</p>
          <Edicion accion="reintentar_reembolso" id={p.id} boton="Reintentar reembolso"/>
        </> : <small role={p.demora||p.last_error?'alert':undefined}>Reembolso en proceso · {p.attempts} intento(s).</small>)}
      </div>)}
    </div>
  </>
}
