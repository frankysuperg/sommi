BEGIN;
ALTER TABLE users ADD COLUMN platform_privacy_ip inet, ADD COLUMN platform_terms_ip inet;

-- La configuración del catálogo no se delega a recepción ni a los profesionales.
DO $$
DECLARE tabla text;
BEGIN
  FOREACH tabla IN ARRAY ARRAY['services','professionals','professional_services','professional_schedules',
                               'professional_blocks','tenant_closures'] LOOP
    EXECUTE format('DROP POLICY %I ON %I',tabla || '_negocio_activo',tabla);
    EXECUTE format('CREATE POLICY gestionar ON %I FOR ALL USING (
      tenant_id = app.current_tenant_id() AND EXISTS (SELECT FROM tenants WHERE id=tenant_id AND is_active)
      AND EXISTS (SELECT FROM memberships m WHERE m.user_id=app.current_user_id() AND m.tenant_id=%I.tenant_id
        AND m.is_active AND (m.role=''dueno'' OR (%L AND m.role=''recepcion''))))',
      tabla,tabla,tabla IN ('professional_blocks','tenant_closures'));
  END LOOP;
END;
$$;
CREATE POLICY solo_bloqueos_propios ON professional_blocks AS RESTRICTIVE FOR SELECT USING (
  EXISTS (SELECT FROM memberships m WHERE m.tenant_id=professional_blocks.tenant_id
    AND m.user_id=app.current_user_id() AND m.is_active
    AND (m.role <> 'profesional' OR m.professional_id=professional_blocks.professional_id)));

SET LOCAL ROLE app_definer;
CREATE FUNCTION app.crear_invitacion(p_negocio uuid,p_id uuid,p_hash text,p_correo citext,
  p_rol user_role,p_profesional uuid,p_usuario uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  PERFORM 1 FROM tenants WHERE id=p_negocio AND is_active FOR UPDATE;
  IF NOT FOUND OR NOT coalesce(p_correo::text ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$',false)
    THEN RAISE EXCEPTION 'Negocio o correo inválido' USING ERRCODE='23514'; END IF;
  IF EXISTS (SELECT FROM users WHERE email=p_correo) THEN
    RAISE EXCEPTION 'La cuenta ya existe' USING ERRCODE='23505';
  END IF;
  IF p_profesional IS NOT NULL AND NOT EXISTS (SELECT FROM professionals p WHERE p.id=p_profesional
    AND p.tenant_id=p_negocio AND p.is_active AND NOT EXISTS (
      SELECT FROM memberships m WHERE m.professional_id=p.id AND m.is_active)) THEN
    RAISE EXCEPTION 'Profesional no disponible' USING ERRCODE='23514';
  END IF;
  UPDATE invitations SET revoked_at=now() WHERE tenant_id=p_negocio AND email=p_correo
    AND accepted_at IS NULL AND revoked_at IS NULL;
  INSERT INTO invitations(id,tenant_id,email,role,professional_id,token_hash,expires_at,invited_by_user_id)
    VALUES(p_id,p_negocio,p_correo,p_rol,p_profesional,p_hash,now()+interval '72 hours',p_usuario);
  PERFORM app.enqueue_email_internal(p_negocio,NULL,p_correo,'invitacion_usuario',
    jsonb_build_object('invitation_id',p_id),'invitation:'||p_id);
END;
$$;

CREATE FUNCTION app.invitar(p_id uuid,p_hash text,p_correo citext,p_rol user_role,p_profesional uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  PERFORM app.assert_owner_session(app.current_tenant_id(),app.current_user_id());
  PERFORM app.crear_invitacion(app.current_tenant_id(),p_id,p_hash,p_correo,p_rol,p_profesional,app.current_user_id());
END;
$$;

CREATE FUNCTION app.aceptar_invitacion(p_hash text,p_nombre text,p_clave text,p_comparacion text,
  p_aviso text,p_terminos text,p_ip inet)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE invitacion invitations%ROWTYPE; usuario uuid;
BEGIN
  SELECT i.* INTO invitacion FROM invitations i JOIN tenants t ON t.id=i.tenant_id
    WHERE i.token_hash=p_hash AND i.accepted_at IS NULL AND i.revoked_at IS NULL
      AND i.expires_at>clock_timestamp() AND t.is_active FOR UPDATE OF i;
  IF NOT FOUND OR p_ip IS NULL OR encode(sha256(convert_to(invitacion.email::text,'UTF8')),'hex')=p_comparacion
     OR NOT EXISTS (SELECT FROM platform_documents WHERE doc_type='aviso_privacidad' AND is_current AND version=p_aviso)
     OR NOT EXISTS (SELECT FROM platform_documents WHERE doc_type='terminos_plataforma' AND is_current AND version=p_terminos)
     OR (invitacion.professional_id IS NOT NULL AND NOT EXISTS (SELECT FROM professionals
       WHERE id=invitacion.professional_id AND is_active)) THEN RETURN false; END IF;
  INSERT INTO users(email,full_name,password_hash,email_verified_at,platform_privacy_notice_version,
    platform_privacy_consent_at,platform_privacy_ip,platform_terms_version,platform_terms_accepted_at,platform_terms_ip)
    VALUES(invitacion.email,p_nombre,p_clave,now(),p_aviso,now(),p_ip,p_terminos,now(),p_ip) RETURNING id INTO usuario;
  INSERT INTO memberships(tenant_id,user_id,role,professional_id)
    VALUES(invitacion.tenant_id,usuario,invitacion.role,invitacion.professional_id);
  UPDATE invitations SET accepted_at=now() WHERE id=invitacion.id;
  PERFORM app.write_audit_log(invitacion.tenant_id,'usuario',usuario,'invitacion.aceptada','invitation',invitacion.id);
  RETURN true;
EXCEPTION WHEN unique_violation THEN RETURN false;
END;
$$;

CREATE FUNCTION app.reclamar_invitaciones()
RETURNS TABLE(id uuid,destinatario citext,solicitud uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  WITH lote AS (
    SELECT e.id,i.id AS solicitud FROM email_outbox e JOIN invitations i
      ON e.idempotency_key='invitation:'||i.id AND i.tenant_id=e.tenant_id
    WHERE e.template='invitacion_usuario' AND e.recipient_email=i.email AND i.accepted_at IS NULL
      AND i.revoked_at IS NULL AND i.expires_at>now() AND e.attempts<5
      AND e.status IN ('pendiente','fallido','enviando') AND e.next_attempt_at<=now()
    ORDER BY e.created_at LIMIT 20 FOR UPDATE OF e SKIP LOCKED
  )
  UPDATE email_outbox e SET status='enviando',attempts=attempts+1,next_attempt_at=now()+interval '2 minutes'
    FROM lote WHERE e.id=lote.id RETURNING e.id,e.recipient_email,lote.solicitud;
$$;
RESET ROLE;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA app FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.invitar(uuid,text,citext,user_role,uuid),
  app.aceptar_invitacion(text,text,text,text,text,text,inet) TO app_runtime;
GRANT EXECUTE ON FUNCTION app.reclamar_invitaciones() TO app_worker;
REVOKE INSERT,DELETE ON invitations FROM app_runtime;
REVOKE UPDATE ON invitations FROM app_runtime;
GRANT UPDATE(revoked_at) ON invitations TO app_runtime;
COMMIT;
