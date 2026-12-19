import { conectar } from '@sommi/db'
import nodemailer from 'nodemailer'
import { setTimeout as esperar } from 'node:timers/promises'
import { enlace } from '../lib/claves.ts'
import { fechaHora, pesos, politica } from '../lib/formato.ts'
import { pagos } from './pagos.ts'

if (process.env.NODE_ENV === 'production') throw new Error('Este envío requiere Mailpit local')
const db = conectar(process.env.WORKER_DATABASE_URL)
const correo = nodemailer.createTransport({
  host: process.env.SMTP_HOST, port: Number(process.env.SMTP_PORT), secure: false,
  connectionTimeout: 5000, socketTimeout: 10000
})
const repetir = process.argv.includes('--loop')
let siguiente=0
do {
  try {
    const revisar=Date.now()>=siguiente
    await pagos(db,revisar)
    if (revisar) siguiente=Date.now()+60000
  } catch(e) {
    console.error(JSON.stringify({evento:'pagos.error',code:(e as {code?:string}).code}))
    if (!repetir) process.exitCode=1
  }
  const { rows } = await db.query(`SELECT *,false AS invitacion FROM app.reclamar_recuperaciones()
    UNION ALL SELECT *,true FROM app.reclamar_invitaciones()`)
  for (const fila of rows) {
    try {
      const url = fila.invitacion
        ? `${process.env.APP_ORIGIN}/invitacion#${enlace(fila.solicitud, 'invite')}`
        : `${process.env.APP_ORIGIN}/restablecer#${enlace(fila.solicitud)}`
      const envio = await correo.sendMail({
        from: 'Sommi <acceso@sommi.invalid>', to: fila.destinatario,
        subject: fila.invitacion ? 'Te invitaron a Sommi' : 'Restablece tu contraseña de Sommi',
        text: fila.invitacion ? `Crea tu cuenta en las próximas 72 horas:\n\n${url}\n\nSi no esperabas esta invitación, ignora este correo.`
          : `Abre este enlace en los próximos 30 minutos para cambiar tu contraseña:\n\n${url}\n\nSi no lo solicitaste, ignora este correo.`
      })
      await db.query('SELECT mark_email_sent($1,$2)', [fila.id, envio.messageId])
      console.log(JSON.stringify({ evento: 'correo.enviado' }))
    } catch {
      await db.query('SELECT mark_email_failed($1,$2)', [fila.id, 'Fallo de entrega'])
      console.error(JSON.stringify({ evento: 'correo.fallido' }))
      if (!repetir) process.exitCode = 1
    }
  }
  const avisos = await db.query('SELECT * FROM app.reclamar_avisos_cita() UNION ALL SELECT * FROM app.avisos_pago()')
  for (const fila of avisos.rows) {
    try {
      const n = fila.datos
      const devuelto=fila.plantilla==='confirmacion_reembolso'
      const cancelada = fila.plantilla === 'cancelacion_cita'||devuelto
      const titulo = devuelto?'Reembolso confirmado':fila.plantilla==='solicitud_cita' ? 'Solicitud recibida' :
        cancelada ? 'Cita cancelada' : fila.plantilla === 'reprogramacion_cita' ? 'Cita reprogramada' : 'Cita confirmada'
      const texto = [
        `${titulo} · ${n.negocio}`, `Folio: ${fila.cita}`, `${n.servicio} con ${n.profesional} · ${n.minutos} min`,
        n.estado==='pendiente' && 'Pendiente de aprobación. El negocio aún no ha confirmado tu cita.',
        `${fechaHora(n.inicio,n.zona)} (${n.zona})`,n.direccion,n.mapa,
        devuelto?`${n.motivo==='cobro_duplicado'?'Cobro duplicado devuelto.':'Reserva cancelada.'} Reembolso total: ${pesos(n.precio)} MXN al mismo medio de pago. Referencia: ${n.devolucion}`:
          cancelada ? 'Tu horario quedó libre.' : `Total ${n.referencia?'pagado con tarjeta en Mercado Pago':'por pagar en el establecimiento'}: ${pesos(n.precio)} MXN · IVA incluido`,
        n.referencia && `Referencia del pago: ${n.referencia}`,
        devuelto && `Política de cancelación: ${process.env.APP_ORIGIN}/b/${n.slug}#politica`,
        politica(n.ventana),
        !cancelada && `Gestiona tu cita: ${process.env.APP_ORIGIN}/cita#${enlace(fila.cita,'manage')}`,
        `${n.razon} · RFC ${n.rfc}`,`Atención y reclamaciones: ${n.telefono} · ${n.correo}`,
        `Aviso de privacidad: ${process.env.APP_ORIGIN}/b/${n.slug}/aviso-de-privacidad`
      ].filter(Boolean).join('\n\n')
      const envio = await correo.sendMail({from:{name:n.negocio,address:'citas@sommi.invalid'},replyTo:n.correo,
        to:fila.destinatario,subject:`${titulo} · ${n.negocio}`,messageId:`<${fila.id}@sommi.invalid>`,text:texto})
      await db.query('SELECT mark_email_sent($1,$2)',[fila.id,envio.messageId])
      console.log(JSON.stringify({evento:'cita.correo_enviado'}))
    } catch {
      await db.query('SELECT mark_email_failed($1,$2)',[fila.id,'Fallo de entrega'])
      console.error(JSON.stringify({evento:'cita.correo_fallido'}))
      if (!repetir) process.exitCode=1
    }
  }
  if (repetir) await esperar(3000)
} while (repetir)
await db.end()
