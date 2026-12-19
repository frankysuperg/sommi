import Redis from 'ioredis'
import { huella } from './claves'

let redis: Redis | undefined
function conexion() {
  if (!process.env.REDIS_URL) throw new Error('Falta Redis')
  if (!redis) {
    redis = new Redis(process.env.REDIS_URL, { connectTimeout: 1500, commandTimeout: 2500, maxRetriesPerRequest: 1 })
    redis.on('error', () => console.error(JSON.stringify({ evento: 'redis.no_disponible' })))
  }
  return redis
}

// Reservar antes de verificar evita que varias solicitudes simultáneas rebasen el límite.
export async function reservar(ambito: string, valor: string, maximo: number, segundos: number) {
  const llave = `sommi:${ambito}:${huella(valor)}`
  const espera = Number(await conexion().eval(`
    local total = tonumber(redis.call('GET',KEYS[1]) or '0')
    if total >= tonumber(ARGV[1]) then return redis.call('TTL',KEYS[1]) end
    if redis.call('INCR',KEYS[1]) == 1 then redis.call('EXPIRE',KEYS[1],ARGV[2]) end
    return 0`, 1, llave, maximo, segundos))
  return { espera, liberar: () => conexion().eval(`
    if tonumber(redis.call('GET',KEYS[1]) or '0') > 0 then redis.call('DECR',KEYS[1]) end`, 1, llave) }
}
