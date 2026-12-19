import { argon2, createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto'

export const huella = (texto: string) => createHash('sha256').update(texto).digest('hex')

export function enlace(id: string, contexto: 'reset' | 'invite' | 'manage' | 'oauth' = 'reset') {
  const clave = process.env.LINK_SECRET
  if (!clave || !/^[a-f0-9]{64}$/.test(clave)) throw new Error('Configura LINK_SECRET')
  return createHmac('sha256', Buffer.from(clave, 'hex')).update(`${contexto}:${id}`).digest('base64url')
}

const prefijo = '$argon2id$v=19$m=19456,t=3,p=1$'
function derivar(message: string, nonce: Buffer) {
  return new Promise<Buffer>((resolve, reject) => {
    argon2('argon2id', { message, nonce, memory: 19456, passes: 3, parallelism: 1, tagLength: 32 },
      (error, valor) => error ? reject(error) : resolve(valor))
  })
}

export async function proteger(clave: string) {
  const sal = randomBytes(16)
  const valor = await derivar(clave, sal)
  return prefijo + sal.toString('base64').replace(/=+$/, '') + '$' + valor.toString('base64').replace(/=+$/, '')
}

export async function verificar(clave: string, registro?: string) {
  const [sal, esperado] = registro?.startsWith(prefijo) ? registro.slice(prefijo.length).split('$') : []
  // También ejecutar Argon2id si no existe la cuenta.
  const calculado = await derivar(clave, sal ? Buffer.from(sal, 'base64') : randomBytes(16))
  const valor = Buffer.from(esperado ?? '', 'base64')
  return valor.length === calculado.length && timingSafeEqual(valor, calculado)
}

export function aceptable(clave: string) {
  return [...clave].length >= 10 && clave.length <= 128 &&
    !['1234567890','12345678910','12345678901','123456789012','qwertyuiop','contraseña','password123','administrador','iloveyou123'].includes(clave.trim().toLowerCase())
}
