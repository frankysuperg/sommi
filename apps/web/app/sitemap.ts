import { db } from '../lib/sesion'
export const dynamic='force-dynamic'
export default async function sitemap() {
  const {rows} = await db.query('SELECT slug FROM storefront ORDER BY slug')
  return rows.map(n=>({url:`${process.env.APP_ORIGIN}/b/${n.slug}`}))
}
