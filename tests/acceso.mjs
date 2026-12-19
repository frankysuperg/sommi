import assert from 'node:assert/strict'
import { loadEnvFile } from 'node:process'

const origin = 'http://localhost:3000'
const mailpit = 'http://localhost:8025/api/v1'
const correo = 'luna@example.invalid'
const clave = 'Demo.Sommi.2026'
const post = (accion, datos, cookie = '') => fetch(`${origin}/api/acceso/${accion}`, {
  method: 'POST', headers: { origin, cookie }, body: new URLSearchParams(datos), redirect: 'manual'
})
const panel = cookie => fetch(`${origin}/panel`, { headers: { cookie }, redirect: 'manual' })
const mensajes = async () => (await (await fetch(`${mailpit}/messages`)).json()).messages

const inicio = await fetch(origin)
assert.equal(inicio.status, 200)
assert.match(inicio.headers.get('content-security-policy'), /script-src 'self' 'nonce-/)
assert.equal((await panel('')).status, 307)
const entrar = async correo => {
  const respuesta = await post('entrar', { correo, clave })
  assert.equal(respuesta.status, 200)
  const cookie = respuesta.headers.get('set-cookie')
  for (const atributo of ['__Host-sommi_session=', 'Secure', 'HttpOnly', 'SameSite=lax'])
    assert.ok(cookie.toLowerCase().includes(atributo.toLowerCase()))
  return cookie.split(';')[0]
}
const luna = await entrar(correo)
const norte = await entrar('norte@example.invalid')
const pagina = await (await panel(luna)).text()
assert.match(pagina, /Estudio Luna/)
assert.doesNotMatch(pagina, /Barbería Norte/)
assert.match(await (await panel(norte)).text(), /Barbería Norte/)
assert.equal((await post('salir', {}, norte)).status, 303)
assert.equal((await panel(norte)).status, 307)
console.log('Acceso, aislamiento entre negocios y cierre de sesión correctos.')

const anteriores = new Set((await mensajes()).map(m => m.ID))
const pedido = await post('recuperar', { correo })
assert.equal(pedido.status, 200)
assert.deepEqual(await pedido.json(), await (await post('recuperar', { correo: 'sin-cuenta@example.invalid' })).json())
loadEnvFile('apps/web/.env.local')
await import('../apps/web/scripts/correos.ts')
const mensaje = (await mensajes()).find(m => !anteriores.has(m.ID) && m.To[0].Address === correo)
assert.ok(mensaje, 'Mailpit no recibió la recuperación')
const detalle = await (await fetch(`${mailpit}/message/${mensaje.ID}`)).json()
const token = detalle.Text.match(/restablecer#([\w-]{43})/)?.[1]
assert.ok(token)
assert.equal((await post('restablecer', { token, clave })).status, 200)
assert.equal((await post('restablecer', { token, clave })).status, 400)
assert.equal((await panel(luna)).status, 307)
await post('salir', {}, await entrar(correo))
console.log('Recuperación por Mailpit, uso único y revocación de sesiones correctos.')
