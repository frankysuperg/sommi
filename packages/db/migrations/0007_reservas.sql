BEGIN;
ALTER TABLE tenants ADD COLUMN complaint_response_days smallint NOT NULL DEFAULT 5
  CHECK (complaint_response_days BETWEEN 1 AND 90);
ALTER TABLE tenants ADD COLUMN city text;
SET LOCAL ROLE app_definer;

CREATE FUNCTION app.sitio(p_slug text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog, public, pg_temp AS $$
  SELECT get_storefront(p_slug) || jsonb_build_object('city',city,'complaint_response_days',complaint_response_days,
    'hoy',(now() AT TIME ZONE timezone)::date,'limite',(now() AT TIME ZONE timezone)::date + booking_horizon_days)
  FROM tenants WHERE slug=p_slug::citext AND app.tenant_is_public(id);
$$;

-- La misma rejilla alimenta la consulta, la confirmación y los cambios por enlace.
CREATE FUNCTION app.horarios(p_slug text,p_servicio uuid,p_profesional uuid,p_fecha date,p_hash text DEFAULT NULL)
RETURNS TABLE(inicio timestamptz,profesional uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog, public, pg_temp AS $$
DECLARE
  local tenants%ROWTYPE;
  cita appointments%ROWTYPE;
  duracion interval;
BEGIN
  IF p_hash IS NOT NULL THEN
    SELECT * INTO cita FROM appointments WHERE manage_token_hash=p_hash AND manage_token_expires_at>now()
      AND status IN ('pendiente','confirmada');
    IF NOT FOUND THEN RAISE EXCEPTION 'Enlace no vigente' USING ERRCODE='P0002'; END IF;
    SELECT * INTO local FROM tenants WHERE id=cita.tenant_id AND is_active;
    p_servicio := cita.service_id;
    p_profesional := cita.professional_id;
  ELSE
    SELECT * INTO local FROM tenants WHERE slug=p_slug::citext AND app.tenant_is_public(id);
  END IF;
  IF local.id IS NULL THEN RAISE EXCEPTION 'Negocio no disponible' USING ERRCODE='P0002'; END IF;
  SELECT make_interval(mins=>coalesce(cita.duration_minutes,s.duration_minutes)) INTO duracion
    FROM services s WHERE s.id=p_servicio AND s.tenant_id=local.id AND s.is_active;
  IF duracion IS NULL OR (p_profesional IS NOT NULL AND NOT EXISTS (
    SELECT FROM professionals p JOIN professional_services ps ON ps.professional_id=p.id
    WHERE p.id=p_profesional AND p.tenant_id=local.id AND p.is_active AND ps.service_id=p_servicio
  )) THEN RAISE EXCEPTION 'Selección no disponible' USING ERRCODE='P0005'; END IF;
  IF p_fecha IS NULL OR p_fecha NOT BETWEEN (now() AT TIME ZONE local.timezone)::date AND
      (now() AT TIME ZONE local.timezone)::date + local.booking_horizon_days
    OR EXISTS (SELECT FROM tenant_closures WHERE tenant_id=local.id AND p_fecha BETWEEN start_date AND end_date)
    THEN RETURN; END IF;
  RETURN QUERY
    SELECT DISTINCT ON (h.inicio) h.inicio,p.id
    FROM professional_schedules s
    JOIN professionals p ON p.id=s.professional_id AND p.is_active
    JOIN professional_services ps ON ps.professional_id=p.id AND ps.service_id=p_servicio
    CROSS JOIN LATERAL generate_series(p_fecha+s.start_time,p_fecha+s.end_time-duracion,interval '15 minutes') g(hora)
    CROSS JOIN LATERAL (SELECT g.hora AT TIME ZONE local.timezone AS inicio) h
    WHERE s.tenant_id=local.id AND s.weekday=extract(isodow FROM p_fecha)
      AND (p_profesional IS NULL OR p.id=p_profesional)
      AND h.inicio BETWEEN now()+make_interval(mins=>local.min_advance_minutes)
                        AND now()+make_interval(days=>local.booking_horizon_days)
      AND (h.inicio AT TIME ZONE local.timezone)=g.hora
      AND ((h.inicio+duracion) AT TIME ZONE local.timezone)=g.hora+duracion
      AND h.inicio IS DISTINCT FROM cita.starts_at
      AND NOT EXISTS (SELECT FROM professional_blocks b WHERE b.tenant_id=local.id AND b.professional_id=p.id
        AND tstzrange(b.starts_at,b.ends_at,'[)') && tstzrange(h.inicio,h.inicio+duracion,'[)'))
      AND NOT EXISTS (SELECT FROM appointments a WHERE a.tenant_id=local.id AND a.professional_id=p.id
        AND a.id IS DISTINCT FROM cita.id AND a.status IN ('pendiente_pago','pendiente','confirmada')
        AND tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(h.inicio,h.inicio+duracion,'[)'))
    ORDER BY h.inicio,p.display_name,p.id;
END;
$$;

-- El alta pública no sustituye la identidad del cliente ya registrado.
CREATE FUNCTION app.conservar_contacto() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog, public, pg_temp AS $$
BEGIN
  IF current_setting('app.reserva_publica',true)='on' THEN
    NEW.name:=OLD.name;
    NEW.phone_raw:=OLD.phone_raw;
    NEW.email:=coalesce(OLD.email,NEW.email);
  END IF;
  RETURN NEW;
END;
$$;
CREATE FUNCTION app.reservar(p_slug text,p_id uuid,p_hash text,p_servicio uuid,p_profesional uuid,
  p_inicio timestamptz,p_nombre text,p_telefono text,p_correo citext,p_aviso text,p_terminos text,
  p_ip inet,p_precio bigint,p_minutos integer,p_maximo integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog, public, pg_temp AS $$
DECLARE local tenants%ROWTYPE; telefono char(10); resultado jsonb;
BEGIN
  SELECT * INTO STRICT local FROM tenants WHERE slug=p_slug::citext;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended(local.id::text,0));
  telefono:=app.normalize_phone(p_telefono);
  PERFORM pg_advisory_xact_lock(hashtextextended(local.id::text||telefono,1));
  IF (SELECT count(*) FROM appointments a JOIN clients c ON c.id=a.client_id
    WHERE a.tenant_id=local.id AND c.phone_normalized=telefono AND a.ends_at>now()
      AND a.status IN ('pendiente_pago','pendiente','confirmada'))>=p_maximo THEN
    RAISE EXCEPTION 'Demasiadas reservas' USING ERRCODE='P0429';
  END IF;
  IF local.online_payment_enabled OR NOT EXISTS (SELECT FROM services WHERE id=p_servicio
    AND tenant_id=local.id AND price_cents=p_precio AND duration_minutes=p_minutos)
    THEN RAISE EXCEPTION 'Cambió el servicio' USING ERRCODE='P0005'; END IF;
  IF p_profesional IS NULL OR NOT EXISTS (SELECT FROM app.horarios(p_slug,p_servicio,p_profesional,
      (p_inicio AT TIME ZONE local.timezone)::date) WHERE inicio=p_inicio)
    THEN RAISE EXCEPTION 'Horario no disponible' USING ERRCODE='P0003'; END IF;
  PERFORM set_config('app.reserva_publica','on',true);
  resultado:=create_public_booking(p_slug,p_id,p_hash,p_servicio,p_profesional,p_inicio,p_nombre,
    p_telefono,p_correo,p_aviso,p_terminos,true,true,p_ip);
  PERFORM set_config('app.reserva_publica','off',true);
  RETURN resultado->'status';
END;
$$;

CREATE FUNCTION app.gestion(p_hash text,p_accion text,p_inicio timestamptz,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog, public, pg_temp AS $$
DECLARE local tenants%ROWTYPE; resultado jsonb; datos jsonb;
BEGIN
  SELECT t.* INTO STRICT local FROM tenants t JOIN appointments a ON a.tenant_id=t.id
    WHERE a.manage_token_hash=p_hash AND t.is_active;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended(local.id::text,0));
  datos:=get_appointment_by_token(p_hash);
  IF datos IS NULL THEN RAISE EXCEPTION 'Enlace no vigente' USING ERRCODE='P0002'; END IF;
  IF p_accion='ver' THEN
    RETURN datos || jsonb_build_object('hoy',(now() AT TIME ZONE local.timezone)::date,
      'limite',(now() AT TIME ZONE local.timezone)::date + local.booking_horizon_days);
  END IF;
  IF NOT (datos->>'can_cancel')::boolean THEN RAISE EXCEPTION 'Fuera de plazo' USING ERRCODE='P0004'; END IF;
  IF p_accion='reprogramar' AND NOT EXISTS(SELECT FROM app.horarios(NULL,NULL,NULL,
    (p_inicio AT TIME ZONE local.timezone)::date,p_hash) WHERE inicio=p_inicio)
    THEN RAISE EXCEPTION 'Horario no disponible' USING ERRCODE='P0003'; END IF;
  IF p_accion='cancelar' AND nullif(btrim(p_motivo),'') IS NULL THEN
    RAISE EXCEPTION 'Falta el motivo' USING ERRCODE='23514';
  END IF;
  resultado:=cancel_or_reschedule_by_token(p_hash,p_accion,p_inicio,p_motivo);
  RETURN resultado->'resultado';
END;
$$;

CREATE FUNCTION app.reclamar_avisos_cita()
RETURNS TABLE(id uuid,destinatario citext,plantilla notification_template,cita uuid,datos jsonb)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog, public, pg_temp AS $$
  WITH lote AS (
    SELECT e.id,a.id AS cita,coalesce(
      (SELECT x.recipient_email FROM email_outbox x WHERE x.appointment_id=a.id
        AND x.template='confirmacion_cita' AND x.status<>'suprimido' ORDER BY x.created_at LIMIT 1),
      e.recipient_email) AS destinatario,
      jsonb_build_object('negocio',t.name,'razon',t.legal_name,'rfc',t.rfc,'direccion',t.address_text,
        'mapa',t.map_url,'correo',t.contact_email,'telefono',t.phone,'slug',t.slug,'zona',t.timezone,
        'ventana',t.cancellation_window_hours,'servicio',a.service_name,'profesional',p.display_name,
        'inicio',a.starts_at,'minutos',a.duration_minutes,'precio',a.list_price_cents) AS datos
    FROM email_outbox e JOIN appointments a ON a.id=e.appointment_id AND a.tenant_id=e.tenant_id
    JOIN tenants t ON t.id=a.tenant_id JOIN professionals p ON p.id=a.professional_id
    JOIN clients c ON c.id=a.client_id AND NOT c.is_anonymized
    WHERE e.template IN ('confirmacion_cita','reprogramacion_cita','cancelacion_cita')
      AND a.origin='en_linea' AND a.payment_policy_version IS NULL
      AND e.status IN ('pendiente','fallido','enviando') AND e.next_attempt_at<=now() AND e.attempts<5
      AND ((e.template='cancelacion_cita' AND a.status='cancelada') OR
        (e.template<>'cancelacion_cita' AND a.status IN ('confirmada','pendiente')
          AND (e.payload->>'starts_at')::timestamptz=a.starts_at))
    ORDER BY e.created_at LIMIT 20 FOR UPDATE OF e SKIP LOCKED
  )
  UPDATE email_outbox e SET status='enviando',attempts=attempts+1,next_attempt_at=now()+interval '2 minutes'
    FROM lote l WHERE e.id=l.id RETURNING e.id,l.destinatario,e.template,l.cita,l.datos;
$$;
RESET ROLE;
CREATE TRIGGER trg_conservar_contacto BEFORE UPDATE ON clients FOR EACH ROW EXECUTE FUNCTION app.conservar_contacto();
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA app FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.sitio(text),app.horarios(text,uuid,uuid,date,text),
  app.reservar(text,uuid,text,uuid,uuid,timestamptz,text,text,citext,text,text,inet,bigint,integer,integer),
  app.gestion(text,text,timestamptz,text) TO app_runtime;
GRANT EXECUTE ON FUNCTION app.reclamar_avisos_cita() TO app_worker;
COMMIT;
