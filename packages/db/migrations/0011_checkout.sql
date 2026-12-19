BEGIN;
ALTER TABLE checkout_sessions ADD COLUMN intento uuid UNIQUE, ADD COLUMN destino text,
  ADD COLUMN vendedor text, ADD COLUMN revisado timestamptz;
SET LOCAL ROLE app_definer;

CREATE FUNCTION app.documentos_pago(n uuid) RETURNS boolean LANGUAGE sql STABLE
SET search_path=pg_catalog,public,pg_temp AS $$
  SELECT EXISTS(SELECT FROM privacy_notice_versions WHERE tenant_id=n AND is_current AND body_md ~* 'mercado[[:space:]]+pago')
    AND EXISTS(SELECT FROM terms_versions WHERE tenant_id=n AND is_current AND body_md ~* 'cancel' AND body_md ~* 'reembolso')
$$;

CREATE FUNCTION app.reserva_pagada(sl text,clave uuid,hash text,servicio uuid,persona uuid,inicio_cita timestamptz,
  nombre text,tel text,correo citext,aviso text,terminos text,ip inet,precio bigint,minutos integer,maximo integer,
  politica text,financiero boolean,espera integer)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE n tenants%ROWTYPE; telefono char(10); resultado jsonb;
BEGIN
  SELECT * INTO STRICT n FROM tenants WHERE slug=sl::citext;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended(n.id::text,0));
  SELECT * INTO STRICT n FROM tenants WHERE id=n.id AND slug=sl::citext;
  IF NOT n.online_payment_enabled OR espera IS DISTINCT FROM n.payment_hold_minutes OR NOT app.documentos_pago(n.id)
    OR politica IS DISTINCT FROM terminos OR financiero IS NOT TRUE OR precio<=0 OR correo IS NULL
    OR NOT EXISTS(SELECT FROM services WHERE id=servicio AND tenant_id=n.id AND price_cents=precio AND duration_minutes=minutos)
    THEN RAISE EXCEPTION 'Revisa los datos del pago' USING ERRCODE='23514'; END IF;
  telefono:=app.normalize_phone(tel);
  PERFORM pg_advisory_xact_lock(hashtextextended(n.id::text||telefono,1));
  IF (SELECT count(*) FROM appointments a JOIN clients c ON c.id=a.client_id WHERE a.tenant_id=n.id
    AND c.phone_normalized=telefono AND a.ends_at>now() AND a.status IN ('pendiente_pago','pendiente','confirmada'))>=maximo
    THEN RAISE EXCEPTION 'Demasiadas reservas' USING ERRCODE='P0429'; END IF;
  IF persona IS NULL OR NOT EXISTS(SELECT FROM app.horarios(sl,servicio,persona,(inicio_cita AT TIME ZONE n.timezone)::date)
    WHERE inicio=inicio_cita) THEN RAISE EXCEPTION 'Horario no disponible' USING ERRCODE='P0003'; END IF;
  PERFORM set_config('app.reserva_publica','on',true);
  resultado:=create_public_booking(sl,clave,hash,servicio,persona,inicio_cita,nombre,tel,correo,aviso,terminos,true,true,
    ip,politica,true,true);
  PERFORM set_config('app.reserva_publica','off',true);
  -- Conservar el destinatario de esta compra aunque el teléfono ya tuviera otro correo.
  -- El worker solo entrega la confirmación si existe un pago aprobado con transacción.
  PERFORM app.enqueue_email_internal(n.id,clave,correo,'confirmacion_cita',
    jsonb_build_object('starts_at',inicio_cita),'cita:'||clave||':confirmacion_cita');
  RETURN resultado->>'status';
END;
$$;

CREATE FUNCTION app.estado_pago(hash text) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,public,pg_temp AS $$
  SELECT jsonb_build_object('estado',a.status,'vence',a.hold_expires_at,'negocio',t.name,'slug',t.slug,
    'servicio',a.service_name,'profesional',p.display_name,'inicio',a.starts_at,'zona',t.timezone,'monto',a.list_price_cents,
    'pago',(SELECT status FROM payments WHERE appointment_id=a.id ORDER BY transaction_id IS NOT NULL DESC,created_at DESC LIMIT 1))
  FROM appointments a JOIN tenants t ON t.id=a.tenant_id JOIN professionals p ON p.id=a.professional_id
  WHERE a.manage_token_hash=hash AND a.manage_token_expires_at>now() AND a.payment_policy_version IS NOT NULL
$$;

CREATE FUNCTION app.checkout(hash text) RETURNS TABLE(negocio uuid,cita uuid,monto bigint,concepto text,
  vence timestamptz,preferencia text,destino text,intento uuid,vendedor text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
  SELECT a.tenant_id,a.id,a.list_price_cents,a.service_name,a.hold_expires_at,s.provider_preference_id,
    s.destino,s.intento,p.provider_user_id
  FROM appointments a JOIN payment_accounts p ON p.tenant_id=a.tenant_id AND p.status='conectada'
    LEFT JOIN checkout_sessions s ON s.appointment_id=a.id AND s.status='creada'
  WHERE a.manage_token_hash=hash AND a.status='pendiente_pago' AND a.hold_expires_at>now()
$$;

CREATE FUNCTION app.guardar_checkout(hash text,preferencia text,url text,referencia uuid,vendedor text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE a appointments%ROWTYPE; existente text;
BEGIN
  SELECT * INTO STRICT a FROM appointments WHERE manage_token_hash=hash AND status='pendiente_pago'
    AND hold_expires_at>now() FOR UPDATE;
  SELECT destino INTO existente FROM checkout_sessions WHERE appointment_id=a.id AND status='creada';
  IF FOUND THEN RETURN existente; END IF;
  PERFORM set_config('app.tenant_id',a.tenant_id::text,true);
  PERFORM register_checkout_session(a.id,preferencia,a.list_price_cents,a.hold_expires_at);
  UPDATE checkout_sessions SET destino=url,intento=referencia,vendedor=guardar_checkout.vendedor
    WHERE appointment_id=a.id AND provider_preference_id=preferencia;
  RETURN url;
END;
$$;

CREATE FUNCTION app.validar_pago(n uuid,cuenta uuid,ref uuid,cita uuid,vendedor text,importe bigint)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
  SELECT s.provider_preference_id FROM checkout_sessions s JOIN payment_accounts p ON p.tenant_id=s.tenant_id
    AND p.id=cuenta AND p.provider_user_id=s.vendedor AND p.status='conectada'
  WHERE s.tenant_id=n AND s.intento=ref AND s.appointment_id=cita AND s.vendedor=$5 AND s.amount_cents=importe
$$;

CREATE FUNCTION app.conciliar() RETURNS TABLE(negocio uuid,cita uuid,vendedor text)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
  WITH lote AS (SELECT s.id FROM checkout_sessions s JOIN payment_accounts p ON p.tenant_id=s.tenant_id
    AND p.provider_user_id=s.vendedor AND p.status='conectada'
    WHERE (s.revisado IS NULL OR s.revisado<now()-interval '5 minutes') AND s.created_at<now()-interval '1 minute'
      AND (s.created_at>now()-interval '48 hours' OR (s.status='aprobada' AND s.created_at>now()-interval '90 days'
        AND s.revisado<now()-interval '1 day'))
    ORDER BY s.revisado NULLS FIRST LIMIT 10 FOR UPDATE OF s SKIP LOCKED)
  UPDATE checkout_sessions s SET revisado=now() FROM lote l WHERE s.id=l.id RETURNING s.tenant_id,s.appointment_id,s.vendedor
$$;

CREATE FUNCTION app.vendedor_reembolso(pago uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,public,pg_temp AS $$
  SELECT s.vendedor FROM payments p JOIN checkout_sessions s ON s.id=p.checkout_session_id WHERE p.id=pago
$$;

CREATE FUNCTION app.avisos_pago()
RETURNS TABLE(id uuid,destinatario citext,plantilla notification_template,cita uuid,datos jsonb)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
  WITH lote AS (
    SELECT e.id,a.id cita,original.recipient_email destino,
      jsonb_build_object('negocio',t.name,'razon',t.legal_name,'rfc',t.rfc,'direccion',t.address_text,
        'mapa',t.map_url,'correo',t.contact_email,'telefono',t.phone,'slug',t.slug,'zona',t.timezone,
        'ventana',t.cancellation_window_hours,'servicio',a.service_name,'profesional',pr.display_name,
        'inicio',a.starts_at,'minutos',a.duration_minutes,'precio',a.list_price_cents,'estado',a.status,
        'referencia',p.provider_payment_id,'devolucion',r.provider_refund_id,'motivo',r.reason) datos
    FROM email_outbox e JOIN appointments a ON a.id=e.appointment_id
    JOIN email_outbox original ON original.idempotency_key='cita:'||a.id||':confirmacion_cita' AND original.status<>'suprimido'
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

-- El vencimiento de un apartado sin pago no es una cancelación de cita confirmada.
DO $$
DECLARE cuerpo text:=pg_get_functiondef('public.expire_payment_holds(integer)'::regprocedure);
BEGIN
  IF position('IF v_email IS NOT NULL THEN' in cuerpo)=0 THEN RAISE EXCEPTION 'Revisar expirador'; END IF;
  EXECUTE overlay(cuerpo placing '' from position('IF v_email IS NOT NULL THEN' in cuerpo)
    for position('v_count := v_count + 1;' in cuerpo)-position('IF v_email IS NOT NULL THEN' in cuerpo));
END;
$$;
RESET ROLE;
CREATE TABLE app.avisos_mp(
  negocio uuid NOT NULL REFERENCES tenants(id), pago text NOT NULL, proximo timestamptz NOT NULL DEFAULT now(),
  intentos integer NOT NULL DEFAULT 0, PRIMARY KEY(negocio,pago)
);
REVOKE ALL ON app.avisos_mp FROM PUBLIC,app_runtime;
GRANT SELECT,UPDATE,DELETE ON app.avisos_mp TO app_worker;
GRANT SELECT,INSERT,UPDATE ON app.avisos_mp TO app_definer;
SET LOCAL ROLE app_definer;
CREATE FUNCTION app.notificar_mp(n uuid,referencia text) RETURNS void LANGUAGE sql SECURITY DEFINER
SET search_path=pg_catalog,public,pg_temp AS $$
  INSERT INTO app.avisos_mp(negocio,pago) SELECT n,referencia WHERE EXISTS(
    SELECT FROM payment_accounts WHERE tenant_id=n AND status='conectada')
  ON CONFLICT(negocio,pago) DO UPDATE SET proximo=now(),intentos=0
$$;
RESET ROLE;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA app FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.notificar_mp(uuid,text) TO app_runtime;
GRANT EXECUTE ON FUNCTION app.documentos_pago(uuid),app.reserva_pagada(text,uuid,text,uuid,uuid,timestamptz,
  text,text,citext,text,text,inet,bigint,integer,integer,text,boolean,integer),app.checkout(text),app.estado_pago(text),
  app.guardar_checkout(text,text,text,uuid,text) TO app_runtime;
GRANT EXECUTE ON FUNCTION app.validar_pago(uuid,uuid,uuid,uuid,text,bigint) TO app_runtime,app_worker;
GRANT EXECUTE ON FUNCTION app.conciliar(),app.vendedor_reembolso(uuid),app.avisos_pago() TO app_worker;
COMMIT;
