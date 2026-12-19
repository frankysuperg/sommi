import { readFile } from 'node:fs/promises'

export async function GET(_: Request, {params}: {params: Promise<{nombre:string}>}) {
  const { nombre } = await params
  if (!/^[a-f0-9-]{36}\.webp$/.test(nombre)) return new Response(null,{status:404})
  const archivo = await readFile(`.data/uploads/${nombre}`).catch(() => null)
  if (!archivo) return new Response(null,{status:404})
  return new Response(new Uint8Array(archivo),{headers:{'Content-Type':'image/webp'}})
}
