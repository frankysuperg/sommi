import { Edicion } from './edicion'

type Persona = {id:string; display_name:string; is_active:boolean}
type Miembro = {id:string; full_name:string; role:keyof typeof roles; is_active:boolean}
type Invitacion = {id:string; email:string; role:keyof typeof roles; professional_id:string; vence:string}
type Bloqueo = {id:string; nombre:string; periodo:string; reason:string; cierre:boolean}
export const roles = { dueno:'Dueño', recepcion:'Recepción', profesional:'Profesional' }

function Selector({lista,opcional}:{lista:Persona[];opcional?:boolean}) {
  return <label>{opcional ? 'Vincular solo si es profesional' : 'Profesional'}<select name="profesional" required={!opcional}>
    <option value="">{opcional ? 'Sin vincular' : 'Selecciona un perfil'}</option>
    {lista.filter(p => p.is_active).map(p => <option key={p.id} value={p.id}>{p.display_name}</option>)}
  </select></label>
}

export function Equipo({personas,miembros,invitaciones}:{personas:Persona[];miembros:Miembro[];invitaciones:Invitacion[]}) {
  return <>
    <div className="tarjeta">
      <h2>Invitar al equipo</h2><p>El enlace de acceso vence en 72 horas y solo puede usarse una vez.</p>
      <Edicion accion="invitar" boton="Enviar invitación">
        <label className="ancho">Correo electrónico<input name="correo" type="email" required/></label>
        <label>Rol<select name="rol" defaultValue="recepcion">
          {Object.entries(roles).map(([k,v]) => <option value={k} key={k}>{v}</option>)}
        </select></label>
        <Selector lista={personas} opcional/>
      </Edicion>
    </div>
    {invitaciones.length > 0 && <div className="tarjeta"><h2>Invitaciones pendientes</h2>
      {invitaciones.map(i => <div key={i.id} className="fila">
        <span>{i.email}<small>{roles[i.role]} · Vence {i.vence}</small></span>
        <Edicion accion="invitar" boton="Reenviar">
          <input type="hidden" name="correo" value={i.email}/><input type="hidden" name="rol" value={i.role}/>
          <input type="hidden" name="profesional" value={i.professional_id ?? ''}/>
        </Edicion>
        <Edicion accion="revocar" id={i.id} boton="Revocar"/>
      </div>)}
    </div>}
    <div className="tarjeta"><h2>Accesos al panel</h2>
      {miembros.map(m => <div key={m.id} className="fila"><span>{m.full_name}<small>{roles[m.role]}</small></span>
        {m.is_active ? <Edicion accion="desactivar" id={m.id} boton="Desactivar" confirmar="¿Retirar el acceso al panel?"/> : 'Inactivo'}
      </div>)}
    </div>
  </>
}

export function Bloqueos({personas,lista,lectura,zona}:{personas:Persona[];lista:Bloqueo[];lectura:boolean;zona:string}) {
  return <>
    <p>Hora local del negocio · {zona}</p>
    {!lectura && (['bloqueo','cierre'] as const).map(tipo => {
      const cierre = tipo === 'cierre'
      return <details key={tipo} className="tarjeta">
        <summary>＋ {cierre ? 'Cierre del negocio' : 'Ausencia de un profesional'}</summary>
        <Edicion accion={tipo} boton={cierre ? 'Guardar cierre' : 'Agregar bloqueo'}>
          {!cierre && <Selector lista={personas}/>}
          <label>Motivo<input name="motivo" required/></label>
          <label>Desde<input name="inicio" type={cierre ? 'date' : 'datetime-local'} required/></label>
          <label>Hasta{cierre && ' (inclusive)'}<input name="fin" type={cierre ? 'date' : 'datetime-local'} required/></label>
        </Edicion>
      </details>
    })}
    <div className="tarjeta"><h2>Periodos registrados</h2>
      {!lista.length && <p>No hay bloqueos ni cierres.</p>}
      {lista.map(b => <div className="fila" key={b.id}>
        <span>{b.nombre} · {b.reason}<small>{b.periodo}</small></span>
        {!lectura && <Edicion accion={b.cierre?'quitar_cierre':'quitar_bloqueo'} id={b.id} boton="Eliminar" confirmar="¿Eliminar este periodo?"/>}
      </div>)}
    </div>
  </>
}
