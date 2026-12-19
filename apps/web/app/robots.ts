export default function robots() {
  return {rules:{userAgent:'*',allow:'/b/',disallow:['/panel','/api/','/cita','/invitacion','/restablecer']},
    sitemap:`${process.env.APP_ORIGIN}/sitemap.xml`}
}
