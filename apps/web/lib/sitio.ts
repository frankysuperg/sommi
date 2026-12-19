import { cache } from 'react'
import { notFound } from 'next/navigation'
import { db } from './sesion'
import type { Negocio } from '../app/panel/negocio'

export type Servicio = {id:string;name:string;description?:string;duration_minutes:number;price_cents:number}
export type Profesional = {id:string;display_name:string;service_ids:string[]}
export type Sitio = Negocio & {
  online_payment_enabled:boolean
  hoy:string; limite:string; privacy_notice_version:string; privacy_summary_md:string; terms_version:string
  services:Servicio[]; professionals:Profesional[]; closures:{start_date:string;end_date:string}[]
}
export type Ruta = {params:Promise<{slug:string}>}

export const sitio = cache(async (slug:string):Promise<Sitio> => {
  if (!/^[a-z0-9-]{3,60}$/.test(slug)) notFound()
  const { rows:[fila] } = await db.query('SELECT app.sitio($1) AS local,get_public_booking_catalog($1) AS catalogo',[slug])
  if (!fila.local || !fila.catalogo) notFound()
  return { ...fila.local,...fila.catalogo }
})

export function contraste(color:string) {
  const rgb = [1,3,5].map(i => parseInt(color.slice(i,i+2),16)/255)
    .map(c => c<=0.04045 ? c/12.92 : ((c+0.055)/1.055)**2.4)
  return rgb[0]*0.2126+rgb[1]*0.7152+rgb[2]*0.0722 > 0.179 ? '#000' : '#fff'
}
