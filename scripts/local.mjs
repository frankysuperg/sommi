import { readFileSync, writeFileSync } from 'node:fs'
import { randomBytes } from 'node:crypto'

const ejemplo = readFileSync('.env.example', 'utf8')
writeFileSync('apps/web/.env.local', ejemplo.replace(/^(LINK_SECRET|MP_LOCAL_KEY|MP_FIRMA_LOCAL)=/gm,
  campo=>campo+randomBytes(32).toString('hex')), { flag: 'wx' })
