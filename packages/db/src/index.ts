import pg from 'pg'
import type { PoolClient } from 'pg'

export function conectar(url: string | undefined) {
  if (!url) throw new Error('Falta configurar PostgreSQL')
  return new pg.Pool({ connectionString: url, max: 5, connectionTimeoutMillis: 3000, allowExitOnIdle: true })
}

export type { PoolClient }
export type Sesion = { usuario: string; negocio: string; nombre: string; rol: 'dueno' | 'recepcion' | 'profesional' }

// El contexto procede exclusivamente de una sesión vigente y no persiste en el pool.
export async function withTenant<T>(pool: pg.Pool, huella: string,
  tarea: (db: PoolClient, sesion: Sesion) => Promise<T>): Promise<T | null> {
  const db = await pool.connect()
  let descartar = false
  try {
    await db.query('BEGIN')
    const { rows: [sesion] } = await db.query<Sesion>('SELECT * FROM app.sesion($1)', [huella])
    if (!sesion) {
      await db.query('ROLLBACK')
      return null
    }
    await db.query(`SELECT set_config('app.tenant_id',$1,true), set_config('app.user_id',$2,true),
      set_config('app.is_platform_operator','off',true)`, [sesion.negocio, sesion.usuario])
    const resultado = await tarea(db, sesion)
    await db.query('COMMIT')
    return resultado
  } catch (error) {
    try { await db.query('ROLLBACK') } catch { descartar = true }
    throw error
  } finally {
    db.release(descartar)
  }
}
