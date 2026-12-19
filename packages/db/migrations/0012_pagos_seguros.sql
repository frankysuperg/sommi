BEGIN;
-- Ajustes de Sprint 4 posteriores a 0011. Todo es incremental: las funciones
-- de pagos, avisos y reintentos se reemplazan sin tocar migraciones aplicadas.

ALTER TABLE app.avisos_mp
  ADD COLUMN estado text NOT NULL DEFAULT 'pendiente'
    CHECK (estado IN ('pendiente','agotado')),
  ADD COLUMN ultimo_error text,
  ADD COLUMN actualizado_at timestamptz NOT NULL DEFAULT now(),
  ALTER COLUMN proximo DROP NOT NULL;

ALTER TABLE payment_refunds ADD COLUMN limite_intentos integer NOT NULL DEFAULT 8;
SET LOCAL ROLE app_definer;

-- El último intento sigue siendo conciliable. Solo el dueño puede autorizar
-- otro intento, sin perder el contador histórico ni la clave de idempotencia.
CREATE OR REPLACE FUNCTION public.claim_refund_batch(p_limit integer DEFAULT 20)
RETURNS TABLE(payment_id uuid,tenant_id uuid,provider_payment_id text,amount_cents bigint,intento integer)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
  WITH lote AS (
    SELECT r.id,p.provider_payment_id FROM payment_refunds r
    JOIN payments p ON p.id=r.payment_id AND p.tenant_id=r.tenant_id
    WHERE r.status IN ('pendiente','fallido') AND p.status='reembolso_pendiente'
      AND r.next_retry_at<=now() AND r.attempts<r.limite_intentos
    ORDER BY r.next_retry_at,r.id LIMIT greatest(0,least(coalesce(p_limit,20),100))
    FOR UPDATE OF r SKIP LOCKED
  )
  UPDATE payment_refunds r SET next_retry_at=now()+interval '5 minutes',attempts=r.attempts+1
    FROM lote l WHERE r.id=l.id
    RETURNING r.payment_id,r.tenant_id,l.provider_payment_id,r.amount_cents,r.attempts::integer
$$;

CREATE OR REPLACE FUNCTION public.fail_refund(p_payment_id uuid,p_intento integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
  UPDATE payment_refunds r SET status='fallido',last_error='El proveedor no confirmó el reembolso',
    next_retry_at=CASE WHEN r.attempts<r.limite_intentos
      THEN now()+make_interval(mins=>least(60,1 << least(6,r.attempts-1))) END
  FROM payments p WHERE r.payment_id=p_payment_id AND p.id=r.payment_id
    AND p.status='reembolso_pendiente' AND r.status IN ('pendiente','fallido')
    AND r.attempts=p_intento AND p_intento>0;
  RETURN FOUND;
END;
$$;

CREATE FUNCTION app.reintentar_reembolso(p_id uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE n uuid:=app.current_tenant_id(); resultado uuid;
BEGIN
  IF NOT app.is_active_owner(n,app.current_user_id()) THEN
    RAISE EXCEPTION 'Se requiere dueño' USING ERRCODE='42501';
  END IF;
  UPDATE payment_refunds r SET limite_intentos=r.attempts+1,next_retry_at=now(),status='pendiente'
  FROM payments p WHERE r.tenant_id=n AND r.id=p_id AND r.payment_id=p.id AND p.status='reembolso_pendiente'
    AND r.status IN ('pendiente','fallido') AND r.attempts>=r.limite_intentos
    AND (r.next_retry_at IS NULL OR r.next_retry_at<=now()) RETURNING r.id INTO resultado;
  RETURN resultado;
END;
$$;

-- El destinatario queda en cada fila de email_outbox; no depende del correo
-- original, que puede purgarse a los 90 días.
CREATE OR REPLACE FUNCTION app.avisos_pago()
RETURNS TABLE(id uuid,destinatario citext,plantilla notification_template,cita uuid,datos jsonb)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
  WITH lote AS (
    SELECT e.id,a.id AS cita,e.recipient_email AS destino,
      jsonb_build_object('negocio',t.name,'razon',t.legal_name,'rfc',t.rfc,'direccion',t.address_text,
        'mapa',t.map_url,'correo',t.contact_email,'telefono',t.phone,'slug',t.slug,'zona',t.timezone,
        'ventana',t.cancellation_window_hours,'servicio',a.service_name,'profesional',pr.display_name,
        'inicio',a.starts_at,'minutos',a.duration_minutes,'precio',a.list_price_cents,'estado',a.status,
        'referencia',p.provider_payment_id,'devolucion',r.provider_refund_id,'motivo',r.reason) datos
    FROM email_outbox e JOIN appointments a ON a.id=e.appointment_id
    JOIN tenants t ON t.id=a.tenant_id JOIN professionals pr ON pr.id=a.professional_id
    JOIN clients c ON c.id=a.client_id AND NOT c.is_anonymized
    JOIN payments p ON p.appointment_id=a.id AND (CASE WHEN e.template='confirmacion_reembolso'
      THEN e.idempotency_key='refund:'||p.id ELSE p.transaction_id IS NOT NULL END)
    LEFT JOIN payment_refunds r ON r.payment_id=p.id
    WHERE a.payment_policy_version IS NOT NULL AND e.status IN ('pendiente','fallido','enviando')
      AND e.next_attempt_at<=now() AND e.attempts<5 AND
      ((e.template='confirmacion_reembolso' AND p.status='reembolsado') OR
       (e.template IN ('confirmacion_cita','reprogramacion_cita') AND p.status='aprobado'
        AND a.status IN ('confirmada','completada') AND (e.payload->>'starts_at')::timestamptz=a.starts_at))
    ORDER BY e.created_at LIMIT 20 FOR UPDATE OF e SKIP LOCKED
  )
  UPDATE email_outbox e SET status='enviando',attempts=attempts+1,next_attempt_at=now()+interval '2 minutes'
    FROM lote l WHERE e.id=l.id RETURNING e.id,l.destino,e.template,l.cita,l.datos
$$;

-- Los avisos de citas sin pago en línea conservan el destinatario original si
-- existe, pero no se pierden si la fila original ya se purgó.
CREATE OR REPLACE FUNCTION app.reclamar_avisos_cita()
RETURNS TABLE(id uuid,destinatario citext,plantilla notification_template,cita uuid,datos jsonb)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
  WITH lote AS (
    SELECT e.id,a.id AS cita,coalesce(original.recipient_email,e.recipient_email) AS destinatario,
      jsonb_build_object('negocio',t.name,'razon',t.legal_name,'rfc',t.rfc,'direccion',t.address_text,
        'mapa',t.map_url,'correo',t.contact_email,'telefono',t.phone,'slug',t.slug,'zona',t.timezone,
        'ventana',t.cancellation_window_hours,'servicio',a.service_name,'profesional',p.display_name,
        'inicio',a.starts_at,'minutos',a.duration_minutes,'precio',a.list_price_cents,'estado',a.status) AS datos
    FROM email_outbox e JOIN appointments a ON a.id=e.appointment_id AND a.tenant_id=e.tenant_id
    JOIN tenants t ON t.id=a.tenant_id JOIN professionals p ON p.id=a.professional_id
    JOIN clients c ON c.id=a.client_id AND NOT c.is_anonymized
    LEFT JOIN LATERAL (
      SELECT x.recipient_email FROM email_outbox x WHERE x.appointment_id=a.id
        AND x.template IN ('solicitud_cita','confirmacion_cita') AND x.status<>'suprimido'
        ORDER BY x.created_at LIMIT 1
    ) original ON true
    WHERE e.template IN ('solicitud_cita','confirmacion_cita','reprogramacion_cita','cancelacion_cita')
      AND a.manage_token_hash IS NOT NULL AND a.payment_policy_version IS NULL
      AND e.status IN ('pendiente','fallido','enviando') AND e.next_attempt_at<=now() AND e.attempts<5
      AND ((e.template='cancelacion_cita' AND a.status='cancelada') OR
        ((e.payload->>'starts_at')::timestamptz=a.starts_at AND
          ((e.template='solicitud_cita' AND a.status='pendiente') OR
           (e.template='confirmacion_cita' AND a.status='confirmada') OR
           (e.template='reprogramacion_cita' AND a.status IN ('confirmada','pendiente')))))
    ORDER BY e.created_at LIMIT 20 FOR UPDATE OF e SKIP LOCKED
  )
  UPDATE email_outbox e SET status='enviando',attempts=attempts+1,next_attempt_at=now()+interval '2 minutes'
    FROM lote l WHERE e.id=l.id RETURNING e.id,l.destinatario,e.template,l.cita,l.datos
$$;

-- Un aviso válido sin cuenta conectada queda como evento ignorado (sin datos
-- sensibles) en vez de perderse o quedar reintentando para siempre.
CREATE OR REPLACE FUNCTION app.notificar_mp(n uuid, referencia text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
  IF n IS NULL OR referencia IS NULL OR length(btrim(referencia))=0 THEN
    RAISE EXCEPTION 'Aviso de pago incompleto' USING ERRCODE='23514';
  END IF;
  IF EXISTS (SELECT FROM tenants WHERE id=n) AND EXISTS (
    SELECT FROM payment_accounts WHERE tenant_id=n AND provider='mercado_pago' AND status='conectada'
  ) THEN
    INSERT INTO app.avisos_mp(negocio,pago) VALUES(n,referencia)
    ON CONFLICT(negocio,pago) DO NOTHING;
  ELSE
    INSERT INTO webhook_events(provider,provider_event_id,event_type,tenant_id,payload,
      signature_valid,status,processed_at)
    VALUES ('mercado_pago','mp:'||referencia||':sin_cuenta','pago',
      CASE WHEN EXISTS(SELECT FROM tenants WHERE id=n) THEN n END,
      '{}'::jsonb,true,'ignorado',now())
    ON CONFLICT(provider,provider_event_id) DO NOTHING;
  END IF;
END;
$$;

CREATE FUNCTION app.fallar_aviso_mp(p_negocio uuid,p_pago text,p_intento integer,p_error text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
  UPDATE app.avisos_mp SET
    ultimo_error=left(coalesce(nullif(btrim(p_error),''),'Error de proveedor'),500),
    estado=CASE WHEN intentos>=6 THEN 'agotado' ELSE estado END,
    proximo=CASE WHEN intentos>=6 THEN NULL
      ELSE now()+make_interval(mins=>least(60,1 << least(5,greatest(0,intentos-1)))) END,
    actualizado_at=now()
  WHERE negocio=p_negocio AND pago=p_pago AND intentos=p_intento AND estado='pendiente';
  RETURN FOUND;
END;
$$;

-- Un fallo inesperado del worker también consume un intento y respeta el tope
-- de 8; así ningún evento puede quedar reintentando para siempre.
CREATE FUNCTION app.fallar_webhook_event(p_provider payment_provider,p_evento text,p_error text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE nuevo integer;
BEGIN
  SELECT attempts+1 INTO nuevo FROM webhook_events
    WHERE provider=p_provider AND provider_event_id=p_evento AND signature_valid
      AND status NOT IN ('procesado','ignorado') AND attempts<8 FOR UPDATE;
  IF nuevo IS NULL THEN RETURN false; END IF;
  UPDATE webhook_events SET status='error',attempts=nuevo,processed_at=NULL,
    last_error=left(coalesce(nullif(btrim(p_error),''),'Error de procesamiento'),500),
    next_retry_at=CASE WHEN nuevo>=8 THEN NULL
      ELSE now()+make_interval(mins=>least(60,1 << least(6,nuevo-1))) END
  WHERE provider=p_provider AND provider_event_id=p_evento;
  RETURN true;
END;
$$;

-- Al reconectar la misma cuenta se reintentan los avisos que se habían
-- agotado mientras estaba desconectada.
CREATE FUNCTION app.reiniciar_avisos_mp() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
  IF NEW.status='conectada' AND OLD.status IS DISTINCT FROM 'conectada' THEN
    UPDATE app.avisos_mp SET estado='pendiente',intentos=0,proximo=now(),
      ultimo_error=NULL,actualizado_at=now() WHERE negocio=NEW.tenant_id;
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION app.renovar_tokens_cuenta(p_cuenta uuid,p_negocio uuid,p_acceso bytea,
  p_renovacion bytea,p_expira timestamptz,p_version smallint)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE cuenta uuid;
BEGIN
  IF p_version IS NULL OR p_version<=0 OR p_acceso IS NULL OR octet_length(p_acceso)=0
    OR (p_renovacion IS NOT NULL AND octet_length(p_renovacion)=0)
    OR p_expira IS NULL OR p_expira<=now() THEN
    RAISE EXCEPTION 'Tokens de renovación inválidos' USING ERRCODE='23514';
  END IF;
  IF session_user NOT IN ('app_worker','app_definer')
     AND p_negocio IS DISTINCT FROM app.current_tenant_id() THEN
    RAISE EXCEPTION 'Sin permiso para renovar esta cuenta' USING ERRCODE='42501';
  END IF;
  SELECT id INTO cuenta FROM payment_accounts WHERE id=p_cuenta AND tenant_id=p_negocio
    AND provider='mercado_pago' AND status='conectada' FOR UPDATE;
  IF cuenta IS NULL THEN
    RAISE EXCEPTION 'La cuenta no está conectada' USING ERRCODE='P0002';
  END IF;
  UPDATE payment_account_secrets SET access_token_enc=p_acceso,
    refresh_token_enc=coalesce(p_renovacion,refresh_token_enc),
    key_version=p_version,token_expires_at=p_expira,updated_at=now()
  WHERE payment_account_id=cuenta AND tenant_id=p_negocio;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La cuenta no tiene credenciales' USING ERRCODE='P0002';
  END IF;
END;
$$;

CREATE FUNCTION app.alertas_pago(n uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
  IF n IS DISTINCT FROM app.current_tenant_id()
     OR NOT app.has_active_role(n,app.current_user_id(),ARRAY['dueno']::user_role[]) THEN
    RAISE EXCEPTION 'Se requiere dueño del negocio' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object(
    'reembolsos_pendientes',(SELECT count(*) FROM payments WHERE tenant_id=n AND status='reembolso_pendiente'),
    'reembolsos_fallidos',(SELECT count(*) FROM payment_refunds r JOIN payments p
      ON p.tenant_id=r.tenant_id AND p.id=r.payment_id
      WHERE r.tenant_id=n AND p.status='reembolso_pendiente' AND r.status='fallido'),
    'reembolsos_demora',(SELECT count(*) FROM payment_refunds r JOIN payments p
      ON p.tenant_id=r.tenant_id AND p.id=r.payment_id
      WHERE r.tenant_id=n AND p.status='reembolso_pendiente'
        AND (r.created_at<now()-interval '15 minutes' OR r.attempts>=3 OR r.status='fallido')),
    'avisos_agotados',(SELECT count(*) FROM app.avisos_mp WHERE negocio=n AND estado='agotado'),
    'eventos_agotados',(SELECT count(*) FROM webhook_events
      WHERE tenant_id=n AND signature_valid AND status='error' AND next_retry_at IS NULL)
  );
END;
$$;

-- La respuesta de estado incluye la referencia y el estado del reembolso para
-- que /pago distinga reembolso en proceso, confirmado y contracargo.
CREATE OR REPLACE FUNCTION app.estado_pago(hash text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
  SELECT jsonb_build_object('estado',a.status,'vence',a.hold_expires_at,'negocio',t.name,'slug',t.slug,
    'servicio',a.service_name,'profesional',pr.display_name,'inicio',a.starts_at,'zona',t.timezone,
    'monto',a.list_price_cents,'pago',p.status,'referencia',p.provider_payment_id,
    'devolucion',r.provider_refund_id,'reembolso',r.status,'reembolso_monto',r.amount_cents,
    'motivo',r.reason,'cancelacion',a.cancellation_reason_code,
    'agotado',r.attempts>=r.limite_intentos AND (r.next_retry_at IS NULL OR r.next_retry_at<=now()),
    'duplicados',(SELECT jsonb_agg(jsonb_build_object('referencia',d.provider_payment_id,
      'estado',d.status,'devolucion',dr.provider_refund_id) ORDER BY d.created_at)
      FROM payments d JOIN payment_refunds dr ON dr.payment_id=d.id
      WHERE d.appointment_id=a.id AND dr.reason='cobro_duplicado' AND d.id<>p.id))
  FROM appointments a JOIN tenants t ON t.id=a.tenant_id JOIN professionals pr ON pr.id=a.professional_id
  LEFT JOIN LATERAL (
    SELECT * FROM payments WHERE appointment_id=a.id
    ORDER BY (transaction_id IS NOT NULL) DESC,created_at DESC LIMIT 1
  ) p ON true
  LEFT JOIN LATERAL (
    SELECT * FROM payment_refunds WHERE payment_id=p.id ORDER BY created_at DESC LIMIT 1
  ) r ON true
  WHERE a.manage_token_hash=hash AND a.manage_token_expires_at>now() AND a.payment_policy_version IS NOT NULL
$$;

-- Un contracargo que llega con un reembolso pendiente lo cierra como fallido
-- para que no quede una alerta ni una fila imposible de reclamar.
-- Esta función es SECURITY INVOKER y pertenece a app_migrator: se reemplaza
-- fuera del rol app_definer para conservar su propietario.
RESET ROLE;
CREATE OR REPLACE FUNCTION app.apply_chargeback(pago payments, fecha timestamptz)
RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
  IF pago.status NOT IN ('aprobado','reembolso_pendiente') THEN RETURN false; END IF;
  UPDATE payments SET status = 'contracargo', chargeback_at = fecha WHERE id = pago.id;
  UPDATE payment_refunds SET status='fallido',
    last_error='Contracargo recibido; reembolso cancelado',next_retry_at=NULL
  WHERE tenant_id=pago.tenant_id AND payment_id=pago.id
    AND status IN ('pendiente','procesando','fallido');
  IF pago.transaction_id IS NOT NULL THEN
    UPDATE transactions SET status = 'cancelada', cancelled_at = now(),
      cancellation_actor = 'sistema', cancellation_reason_code = 'contracargo'
    WHERE id = pago.transaction_id AND status = 'activa';
    UPDATE appointments SET status = 'cancelada', cancelled_at = now(),
      cancellation_actor = 'sistema', cancellation_reason_code = 'contracargo'
    WHERE id = pago.appointment_id AND status = 'confirmada';
    IF FOUND THEN
      INSERT INTO appointment_status_history(tenant_id,appointment_id,from_status,to_status,actor,reason_code)
      VALUES (pago.tenant_id,pago.appointment_id,'confirmada','cancelada','sistema','contracargo');
    END IF;
  END IF;
  PERFORM app.write_audit_log(pago.tenant_id,'sistema',NULL,'pago.contracargo','payment',pago.id);
  RETURN true;
END;
$$;
SET LOCAL ROLE app_definer;

-- Reintentos acotados con retroceso exponencial: 8 intentos y luego error
-- terminal con next_retry_at NULL (la alerta se expone en el panel).
CREATE OR REPLACE FUNCTION public.process_webhook_event(p_provider payment_provider, p_provider_event_id text,
  p_event_type text, p_tenant_id uuid, p_datos jsonb, p_signature_valid boolean)
RETURNS webhook_status LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  evento webhook_events%ROWTYPE;
  datos jsonb := app.sanitize_webhook_payload(p_datos);
  estado text := datos->>'status';
  resultado webhook_status := 'ignorado';
  sesion checkout_sessions%ROWTYPE;
  cita appointments%ROWTYPE;
  pago payments%ROWTYPE;
  cuenta uuid := NULL;
  intentos integer;
BEGIN
  INSERT INTO webhook_events(provider,provider_event_id,event_type,tenant_id,payload,signature_valid,status,processed_at)
  VALUES (p_provider,p_provider_event_id,p_event_type,
    CASE WHEN p_signature_valid THEN p_tenant_id END,
    CASE WHEN p_signature_valid THEN datos ELSE '{}'::jsonb END,p_signature_valid,
    CASE WHEN p_signature_valid THEN 'recibido'::webhook_status ELSE 'ignorado'::webhook_status END,
    CASE WHEN NOT p_signature_valid THEN now() END)
  ON CONFLICT (provider,provider_event_id) DO NOTHING;
  SELECT * INTO STRICT evento FROM webhook_events WHERE provider = p_provider
    AND provider_event_id = p_provider_event_id FOR UPDATE;
  IF NOT p_signature_valid THEN RETURN 'ignorado'; END IF;
  IF evento.signature_valid THEN
    IF evento.tenant_id IS DISTINCT FROM p_tenant_id THEN
      RAISE EXCEPTION 'El evento pertenece a otro negocio' USING ERRCODE = '23514';
    END IF;
    IF evento.status IN ('procesado','ignorado') THEN RETURN evento.status; END IF;
    IF evento.status = 'error' AND evento.attempts >= 8 THEN RETURN 'error'; END IF;
  ELSE
    -- Una notificación no autenticada no puede reservar el ID de un evento válido.
    UPDATE webhook_events SET signature_valid = true, tenant_id = p_tenant_id,
      event_type = p_event_type WHERE id = evento.id;
  END IF;
  BEGIN
    SELECT * INTO STRICT sesion FROM checkout_sessions WHERE tenant_id = p_tenant_id
      AND provider = p_provider AND provider_preference_id = datos->>'preference_id';
    SELECT * INTO STRICT cita FROM appointments WHERE id = sesion.appointment_id FOR UPDATE;
    cuenta := (datos->>'payment_account_id')::uuid;
    IF NOT EXISTS (SELECT FROM payment_accounts WHERE id = cuenta AND tenant_id = p_tenant_id AND provider = p_provider)
       OR sesion.amount_cents IS DISTINCT FROM (datos->>'amount_cents')::bigint
       OR (datos ? 'appointment_id' AND cita.id IS DISTINCT FROM (datos->>'appointment_id')::uuid) THEN
      RAISE EXCEPTION 'Los datos del pago no coinciden con la preferencia';
    END IF;
    SELECT * INTO pago FROM payments WHERE provider = p_provider
      AND provider_payment_id = datos->>'provider_payment_id' FOR UPDATE;
    IF FOUND THEN
      IF pago.checkout_session_id <> sesion.id OR pago.payment_account_id <> cuenta THEN
        RAISE EXCEPTION 'El pago está asociado a otra preferencia o cuenta';
      END IF;
    ELSIF estado IN ('pendiente','rechazado','aprobado') THEN
      INSERT INTO payments(tenant_id,appointment_id,payment_account_id,checkout_session_id,provider,
        provider_payment_id,amount_cents) VALUES (p_tenant_id,cita.id,cuenta,sesion.id,p_provider,
        datos->>'provider_payment_id',sesion.amount_cents) RETURNING * INTO pago;
    ELSIF estado IN ('reembolsado','contracargo') THEN
      RAISE EXCEPTION 'Aún no se recibió el pago de origen';
    END IF;
    IF estado = 'aprobado' AND pago.status = 'pendiente' THEN
      PERFORM app.approve_payment(pago,cita,datos);
      resultado := 'procesado';
    ELSIF estado = 'rechazado' AND pago.status = 'pendiente' THEN
      UPDATE payments SET status = 'rechazado', rejected_at = (datos->>'rejected_at')::timestamptz WHERE id = pago.id;
      UPDATE checkout_sessions SET status = 'rechazada' WHERE id = sesion.id AND status = 'creada';
      resultado := 'procesado';
    ELSIF estado = 'pendiente' AND pago.status = 'pendiente' THEN
      resultado := 'procesado';
    ELSIF estado = 'contracargo' THEN
      IF pago.status = 'pendiente' THEN RAISE EXCEPTION 'Falta la aprobación del pago'; END IF;
      IF app.apply_chargeback(pago,(datos->>'chargeback_at')::timestamptz) THEN resultado := 'procesado'; END IF;
    ELSIF estado = 'reembolsado' THEN
      IF pago.amount_cents IS DISTINCT FROM (datos->>'refund_amount_cents')::bigint THEN
        RAISE EXCEPTION 'El reembolso debe ser total';
      END IF;
      IF public.complete_refund(pago.id,datos->>'provider_refund_id') THEN resultado := 'procesado'; END IF;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    intentos := evento.attempts + 1;
    UPDATE webhook_events SET status = 'error',
      last_error = left(SQLSTATE || ':' || SQLERRM,500), processed_at = NULL,
      payload = datos, attempts = intentos,
      next_retry_at = CASE WHEN intentos >= 8 THEN NULL
        ELSE now() + make_interval(mins => least(60, 1 << least(6, intentos - 1))) END
    WHERE id = evento.id;
    RETURN 'error';
  END;
  UPDATE webhook_events SET status = resultado, payload = datos, attempts = attempts + 1,
    processed_at = now(), next_retry_at = NULL, last_error = NULL WHERE id = evento.id;
  RETURN resultado;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_webhook_batch(p_limit integer DEFAULT 20)
RETURNS TABLE(provider payment_provider,provider_event_id text,event_type text,tenant_id uuid,payload jsonb)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  WITH vencidos AS (
    SELECT id FROM webhook_events
    WHERE signature_valid AND status IN ('recibido','error')
      AND attempts < 8
      AND (next_retry_at IS NULL OR next_retry_at <= now())
    ORDER BY coalesce(next_retry_at,received_at),id
    LIMIT greatest(0,least(coalesce(p_limit,20),100)) FOR UPDATE SKIP LOCKED
  )
  UPDATE webhook_events e SET next_retry_at = now() + interval '5 minutes'
  FROM vencidos v WHERE e.id = v.id
  RETURNING e.provider,e.provider_event_id,e.event_type,e.tenant_id,e.payload;
$$;

RESET ROLE;

-- El trigger se crea como propietario de la tabla; la función que ejecuta es
-- SECURITY DEFINER y ya quedó otorgada al rol de trabajos.
CREATE TRIGGER trg_payment_accounts_reconectar_avisos
  AFTER UPDATE OF status ON payment_accounts
  FOR EACH ROW EXECUTE FUNCTION app.reiniciar_avisos_mp();

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA app FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.avisos_pago(),app.reclamar_avisos_cita(),
  app.fallar_aviso_mp(uuid,text,integer,text),app.fallar_webhook_event(payment_provider,text,text) TO app_worker;
GRANT EXECUTE ON FUNCTION app.renovar_tokens_cuenta(uuid,uuid,bytea,bytea,timestamptz,smallint)
  TO app_runtime,app_worker;
GRANT EXECUTE ON FUNCTION app.reintentar_reembolso(uuid),app.alertas_pago(uuid),app.notificar_mp(uuid,text),
  app.estado_pago(text) TO app_runtime;
GRANT EXECUTE ON FUNCTION public.process_webhook_event(payment_provider,text,text,uuid,jsonb,boolean),
  public.claim_webhook_batch(integer) TO app_worker;
REVOKE EXECUTE ON FUNCTION public.claim_webhook_batch(integer) FROM app_runtime;
COMMIT;
