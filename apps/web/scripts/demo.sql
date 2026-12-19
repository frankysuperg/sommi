-- Local ficticio independiente: no cambia las dos cuentas de prueba del panel.
DO $$
DECLARE
  local uuid; persona uuid; titular uuid;
BEGIN
  IF EXISTS (SELECT FROM tenants WHERE slug='casa-oliva') OR EXISTS (SELECT FROM users WHERE email='oliva@example.invalid') THEN
    RETURN;
  END IF;
  INSERT INTO tenants(slug,name,description,city,primary_color,legal_name,rfc,address_text,phone,contact_email,public_hours)
  VALUES ('casa-oliva','Casa Oliva','Estudio de belleza y cuidado del cabello en la colonia Roma. Elige tu servicio y reserva en línea.',
    'Ciudad de México','#284e40','Casa Oliva Demo','XAXX010101000','Calle Ejemplo 10, Roma Norte, Ciudad de México',
    '5500000000','oliva@example.invalid','["Lunes a domingo · 9:00 a. m. a 7:00 p. m."]') RETURNING id INTO local;
  INSERT INTO users(email,full_name,password_hash,email_verified_at)
    VALUES ('oliva@example.invalid','Olivia','CLAVE_DEMO',now())
    RETURNING id INTO titular;
  INSERT INTO memberships(tenant_id,user_id,role) VALUES(local,titular,'dueno');
  INSERT INTO privacy_notice_versions(tenant_id,version,summary_md,body_md,is_current,created_by_user_id)
    VALUES(local,'v1','Casa Oliva Demo, Calle Ejemplo 10, CDMX, usa nombre, teléfono y correo para gestionar tu cita. Los pagos en línea se procesan con Mercado Pago. Solicita limitar su uso en oliva@example.invalid.',
    'Aviso de demostración. Usa únicamente datos ficticios. Para reservar y cobrar en línea compartimos los datos necesarios con Mercado Pago; no almacenamos datos de tarjeta. No compartimos tus datos con fines de marketing. Puedes solicitar acceso, rectificación, cancelación u oposición por correo.',true,titular);
  INSERT INTO terms_versions(tenant_id,version,body_md,is_current,created_by_user_id)
    VALUES(local,'v1','Sitio de demostración. Precios totales en pesos mexicanos. Pago en el establecimiento o en línea con Mercado Pago. Cambios o cancelaciones con 24 horas de anticipación. Si cancelas a tiempo, cancela el negocio o hay un cobro duplicado, el reembolso es total al mismo medio de pago.',true,titular);
  INSERT INTO services(tenant_id,name,description,duration_minutes,price_cents)
    VALUES(local,'Corte y peinado','Asesoría de estilo, lavado, corte y secado.',60,55000),
          (local,'Hidratación profunda','Tratamiento nutritivo y masaje capilar.',45,46000),
          (local,'Peinado para evento','Ondas, recogido o peinado a tu elección.',75,72000);
  FOREACH persona IN ARRAY ARRAY[gen_random_uuid(),gen_random_uuid()] LOOP
    INSERT INTO professionals(id,tenant_id,display_name)
      VALUES(persona,local,CASE WHEN EXISTS(SELECT FROM professionals WHERE tenant_id=local) THEN 'Sofía' ELSE 'Olivia' END);
    INSERT INTO professional_services(tenant_id,professional_id,service_id) SELECT local,persona,id FROM services WHERE tenant_id=local;
    INSERT INTO professional_schedules(tenant_id,professional_id,weekday,start_time,end_time)
      SELECT local,persona,d,'09:00','19:00' FROM generate_series(1,7) d;
  END LOOP;
  UPDATE tenants SET is_published=true WHERE id=local;
END;
$$;
