-- Ejecutar como postgres en una base de pruebas. Cada operación usa su rol.
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO tenants(slug,name) VALUES ('prueba-privacidad','Prueba') RETURNING id AS negocio \gset
INSERT INTO tenants(slug,name) VALUES ('otro-negocio','Otro') RETURNING id AS otro \gset
INSERT INTO users(email,full_name,password_hash) VALUES ('dueno@example.invalid','Dueño','prueba')
RETURNING id AS usuario \gset
INSERT INTO users(email,full_name,password_hash) VALUES ('otro@example.invalid','Otro','prueba')
RETURNING id AS otro_usuario \gset
INSERT INTO memberships(tenant_id,user_id,role) VALUES (:'negocio',:'usuario','dueno'),(:'otro',:'otro_usuario','dueno');
INSERT INTO clients(tenant_id,name,email,phone_normalized)
VALUES (:'negocio','Cliente','cliente@example.invalid','5555555555') RETURNING id AS cliente \gset
INSERT INTO clients(tenant_id,name,phone_normalized) VALUES (:'otro','Otro','5555555555');
SET LOCAL ROLE app_runtime;
SELECT set_config('app.tenant_id',:'negocio',true),set_config('app.user_id',:'usuario',true);
DO $$
BEGIN
  ASSERT (SELECT count(*) FROM clients) = 1, 'Solo se debe ver el cliente del negocio';
  ASSERT NOT has_table_privilege(current_user,'payment_account_secrets','SELECT');
  ASSERT NOT has_schema_privilege(current_user,'vault','USAGE');
  ASSERT NOT has_function_privilege(current_user,'claim_refund_batch(integer)','EXECUTE');
END;
$$;
SELECT register_arco_request(:'negocio',:'usuario','acceso','correo',
  '2026-12-24 09:00-06','Acceso a mis datos',:'cliente') AS solicitud \gset
UPDATE arco_requests SET identity_verified_at = now(),identity_verification_method = 'presencial' WHERE id = :'solicitud';
SELECT extend_arco_request(:'solicitud','Se requiere tiempo adicional');
DO $$
DECLARE solicitud arco_requests%ROWTYPE;
BEGIN
  SELECT * INTO STRICT solicitud FROM arco_requests;
  ASSERT solicitud.response_due_at = '2027-01-25 09:00-06'::timestamptz;
  BEGIN
    PERFORM extend_arco_request(solicitud.id,'Segunda prórroga');
    RAISE EXCEPTION 'Se permitió prorrogar dos veces';
  EXCEPTION WHEN no_data_found THEN NULL;
  END;
END;
$$;
SELECT resolve_arco_request(:'solicitud','acceso_entregado','Solicitud atendida','Folio de entrega');
RESET ROLE;
INSERT INTO users(email,full_name,password_hash,is_platform_operator)
VALUES ('soporte@example.invalid','Soporte','prueba',true) RETURNING id AS operador \gset
SET LOCAL ROLE app_runtime;
SELECT set_config('app.user_id',:'operador',true),set_config('app.is_platform_operator','on',true);
SELECT register_incident('INC-2026-0001','baja',now(),NULL,'Aviso de prueba','Medidas de prueba') AS incidente \gset
SELECT set_incident_tenants(:'incidente',ARRAY[:'negocio'::uuid],'Información de contacto');
SELECT notify_incident_tenants(:'incidente');
SELECT notify_incident_tenants(:'incidente');
SELECT set_config('app.user_id',:'usuario',true),set_config('app.is_platform_operator','off',true);
SELECT confirm_client_notification(:'incidente');
SET LOCAL ROLE app_worker;
DO $$
DECLARE correo record; cantidad integer := 0;
BEGIN
  FOR correo IN SELECT * FROM claim_email_batch(20) LOOP
    cantidad := cantidad + 1;
    ASSERT mark_email_sent(correo.id,'prueba-' || correo.id);
    ASSERT mark_email_sent(correo.id,'prueba-' || correo.id);
  END LOOP;
  ASSERT cantidad = 3, 'Se esperaban dos respuestas ARCO y un aviso al dueño';
END;
$$;
RESET ROLE;
UPDATE tenants SET is_active = false,terminated_at = now() - interval '12 months' WHERE id = :'negocio';
SET LOCAL ROLE app_worker;
SELECT enforce_tenant_retention(:'negocio');
SET CONSTRAINTS ALL IMMEDIATE;
SET LOCAL ROLE app_runtime;
DO $$
BEGIN
  ASSERT NOT EXISTS (SELECT FROM clients);
  ASSERT NOT EXISTS (SELECT FROM tenants);
  ASSERT NOT EXISTS (SELECT FROM arco_requests);
END;
$$;
SET LOCAL ROLE vault_reader;
DO $$
BEGIN
  ASSERT (SELECT count(*) FROM vault.arco_requests) = 1;
  ASSERT NOT has_table_privilege(current_user,'public.arco_requests','SELECT');
  ASSERT NOT has_table_privilege(current_user,'vault.arco_requests','UPDATE');
END;
$$;
RESET ROLE;
DO $$
BEGIN
  ASSERT (SELECT count(*) FROM email_outbox) = 0;
  ASSERT (SELECT count(*) FROM clients WHERE is_anonymized AND email IS NULL AND phone_normalized IS NULL) = 1;
  ASSERT (SELECT count(*) FROM users WHERE is_active) = 2;
END;
$$;
ROLLBACK;
