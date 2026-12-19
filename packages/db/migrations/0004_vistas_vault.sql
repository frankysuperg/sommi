-- Vistas de lectura del sitio, el panel y la bóveda contable.
BEGIN;

CREATE VIEW v_active_transactions WITH (security_invoker = true) AS
SELECT * FROM transactions WHERE status = 'activa';

CREATE VIEW v_appointment_payment_status WITH (security_invoker = true) AS
SELECT a.tenant_id,a.id AS appointment_id,p.status AS payment_status
FROM appointments a LEFT JOIN LATERAL (
  SELECT status FROM payments WHERE tenant_id = a.tenant_id AND appointment_id = a.id
  ORDER BY (transaction_id IS NOT NULL) DESC,created_at DESC,id LIMIT 1
) p ON true;

CREATE VIEW v_arco_due WITH (security_invoker = true) AS
SELECT tenant_id,id,status,response_due_at,extended_due_at,effective_due_at,
       coalesce(extended_due_at,response_due_at) < now() AS vencida
FROM arco_requests WHERE resolved_at IS NULL;

CREATE VIEW v_refunds_pending WITH (security_invoker = true) AS
SELECT r.tenant_id,r.id,r.payment_id,p.appointment_id,r.amount_cents,r.reason,r.status,r.attempts,r.next_retry_at
FROM payment_refunds r JOIN payments p ON p.id = r.payment_id
WHERE p.status = 'reembolso_pendiente' AND r.status IN ('pendiente','fallido','procesando');

CREATE VIEW v_email_status WITH (security_invoker = true) AS
SELECT id,tenant_id,appointment_id,template,status,attempts,next_attempt_at,created_at,sent_at FROM email_outbox;

GRANT SELECT ON v_active_transactions,v_appointment_payment_status,v_arco_due,v_refunds_pending,v_email_status TO app_runtime;

-- El mes se corta a medianoche en la zona horaria del negocio. Las propinas
-- no son ingreso por servicios y los pagos sin transacción no generan costos.
CREATE FUNCTION public.analytics_monthly_summary(p_negocio uuid,p_mes timestamptz)
RETURNS TABLE(income_cents numeric,avg_ticket_cents bigint,ticket_count bigint,
  completed_appointments bigint,expenses_cents numeric,processing_fees_cents numeric,
  direct_cost_cents numeric,estimated_profit_cents numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public, pg_temp AS $$
  WITH mes AS (
    SELECT timezone,date_trunc('month',p_mes AT TIME ZONE timezone) AS inicio
    FROM tenants WHERE id = p_negocio
  ), limites AS (
    SELECT inicio::date AS primer_dia,(inicio + interval '1 month')::date AS siguiente_mes,
      inicio AT TIME ZONE timezone AS desde,(inicio + interval '1 month') AT TIME ZONE timezone AS hasta FROM mes
  )
  SELECT t.ingresos,round(t.ingresos / nullif(t.tickets,0))::bigint,t.tickets,a.citas,g.gastos,
    p.comisiones,t.costos,t.ingresos - t.costos - g.gastos - p.comisiones
  FROM limites b
  CROSS JOIN LATERAL (SELECT coalesce(sum(charged_amount_cents),0) AS ingresos,
    count(*) FILTER (WHERE charged_amount_cents > 0) AS tickets,coalesce(sum(direct_cost_cents),0) AS costos
    FROM v_active_transactions WHERE tenant_id = p_negocio AND charged_at >= b.desde AND charged_at < b.hasta) t
  CROSS JOIN LATERAL (SELECT count(*) AS citas FROM appointments WHERE tenant_id = p_negocio
    AND status = 'completada' AND starts_at >= b.desde AND starts_at < b.hasta) a
  CROSS JOIN LATERAL (SELECT coalesce(sum(amount_cents),0) AS gastos FROM expenses WHERE tenant_id = p_negocio
    AND status = 'activo' AND expense_date >= b.primer_dia AND expense_date < b.siguiente_mes) g
  CROSS JOIN LATERAL (SELECT coalesce(sum(processing_fee_cents),0) AS comisiones FROM payments
    WHERE tenant_id = p_negocio AND transaction_id IS NOT NULL AND status IN ('aprobado','reembolso_pendiente')
    AND approved_at >= b.desde AND approved_at < b.hasta) p;
$$;
REVOKE ALL ON FUNCTION public.analytics_monthly_summary(uuid,timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.analytics_monthly_summary(uuid,timestamptz) TO app_runtime;

-- La bóveda solo ve negocios que ya cumplieron el plazo y perdieron sus
-- membresías activas. Las proyecciones excluyen texto libre, contacto y tarjeta.
CREATE SCHEMA vault AUTHORIZATION app_definer;
SET LOCAL ROLE app_definer;
CREATE VIEW vault.negocios_retenidos WITH (security_barrier = true) AS
SELECT t.id FROM tenants t WHERE t.terminated_at <= now() - interval '12 months'
  AND NOT EXISTS (SELECT FROM memberships m WHERE m.tenant_id = t.id AND m.is_active);

CREATE VIEW vault.transactions WITH (security_barrier = true) AS
SELECT t.tenant_id,t.id,t.type,t.payment_method,t.charged_at,t.status,t.list_amount_cents,t.discount_cents,
       t.charged_amount_cents,t.tip_cents,t.direct_cost_cents,t.cancelled_at
FROM public.transactions t JOIN vault.negocios_retenidos n ON n.id = t.tenant_id;
CREATE VIEW vault.transaction_lines WITH (security_barrier = true) AS
SELECT l.tenant_id,l.transaction_id,l.line_no,l.line_type,l.quantity,l.unit_list_price_cents,
       l.discount_cents,l.charged_amount_cents,l.direct_cost_cents
FROM public.transaction_lines l JOIN vault.negocios_retenidos n ON n.id = l.tenant_id;
CREATE VIEW vault.payments WITH (security_barrier = true) AS
SELECT p.tenant_id,p.id,p.transaction_id,p.status,p.amount_cents,p.processing_fee_cents,
       p.approved_at,p.refunded_at,p.chargeback_at
FROM public.payments p JOIN vault.negocios_retenidos n ON n.id = p.tenant_id;
CREATE VIEW vault.payment_refunds WITH (security_barrier = true) AS
SELECT r.tenant_id,r.id,r.payment_id,r.amount_cents,r.status,r.reason,r.created_at,r.completed_at
FROM public.payment_refunds r JOIN vault.negocios_retenidos n ON n.id = r.tenant_id;
CREATE VIEW vault.expenses WITH (security_barrier = true) AS
SELECT e.tenant_id,e.id,e.expense_date,e.category,e.amount_cents,e.status
FROM public.expenses e JOIN vault.negocios_retenidos n ON n.id = e.tenant_id;
CREATE VIEW vault.arco_requests WITH (security_barrier = true) AS
SELECT a.tenant_id,a.id,a.request_type,a.channel,a.status,a.received_at,a.response_due_at,a.extended_due_at,
       a.resolved_at,a.effective_due_at,a.resolution_type
FROM public.arco_requests a JOIN vault.negocios_retenidos n ON n.id = a.tenant_id;
CREATE VIEW vault.security_incident_tenants WITH (security_barrier = true) AS
SELECT s.tenant_id,s.incident_id,s.owner_notified_at,s.notification_channel,s.client_notification_confirmed_at
FROM public.security_incident_tenants s JOIN vault.negocios_retenidos n ON n.id = s.tenant_id;
CREATE VIEW vault.audit_logs WITH (security_barrier = true) AS
SELECT a.tenant_id,a.id,a.actor_type,a.entity_id,a.created_at
FROM public.audit_logs a JOIN vault.negocios_retenidos n ON n.id = a.tenant_id;
GRANT USAGE ON SCHEMA vault TO vault_reader;
GRANT SELECT ON vault.transactions,vault.transaction_lines,vault.payments,vault.payment_refunds,
  vault.expenses,vault.arco_requests,vault.security_incident_tenants,vault.audit_logs TO vault_reader;

CREATE VIEW public.storefront WITH (security_barrier = true) AS
SELECT slug,get_storefront(slug::text) AS contenido FROM public.tenants WHERE app.tenant_is_public(id);
CREATE VIEW public.public_booking_catalog WITH (security_barrier = true) AS
SELECT slug,get_public_booking_catalog(slug::text) AS contenido FROM public.storefront;
CREATE VIEW public.public_terms WITH (security_barrier = true) AS
SELECT slug,get_public_terms(slug::text) AS contenido FROM public.storefront;
CREATE VIEW public.public_privacy_notice WITH (security_barrier = true) AS
SELECT slug,get_public_privacy_notice(slug::text) AS contenido FROM public.storefront;
CREATE VIEW public.platform_public_documents WITH (security_barrier = true) AS
SELECT doc_type,version,title,body_md,published_at FROM public.platform_documents WHERE is_current;
GRANT EXECUTE ON FUNCTION app.tenant_is_public(uuid) TO app_runtime;
GRANT SELECT ON public.storefront,public.public_booking_catalog,public.public_terms,
  public.public_privacy_notice,public.platform_public_documents TO app_runtime;
COMMIT;
