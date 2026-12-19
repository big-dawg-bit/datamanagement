"""
ddl_export.py - schrijft de structuur van de databank naar docs/ddl_export.sql.

Start pg_dump --schema-only met de connectie uit .env (IMDB_DSN), op
dezelfde manier als tests/psql.py: het wachtwoord gaat alleen als
omgevingsvariabele PGPASSWORD naar het pg_dump-proces.

--schema-only: alleen de DDL (tabellen, identity-kolommen, indexen, views,
functies, triggers, policies, rechten en beschrijvingen), geen data.

Gebruik (vanuit de projectmap):  python tests/ddl_export.py
"""

import os
import subprocess
import sys
from pathlib import Path

from psycopg.conninfo import conninfo_to_dict

PROJECT_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PROJECT_DIR))
import import_imdb  # noqa: E402

UIT = PROJECT_DIR / "docs" / "ddl_export.sql"

# Sleutel in de connectiestring -> omgevingsvariabele die pg_dump leest.
PG_OMGEVING = {"host": "PGHOST", "port": "PGPORT", "dbname": "PGDATABASE",
               "user": "PGUSER", "password": "PGPASSWORD"}


def main():
    dsn = import_imdb.standaard_dsn()
    if not dsn:
        sys.exit("Geen IMDB_DSN gevonden in .env of de omgeving.")
    omgeving = dict(os.environ)
    for sleutel, variabele in PG_OMGEVING.items():
        waarde = conninfo_to_dict(dsn).get(sleutel)
        if waarde is not None:
            omgeving[variabele] = str(waarde)

    commando = ["pg_dump", "--schema-only", "--encoding=UTF8", f"--file={UIT}"]
    print(" ".join(commando[:3]), "--file=docs/ddl_export.sql")
    code = subprocess.call(commando, env=omgeving)
    if code == 0:
        print(f"Geschreven: {UIT.relative_to(PROJECT_DIR)} ({UIT.stat().st_size:,} bytes)")
    return code


if __name__ == "__main__":
    sys.exit(main())
