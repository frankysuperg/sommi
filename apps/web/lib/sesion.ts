import { conectar, withTenant } from '@sommi/db'
import { cookies } from 'next/headers'
import { huella } from './claves'

const globalBD = globalThis as typeof globalThis & { sommi?: ReturnType<typeof conectar> }
export const db = globalBD.sommi ??= conectar(process.env.DATABASE_URL)
export const cookie = '__Host-sommi_session'

export async function sesion() {
  const token = (await cookies()).get(cookie)?.value
  if (!token) return null
  return withTenant(db, huella(token), async (cliente, acceso) => {
    const { rows: [negocio] } = await cliente.query('SELECT name FROM tenants WHERE id=$1', [acceso.negocio])
    return negocio ? { nombre: acceso.nombre, negocio: negocio.name as string, rol: acceso.rol } : null
  })
}
