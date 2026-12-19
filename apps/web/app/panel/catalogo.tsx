import { Edicion } from './edicion'

type Servicio = { id:string; name:string; description:string; duration_minutes:number; price_cents:string;
  supplies_cost_cents:string; color:string; is_active:boolean }
type Persona = { id:string; display_name:string; color:string; commission_pct_bp:number; is_active:boolean }
type Asignacion = { professional_id:string; service_id:string; commission_pct_bp:number|null }
type Turno = { id:string; professional_id:string; weekday:number; start_time:string; end_time:string }
const dias = ['Lunes','Martes','Miércoles','Jueves','Viernes','Sábado','Domingo']

export function Servicios({ lista }: { lista:Servicio[] }) {
  function ficha(s?: Servicio) {
    return <Edicion accion="servicio" id={s?.id} boton={s ? 'Guardar servicio' : 'Crear servicio'}>
      <label>Nombre<input name="nombre" required defaultValue={s?.name} placeholder="Corte de cabello"/></label>
      <label>Descripción corta<input name="descripcion" defaultValue={s?.description ?? ''} maxLength={300}/></label>
      <label>Duración (min)<input name="duracion" type="number" min="5" max="480" step="5" required defaultValue={s?.duration_minutes ?? 30}/></label>
      <label>Color en agenda<input name="color" type="color" defaultValue={s?.color ?? '#2856e8'}/></label>
      <label>Precio (MXN)<input name="precio" inputMode="decimal" required placeholder="250.00" defaultValue={s && (Number(s.price_cents)/100).toFixed(2)}/></label>
      <label>Insumos (MXN)<input name="costo" inputMode="decimal" required defaultValue={(Number(s?.supplies_cost_cents ?? 0)/100).toFixed(2)}/></label>
      <label className="check"><input type="checkbox" name="activo" defaultChecked={s?.is_active ?? true}/>Servicio activo</label>
      {s && <small>Las citas existentes conservan su precio y duración.</small>}
    </Edicion>
  }
  return <>
    <details className="tarjeta" open={!lista.length}><summary>＋ Nuevo servicio</summary>{ficha()}</details>
    {lista.map(s => <details key={s.id} className="tarjeta">
      <summary><i style={{background:s.color}}/>{s.name} {!s.is_active && ' · Inactivo'}
        <small>{s.duration_minutes} min · ${(Number(s.price_cents)/100).toFixed(2)}</small></summary>
      {ficha(s)}
      <Edicion accion="borrar_servicio" id={s.id} boton="Eliminar servicio" confirmar="¿Eliminar el servicio y sus asignaciones?"/>
    </details>)}
  </>
}

export function Profesionales({ lista, servicios, turnos, asignaciones }: {
  lista: Persona[]; servicios: Servicio[]; turnos: Turno[]; asignaciones: Asignacion[]
}) {
  function ficha(p?: Persona) {
    return <Edicion accion="profesional" id={p?.id} boton={p ? 'Guardar perfil' : 'Crear profesional'}>
      <label>Nombre visible<input name="nombre" required defaultValue={p?.display_name}/></label>
      <label>Color en agenda<input type="color" name="color" defaultValue={p?.color ?? '#2856e8'}/></label>
      <label>Comisión general (%)<input name="comision" type="number" min="0" max="100" step="0.1" required defaultValue={(p?.commission_pct_bp ?? 0)/100}/></label>
      <label className="check"><input type="checkbox" name="activo" defaultChecked={p?.is_active ?? true}/>Profesional activo</label>
      <fieldset><legend>Servicios y comisión específica (%)</legend>
        <small>{servicios.length ? 'Deja el porcentaje vacío para usar la comisión general.' : 'Primero agrega un servicio al catálogo.'}</small>
        {servicios.map(s => {
          const vinculo = asignaciones.find(a => a.professional_id === p?.id && a.service_id === s.id)
          return <div className="fila" key={s.id}>
            <label className="check"><input type="checkbox" name="servicio" value={s.id} defaultChecked={!!vinculo}/>{s.name}{!s.is_active && ' (inactivo)'}</label>
            <input aria-label={`Comisión para ${s.name}`} name={`porcentaje-${s.id}`} type="number" step="0.1" min="0" max="100"
              placeholder="General" defaultValue={vinculo?.commission_pct_bp != null ? vinculo.commission_pct_bp/100 : ''}/>
          </div>
        })}
      </fieldset>
    </Edicion>
  }
  return <>
    <details className="tarjeta" open={!lista.length}><summary>＋ Nuevo profesional</summary>{ficha()}</details>
    {lista.map(p => {
      const horarios = turnos.filter(t => t.professional_id === p.id)
      return <details className="tarjeta" key={p.id}>
        <summary><i style={{background:p.color}}/>{p.display_name} {!p.is_active && ' · Inactivo'}
          <small>{horarios.length ? `${horarios.length} turnos` : 'Sin horario'}</small></summary>
        {ficha(p)}
        <h3>Horario semanal</h3>
        {horarios.map(t => <div key={t.id} className="fila">
          <span>{dias[t.weekday-1]} · {t.start_time.slice(0,5)} – {t.end_time.slice(0,5)}</span>
          <Edicion accion="quitar_horario" id={t.id} boton="Quitar"/>
        </div>)}
        <Edicion accion="horario" boton="Agregar turno">
          <input type="hidden" name="profesional" value={p.id}/>
          <label className="ancho">Día<select name="dia">{dias.map((d,i) => <option key={d} value={i+1}>{d}</option>)}</select></label>
          <label>Inicio<input name="inicio" type="time" required defaultValue="09:00"/></label>
          <label>Fin<input name="fin" type="time" required defaultValue="18:00"/></label>
        </Edicion>
      </details>
    })}
  </>
}
