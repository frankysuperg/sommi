import { createCipheriv, createDecipheriv, createHmac, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto'
import Redis from 'ioredis'
import type { PoolClient, conectar } from '@sommi/db'

export type Base = ReturnType<typeof conectar>
export function simulador() {
  return process.env.MP_MODO==='local' && /^http:\/\/localhost:\d+$/.test(process.env.APP_ORIGIN||'')
}
function variable(k:string) {
  const v=process.env[k]
  if (!v) throw new Error(`Falta configurar ${k}`)
  return v
}
function sandbox() {
  if (process.env.MP_MODO!=='sandbox'||process.env.NODE_ENV==='production') throw new Error('Usa el entorno de desarrollo sandbox')
}
function llave() {
  if (!simulador()) sandbox()
  const valor=variable('MP_LOCAL_KEY')
  if (!/^[a-f0-9]{64}$/.test(valor)) throw new Error('Revisa MP_LOCAL_KEY: se requieren 32 bytes en hexadecimal')
  return Buffer.from(valor,'hex')
}
function cifrar(valor:string,contexto:string) {
  const iv=randomBytes(12)
  const aes=createCipheriv('aes-256-gcm',llave(),iv)
  aes.setAAD(Buffer.from(contexto))
  const texto=Buffer.concat([aes.update(valor,'utf8'),aes.final()])
  return Buffer.concat([iv,aes.getAuthTag(),texto])
}
function descifrar(blob:Buffer,contexto:string) {
  const aes=createDecipheriv('aes-256-gcm',llave(),blob.subarray(0,12))
  aes.setAAD(Buffer.from(contexto))
  aes.setAuthTag(blob.subarray(12,28))
  return Buffer.concat([aes.update(blob.subarray(28)),aes.final()]).toString()
}
function secretoAviso() {
  return variable(simulador()?'MP_FIRMA_LOCAL':'MP_WEBHOOK_SECRET')
}
export function firma(id:string,solicitud:string,ts:string) {
  const clave=secretoAviso()
  return createHmac('sha256',clave).update(`id:${id.toLowerCase()};request-id:${solicitud};ts:${ts};`).digest('hex')
}
export function verificar(id:string,solicitud:string,cabecera:string) {
  const partes=Object.fromEntries(cabecera.split(',').map(p=>p.trim().split('=')))
  if (!solicitud || !/^[\w-]{1,100}$/.test(id)||!/^\d{10}(\d{3})?$/.test(partes.ts)||!/^[0-9a-f]{64}$/.test(partes.v1)) return false
  if (Math.abs(Date.now()-Number(partes.ts)*(partes.ts.length===10?1000:1))>300000) return false
  return timingSafeEqual(Buffer.from(partes.v1),Buffer.from(firma(id,solicitud,partes.ts)))
}
// El negocio de la URL no es confiable por sí solo: se firma con el mismo
// secreto del webhook y se valida antes de encolar cualquier aviso.
export function firmaNegocio(negocio:string) {
  return createHmac('sha256',secretoAviso()).update(`negocio:${negocio}`).digest('hex')
}
export function verificarNegocio(negocio:string,firmaNegocioRecibida:string) {
  if (!/^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(negocio)||!/^[0-9a-f]{64}$/.test(firmaNegocioRecibida)) return false
  return timingSafeEqual(Buffer.from(firmaNegocioRecibida,'hex'),Buffer.from(firmaNegocio(negocio),'hex'))
}
export function urlAviso(negocio:string) {
  const url=new URL('/api/mercadopago/webhook',variable('APP_ORIGIN'))
  url.searchParams.set('negocio',negocio)
  url.searchParams.set('firma',firmaNegocio(negocio))
  return url.href
}

async function api(ruta:string,token?:string,body?:object,clave?:string) {
  sandbox()
  const headers=new Headers({'Content-Type':'application/json'})
  if (token) headers.set('Authorization',`Bearer ${token}`)
  if (clave) headers.set('X-Idempotency-Key',clave)
  const r=await fetch('https://api.mercadopago.com'+ruta,{method:body?'POST':'GET',headers,
    body:body?JSON.stringify(body):undefined,cache:'no-store',redirect:'error',signal:AbortSignal.timeout(7000)})
  if (!r.ok) throw new Error(`Mercado Pago ${r.status}`)
  return r.json()
}
const retorno=()=>`${variable('APP_ORIGIN')}/api/mercadopago/oauth`
export function autorizar(state:string) {
  if (simulador()) return `${retorno()}?${new URLSearchParams({state,code:'simulacion'})}`
  sandbox()
  const url=new URL('https://auth.mercadopago.com.mx/authorization')
  url.search=new URLSearchParams({client_id:variable('MP_CLIENT_ID'),response_type:'code',platform_id:'mp',
    redirect_uri:retorno(),state}).toString()
  return url.href
}
export async function conectarCuenta(db:PoolClient,negocio:string,usuario:string,code:string) {
  const local=simulador()
  if (local && code!=='simulacion') throw new Error('Código inválido')
  const datos=local?{user_id:`local-${negocio}`,access_token:randomUUID(),refresh_token:randomUUID(),expires_in:31536000,live_mode:false}:
    await api('/oauth/token',undefined,{client_id:variable('MP_CLIENT_ID'),client_secret:variable('MP_CLIENT_SECRET'),
      grant_type:'authorization_code',test_token:true,code,redirect_uri:retorno()})
  if (datos.live_mode!==false || !datos.access_token || !datos.user_id || !(datos.expires_in>0)) throw new Error('Se requiere cuenta de prueba')
  const vendedor=String(datos.user_id)
  const prefijo=`${negocio}:${vendedor}:`
  await db.query(`SELECT save_payment_account_tokens($1,$2,$3,$4,$5,$6,1::smallint,now()+make_interval(secs=>$7))`,
    [negocio,usuario,vendedor,local?'Simulador local':`Pruebas · ${vendedor.slice(-4)}`,cifrar(datos.access_token,prefijo+'acceso'),
      datos.refresh_token?cifrar(datos.refresh_token,prefijo+'renovacion'):null,datos.expires_in])
}
async function renovarToken(vendedor:string,renovacion:string) {
  if (simulador()) return {access_token:randomUUID(),refresh_token:renovacion,
    expira:new Date(Date.now()+31536000000)}
  const datos=await api('/oauth/token',undefined,{client_id:variable('MP_CLIENT_ID'),client_secret:variable('MP_CLIENT_SECRET'),
    grant_type:'refresh_token',refresh_token:renovacion})
  if (datos.live_mode!==false || !datos.access_token || !(Number(datos.expires_in)>0)
    || (datos.user_id!=null && String(datos.user_id)!==vendedor))
    throw new Error('No se pudo renovar la conexión de Mercado Pago')
  return {access_token:String(datos.access_token),
    refresh_token:datos.refresh_token?String(datos.refresh_token):renovacion,
    expira:new Date(Date.now()+Number(datos.expires_in)*1000)}
}
export async function cuenta(db:Base,n:string,worker=false) {
  const cliente=await db.connect()
  let abierta=false
  try {
    await cliente.query('BEGIN')
    abierta=true
    if (!worker) await cliente.query("SELECT set_config('app.tenant_id',$1,true)",[n])
    const {rows:[c]}=await cliente.query('SELECT * FROM get_payment_account_token($1)',[n])
    if (!c || c.key_version!==1 || c.provider_user_id.startsWith('local-')!==simulador())
      throw new Error('Vuelve a conectar la cuenta de prueba')
    let token:string
    if (new Date(c.token_expires_at).getTime()<=Date.now()+60000) {
      if (!c.refresh_token_enc) throw new Error('Vuelve a conectar la cuenta de prueba')
      const renovacion=descifrar(Buffer.from(c.refresh_token_enc),`${n}:${c.provider_user_id}:renovacion`)
      await cliente.query('ROLLBACK')
      abierta=false
      const nuevos=await renovarToken(String(c.provider_user_id),renovacion)
      await cliente.query('BEGIN')
      abierta=true
      if (!worker) await cliente.query("SELECT set_config('app.tenant_id',$1,true)",[n])
      await cliente.query('SELECT app.renovar_tokens_cuenta($1,$2,$3,$4,$5,1::smallint)',[
        c.payment_account_id,n,cifrar(nuevos.access_token,`${n}:${c.provider_user_id}:acceso`),
        nuevos.refresh_token?cifrar(nuevos.refresh_token,`${n}:${c.provider_user_id}:renovacion`):null,
        nuevos.expira])
      await cliente.query('COMMIT')
      abierta=false
      token=nuevos.access_token
    } else {
      token=descifrar(Buffer.from(c.access_token_enc),`${n}:${c.provider_user_id}:acceso`)
    }
    return {token,vendedor:String(c.provider_user_id),id:String(c.payment_account_id)}
  } finally {
    if (abierta) { try {await cliente.query('ROLLBACK')} catch {} }
    cliente.release()
  }
}

export async function preferencia(db:Base,hash:string) {
  const {rows:[a]}=await db.query('SELECT * FROM app.checkout($1)',[hash])
  if (!a) throw new Error('Apartado vencido')
  const c=await cuenta(db,a.negocio)
  if (c.vendedor!==a.vendedor) throw new Error('Cuenta distinta')
  if (a.destino) return a.destino as string
  const ref=randomUUID()
  let id:string=ref,destino='local'
  if (!simulador()) {
    const origen=variable('APP_ORIGIN')
    const vuelta=`${origen}/pago`
    const pref=await api('/checkout/preferences',c.token,{
      items:[{title:a.concepto,quantity:1,currency_id:'MXN',unit_price:Number(a.monto)/100}],
      external_reference:a.cita,metadata:{sommi_intento:ref},expires:true,expiration_date_to:a.vence.toISOString(),
      back_urls:{success:vuelta,pending:vuelta,failure:vuelta},auto_return:'approved',
      notification_url:urlAviso(a.negocio),
      payment_methods:{excluded_payment_types:['ticket','atm','bank_transfer','account_money','digital_currency'].map(id=>({id}))}
    },a.cita)
    const url=new URL(pref.sandbox_init_point)
    if (url.origin!=='https://sandbox.mercadopago.com.mx'||!pref.id) throw new Error('Checkout no disponible')
    id=pref.id
    destino=url.href
  }
  const {rows:[fila]}=await db.query('SELECT app.guardar_checkout($1,$2,$3,$4,$5) url',[hash,id,destino,ref,c.vendedor])
  return fila.url as string
}

// Almacén separado del simulador: el webhook solo comunica el identificador.
export async function almacen<T>(fn:(redis:Redis)=>Promise<T>) {
  if (!simulador()) throw new Error('Simulador desactivado')
  const redis=new Redis(variable('REDIS_URL'),{maxRetriesPerRequest:1,commandTimeout:2500})
  try {return await fn(redis)} finally {redis.disconnect()}
}
export async function simular(db:Base,hash:string,estado:string) {
  if (!simulador()||!['approved','rejected','pending'].includes(estado)) throw new Error('Simulación no disponible')
  const {rows:[a]}=await db.query('SELECT * FROM app.checkout($1)',[hash])
  if (!a?.intento || a.destino!=='local') throw new Error('No hay preferencia')
  const id=randomUUID(),solicitud=randomUUID(),ts=String(Math.floor(Date.now()/1000))
  const datos={id,status:estado,live_mode:false,external_reference:a.cita,collector_id:a.vendedor,
    metadata:{sommi_intento:a.intento},currency_id:'MXN',payment_type_id:'credit_card',transaction_amount:Number(a.monto)/100,
    fee_details:[{fee_payer:'collector',amount:Math.round(Number(a.monto)*35/1000)/100}],
    date_approved:new Date().toISOString(),date_last_updated:new Date().toISOString()}
  await almacen(r=>r.multi().set(`mp:pago:${id}`,JSON.stringify(datos),'EX',172800)
    .sadd(`mp:cita:${a.cita}`,id).expire(`mp:cita:${a.cita}`,172800).exec())
  const url=new URL(urlAviso(a.negocio))
  url.searchParams.set('data.id',id)
  const r=await fetch(url,{method:'POST',headers:{'x-request-id':solicitud,'x-signature':`ts=${ts},v1=${firma(id,solicitud,ts)}`},
    body:JSON.stringify({type:'payment',data:{id}}),signal:AbortSignal.timeout(4000)})
  if (!r.ok) throw new Error('Aviso pendiente de conciliación')
}
type Cuenta=Awaited<ReturnType<typeof cuenta>>
export async function buscar(c:Cuenta,cita:string):Promise<string[]> {
  if (simulador()) return almacen(r=>r.smembers(`mp:cita:${cita}`))
  const respuesta=await api(`/v1/payments/search?external_reference=${encodeURIComponent(cita)}`,c.token)
  return Array.isArray(respuesta.results)?respuesta.results.map((p:{id:number})=>String(p.id)):[]
}
function centimos(v:unknown) {
  const partes=/^(\d+)(?:\.(\d{1,2}))?$/.exec(String(v))
  if (!partes) throw new Error('Importe no válido')
  return Number(partes[1]+(partes[2]||'').padEnd(2,'0'))
}
function reembolsoDe(p:{refunds?:{id?:string;status?:string;amount?:number}[]},monto:number) {
  const lista=Array.isArray(p.refunds)?p.refunds:[]
  return lista.find(r=>r?.id && r.status==='approved' && centimos(r.amount)===monto)
    ?? lista.find(r=>r?.id && r.status==='approved') ?? lista.find(r=>r?.id)
}
export async function procesar(db:Base,n:string,id:string,c:Cuenta) {
  const p=simulador()?JSON.parse(await almacen(r=>r.get(`mp:pago:${id}`))||'null'):
    await api(`/v1/payments/${encodeURIComponent(id)}`,c.token)
  if (!p || String(p.id)!==id || p.live_mode!==false || String(p.collector_id)!==c.vendedor ||
    p.currency_id!=='MXN'||!['credit_card','debit_card','prepaid_card'].includes(p.payment_type_id))
    throw new Error('Pago no verificable')
  const monto=centimos(p.transaction_amount)
  const {rows:[{pref}]}=await db.query('SELECT app.validar_pago($1,$2,$3,$4,$5,$6) pref',
    [n,c.id,p.metadata?.sommi_intento,p.external_reference,c.vendedor,monto])
  if (!pref) throw new Error('La preferencia no coincide')
  const estado:Record<string,string>={approved:'aprobado',rejected:'rechazado',cancelled:'rechazado',
    pending:'pendiente',in_process:'pendiente',charged_back:'contracargo',refunded:'reembolsado'}
  const status=estado[p.status]
  if (!status) throw new Error('Estado desconocido')
  const devolucion=reembolsoDe(p,monto)
  const reembolsado=p.transaction_amount_refunded!=null?centimos(p.transaction_amount_refunded):
    devolucion?.amount!=null?centimos(devolucion.amount):undefined
  const datos={status,provider_payment_id:id,preference_id:pref,payment_account_id:c.id,appointment_id:p.external_reference,
    amount_cents:monto,approved_at:p.date_approved??p.date_created??new Date().toISOString(),
    rejected_at:p.date_last_updated??p.date_created??new Date().toISOString(),
    chargeback_at:p.date_last_updated??p.date_created??new Date().toISOString(),
    processing_fee_cents:(p.fee_details||[]).reduce((s:number,f:{fee_payer:string;amount:number})=>
      f.fee_payer==='collector'?s+centimos(f.amount):s,0),provider_refund_id:devolucion?.id,
    refund_amount_cents:status==='reembolsado'?reembolsado:undefined}
  const {rows:[r]}=await db.query(`SELECT process_webhook_event('mercado_pago',$1,'pago',$2,$3,true) resultado`,
    [`mp:${id}:${status}`,n,datos])
  return String(r.resultado)
}
export async function reembolsar(c:Cuenta,id:string,clave:string,monto:string|number) {
  const importe=Number(monto)
  if (simulador()) {
    const p=JSON.parse(await almacen(r=>r.get(`mp:pago:${id}`))||'null')
    if (!p || !['approved','refunded'].includes(p.status) || String(p.collector_id)!==c.vendedor
      || p.currency_id!=='MXN' || centimos(p.transaction_amount)!==importe)
      throw new Error('Pago no disponible')
    return almacen(async r=>{
      const existente=await r.get(`mp:reembolso:${clave}`)
      if (existente) return existente
      const previo=(Array.isArray(p.refunds)?p.refunds:[]).find((x:{id?:string;status?:string;amount?:number}) =>
        x?.id && x.status==='approved' && centimos(x.amount)===importe)
      if (previo?.id) return String(previo.id)
      const referencia=`local-${clave}`
      const actualizado={...p,status:'refunded',transaction_amount_refunded:importe/100,
        refunds:[...(Array.isArray(p.refunds)?p.refunds:[]),{id:referencia,status:'approved',amount:importe/100,
          currency_id:'MXN',date_created:new Date().toISOString()}]}
      await r.multi().set(`mp:pago:${id}`,JSON.stringify(actualizado),'EX',172800)
        .set(`mp:reembolso:${clave}`,referencia,'EX',172800).exec()
      return referencia
    })
  }
  const ruta=`/v1/payments/${encodeURIComponent(id)}/refunds`
  const previosRaw=await api(ruta,c.token)
  const previos=Array.isArray(previosRaw)?previosRaw:
    Array.isArray(previosRaw?.results)?previosRaw.results:[]
  const valido=(r:{id?:string|number;status?:string;amount?:number;currency_id?:string;payment_id?:string|number}) =>
    Boolean(r?.id) && r.status==='approved' && centimos(r.amount)===importe
      && (!r.currency_id||r.currency_id==='MXN') && (!r.payment_id||String(r.payment_id)===id)
  const previo=previos.find(valido)
  if (previo) return String(previo.id)
  if (previos.some((r:{status?:string})=>['pending','in_process','authorized'].includes(r.status||'')))
    throw new Error('Reembolso en proceso')
  const r=await api(ruta,c.token,{},clave)
  if (!valido(r)) throw new Error('Devolución no confirmada')
  return String(r.id)
}
