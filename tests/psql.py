"""
psql.py - start psql met de connectie uit .env (IMDB_DSN).

Zo hoef je het wachtwoord niet te typen en komt het niet op de opdrachtregel
of in de uitvoer: het wordt alleen als omgevingsvariabele PGPASSWORD aan het
psql-proces zelf meegegeven.

Gebruik:
  python tests/psql.py                                interactief, databank imdb
  python tests/psql.py -f tests/verify_import.sql     een script uitvoeren
  python tests/psql.py --db imdb_test -c "SELECT 1"   andere databank
"""

import os
import subprocess
import sys
from pathlib import Path

from psycopg.conninfo import conninfo_to_dict

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import import_imdb  # noqa: E402

# Sleutel in de connectiestring -> omgevingsvariabele die psql leest.
PG_OMGEVING = {"host": "PGHOST", "port": "PGPORT", "dbname": "PGDATABASE",
               "user": "PGUSER", "password": "PGPASSWORD"}


def main(argv):
    dsn = import_imdb.standaard_dsn()
    if not dsn:
        sys.exit("Geen IMDB_DSN gevonden in .env of de omgeving.")
    instellingen = conninfo_to_dict(dsn)
    if argv[:1] == ["--db"]:
        instellingen["dbname"] = argv[1]
        argv = argv[2:]

    omgeving = dict(os.environ)
    for sleutel, variabele in PG_OMGEVING.items():
        if sleutel in instellingen:
            omgeving[variabele] = str(instellingen[sleutel])
    omgeving["PGCLIENTENCODING"] = "UTF8"

    # -X: geen persoonlijke psqlrc; ON_ERROR_STOP: stoppen bij de eerste fout.
    return subprocess.call(["psql", "-X", "-v", "ON_ERROR_STOP=1", *argv], env=omgeving)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
