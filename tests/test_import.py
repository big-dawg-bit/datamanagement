"""
test_import.py - test import_imdb.py op de mini-dataset in tests/fixtures/.

Draait altijd tegen de aparte databank imdb_test (nooit tegen imdb): de
connectiestring is IMDB_DSN uit .env, met dbname vervangen door imdb_test.

Wat de mini-dataset bevat (min-year 2000):
  - tt0000002 staat twee keer in title.basics (dubbele sleutel)
  - tt0000005 heeft startYear '20x5' en nm0000002 birthYear '19x0' (kapot jaar)
  - tt0000003 is te oud, tt0000004 is geen film
  - nm0000004 speelt in geen enkele film; nm0000005 alleen in een te oude film
  - nm9999999 staat in title.principals maar niet in name.basics
  - (tt0000002, ordering 1) staat twee keer in title.principals
  - nm0000003 staat twee keer in tt0000001 (andere ordering)
  - runtime 'abc' en 0, rating 'x', genres \\N
  - backslashes in de data: 'Film Drie \\ Deel 1', '1\\2 Orkest', ["\\"De Baas\\""]

Testrondes:
  1. --init op lege staging: tellingen en details controleren
  2. opnieuw zonder --init: exact hetzelfde resultaat (herhaalbaar)
  3. --skip-staging: exact hetzelfde resultaat
  4. een rating van 11.0 in staging: stap 'rating' moet falen, teruggedraaid
     worden en de naam van de constraint in import.log zetten
  5. foute rij weg, --skip-staging: weer exact hetzelfde resultaat

Gebruik: python tests/test_import.py
"""

import gzip
import shutil
import sys
import tempfile
from pathlib import Path

import psycopg
from psycopg.conninfo import conninfo_to_dict, make_conninfo

PROJECT_DIR = Path(__file__).resolve().parent.parent
FIXTURES = Path(__file__).resolve().parent / "fixtures"
sys.path.insert(0, str(PROJECT_DIR))

import import_imdb  # noqa: E402

MIN_YEAR = "2000"

VERWACHTE_AANTALLEN = {
    "title": 4,              # tt1, tt2, tt6, tt7
    "rating": 2,             # tt1, tt2 (tt3 te oud, tt6 kapot, tt7 geen)
    "rating_audit": 0,
    "genre": 4,              # Action, Comedy, Drama, Horror
    "title_genre": 4,
    "person": 4,             # nm1, nm2, nm3, nm6
    "profession": 6,         # actor, actress, composer, director, producer, writer
    "person_profession": 6,
    "role_category": 5,      # actor, actress, composer, director, writer
    "title_principal": 9,    # 10 in de subset, nm9999999 valt weg
}

fouten = []


def controleer(omschrijving, gekregen, verwacht):
    ok = gekregen == verwacht
    print(f"  {'OK  ' if ok else 'FOUT'} {omschrijving}: {gekregen!r}"
          + ("" if ok else f" (verwacht {verwacht!r})"))
    if not ok:
        fouten.append(omschrijving)


def waarde(conn, sql, params=None):
    rij = conn.execute(sql, params).fetchone()
    return None if rij is None else (rij[0] if len(rij) == 1 else tuple(rij))


def momentopname(conn):
    """Aantal rijen + md5 van de volledige inhoud van elke doeltabel."""
    resultaat = {}
    for tabel in import_imdb.TARGET_TABLES:
        resultaat[tabel] = waarde(conn, f"""
            SELECT count(*), md5(coalesce(string_agg(t::text, E'\\n' ORDER BY t::text), ''))
            FROM {tabel} t""")
    return resultaat


def importeer(*extra):
    return import_imdb.main(["--min-year", MIN_YEAR, "--dsn", TEST_DSN, *extra])


def test_dsn():
    basis = import_imdb.standaard_dsn()
    if not basis:
        sys.exit("Geen IMDB_DSN gevonden in .env of de omgeving.")
    dsn = make_conninfo(basis, dbname="imdb_test")
    if conninfo_to_dict(dsn).get("dbname") != "imdb_test":
        sys.exit("Veiligheidscontrole: de test mag alleen tegen imdb_test draaien.")
    return dsn


TEST_DSN = test_dsn()


def main():
    with tempfile.TemporaryDirectory() as tmp:
        # De importer verwacht .tsv.gz zoals IMDb ze aanlevert: inpakken.
        for tsv in FIXTURES.glob("*.tsv"):
            with open(tsv, "rb") as bron, gzip.open(Path(tmp) / (tsv.name + ".gz"), "wb") as doel:
                shutil.copyfileobj(bron, doel)

        print("\n== Ronde 1: --init ==")
        controleer("exitcode", importeer("--init", "--data-dir", tmp), 0)
        with psycopg.connect(TEST_DSN) as conn:
            for tabel, aantal in VERWACHTE_AANTALLEN.items():
                controleer(f"aantal {tabel}", waarde(conn, f"SELECT count(*) FROM {tabel}"), aantal)

            controleer("title_id's in volgorde van tconst",
                       waarde(conn, "SELECT string_agg(imdb_tconst || '=' || title_id, ' ' ORDER BY title_id) FROM title"),
                       "tt0000001=1 tt0000002=2 tt0000006=3 tt0000007=4")
            controleer("dubbele tconst: een rij gekozen",
                       waarde(conn, "SELECT primary_title FROM title WHERE imdb_tconst = 'tt0000002'"),
                       "Film Twee")
            controleer("te oud / geen film / kapot jaar niet geladen",
                       waarde(conn, "SELECT count(*) FROM title WHERE imdb_tconst IN ('tt0000003','tt0000004','tt0000005')"),
                       0)
            controleer("runtime 'abc' en 0 worden NULL, 120 blijft",
                       waarde(conn, """SELECT string_agg(imdb_tconst || '=' || coalesce(runtime_minutes::text, 'NULL'), ' '
                                       ORDER BY imdb_tconst) FROM title"""),
                       "tt0000001=120 tt0000002=95 tt0000006=NULL tt0000007=NULL")
            controleer("is_adult", waarde(conn, "SELECT is_adult FROM title WHERE imdb_tconst = 'tt0000007'"), True)
            controleer("backslash in titel ongewijzigd",
                       waarde(conn, "SELECT primary_title FROM title WHERE imdb_tconst = 'tt0000006'"),
                       r"Film Drie \ Deel 1")
            controleer("film zonder genres heeft geen title_genre",
                       waarde(conn, """SELECT count(*) FROM title_genre tg JOIN title t USING (title_id)
                                       WHERE t.imdb_tconst = 'tt0000006'"""),
                       0)
            controleer("kapot geboortejaar wordt NULL",
                       waarde(conn, "SELECT birth_year FROM person WHERE imdb_nconst = 'nm0000002'"),
                       None)
            controleer("persoon zonder film / met alleen een te oude film niet geladen",
                       waarde(conn, "SELECT count(*) FROM person WHERE imdb_nconst IN ('nm0000004','nm0000005')"),
                       0)
            controleer("backslash in naam ongewijzigd",
                       waarde(conn, "SELECT primary_name FROM person WHERE imdb_nconst = 'nm0000006'"),
                       r"1\2 Orkest")
            controleer("backslash en aanhalingstekens in characters ongewijzigd",
                       waarde(conn, """SELECT tp.characters FROM title_principal tp JOIN title t USING (title_id)
                                       WHERE t.imdb_tconst = 'tt0000006'"""),
                       r'["\"De Baas\""]')
            controleer("zelfde persoon twee keer in een film",
                       waarde(conn, """SELECT count(*) FROM title_principal tp
                                       JOIN title t USING (title_id) JOIN person p USING (person_id)
                                       WHERE t.imdb_tconst = 'tt0000001' AND p.imdb_nconst = 'nm0000003'"""),
                       2)
            eerste = momentopname(conn)

        print("\n== Ronde 2: opnieuw, zonder --init ==")
        controleer("exitcode", importeer("--data-dir", tmp), 0)
        with psycopg.connect(TEST_DSN) as conn:
            controleer("zelfde inhoud als ronde 1", momentopname(conn), eerste)

        print("\n== Ronde 3: --skip-staging ==")
        controleer("exitcode", importeer("--skip-staging"), 0)
        with psycopg.connect(TEST_DSN) as conn:
            controleer("zelfde inhoud als ronde 1", momentopname(conn), eerste)

        print("\n== Ronde 4: foute rating (11.0) moet de stap 'rating' laten falen ==")
        with psycopg.connect(TEST_DSN) as conn:
            conn.execute("INSERT INTO stg_title_ratings VALUES ('tt0000007', '11.0', '5')")
        loglengte = import_imdb.LOG_FILE.stat().st_size
        controleer("exitcode", importeer("--skip-staging"), 1)
        with open(import_imdb.LOG_FILE, encoding="utf-8") as f:
            f.seek(loglengte)
            nieuwe_log = f.read()
        controleer("constraint-naam in import.log", "rating_average_rating_check" in nieuwe_log, True)
        controleer("stapnaam in import.log", "Import gestopt bij stap: rating" in nieuwe_log, True)
        with psycopg.connect(TEST_DSN) as conn:
            controleer("stap rating teruggedraaid (0 ratings)", waarde(conn, "SELECT count(*) FROM rating"), 0)
            controleer("vorige stap title wel bewaard", waarde(conn, "SELECT count(*) FROM title"), 4)
            conn.execute("DELETE FROM stg_title_ratings WHERE average_rating = '11.0'")

        print("\n== Ronde 5: foute rij weg, --skip-staging ==")
        controleer("exitcode", importeer("--skip-staging"), 0)
        with psycopg.connect(TEST_DSN) as conn:
            controleer("zelfde inhoud als ronde 1", momentopname(conn), eerste)

    print()
    if fouten:
        print(f"MISLUKT: {len(fouten)} controle(s) gefaald: {', '.join(fouten)}")
        return 1
    print("GESLAAGD: alle controles in orde")
    return 0


if __name__ == "__main__":
    sys.exit(main())
