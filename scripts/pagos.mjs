import { appendFileSync, readFileSync } from 'node:fs'
import { randomBytes } from 'node:crypto'

const archivo='apps/web/.env.local'
const actual=readFileSync(archivo,'utf8')
for (const nombre of ['MP_MODO','MP_LOCAL_KEY','MP_FIRMA_LOCAL']) {
  if (!new RegExp(`^${nombre}=`, 'm').test(actual)) {
    const valor=nombre==='MP_MODO'?'local':randomBytes(32).toString('hex')
    appendFileSync(archivo,`\n${nombre}=${valor}\n`)
  }
}
