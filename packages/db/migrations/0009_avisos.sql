BEGIN;
SET LOCAL ROLE app_definer;
-- Una solicitud pendiente también necesita su propio destinatario: el teléfono
-- puede coincidir con un cliente cuyo correo registrado sea distinto.
ALTER FUNCTION app.reservar(text,uuid,text,uuid,uuid,timestamptz,text,text,citext,text,text,inet,bigint,integer,integer)
  RENAME TO crear_reserva;
REVOKE EXECUTE ON FUNCTION app.crear_reserva(text,uuid,text,uuid,uuid,timestamptz,text,text,citext,text,text,inet,bigint,integer,integer)
  FROM app_runtime,PUBLIC;
CREATE FUNCTION app.reservar(p_slug text,p_id uuid,p_hash text,p_servicio uuid,p_profesional uuid,
  p_inicio timestamptz,p_nombre text,p_telefono text,p_correo citext,p_aviso text,p_terminos text,
  p_ip inet,p_precio bigint,p_minutos integer,p_maximo integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog, public, pg_temp AS $$
DECLARE estado jsonb;
BEGIN
  estado:=app.crear_reserva(p_slug,p_id,p_hash,p_servicio,p_profesional,p_inicio,p_nombre,p_telefono,
    p_correo,p_aviso,p_terminos,p_ip,p_precio,p_minutos,p_maximo);
  IF estado='"pendiente"'::jsonb THEN
    PERFORM app.enqueue_email_internal(a.tenant_id,a.id,p_correo,'solicitud_cita',
      jsonb_build_object('starts_at',a.starts_at),'cita:'||a.id||':solicitud')
      FROM appointments a WHERE a.id=p_id;
  END IF;
  RETURN estado;
END;
$$;
REVOKE EXECUTE ON FUNCTION app.reservar(text,uuid,text,uuid,uuid,timestamptz,text,text,citext,text,text,inet,bigint,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.reservar(text,uuid,text,uuid,uuid,timestamptz,text,text,citext,text,text,inet,bigint,integer,integer) TO app_runtime;

-- El destinatario es inmutable desde que se pone el mensaje en cola.
CREATE FUNCTION app.destino_cita() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog, public, pg_temp AS $$
DECLARE destino citext;
BEGIN
  SELECT recipient_email INTO destino FROM email_outbox
    WHERE appointment_id=NEW.appointment_id AND tenant_id=NEW.tenant_id
      AND template IN ('solicitud_cita','confirmacion_cita') AND status<>'suprimido'
    ORDER BY created_at LIMIT 1;
  IF FOUND THEN NEW.recipient_email:=destino; END IF;
  RETURN NEW;
END;
$$;
REVOKE EXECUTE ON FUNCTION app.destino_cita() FROM PUBLIC;
CREATE OR REPLACE FUNCTION app.reclamar_avisos_cita()
RETURNS TABLE(id uuid,destinatario citext,plantilla notification_template,cita uuid,datos jsonb)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog, public, pg_temp AS $$
  WITH lote AS (
    SELECT e.id,a.id AS cita,original.recipient_email AS destinatario,
      jsonb_build_object('negocio',t.name,'razon',t.legal_name,'rfc',t.rfc,'direccion',t.address_text,
        'mapa',t.map_url,'correo',t.contact_email,'telefono',t.phone,'slug',t.slug,'zona',t.timezone,
        'ventana',t.cancellation_window_hours,'servicio',a.service_name,'profesional',p.display_name,
        'inicio',a.starts_at,'minutos',a.duration_minutes,'precio',a.list_price_cents,'estado',a.status) AS datos
    FROM email_outbox e JOIN appointments a ON a.id=e.appointment_id AND a.tenant_id=e.tenant_id
    JOIN tenants t ON t.id=a.tenant_id JOIN professionals p ON p.id=a.professional_id
    JOIN clients c ON c.id=a.client_id AND NOT c.is_anonymized
    CROSS JOIN LATERAL (
      SELECT x.recipient_email FROM email_outbox x WHERE x.appointment_id=a.id
        AND x.template IN ('solicitud_cita','confirmacion_cita') AND x.status<>'suprimido'
        ORDER BY x.created_at LIMIT 1
    ) original
    WHERE e.template IN ('solicitud_cita','confirmacion_cita','reprogramacion_cita','cancelacion_cita')
      AND a.origin='en_linea' AND a.payment_policy_version IS NULL
      AND e.status IN ('pendiente','fallido','enviando') AND e.next_attempt_at<=now() AND e.attempts<5
      AND ((e.template='cancelacion_cita' AND a.status='cancelada') OR
        ((e.payload->>'starts_at')::timestamptz=a.starts_at AND
          ((e.template='solicitud_cita' AND a.status='pendiente') OR
           (e.template='confirmacion_cita' AND a.status='confirmada') OR
           (e.template='reprogramacion_cita' AND a.status IN ('confirmada','pendiente')))))
    ORDER BY e.created_at LIMIT 20 FOR UPDATE OF e SKIP LOCKED
  )
  UPDATE email_outbox e SET status='enviando',attempts=attempts+1,next_attempt_at=now()+interval '2 minutes'
    FROM lote l WHERE e.id=l.id RETURNING e.id,l.destinatario,e.template,l.cita,l.datos;
$$;
RESET ROLE;
CREATE TRIGGER trg_destino_cita BEFORE INSERT ON email_outbox FOR EACH ROW
  WHEN (NEW.template IN ('confirmacion_cita','reprogramacion_cita','cancelacion_cita'))
  EXECUTE FUNCTION app.destino_cita();
COMMIT;
