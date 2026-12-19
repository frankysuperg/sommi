"""Ejecuta las pruebas SQL en una base local nueva y efímera."""
import subprocess
import sys
from pathlib import Path
from uuid import uuid4


def main():
    directorio = Path(__file__).resolve().parent
    raiz = directorio.parents[1]
    docker = ["docker", "compose", "exec", "-T", "db"]
    base = "sommi_prueba_" + uuid4().hex
    subprocess.run([*docker, "createdb", "-U", "postgres", "-O", "app_migrator", base],
                   cwd=raiz, check=True)
    try:
        subprocess.run([sys.executable, directorio / "migrar.py", "--base", base], check=True)
        for archivo in sorted((directorio / "tests").glob("*.sql")):
            print(f"Probando {archivo.name}", flush=True)
            subprocess.run([*docker, "psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-U", "postgres",
                            "-d", base], cwd=raiz, input=archivo.read_bytes(), check=True)
    finally:
        subprocess.run([*docker, "dropdb", "-U", "postgres", base], cwd=raiz, check=True)


if __name__ == "__main__":
    main()
