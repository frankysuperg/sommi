BEGIN;
-- Antes del login no existe contexto RLS. Solo el servidor verifica Argon2id;
-- para abrir sesión se vuelve a comprobar que la contraseña no haya cambiado.
SET LOCAL ROLE app_definer;
CREATE FUNCTION app.acceso_activo(p_usuario uuid)
RETURNS TABLE(usuario uuid, negocio uuid, nombre text, rol user_role)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  SELECT u.id, t.id, u.full_name, m.role
  FROM users u JOIN memberships m ON m.user_id = u.id JOIN tenants t ON t.id = m.tenant_id
  WHERE u.id = p_usuario AND u.is_active AND m.is_active AND t.is_active
  ORDER BY m.created_at,m.id LIMIT 1;
$$;

CREATE FUNCTION app.credencial(p_correo citext)
RETURNS TABLE(usuario uuid, clave text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  SELECT u.id,u.password_hash FROM users u WHERE u.email = p_correo
    AND EXISTS (SELECT FROM app.acceso_activo(u.id));
$$;

CREATE FUNCTION app.abrir_sesion(p_usuario uuid,p_clave text,p_huella text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  UPDATE users SET last_login_at = now() WHERE id = p_usuario AND password_hash = p_clave
    AND EXISTS (SELECT FROM app.acceso_activo(p_usuario));
  IF NOT FOUND THEN RETURN false; END IF;
  INSERT INTO sessions(user_id,token_hash,expires_at) VALUES(p_usuario,p_huella,now()+interval '7 days');
  RETURN true;
END;
$$;

CREATE FUNCTION app.sesion(p_huella text)
RETURNS TABLE(usuario uuid, negocio uuid, nombre text, rol user_role)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  SELECT a.* FROM sessions s CROSS JOIN LATERAL app.acceso_activo(s.user_id) a
  WHERE s.token_hash = p_huella AND s.revoked_at IS NULL AND s.expires_at > now();
$$;

CREATE FUNCTION app.cerrar_sesion(p_huella text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  UPDATE sessions SET revoked_at = now() WHERE token_hash = p_huella AND revoked_at IS NULL;
$$;

CREATE FUNCTION app.solicitar_recuperacion(p_correo citext,p_id uuid,p_huella text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE cuenta uuid;
BEGIN
  SELECT id INTO cuenta FROM users WHERE email = p_correo AND is_active FOR UPDATE;
  IF NOT FOUND OR NOT EXISTS (SELECT FROM app.acceso_activo(cuenta)) THEN RETURN; END IF;
  INSERT INTO password_reset_tokens(id,user_id,token_hash,expires_at)
    VALUES(p_id,cuenta,p_huella,now()+interval '30 minutes');
  INSERT INTO email_outbox(recipient_email,template,payload,idempotency_key)
    VALUES(p_correo,'recuperacion_contrasena',jsonb_build_object('password_reset_token_id',p_id),'reset:'||p_id);
END;
$$;

CREATE FUNCTION app.restablecer(p_huella text,p_clave text,p_comparacion text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE cuenta uuid;
BEGIN
  SELECT u.id INTO cuenta FROM users u JOIN password_reset_tokens r ON r.user_id = u.id
    WHERE r.token_hash = p_huella AND u.is_active
      AND encode(sha256(convert_to(u.email::text,'UTF8')),'hex') <> p_comparacion
    FOR UPDATE OF u;
  IF NOT FOUND OR NOT EXISTS (SELECT FROM app.acceso_activo(cuenta)) THEN RETURN false; END IF;
  UPDATE password_reset_tokens SET used_at = now() WHERE token_hash = p_huella
    AND used_at IS NULL AND expires_at > clock_timestamp();
  IF NOT FOUND THEN RETURN false; END IF;
  UPDATE password_reset_tokens SET used_at = now() WHERE user_id = cuenta AND used_at IS NULL;
  UPDATE users SET password_hash = p_clave WHERE id = cuenta;
  UPDATE sessions SET revoked_at = now() WHERE user_id = cuenta AND revoked_at IS NULL;
  RETURN true;
END;
$$;

-- Reclamar exclusivamente plantillas que ya sabe enviar este worker.
CREATE FUNCTION app.reclamar_recuperaciones()
RETURNS TABLE(id uuid, destinatario citext, solicitud uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  WITH lote AS (
    SELECT e.id,r.id AS solicitud FROM email_outbox e JOIN password_reset_tokens r
      ON e.idempotency_key = 'reset:'||r.id JOIN users u ON u.id = r.user_id
    WHERE e.template = 'recuperacion_contrasena' AND e.recipient_email = u.email AND u.is_active
      AND r.used_at IS NULL AND r.expires_at > now() AND e.attempts < 5
      AND e.status IN ('pendiente','fallido','enviando') AND e.next_attempt_at <= now()
    ORDER BY e.created_at LIMIT 20 FOR UPDATE OF e SKIP LOCKED
  )
  UPDATE email_outbox e SET status = 'enviando', attempts = attempts+1,
    next_attempt_at = now()+interval '2 minutes' FROM lote WHERE e.id = lote.id
  RETURNING e.id,e.recipient_email,lote.solicitud;
$$;
RESET ROLE;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA app FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.credencial(citext),app.abrir_sesion(uuid,text,text),app.sesion(text),
  app.cerrar_sesion(text),app.solicitar_recuperacion(citext,uuid,text),app.restablecer(text,text,text) TO app_runtime;
GRANT EXECUTE ON FUNCTION app.reclamar_recuperaciones() TO app_worker;
REVOKE ALL ON sessions,password_reset_tokens FROM app_runtime;
REVOKE UPDATE(password_hash) ON users FROM app_runtime;
REVOKE SELECT ON users FROM app_runtime;
GRANT SELECT(id,email,full_name,is_active,is_platform_operator,email_verified_at,last_login_at,
  platform_privacy_notice_version,platform_privacy_consent_at,platform_terms_version,
  platform_terms_accepted_at,created_at,updated_at) ON users TO app_runtime;
COMMIT;
