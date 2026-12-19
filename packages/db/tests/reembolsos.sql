-- Ejecutar con psql como postgres en una base de pruebas con 0001–0003.
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO tenants(slug,name,legal_name,rfc,address_text,phone,contact_email)
VALUES ('prueba-reembolso','Prueba','Prueba','ABC010101AB1','Local','5555555555','local@example.invalid')
RETURNING id AS negocio \gset
INSERT INTO users(email,password_hash,full_name) VALUES ('dueno@example.invalid','prueba','Dueño')
RETURNING id AS usuario \gset
INSERT INTO memberships(tenant_id,user_id,role) VALUES (:'negocio',:'usuario','dueno');
INSERT INTO privacy_notice_versions(tenant_id,version,summary_md,body_md,is_current,created_by_user_id)
VALUES (:'negocio','1','Resumen','Aviso',true,:'usuario');
INSERT INTO terms_versions(tenant_id,version,body_md,is_current,created_by_user_id)
VALUES (:'negocio','1','Términos',true,:'usuario');
INSERT INTO payment_accounts(tenant_id,provider,provider_user_id,connected_by_user_id)
VALUES (:'negocio','mercado_pago','cuenta-prueba',:'usuario') RETURNING id AS cuenta \gset
UPDATE tenants SET online_payment_enabled = true WHERE id = :'negocio';
INSERT INTO services(tenant_id,name,duration_minutes,price_cents) VALUES (:'negocio','Corte',30,15000)
RETURNING id AS servicio \gset
INSERT INTO professionals(tenant_id,display_name) VALUES (:'negocio','Profesional') RETURNING id AS profesional \gset
INSERT INTO clients(tenant_id,name,phone_normalized,email) VALUES (:'negocio','Cliente','5555555555','cliente@example.invalid')
RETURNING id AS cliente \gset
INSERT INTO appointments(tenant_id,client_id,professional_id,service_id,status,origin,starts_at,ends_at,
  hold_expires_at,service_name,duration_minutes,list_price_cents,privacy_notice_version,consent_at,consent_ip,
  terms_version,terms_accepted_at,terms_ip,payment_policy_version,payment_terms_accepted_at,payment_terms_ip,
  financial_consent_at,financial_consent_ip)
VALUES (:'negocio',:'cliente',:'profesional',:'servicio','pendiente_pago','en_linea',
  now()+interval '3 days',now()+interval '3 days 30 minutes',now()+interval '15 minutes',
  'Corte',30,15000,'1',now(),'127.0.0.1','1',now(),'127.0.0.1','1',now(),'127.0.0.1',now(),'127.0.0.1')
RETURNING id AS cita, hold_expires_at AS vence \gset
SET LOCAL ROLE app_runtime;
SELECT set_config('app.tenant_id',:'negocio',true), set_config('app.user_id',:'usuario',true);
SELECT register_checkout_session(:'cita','preferencia',15000,:'vence');
SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;
SELECT jsonb_build_object('status','aprobado','approved_at',now(),'processing_fee_cents',200,
  'amount_cents',15000,'provider_payment_id','pago1','preference_id','preferencia',
  'payment_account_id',:'cuenta') AS datos \gset
-- Si el horario quedó libre, una aprobación posterior al vencimiento reconfirma la cita.
SAVEPOINT antes_del_vencimiento;
RESET ROLE;
UPDATE appointments SET status = 'cancelada',hold_expires_at = NULL,cancelled_at = now(),
  cancellation_actor = 'sistema',cancellation_reason_code = 'pago_no_completado' WHERE id = :'cita';
SET LOCAL ROLE app_runtime;
SELECT process_webhook_event('mercado_pago','tardio','pago',:'negocio',:'datos',true);
SET CONSTRAINTS ALL IMMEDIATE;
DO $$ BEGIN ASSERT (SELECT status = 'confirmada' FROM appointments); END; $$;
ROLLBACK TO antes_del_vencimiento;

-- Si ya hay otra cita, solo se reembolsa el pago tardío.
RESET ROLE;
UPDATE appointments SET status = 'cancelada',hold_expires_at = NULL,cancelled_at = now(),
  cancellation_actor = 'sistema',cancellation_reason_code = 'pago_no_completado' WHERE id = :'cita';
INSERT INTO appointments(tenant_id,client_id,professional_id,service_id,status,origin,starts_at,ends_at,
  service_name,duration_minutes,list_price_cents,privacy_notice_version,consent_at,terms_version,terms_accepted_at,
  created_by_user_id,confirmed_at)
SELECT tenant_id,client_id,professional_id,service_id,'confirmada','manual',starts_at,ends_at,
  service_name,duration_minutes,list_price_cents,'1',now(),'1',now(),:'usuario',now() FROM appointments WHERE id = :'cita';
SET LOCAL ROLE app_runtime;
SELECT process_webhook_event('mercado_pago','tardio','pago',:'negocio',:'datos',true);
SET CONSTRAINTS ALL IMMEDIATE;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM payment_refunds WHERE reason = 'aprobacion_tardia') = 1;
  ASSERT NOT EXISTS (SELECT FROM transactions);
END; $$;
ROLLBACK TO antes_del_vencimiento;

SELECT process_webhook_event('mercado_pago','evento1','pago',:'negocio',:'datos',true);
SELECT process_webhook_event('mercado_pago','evento1','pago',:'negocio',:'datos',true);
SAVEPOINT antes_del_contracargo;
SELECT process_webhook_event('mercado_pago','contracargo','pago',:'negocio',
  :'datos'::jsonb || jsonb_build_object('status','contracargo','chargeback_at',now()),true);
SET CONSTRAINTS ALL IMMEDIATE;
DO $$ BEGIN
  ASSERT (SELECT status = 'cancelada' FROM transactions);
  ASSERT (SELECT cancellation_reason_code = 'contracargo' FROM appointments);
END; $$;
ROLLBACK TO antes_del_contracargo;
SELECT process_webhook_event('mercado_pago','evento2','pago',:'negocio',
  :'datos'::jsonb || '{"provider_payment_id":"pago2"}',true);
SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;
DO $$
BEGIN
  ASSERT (SELECT count(*) FROM transactions) = 1, 'Se esperaba una sola transacción';
  ASSERT (SELECT count(*) FROM payment_refunds WHERE reason = 'cobro_duplicado') = 1;
  ASSERT (SELECT income_cents = 15000 AND processing_fees_cents = 200
    FROM analytics_monthly_summary(app.current_tenant_id(),now()));
END;
$$;
SELECT cancel_appointment(:'negocio',:'cita',:'usuario','Cierre del local');
SET LOCAL ROLE app_worker;
DO $$
DECLARE
  lote record;
  cantidad integer := 0;
BEGIN
  FOR lote IN SELECT * FROM claim_refund_batch(2) LOOP
    cantidad := cantidad + 1;
    ASSERT fail_refund(lote.payment_id,lote.intento);
    ASSERT complete_refund(lote.payment_id,'dev-' || lote.provider_payment_id);
    ASSERT NOT complete_refund(lote.payment_id,'dev-' || lote.provider_payment_id);
  END LOOP;
  ASSERT cantidad = 2, 'Se esperaban dos devoluciones';
  ASSERT NOT EXISTS (SELECT FROM claim_refund_batch(2));
END;
$$;
SET CONSTRAINTS ALL IMMEDIATE;
RESET ROLE;
DO $$
BEGIN
  ASSERT (SELECT count(*) FROM payments WHERE status = 'reembolsado') = 2;
  ASSERT (SELECT transaction_id IS NOT NULL FROM payments WHERE provider_payment_id = 'pago1');
  ASSERT (SELECT transaction_id IS NULL FROM payments WHERE provider_payment_id = 'pago2');
  ASSERT (SELECT count(*) FROM transactions WHERE status = 'cancelada') = 1;
END;
$$;
ROLLBACK;
