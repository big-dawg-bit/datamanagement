"""
import_imdb.py - laadt de IMDb Non-Commercial Datasets in PostgreSQL.

Werkwijze (elke stap in een eigen transactie, gelogd naar scherm en import.log):
  1. bestanden controleren (bestaan ze, kloppen de kolommen in de kopregel)
  2. (--init) 01_schema.sql uitvoeren
  3. ruwe bestanden ongewijzigd met COPY in de staging-tabellen laden
  4. doeltabellen leegmaken (TRUNCATE ... RESTART IDENTITY)
  5. subset kiezen: titleType = 'movie' en startYear >= --min-year
  6. normaliseren in een volgorde die nooit een foreign key breekt:
     title, rating, genre, title_genre, principals-subset, person,
     profession, person_profession, role_category, title_principal
  7. (als 06_search.sql al gedraaid heeft) de zoektabel film_search in
     een keer opnieuw vullen met rebuild_film_search()
  8. controles
  9. ANALYZE

Zoektabel (kaart 10): tijdens het laden van title, title_genre en
title_principal staat hun synchronisatie-trigger uit, anders zou elke
ingevoegde rij film_search apart opnieuw opbouwen. Het uitzetten gebeurt
IN de transactie van de stap zelf: mislukt de stap, dan draait de ROLLBACK
ook het uitzetten terug, en kan een trigger nooit uit blijven staan.

Gebruik:
  python import_imdb.py --init --min-year 2022       eerste keer
  python import_imdb.py --skip-staging --min-year 2015   subset aanpassen
"""

import argparse
import gzip
import logging
import os
import sys
import time
from pathlib import Path

import psycopg

PROJECT_DIR = Path(__file__).resolve().parent
SCHEMA_FILE = PROJECT_DIR / "01_schema.sql"
LOG_FILE = PROJECT_DIR / "import.log"
ENV_FILE = PROJECT_DIR / ".env"

# Bestand -> (staging-tabel, verwachte kolommen in de kopregel).
# Volgorde = laadvolgorde; het grootste bestand als laatste.
IMDB_FILES = {
    "title.basics.tsv.gz": (
        "stg_title_basics",
        ["tconst", "titleType", "primaryTitle", "originalTitle", "isAdult",
         "startYear", "endYear", "runtimeMinutes", "genres"],
    ),
    "title.ratings.tsv.gz": (
        "stg_title_ratings",
        ["tconst", "averageRating", "numVotes"],
    ),
    "name.basics.tsv.gz": (
        "stg_name_basics",
        ["nconst", "primaryName", "birthYear", "deathYear",
         "primaryProfession", "knownForTitles"],
    ),
    "title.principals.tsv.gz": (
        "stg_title_principals",
        ["tconst", "ordering", "nconst", "category", "job", "characters"],
    ),
}

# De tien doeltabellen. TRUNCATE in een statement, dan maakt de volgorde
# niet uit voor de foreign keys.
TARGET_TABLES = [
    "title", "rating", "rating_audit", "genre", "title_genre", "person",
    "profession", "person_profession", "role_category", "title_principal",
]

# Zoektabel van kaart 10 (06_search.sql) en de synchronisatie-triggers die
# bij een INSERT afgaan. De triggers op person en genre gaan alleen af bij
# een UPDATE van de naam, en de importer doet alleen INSERTs.
SEARCH_TABLE = "film_search"
SYNC_TRIGGERS = {
    "title": "trg_title_search_insert",
    "title_genre": "trg_title_genre_search",
    "title_principal": "trg_title_principal_search",
}

# COPY-opties: IMDb-bestanden zijn tab-gescheiden, schrijven NULL als \N en
# gebruiken geen aanhalingstekens. We gebruiken FORMAT csv met als QUOTE
# een teken dat nooit voorkomt (0x01). Zo wordt een backslash in de data
# NIET als escape gelezen (in FORMAT text zou \" stilletjes " worden) en
# komt elke waarde byte voor byte ongewijzigd in staging; alleen \N wordt NULL.
COPY_OPTIONS = r"(FORMAT csv, DELIMITER E'\t', QUOTE E'\x01', NULL '\N')"

# Geheugen voor sorteren en hash joins in deze sessie (standaard 4MB).
# Met meer geheugen hoeven DISTINCT en joins op miljoenen rijen minder
# naar tijdelijke bestanden op schijf uit te wijken.
WORK_MEM = "256MB"

log = logging.getLogger("import_imdb")


class StapMislukt(Exception):
    """Een importstap is mislukt en teruggedraaid."""


# ---------------------------------------------------------------------------
# Hulpfuncties: configuratie en logging
# ---------------------------------------------------------------------------

def lees_env_bestand(pad):
    """Leest KEY=waarde-regels uit .env. Lege regels en # commentaar worden overgeslagen."""
    waarden = {}
    if not pad.exists():
        return waarden
    # utf-8-sig: negeert een BOM die Kladblok of PowerShell soms vooraan zet.
    for regel in pad.read_text(encoding="utf-8-sig").splitlines():
        regel = regel.strip()
        if not regel or regel.startswith("#") or "=" not in regel:
            continue
        sleutel, waarde = regel.split("=", 1)   # alleen splitsen op de eerste =
        waarden[sleutel.strip()] = waarde.strip()
    return waarden


def standaard_dsn():
    """IMDB_DSN uit de omgeving, anders uit .env, anders None."""
    return os.environ.get("IMDB_DSN") or lees_env_bestand(ENV_FILE).get("IMDB_DSN")


def logging_instellen():
    """Logt naar het scherm en (toegevoegd achteraan) naar import.log."""
    log.setLevel(logging.INFO)
    for handler in list(log.handlers):       # bij een tweede aanroep (tests)
        handler.close()
        log.removeHandler(handler)
    opmaak = logging.Formatter("%(asctime)s %(levelname)-5s %(message)s",
                               "%Y-%m-%d %H:%M:%S")
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(errors="replace")   # Windows-console en Unicode
    for handler in (logging.StreamHandler(sys.stdout),
                    logging.FileHandler(LOG_FILE, encoding="utf-8")):
        handler.setFormatter(opmaak)
        log.addHandler(handler)


def log_databankfout(fout):
    """Logt de volledige PostgreSQL-fout, inclusief de naam van de constraint."""
    diag = fout.diag
    velden = [
        ("SQLSTATE", diag.sqlstate),
        ("fout", diag.message_primary or str(fout).strip()),
        ("detail", diag.message_detail),
        ("hint", diag.message_hint),
        ("tabel", diag.table_name),
        ("kolom", diag.column_name),
        ("constraint", diag.constraint_name),
        ("context", diag.context),
    ]
    for label, waarde in velden:
        if waarde:
            log.error("  %-11s %s", label + ":", waarde.strip())


def stap(conn, naam, functie):
    """
    Voert een stap uit in een eigen transactie en logt aantal rijen en duur.
    Bij een fout: de transactie wordt teruggedraaid (door conn.transaction()),
    de fout wordt gelogd en StapMislukt stopt de import.
    `functie` krijgt een cursor en geeft het aantal rijen terug (of None).
    """
    log.info("START %s", naam)
    begin = time.perf_counter()
    try:
        with conn.transaction():
            with conn.cursor() as cur:
                rijen = functie(cur)
    except psycopg.Error as fout:
        log.error("FOUT  %s na %.1f s - stap teruggedraaid", naam, time.perf_counter() - begin)
        log_databankfout(fout)
        raise StapMislukt(naam) from fout
    except Exception as fout:              # bv. ontbrekend bestand, mislukte controle
        log.error("FOUT  %s na %.1f s - stap teruggedraaid", naam, time.perf_counter() - begin)
        log.error("  %s: %s", type(fout).__name__, fout)
        raise StapMislukt(naam) from fout
    duur = time.perf_counter() - begin
    aantal = "-" if rijen is None or rijen < 0 else f"{rijen:,}".replace(",", ".")
    log.info("OK    %-22s %14s rijen %9.1f s", naam, aantal, duur)


def sql_stap(*statements):
    """Maakt een stapfunctie die de statements na elkaar uitvoert.
    Het aantal rijen is dat van het laatste statement (de INSERT)."""
    def uitvoeren(cur, params=None):
        for sql in statements:
            cur.execute(sql, params if "%s" in sql else None)
        return cur.rowcount   # -1 bij TRUNCATE: dan wordt "-" gelogd
    return uitvoeren


# ---------------------------------------------------------------------------
# Stappen
# ---------------------------------------------------------------------------

def bestanden_controleren(data_dir):
    """Bestaan alle bestanden en is hun kopregel precies wat we verwachten?"""
    problemen = []
    for bestand, (_, kolommen) in IMDB_FILES.items():
        pad = data_dir / bestand
        if not pad.exists():
            problemen.append(f"{pad} bestaat niet")
            continue
        with gzip.open(pad, "rt", encoding="utf-8", newline="") as f:
            kop = f.readline().rstrip("\r\n").split("\t")
        if kop != kolommen:
            problemen.append(f"{bestand}: kopregel {kop}, verwacht {kolommen}")
    if problemen:
        raise RuntimeError("; ".join(problemen))
    return len(IMDB_FILES)


def schema_aanmaken(cur):
    """Voert 01_schema.sql uit (zonder parameters mag dat meerdere statements bevatten)."""
    cur.execute(SCHEMA_FILE.read_text(encoding="utf-8"))
    return None


def staging_laden(pad, tabel):
    """Maakt een stapfunctie die een gz-bestand ongewijzigd via COPY in staging laadt."""
    def uitvoeren(cur):
        cur.execute(f"TRUNCATE {tabel}")
        with gzip.open(pad, "rb") as f:
            f.readline()                                  # kopregel overslaan
            with cur.copy(f"COPY {tabel} FROM STDIN {COPY_OPTIONS}") as copy:
                while blok := f.read(1024 * 1024):        # per MB doorsturen
                    copy.write(blok)
        return cur.rowcount
    return uitvoeren


def staging_controleren(cur):
    """Bij --skip-staging: staan er al rijen in elke staging-tabel?"""
    leeg = []
    for tabel, _ in IMDB_FILES.values():
        cur.execute(f"SELECT EXISTS (SELECT 1 FROM {tabel})")
        if not cur.fetchone()[0]:
            leeg.append(tabel)
    if leeg:
        raise RuntimeError(f"staging is leeg ({', '.join(leeg)}); "
                           "draai eerst zonder --skip-staging")
    return len(IMDB_FILES)


TRUNCATE_DOEL = f"TRUNCATE {', '.join(TARGET_TABLES)} RESTART IDENTITY"

# Subset: films vanaf --min-year, elke tconst maar een keer (DISTINCT ON).
# Een ongeldig jaar ('20x5', \N) valt eruit: de CASE geeft dan NULL en
# NULL >= 2022 is niet waar. De CASE is nodig omdat PostgreSQL de volgorde
# van "regex AND cast" niet garandeert; zo wordt er nooit '20x5'::int gedaan.
SUBSET_FILMS = """
    INSERT INTO stg_title_subset
    SELECT DISTINCT ON (tconst) *
    FROM stg_title_basics
    WHERE title_type = 'movie'
      AND tconst IS NOT NULL
      AND primary_title IS NOT NULL
      AND CASE WHEN start_year ~ '^[0-9]{4}$' THEN start_year::int END >= %s
    ORDER BY tconst, primary_title
"""

# ORDER BY imdb-code: de sequence deelt de id's dan altijd in dezelfde
# volgorde uit, zodat een tweede run exact dezelfde title_id's geeft.
TITLE = """
    INSERT INTO title (imdb_tconst, primary_title, original_title, is_adult,
                       start_year, runtime_minutes)
    SELECT tconst,
           primary_title,
           coalesce(original_title, primary_title),
           coalesce(is_adult = '1', false),
           start_year::smallint,
           CASE WHEN runtime_minutes ~ '^[0-9]{1,6}$'
                THEN nullif(runtime_minutes::int, 0) END   -- 0 of onzin -> NULL
    FROM stg_title_subset
    ORDER BY tconst
"""

# Alleen ratings van onze films (JOIN) met een geldig formaat. De casts staan
# in de SELECT-lijst en worden dus pas berekend voor rijen die door de WHERE komen.
RATING = """
    INSERT INTO rating (title_id, average_rating, num_votes)
    SELECT DISTINCT ON (t.title_id)
           t.title_id, r.average_rating::numeric(3,1), r.num_votes::int
    FROM stg_title_ratings r
    JOIN title t ON t.imdb_tconst = r.tconst
    WHERE r.average_rating ~ '^[0-9]{1,2}(\\.[0-9])?$'
      AND r.num_votes ~ '^[0-9]{1,9}$'
    ORDER BY t.title_id, r.average_rating, r.num_votes
"""

# genres is een kommalijst ('Drama,Comedy'): string_to_array + unnest maakt
# er een rij per genre van. NULL (\N) geeft gewoon geen rijen.
GENRE = """
    INSERT INTO genre (name)
    SELECT DISTINCT g.name
    FROM stg_title_subset s
    CROSS JOIN LATERAL unnest(string_to_array(s.genres, ',')) AS g(name)
    WHERE g.name <> ''
    ORDER BY g.name
"""

TITLE_GENRE = """
    INSERT INTO title_genre (title_id, genre_id)
    SELECT DISTINCT t.title_id, ge.genre_id
    FROM stg_title_subset s
    JOIN title t ON t.imdb_tconst = s.tconst
    CROSS JOIN LATERAL unnest(string_to_array(s.genres, ',')) AS g(name)
    JOIN genre ge ON ge.name = g.name
    ORDER BY t.title_id, ge.genre_id
"""

# De principals van onze films, een keer opgebouwd. Dubbele (tconst, ordering)
# worden ontdubbeld, want dat wordt straks de primary key van title_principal.
PRINCIPALS_SUBSET = (
    "TRUNCATE stg_principals_subset",
    """
    INSERT INTO stg_principals_subset
    SELECT DISTINCT ON (p.tconst, p.ordering) p.*
    FROM stg_title_principals p
    WHERE p.tconst IN (SELECT tconst FROM stg_title_subset)
    ORDER BY p.tconst, p.ordering, p.nconst
    """,
)

# Alleen personen die in minstens een van onze films voorkomen. Iemand die
# in geen enkele gekozen film meespeelt, komt niet in person.
PERSON = """
    INSERT INTO person (imdb_nconst, primary_name, birth_year, death_year)
    SELECT DISTINCT ON (n.nconst)
           n.nconst,
           n.primary_name,
           CASE WHEN n.birth_year ~ '^[0-9]{4}$' THEN n.birth_year::smallint END,
           CASE WHEN n.death_year ~ '^[0-9]{4}$' THEN n.death_year::smallint END
    FROM stg_name_basics n
    WHERE n.nconst IN (SELECT nconst FROM stg_principals_subset)
      AND n.primary_name IS NOT NULL
    ORDER BY n.nconst, n.primary_name
"""

PROFESSION = """
    INSERT INTO profession (name)
    SELECT DISTINCT pr.name
    FROM stg_name_basics n
    JOIN person p ON p.imdb_nconst = n.nconst
    CROSS JOIN LATERAL unnest(string_to_array(n.primary_profession, ',')) AS pr(name)
    WHERE pr.name <> ''
    ORDER BY pr.name
"""

PERSON_PROFESSION = """
    INSERT INTO person_profession (person_id, profession_id)
    SELECT DISTINCT p.person_id, prof.profession_id
    FROM stg_name_basics n
    JOIN person p ON p.imdb_nconst = n.nconst
    CROSS JOIN LATERAL unnest(string_to_array(n.primary_profession, ',')) AS pr(name)
    JOIN profession prof ON prof.name = pr.name
    ORDER BY p.person_id, prof.profession_id
"""

ROLE_CATEGORY = """
    INSERT INTO role_category (name)
    SELECT DISTINCT category
    FROM stg_principals_subset
    WHERE category IS NOT NULL AND category <> ''
    ORDER BY category
"""

# Inner joins: een principal waarvan de persoon niet in name.basics staat,
# valt weg (anders zou de foreign key breken). De controles tellen hoeveel.
TITLE_PRINCIPAL = """
    INSERT INTO title_principal (title_id, ordering, person_id, role_category_id,
                                 job, characters)
    SELECT t.title_id, sp.ordering::smallint, p.person_id, rc.role_category_id,
           sp.job, sp.characters
    FROM stg_principals_subset sp
    JOIN title t          ON t.imdb_tconst = sp.tconst
    JOIN person p         ON p.imdb_nconst = sp.nconst
    JOIN role_category rc ON rc.name       = sp.category
    WHERE sp.ordering ~ '^[1-9][0-9]{0,3}$'
    ORDER BY t.title_id, sp.ordering::smallint
"""


def controles(cur):
    """
    Harde controles: als een daarvan faalt, stopt de import met een fout.
    Info-controles: alleen loggen (verwachte verliezen door vuile data).
    """
    def getal(sql):
        cur.execute(sql)
        return cur.fetchone()[0]

    fouten = []

    # 1. Geen lege kerntabellen.
    for tabel in ["title", "genre", "title_genre", "person", "profession",
                  "person_profession", "role_category", "title_principal"]:
        if getal(f"SELECT count(*) FROM {tabel}") == 0:
            fouten.append(f"{tabel} is leeg")

    # 2. Elke film uit de subset staat in title.
    subset = getal("SELECT count(*) FROM stg_title_subset")
    titels = getal("SELECT count(*) FROM title")
    if subset != titels:
        fouten.append(f"subset heeft {subset} films, title heeft er {titels}")

    # 3. Elke persoon in person komt in minstens een film voor.
    zonder_film = getal("""
        SELECT count(*) FROM person p
        WHERE NOT EXISTS (SELECT 1 FROM title_principal tp WHERE tp.person_id = p.person_id)""")
    if zonder_film:
        fouten.append(f"{zonder_film} personen zonder film")

    # Info: wat er onderweg wegviel of ontbreekt.
    info = {
        "films zonder rating": """
            SELECT count(*) FROM title t
            WHERE NOT EXISTS (SELECT 1 FROM rating r WHERE r.title_id = t.title_id)""",
        "films zonder genre": """
            SELECT count(*) FROM title t
            WHERE NOT EXISTS (SELECT 1 FROM title_genre tg WHERE tg.title_id = t.title_id)""",
        "films zonder principals": """
            SELECT count(*) FROM title t
            WHERE NOT EXISTS (SELECT 1 FROM title_principal tp WHERE tp.title_id = t.title_id)""",
        "principals weggevallen (persoon niet in name.basics)": """
            SELECT count(*) FROM stg_principals_subset sp
            WHERE NOT EXISTS (SELECT 1 FROM person p WHERE p.imdb_nconst = sp.nconst)""",
        "principals weggevallen (totaal)": """
            SELECT (SELECT count(*) FROM stg_principals_subset)
                 - (SELECT count(*) FROM title_principal)""",
    }
    for omschrijving, sql in info.items():
        log.info("  info: %-52s %s", omschrijving, getal(sql))

    if fouten:
        raise RuntimeError("controles gefaald: " + "; ".join(fouten))
    log.info("  alle harde controles geslaagd")
    return None


def analyze(tabellen):
    """Na een grote import zijn de statistieken van de planner leeg of verouderd."""
    def uitvoeren(cur):
        cur.execute(f"ANALYZE {', '.join(tabellen)}")
        return None
    return uitvoeren


# ---------------------------------------------------------------------------
# Zoektabel (kaart 10)
# ---------------------------------------------------------------------------

def zoektabel_bestaat(conn):
    """Heeft 06_search.sql gedraaid? Na --init niet meer: 01 dropt film_search."""
    return conn.execute("SELECT to_regclass(%s) IS NOT NULL", (SEARCH_TABLE,)).fetchone()[0]


def zonder_sync(tabel, functie):
    """Voert een stap uit met de synchronisatie-trigger van `tabel` uit.

    ALTER TABLE ... DISABLE TRIGGER is transactioneel: het geldt pas voor
    anderen na de COMMIT, en een ROLLBACK zet de trigger weer aan. Op het
    einde van de stap staat hij altijd weer aan.
    """
    trigger = SYNC_TRIGGERS[tabel]

    def uitvoeren(cur):
        cur.execute(f"ALTER TABLE {tabel} DISABLE TRIGGER {trigger}")
        rijen = functie(cur)
        cur.execute(f"ALTER TABLE {tabel} ENABLE TRIGGER {trigger}")
        return rijen
    return uitvoeren


def zoektabel_vullen(cur):
    """Alle zoekrijen in een keer opnieuw opbouwen (in plaats van rij per rij)."""
    cur.execute("SELECT rebuild_film_search()")
    return cur.fetchone()[0]


# ---------------------------------------------------------------------------
# Hoofdprogramma
# ---------------------------------------------------------------------------

def argumenten(argv):
    parser = argparse.ArgumentParser(description="Importeer de IMDb-datasets (enkel films).")
    parser.add_argument("--init", action="store_true",
                        help="voer eerst 01_schema.sql uit (WIST alle tabellen)")
    parser.add_argument("--data-dir", type=Path, default=PROJECT_DIR / "data",
                        help="map met de .tsv.gz-bestanden (standaard: data/)")
    parser.add_argument("--min-year", type=int, required=True,
                        help="alleen films met startYear >= dit jaar")
    parser.add_argument("--skip-staging", action="store_true",
                        help="staging niet opnieuw laden, de bestaande staging gebruiken")
    parser.add_argument("--dsn", default=None,
                        help="connectiestring (standaard: IMDB_DSN uit omgeving of .env)")
    args = parser.parse_args(argv)
    if args.init and args.skip_staging:
        parser.error("--init wist de staging-tabellen; combineer het niet met --skip-staging")
    args.dsn = args.dsn or standaard_dsn()
    if not args.dsn:
        parser.error("geen connectiestring: zet IMDB_DSN in .env of gebruik --dsn")
    return args


def main(argv=None):
    args = argumenten(argv)
    logging_instellen()
    log.info("=" * 72)
    log.info("Nieuwe import: min-year=%s init=%s skip-staging=%s data-dir=%s",
             args.min_year, args.init, args.skip_staging, args.data_dir)

    try:
        conn = psycopg.connect(args.dsn, autocommit=True)
    except psycopg.Error as fout:
        log.error("Kan niet verbinden met de databank: %s", str(fout).strip())
        return 1

    # autocommit=True: elke stap opent zelf een transactie met conn.transaction().
    with conn:
        log.info("Verbonden met databank '%s' op %s als %s",
                 conn.info.dbname, conn.info.host, conn.info.user)
        conn.execute(f"SET work_mem = '{WORK_MEM}'")
        totaal = time.perf_counter()
        try:
            if not args.skip_staging:
                stap(conn, "bestanden_controleren", lambda cur: bestanden_controleren(args.data_dir))
            if args.init:
                stap(conn, "schema_aanmaken", schema_aanmaken)
            if args.skip_staging:
                stap(conn, "staging_controleren", staging_controleren)
            else:
                for bestand, (tabel, _) in IMDB_FILES.items():
                    stap(conn, tabel, staging_laden(args.data_dir / bestand, tabel))

            # Bestaat film_search, dan moet ze mee leeggemaakt worden (haar
            # foreign key naar title laat anders geen TRUNCATE van title toe)
            # en staan de synchronisatie-triggers uit tijdens het laden.
            zoektabel = zoektabel_bestaat(conn)
            log.info("Zoektabel %s: %s", SEARCH_TABLE,
                     "bestaat, wordt op het einde in een keer gevuld" if zoektabel
                     else "bestaat (nog) niet, wordt overgeslagen")

            def laden(tabel, functie):
                return zonder_sync(tabel, functie) if zoektabel else functie

            legen = TRUNCATE_DOEL.replace("TRUNCATE ", f"TRUNCATE {SEARCH_TABLE}, ") if zoektabel else TRUNCATE_DOEL
            stap(conn, "doeltabellen_legen", sql_stap(legen))
            stap(conn, "subset_films",
                 lambda cur: sql_stap("TRUNCATE stg_title_subset", SUBSET_FILMS)(cur, (args.min_year,)))
            stap(conn, "title", laden("title", sql_stap(TITLE)))
            stap(conn, "rating", sql_stap(RATING))
            stap(conn, "genre", sql_stap(GENRE))
            stap(conn, "title_genre", laden("title_genre", sql_stap(TITLE_GENRE)))
            stap(conn, "principals_subset", sql_stap(*PRINCIPALS_SUBSET))
            stap(conn, "person", sql_stap(PERSON))
            stap(conn, "profession", sql_stap(PROFESSION))
            stap(conn, "person_profession", sql_stap(PERSON_PROFESSION))
            stap(conn, "role_category", sql_stap(ROLE_CATEGORY))
            stap(conn, "title_principal", laden("title_principal", sql_stap(TITLE_PRINCIPAL)))
            if zoektabel:
                stap(conn, "zoektabel", zoektabel_vullen)
            stap(conn, "controles", controles)
            stap(conn, "analyze", analyze(TARGET_TABLES + ([SEARCH_TABLE] if zoektabel else [])))
        except StapMislukt as fout:
            log.error("Import gestopt bij stap: %s", fout)
            return 1
        log.info("Import geslaagd in %.1f s", time.perf_counter() - totaal)
    return 0


if __name__ == "__main__":
    sys.exit(main())
