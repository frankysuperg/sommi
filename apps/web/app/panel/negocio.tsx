import { Edicion } from './edicion'

export type Negocio = {
  no_show_minutes:number; online_payment_enabled:boolean
  city:string; complaint_response_days:number
  name:string; slug:string; description:string; primary_color:string; logo_url:string; phone:string
  contact_email:string; address_text:string; legal_name:string; rfc:string; timezone:string
  map_url:string; social_links:{instagram?:string;facebook?:string}; public_hours:string[]
  cancellation_window_hours:number; min_advance_minutes:number; booking_horizon_days:number
  payment_hold_minutes:number; manual_approval:boolean; is_published:boolean
}

export function Configuracion({ local:n }: {local:Negocio}) {
  return <div className="tarjeta"><Edicion accion="negocio" boton="Guardar cambios">
    <h2>Identidad y contacto</h2>
    <label>Nombre comercial<input name="nombre" required defaultValue={n.name}/></label>
    <label>Enlace público · /b/<input name="slug" required minLength={3} maxLength={60} defaultValue={n.slug}/>
      <small>Al cambiarlo, los enlaces anteriores dejarán de funcionar.</small></label>
    <label className="ancho">Descripción<textarea name="descripcion" defaultValue={n.description ?? ''}/></label>
    <label>Color principal<input type="color" name="color" defaultValue={n.primary_color ?? '#2856e8'}/></label>
    <label>Logo · JPG, PNG o WebP hasta 2 MB<input type="file" accept="image/jpeg,image/png,image/webp" name="logo"/></label>
    <label>Teléfono<input type="tel" name="telefono" defaultValue={n.phone ?? ''}/></label>
    <label>Correo de contacto<input type="email" name="correo" defaultValue={n.contact_email ?? ''}/></label>
    <label>Instagram<input type="url" name="instagram" defaultValue={n.social_links.instagram}/></label>
    <label>Facebook<input type="url" name="facebook" defaultValue={n.social_links.facebook}/></label>
    <h2>Datos legales</h2>
    <label>Razón social<input name="razon" defaultValue={n.legal_name ?? ''}/></label>
    <label>RFC<input name="rfc" minLength={12} maxLength={13} defaultValue={n.rfc ?? ''}/></label>
    <label>Domicilio físico en México<input name="direccion" defaultValue={n.address_text ?? ''}/></label>
    <label>Ciudad<input name="ciudad" defaultValue={n.city ?? ''}/></label>
    <label>Respuesta a reclamaciones (días hábiles)<input name="respuesta" type="number" min={1} max={90} required defaultValue={n.complaint_response_days}/></label>
    <label>Enlace de mapa<input type="url" name="mapa" defaultValue={n.map_url ?? ''}/></label>
    <h2>Reservas</h2>
    <label>Zona horaria<select name="zona" defaultValue={n.timezone}>
      {[...new Set([n.timezone,...Intl.supportedValuesOf('timeZone').filter(z => z.startsWith('America/'))])].map(z => <option key={z}>{z}</option>)}
    </select></label>
    <label>Horario visible<textarea name="horario" placeholder="Lunes a viernes de 9 a 18 h" defaultValue={n.public_hours.join('\n')}/></label>
    <label>Cancelación (horas antes)<input name="ventana" type="number" min={0} required defaultValue={n.cancellation_window_hours}/></label>
    <label>Anticipación mínima (min)<input name="anticipo" type="number" min={0} required defaultValue={n.min_advance_minutes}/></label>
    <label>Tolerancia para inasistencia (min)<input name="tolerancia" type="number" min={0} max={240} required defaultValue={n.no_show_minutes}/></label>
    <label>Reservar hasta (días)<input name="horizonte" type="number" min={1} max={365} required defaultValue={n.booking_horizon_days}/></label>
    <label>Tiempo para pagar (min)<input name="espera" type="number" min={10} max={30} required defaultValue={n.payment_hold_minutes}/></label>
    <label className="check ancho"><input name="manual" type="checkbox" defaultChecked={n.manual_approval}/>Aprobar manualmente las reservas sin pago en línea</label>
  </Edicion></div>
}

type Documento = {version:string; body_md:string; summary_md?:string; fecha:string}
export function Documentos({ local:n, avisos, terminos }: {local:Negocio; avisos:Documento[]; terminos:Documento[]}) {
  if (![n.legal_name,n.rfc,n.phone,n.contact_email,n.address_text].every(Boolean))
    return <div className="tarjeta">Antes de publicar, completa la razón social, RFC, domicilio, teléfono y correo en Mi negocio.</div>
  const identidad = `${n.legal_name} (${n.rfc}), con domicilio en ${n.address_text}. Contacto y cambios: ${n.contact_email} · ${n.phone}.`
  const resumen = `${identidad}\nUsamos tus datos de contacto para gestionar citas y enviarte avisos del servicio.`
  const fecha = new Date().toLocaleDateString('es-MX',{timeZone:n.timezone})
  return <>
    <p>Plantillas de prueba. Revisa el contenido antes de publicar. Cada versión publicada es permanente.</p>
    {(['aviso','terminos'] as const).map(tipo => {
      const privacidad = tipo === 'aviso'
      const historial = privacidad ? avisos : terminos
      const base = privacidad ? `${resumen}\nSi eliges pagar en línea, Mercado Pago procesa tus datos financieros en su sitio. El negocio y Sommi no reciben los datos de tu tarjeta.\nPuedes solicitar acceso, rectificación, cancelación u oposición por el correo indicado.`
        : `${identidad}\nPrecios en MXN. Solicita cambios o cancelaciones con al menos ${n.cancellation_window_hours} horas de anticipación. Si cancelas dentro del plazo o cancela el negocio, el reembolso es total. Fuera del plazo o en caso de inasistencia no hay reembolso.`
      return <div key={tipo} className="tarjeta"><h2>{privacidad ? 'Aviso de privacidad' : 'Términos y condiciones'}</h2>
        <Edicion accion={tipo} boton="Publicar versión" confirmar="Una vez publicada, esta versión no se podrá editar. ¿Continuar?">
          <label>Versión<input name="version" required defaultValue={`v${historial.length+1}`}/></label>
          {privacidad && <label className="ancho">Aviso simplificado<textarea required name="resumen" defaultValue={historial[0]?.summary_md ?? resumen}/></label>}
          <label className="ancho">Texto completo<textarea required rows={7} name="texto" defaultValue={historial[0]?.body_md ?? `${base}\nÚltima actualización: ${fecha}`}/></label>
        </Edicion>
        {historial.map(d => <details key={d.version}><summary>{d.version} · {d.fecha}</summary>
          {d.summary_md && <p>{d.summary_md}</p>}<p>{d.body_md}</p></details>)}
      </div>
    })}
  </>
}
