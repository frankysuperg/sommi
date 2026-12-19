import { randomUUID } from 'node:crypto'
import { NextRequest, NextResponse } from 'next/server'
import { db } from '../../../lib/sesion'
import { enlace, huella } from '../../../lib/claves'
import { reservar } from '../../../lib/limites'
import { preferencia, simular, simulador } from '../../../lib/mercado'

function error(mensaje:string,status:number,espera?:number) {
  return NextResponse.json({mensaje},{status,headers:espera?{'Retry-After':String(espera)}:{}})
}
const respuesta = (datos:unknown) => NextResponse.json(datos,{headers:{'Cache-Control':'no-store'}})

export async function POST(req:NextRequest) {
  const origen = process.env.APP_ORIGIN
  if (!origen || req.headers.get('origin')!==origen || req.headers.get('host')!==new URL(origen).host)
    return error('Origen no permitido.',403)
  if (Number(req.headers.get('content-length'))>8192) return error('Formulario demasiado grande.',413)
  try {
    const datos = await req.formData()
    const campo = (k:string) => String(datos.get(k)??'').trim()
    const accion = campo('accion')
    const lectura = accion==='horarios' || accion==='ver'||accion==='estado_pago'
    const intento = await reservar(`publico:${lectura?'consulta':'escritura'}`,origen,lectura?120:60,60)
    if (intento.espera) return error('Espera un minuto y vuelve a intentarlo.',429,intento.espera)
    const slug = campo('slug')
    const token = campo('token')
    const hash = /^[\w-]{43}$/.test(token)?huella(token):null
    if (hash && accion==='estado_pago') {
      const {rows:[fila]}=await db.query('SELECT app.estado_pago($1) estado',[hash])
      return fila.estado?respuesta({...fila.estado,local:simulador()}):error('Enlace de pago no vigente.',404)
    }
    if (hash && accion==='checkout') return respuesta({destino:await preferencia(db,hash)})
    if (hash && accion==='simular' && simulador()) {
      await simular(db,hash,campo('resultado'))
      return respuesta({recibido:true})
    }
    if (accion==='horarios') {
      if (!/^\d{4}-\d{2}-\d{2}$/.test(campo('fecha'))) return error('Elige una fecha válida.',400)
      const {rows} = await db.query('SELECT * FROM app.horarios($1,$2,$3,$4,$5)',
        [slug,campo('servicio')||null,campo('profesional')||null,campo('fecha'),hash])
      return respuesta({horarios:rows})
    }
    if (accion==='reservar') {
      const nombre = campo('nombre')
      const correo = campo('correo').toLowerCase()
      const telefono = campo('telefono')
      if (nombre.length<2 || nombre.length>100 || !/^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$/.test(correo) ||
        correo.length>254 || !/^\+?[\d ().-]+$/.test(telefono) || !/^(52(1)?)?\d{10}$/.test(telefono.replace(/\D/g,'')))
        return error('Revisa el nombre, correo y teléfono mexicano de 10 dígitos.',400)
      if (!campo('aviso') || !campo('terminos')) return error('Acepta el aviso y los términos por separado.',400)
      const pago=Boolean(campo('espera'))
      if (pago && (campo('politica')!==campo('terminos')||campo('financiero')!=='si'))
        return error('Acepta las condiciones de pago y autoriza el tratamiento de datos financieros.',400)
      const cupo = await reservar('reservas:hora',origen,Number(process.env.RESERVAS_POR_HORA||20),3600)
      if (cupo.espera) return error('Alcanzaste el límite de reservas por hora.',429,cupo.espera)
      const id = randomUUID()
      const gestion = enlace(id,'manage')
      try {
        const args=[slug,id,huella(gestion),campo('servicio'),campo('profesional'),
          campo('inicio'),nombre,telefono,correo,campo('aviso'),campo('terminos'),campo('precio'),campo('minutos'),
          Number(process.env.RESERVAS_ACTIVAS_POR_TELEFONO||5)]
        const {rows:[fila]}=await db.query(`SELECT app.${pago?'reserva_pagada':'reservar'}($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,
          '127.0.0.1',$12,$13,$14${pago?',$15,true,$16':''}) estado`,pago?[...args,campo('politica'),campo('espera')]:args)
        return respuesta({estado:fila.estado,enlace:`/${pago?'pago':'cita'}#${gestion}`})
      } catch (e) {
        await cupo.liberar()
        throw e
      }
    }
    if (!hash || !['ver','reprogramar','cancelar'].includes(accion)) return error('El enlace no está vigente.',404)
    const motivo = campo('motivo')
    if (accion==='cancelar' && !['Cambio de planes','Problema de horario','Ya no necesito el servicio','Otro'].includes(motivo))
      return error('Elige un motivo para cancelar.',400)
    const {rows:[fila]} = await db.query('SELECT app.gestion($1,$2,$3,$4) AS resultado',
      [hash,accion,accion==='reprogramar'?campo('inicio'):null,accion==='cancelar'?motivo:null])
    return respuesta({resultado:fila.resultado})
  } catch (e) {
    const {code} = e as {code?:string}
    if (code==='P0429') return error('Alcanzaste el límite de citas activas. Contacta al negocio.',429)
    if (code==='23P01'||code==='P0003') return error('Ese horario ya no está disponible.',409)
    if (code==='P0002') return error('La cita ya no está vigente o el enlace venció.',404)
    if (code==='P0004') return error('El plazo para hacer cambios terminó. Llama al negocio.',403)
    if (code==='P0005'||code==='23514') return error('La información cambió. Actualiza la página y revisa tu selección.',400)
    if (code?.startsWith('22')) return error('Revisa los datos de la reserva.',400)
    console.error(JSON.stringify({evento:'reserva.error',code}))
    return error('No pudimos procesar tu solicitud. Inténtalo más tarde.',503)
  }
}
