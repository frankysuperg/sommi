-- Bootstrap de desarrollo (se ejecuta como superusuario dentro del contenedor).
-- En producción/Neon estos roles y la base se aprovisionan una sola vez con un
-- administrador; las migraciones se aplican después como app_migrator.

CREATE ROLE app_migrator LOGIN PASSWORD 'app_migrator_dev'
  NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;

CREATE ROLE app_definer NOLOGIN
  NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION BYPASSRLS;

CREATE ROLE app_runtime LOGIN PASSWORD 'app_runtime_dev'
  NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;

CREATE ROLE app_worker LOGIN PASSWORD 'app_worker_dev'
  NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;

CREATE ROLE vault_reader LOGIN PASSWORD 'vault_reader_dev'
  NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
-- Registra las consultas de las conexiones de lectura de la bóveda.
ALTER ROLE vault_reader SET log_statement = 'all';

-- app_migrator puede apropiarse de las funciones de app_definer.
GRANT app_definer TO app_migrator;

CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE EXTENSION IF NOT EXISTS citext;

ALTER DATABASE sommi OWNER TO app_migrator;
ALTER SCHEMA public OWNER TO app_migrator;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO app_runtime, app_worker, app_definer, vault_reader;
