BEGIN;
ALTER TABLE tenants ADD COLUMN no_show_minutes smallint NOT NULL DEFAULT 15 CHECK(no_show_minutes BETWEEN 0 AND 240);

CREATE POLICY agenda_propia ON appointments AS RESTRICTIVE TO app_runtime USING (
  EXISTS(SELECT FROM memberships m WHERE m.tenant_id=appointments.tenant_id AND m.user_id=app.current_user_id()
    AND m.is_active AND (m.role<>'profesional' OR m.professional_id=appointments.professional_id)));
CREATE POLICY clientes_de_agenda ON clients AS RESTRICTIVE TO app_runtime USING (
  EXISTS(SELECT FROM memberships m WHERE m.tenant_id=clients.tenant_id AND m.user_id=app.current_user_id()
    AND m.is_active AND m.role<>'profesional') OR EXISTS(SELECT FROM appointments a WHERE a.client_id=clients.id));
CREATE POLICY gastos_privados ON expenses AS RESTRICTIVE TO app_runtime USING (
  app.is_active_owner(tenant_id,app.current_user_id()));
DO $$
DECLARE tabla text;
BEGIN
  FOREACH tabla IN ARRAY ARRAY['transactions','transaction_lines'] LOOP
    EXECUTE format('CREATE POLICY caja ON %I AS RESTRICTIVE TO app_runtime USING (
      EXISTS(SELECT FROM memberships m WHERE m.tenant_id=%I.tenant_id AND m.user_id=app.current_user_id()
        AND m.is_active AND m.role IN (''dueno'',''recepcion'')))',tabla,tabla);
  END LOOP;
END;
$$;

SET LOCAL ROLE app_definer;
-- Ampliar únicamente la rama de transiciones de 0002 sin sustituir las
-- comprobaciones de identidad, consentimientos ni pagos tardíos.
DO $$
DECLARE
  original text:=pg_get_functiondef('app.appointments_transition_guard()'::regprocedure);
  marca text:='ELSIF OLD.status = ''cancelada'' AND NEW.status = ''confirmada''';
  cambio text:=$rama$
    ELSIF OLD.status='completada' AND NEW.status='confirmada'
      AND NEW.completed_at IS NULL AND NEW.starts_at=OLD.starts_at AND NEW.ends_at=OLD.ends_at
      AND app.is_active_owner(OLD.tenant_id,app.current_user_id())
      AND EXISTS(SELECT FROM transactions t WHERE t.appointment_id=OLD.id AND t.status='cancelada'
        AND t.payment_method<>'pago_en_linea' AND t.cancelled_at=now()
        AND t.cancelled_by_user_id=app.current_user_id() AND t.charged_at>=OLD.completed_at)
      AND NOT EXISTS(SELECT FROM transactions t WHERE t.appointment_id=OLD.id AND t.status='activa')
    THEN NULL;
    $rama$;
  avisos text:=pg_get_functiondef('app.reclamar_avisos_cita()'::regprocedure);
BEGIN
  IF position(marca in original)=0 OR position('a.origin=''en_linea'' AND' in avisos)=0 THEN
    RAISE EXCEPTION 'Revisar las funciones de agenda antes de migrar';
  END IF;
  EXECUTE replace(original,marca,cambio||marca);
  EXECUTE replace(avisos,'a.origin=''en_linea'' AND','a.manage_token_hash IS NOT NULL AND');
END;
$$;

-- Las sugerencias y el horario capturado a mano comparten las mismas reglas.
-- No se exige que el negocio esté publicado para operar el mostrador.
CREATE FUNCTION app.turnos_panel(servicio uuid,persona uuid,fecha date,cita uuid,hora time)
RETURNS TABLE(inicio timestamptz,profesional uuid,nombre text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE n tenants%ROWTYPE; a appointments%ROWTYPE; duracion interval;
BEGIN
  SELECT * INTO STRICT n FROM tenants WHERE id=app.current_tenant_id() AND is_active;
  IF NOT app.has_active_role(n.id,app.current_user_id(),ARRAY['dueno','recepcion']::user_role[]) THEN
    RAISE EXCEPTION 'Sin permiso' USING ERRCODE='42501';
  END IF;
  IF cita IS NOT NULL THEN
    SELECT * INTO STRICT a FROM appointments WHERE id=cita AND tenant_id=n.id AND status IN ('pendiente','confirmada');
    servicio:=a.service_id;
    persona:=a.professional_id;
  END IF;
  SELECT make_interval(mins=>coalesce(a.duration_minutes,duration_minutes)) INTO duracion
    FROM services WHERE id=servicio AND tenant_id=n.id AND is_active;
  IF duracion IS NULL OR fecha IS NULL OR EXISTS(SELECT FROM tenant_closures
    WHERE tenant_id=n.id AND fecha BETWEEN start_date AND end_date) THEN RETURN; END IF;
  RETURN QUERY
    SELECT DISTINCT ON (x.ts) x.ts,p.id,p.display_name::text
    FROM professional_schedules h JOIN professionals p ON p.id=h.professional_id AND p.is_active
    JOIN professional_services ps ON ps.professional_id=p.id AND ps.service_id=servicio
    CROSS JOIN LATERAL generate_series(fecha+coalesce(hora,h.start_time),
      coalesce(fecha+hora,fecha+h.end_time-duracion),interval '15 minutes') g(local)
    CROSS JOIN LATERAL (SELECT g.local AT TIME ZONE n.timezone ts) x
    WHERE h.tenant_id=n.id AND h.weekday=extract(isodow FROM fecha) AND (persona IS NULL OR p.id=persona)
      AND g.local>=fecha+h.start_time AND g.local+duracion<=fecha+h.end_time
      AND x.ts BETWEEN now()+make_interval(mins=>n.min_advance_minutes) AND now()+make_interval(days=>n.booking_horizon_days)
      AND (x.ts AT TIME ZONE n.timezone)=g.local AND ((x.ts+duracion) AT TIME ZONE n.timezone)=g.local+duracion
      AND x.ts IS DISTINCT FROM a.starts_at
      AND NOT EXISTS(SELECT FROM professional_blocks b WHERE b.professional_id=p.id AND b.tenant_id=n.id
        AND tstzrange(b.starts_at,b.ends_at,'[)') && tstzrange(x.ts,x.ts+duracion,'[)'))
      AND NOT EXISTS(SELECT FROM appointments c WHERE c.professional_id=p.id AND c.tenant_id=n.id
        AND c.id IS DISTINCT FROM a.id AND c.status IN ('pendiente_pago','pendiente','confirmada')
        AND tstzrange(c.starts_at,c.ends_at,'[)') && tstzrange(x.ts,x.ts+duracion,'[)'))
    ORDER BY x.ts,p.display_name::text,p.id;
END;
$$;
REVOKE EXECUTE ON FUNCTION app.turnos_panel(uuid,uuid,date,uuid,time) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.turnos_panel(uuid,uuid,date,uuid,time) TO app_runtime;
COMMIT;
