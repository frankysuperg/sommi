import { execFileSync } from 'node:child_process'
import { proteger } from '../lib/claves.ts'
import { readFileSync } from 'node:fs'

if (process.env.NODE_ENV === 'production') throw new Error('Solo para desarrollo local')
const hash = await proteger('Demo.Sommi.2026')
// La semilla se ejecuta dentro del contenedor local, sin credenciales de administrador en Next.
execFileSync('docker', ['compose','exec','-T','db','psql','-Xq','-v','ON_ERROR_STOP=1','-U','postgres','-d',process.env.SOMMI_BASE_LOCAL || 'sommi'], {
  input: `BEGIN;
  DO $$
  DECLARE demo record; usuario uuid; negocio uuid;
  BEGIN
    INSERT INTO platform_documents(doc_type,version,title,body_md,is_current)
      VALUES ('aviso_privacidad','demo-1','Aviso de privacidad (demostración)',
        'En este entorno de prueba se usa tu nombre y correo ficticios para administrar el acceso a Sommi. No introduzcas datos reales.',true),
        ('terminos_plataforma','demo-1','Términos de uso (demostración)',
        'Acceso exclusivo para pruebas locales con datos ficticios. No se procesan pagos reales.',true)
      ON CONFLICT DO NOTHING;
    FOR demo IN SELECT * FROM (VALUES ('luna','Estudio Luna','Lucía'),('norte','Barbería Norte','Mateo')) AS d(slug,nombre,persona)
    LOOP
      IF EXISTS (SELECT FROM tenants WHERE slug = 'demo-' || demo.slug)
        OR EXISTS (SELECT FROM users WHERE email = demo.slug || '@example.invalid') THEN CONTINUE; END IF;
      INSERT INTO tenants(slug,name) VALUES ('demo-' || demo.slug,demo.nombre) RETURNING id INTO negocio;
      INSERT INTO users(email,full_name,password_hash,email_verified_at)
        VALUES (demo.slug || '@example.invalid',demo.persona,'${hash}',now()) RETURNING id INTO usuario;
      INSERT INTO memberships(tenant_id,user_id,role) VALUES (negocio,usuario,'dueno');
    END LOOP;
  END; $$;
  ${process.argv.includes('--publico') ? readFileSync(new URL('./demo.sql',import.meta.url),'utf8').replace('CLAVE_DEMO',()=>hash) : ''}
  COMMIT;`
})
console.log('Negocios de demostración disponibles.')
