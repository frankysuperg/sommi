"""Aplica migraciones pendientes en el PostgreSQL local de Docker Compose."""
import argparse
import hashlib
import re
import subprocess
from pathlib import Path


def main():
    argumentos = argparse.ArgumentParser(description=__doc__)
    argumentos.add_argument("--base", default="sommi", help="Base local de destino")
    base = argumentos.parse_args().base
    directorio = Path(__file__).resolve().parent
    sql = [
        "SELECT pg_advisory_lock(2084519301);",
        "CREATE SCHEMA IF NOT EXISTS migraciones;",
        """CREATE TABLE IF NOT EXISTS migraciones.historial (
          archivo text PRIMARY KEY, huella text NOT NULL, aplicado timestamptz NOT NULL DEFAULT now()
        );""",
    ]
    for archivo in sorted((directorio / "migrations").glob("*.sql")):
        if not re.fullmatch(r"[0-9]{4}_[a-z0-9_]+\.sql", archivo.name):
            raise ValueError(f"Nombre de migración inválido: {archivo.name}")
        texto = archivo.read_text(encoding="utf-8").strip()
        if not texto.endswith("COMMIT;") or not re.search(r"^BEGIN;$", texto, re.M):
            raise ValueError(f"Falta el bloque transaccional en {archivo.name}")
        huella = hashlib.sha256(texto.encode()).hexdigest()
        sql.extend([
            f"""DO $$ BEGIN IF EXISTS (SELECT FROM migraciones.historial
              WHERE archivo = '{archivo.name}' AND huella <> '{huella}') THEN
              RAISE EXCEPTION 'Cambió una migración ya aplicada: {archivo.name}';
            END IF; END; $$;""",
            f"SELECT NOT EXISTS (SELECT FROM migraciones.historial WHERE archivo = '{archivo.name}') AS pendiente \\gset",
            r"\if :pendiente",
            rf"\echo Aplicando {archivo.name}",
            texto.removesuffix("COMMIT;"),
            "RESET ROLE;",
            f"INSERT INTO migraciones.historial(archivo,huella) VALUES ('{archivo.name}','{huella}');",
            "COMMIT;",
            r"\endif",
        ])
    comando = ["docker", "compose", "exec", "-T", "db", "psql", "-Xq",
               "-v", "ON_ERROR_STOP=1", "-U", "app_migrator", "-d", base]
    return subprocess.run(comando, cwd=directorio.parents[1],
                          input=("\n".join(sql) + "\n").encode()).returncode


if __name__ == "__main__":
    raise SystemExit(main())
