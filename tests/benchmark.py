"""
benchmark.py - herhaalt alle metingen van het project op de huidige databank.

Gebruik (vanuit de projectmap):  python tests/benchmark.py

Werkwijze:
  - eerst ANALYZE op alle doeltabellen en film_search;
  - per geval een opwarmrun (niet meegeteld: die leest de data van schijf
    in de cache) en daarna 5 gemeten runs met
    EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON);
  - van de 5 runs telt de mediaan van de Execution Time.

Alles wat data of indexen wijzigt, gebeurt in een transactie die met
ROLLBACK eindigt:
  - "zonder indexen" = DROP INDEX binnen de transactie. DROP INDEX is
    transactioneel: na de ROLLBACK is de index er weer, ongewijzigd en
    zonder herbouwen. Crasht het script halverwege, dan draait PostgreSQL
    de transactie zelf terug. Zo meten we precies de toestand zonder de
    extra indexen, maar met de primary keys en UNIQUE-indexen (planner-
    instellingen zoals enable_indexscan = off zouden ook die uitschakelen).
  - "zonder trigger" = ALTER TABLE ... DISABLE TRIGGER binnen de transactie.
  - na elke schrijfrun VACUUM (INDEX_CLEANUP ON) op de geraakte tabellen,
    zodat elke run op dezelfde toestand start.
Op het einde controleert het script dat alle indexen geldig zijn en alle
triggers aanstaan. Wat wel blijvend verandert: de teller van title.title_id
(elke insertrun verbruikt 10.000 nummers).

Uitvoer in results/benchmark/:
  benchmark.csv  elke run (ook de opwarmruns, gemarkeerd)
  benchmark.md   omgeving, groottes en een tabel met de medianen; alles
                 onder de markering HANDGESCHREVEN blijft staan als het
                 script opnieuw draait
  plans/         het volledige plan (JSON) van de mediaanrun per geval
"""

import csv
import json
import re
import statistics
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

import psycopg

PROJECT_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PROJECT_DIR))
import import_imdb  # noqa: E402

UIT = PROJECT_DIR / "results" / "benchmark"
RUNS = 5
MARKERING = "<!-- HANDGESCHREVEN: alles hieronder blijft staan als benchmark.py opnieuw draait -->"

DOELTABELLEN = import_imdb.TARGET_TABLES + ["film_search"]

# De extra indexen (02_indexes.sql); de primary keys en UNIQUE blijven altijd.
INDEX_TITEL = ["idx_title_lower_primary_title", "idx_title_primary_title_trgm"]
INDEX_PERSOON = ["idx_person_lower_primary_name"]
INDEX_PRINCIPAL = ["idx_title_principal_person_id"]


# ---------------------------------------------------------------------------
# De gevallen. Elk geval: (meting, geval, variant, voorbereiding, sql, na)
#   voorbereiding: statements in dezelfde transactie, voor de meting
#   na:            tabellen om na de run te vacuümen (schrijfmetingen)
# ---------------------------------------------------------------------------

def index_gevallen():
    queries = [
        ("Titel is precies 'Inception'", INDEX_TITEL, """
            SELECT title_id, primary_title, start_year
            FROM title
            WHERE lower(primary_title) = lower('Inception')"""),
        ("Titel begint met 'harry potter'", INDEX_TITEL, """
            SELECT title_id, primary_title, start_year
            FROM title
            WHERE lower(primary_title) LIKE 'harry potter%'"""),
        ("Titel bevat 'zombie'", INDEX_TITEL, """
            SELECT title_id, primary_title, start_year
            FROM title
            WHERE primary_title ILIKE '%zombie%'"""),
        ("Persoon heet precies 'Christopher Nolan'", INDEX_PERSOON, """
            SELECT person_id, imdb_nconst, primary_name, birth_year
            FROM person
            WHERE lower(primary_name) = lower('Christopher Nolan')"""),
        ("Alle films van Christopher Nolan", INDEX_PRINCIPAL, """
            SELECT t.primary_title, t.start_year, rc.name AS rol
            FROM person p
            JOIN title_principal tp ON tp.person_id = p.person_id
            JOIN title t            ON t.title_id = tp.title_id
            JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
            WHERE p.imdb_nconst = 'nm0634240'
            ORDER BY t.start_year, t.primary_title"""),
    ]
    for naam, indexen, sql in queries:
        yield ("Indexen", naam, "met indexen", [], sql, [])
        yield ("Indexen", naam, "zonder extra indexen", [f"DROP INDEX {i}" for i in indexen], sql, [])


def view_gevallen():
    yield ("Views", "v_film_detail voor een film", "WHERE in de view geduwd", [], """
        SELECT * FROM v_film_detail WHERE imdb_tconst = 'tt1375666'""", [])
    yield ("Views", "v_film_detail voor een film", "eerst de hele view (MATERIALIZED CTE)", [], """
        WITH hele_view AS MATERIALIZED (SELECT * FROM v_film_detail)
        SELECT * FROM hele_view WHERE imdb_tconst = 'tt1375666'""", [])
    yield ("Views", "top 10 Horror", "WHERE op genre en rang", [], """
        SELECT rang, primary_title, average_rating, num_votes
        FROM v_top_films_per_genre
        WHERE genre = 'Horror' AND rang <= 10""", [])


def zoek_gevallen():
    yield ("Zoeken", "zoekterm 'washington'", "relationeel (ILIKE met joins)", [], """
        SELECT t.title_id, t.primary_title
        FROM title t
        WHERE t.primary_title ILIKE '%washington%' OR t.original_title ILIKE '%washington%'
        UNION
        SELECT t.title_id, t.primary_title
        FROM person p
        JOIN title_principal tp ON tp.person_id = p.person_id
        JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
        JOIN title t            ON t.title_id = tp.title_id
        WHERE p.primary_name ILIKE '%washington%'
          AND rc.name IN ('actor', 'actress', 'director')""", [])
    yield ("Zoeken", "zoekterm 'washington'", "film_search (tsvector, GIN)", [], """
        SELECT title_id, primary_title
        FROM film_search
        WHERE document @@ websearch_to_tsquery('simple', 'washington')""", [])
    yield ("Zoeken", "zoekterm 'washington'", "search_films (beste 20, op rang)", [], """
        SELECT * FROM search_films('washington', 20)""", [])


def hernoem_gevallen():
    personen = [("Doris Day, 1 film", 13), ("Denzel Washington, 38 films", 231),
                ("Jordan Hill, 888 films", 1510111)]
    for naam, person_id in personen:
        sql = f"UPDATE person SET primary_name = primary_name || ' (test)' WHERE person_id = {person_id}"
        yield ("Prijs zoektabel", f"naam wijzigen: {naam}", "met synchronisatie-trigger", [], sql,
               ["person", "film_search"])
        yield ("Prijs zoektabel", f"naam wijzigen: {naam}", "zonder synchronisatie-trigger",
               ["ALTER TABLE person DISABLE TRIGGER trg_person_search"], sql, ["person"])


def insert_gevallen():
    sql = """
        INSERT INTO title (imdb_tconst, primary_title, original_title, is_adult, start_year, runtime_minutes)
        SELECT 'test' || title_id, primary_title, original_title, is_adult, start_year, runtime_minutes
        FROM title
        ORDER BY title_id
        LIMIT 10000"""
    geval = "10.000 titels invoegen"
    yield ("Schrijven", geval, "alles aan (2 extra indexen + synchronisatie-trigger)", [], sql,
           ["title", "film_search"])
    yield ("Schrijven", geval, "zonder synchronisatie-trigger",
           ["ALTER TABLE title DISABLE TRIGGER trg_title_search_insert"], sql, ["title"])
    yield ("Schrijven", geval, "zonder trigger en zonder de 2 extra indexen",
           ["ALTER TABLE title DISABLE TRIGGER trg_title_search_insert"]
           + [f"DROP INDEX {i}" for i in INDEX_TITEL], sql, ["title"])


def alle_gevallen():
    for bron in (index_gevallen, view_gevallen, zoek_gevallen, hernoem_gevallen, insert_gevallen):
        yield from bron()


# ---------------------------------------------------------------------------
# Meten
# ---------------------------------------------------------------------------

def meet_een_run(meet, beheer, voorbereiding, sql, vacuum):
    """Een run in een eigen transactie, altijd met ROLLBACK. Geeft het JSON-plan terug."""
    try:
        with meet.cursor() as cur:
            for stmt in voorbereiding:
                cur.execute(stmt)
            cur.execute("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) " + sql)
            plan = cur.fetchone()[0]
    finally:
        meet.rollback()
    for tabel in vacuum:
        beheer.execute(f"VACUUM (INDEX_CLEANUP ON) {tabel}")
    return plan[0] if isinstance(plan, list) else plan


def samenvatting(plan):
    """Execution Time, Planning Time, triggertijd en buffers uit een JSON-plan."""
    top = plan["Plan"]
    return {
        "execution_ms": plan["Execution Time"],
        "planning_ms": plan.get("Planning Time"),
        "trigger_ms": round(sum(t.get("Time", 0) for t in plan.get("Triggers", [])), 3),
        "shared_hit": top.get("Shared Hit Blocks"),
        "shared_read": top.get("Shared Read Blocks"),
        "rijen": top.get("Actual Rows"),
    }


def slug(tekst):
    return re.sub(r"[^a-z0-9]+", "_", tekst.lower()).strip("_")[:80]


# ---------------------------------------------------------------------------
# Omgeving
# ---------------------------------------------------------------------------

def hardware():
    """CPU, RAM en schijf via Windows (CIM). Lukt dat niet: 'onbekend'."""
    commando = ("$c = Get-CimInstance Win32_Processor | Select-Object -First 1 Name, NumberOfCores, NumberOfLogicalProcessors;"
                "$m = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory;"
                "$d = Get-PhysicalDisk | Select-Object FriendlyName, MediaType, BusType, Size;"
                "@{cpu=$c; ram=$m; schijven=@($d)} | ConvertTo-Json -Depth 4 -Compress")
    try:
        uit = subprocess.run(["powershell", "-NoProfile", "-Command", commando],
                             capture_output=True, text=True, timeout=60).stdout
        info = json.loads(uit)
        cpu = info["cpu"]
        schijven = "; ".join(f"{d['FriendlyName']} ({d['MediaType']}, {d['BusType']}, "
                             f"{d['Size'] / 1e9:.0f} GB)" for d in info["schijven"])
        return {"CPU": f"{cpu['Name'].strip()} ({cpu['NumberOfCores']} kernen, "
                       f"{cpu['NumberOfLogicalProcessors']} threads)",
                "RAM": f"{info['ram'] / 2**30:.0f} GB",
                "Schijf": schijven}
    except Exception as fout:                      # geen Windows of geen toegang
        return {"CPU": "onbekend", "RAM": "onbekend", "Schijf": f"onbekend ({type(fout).__name__})"}


def databank_info(beheer):
    info = {
        "versie": beheer.execute("SELECT version()").fetchone()[0],
        "instellingen": {naam: beheer.execute(f"SHOW {naam}").fetchone()[0]
                         for naam in ("shared_buffers", "work_mem", "effective_cache_size",
                                      "max_parallel_workers_per_gather", "jit")},
        "tabellen": [],
    }
    for tabel in DOELTABELLEN:
        rijen, tabel_b, index_b = beheer.execute(
            f"SELECT count(*), pg_table_size('{tabel}'), pg_indexes_size('{tabel}') FROM {tabel}").fetchone()
        info["tabellen"].append((tabel, rijen, tabel_b, index_b))
    return info


def grootte(b):
    for eenheid, deler in (("GB", 2**30), ("MB", 2**20), ("kB", 2**10)):
        if b >= deler:
            return f"{b / deler:.1f} {eenheid}".replace(".", ",")
    return f"{b} bytes"


def getal(x, decimalen=3):
    """Nederlandse notatie: 1.234,567"""
    s = f"{x:,.{decimalen}f}"
    return s.replace(",", "X").replace(".", ",").replace("X", ".")


# ---------------------------------------------------------------------------
# Controle achteraf: niets mag ontbreken
# ---------------------------------------------------------------------------

def controle(beheer):
    ongeldig = beheer.execute("""
        SELECT count(*) FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
        WHERE c.relname LIKE 'idx\\_%' AND NOT i.indisvalid""").fetchone()[0]
    aantal = beheer.execute("SELECT count(*) FROM pg_class WHERE relkind = 'i' AND relname LIKE 'idx\\_%'").fetchone()[0]
    uit = beheer.execute("SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal AND tgenabled = 'D'").fetchone()[0]
    testrijen = beheer.execute("SELECT count(*) FROM title WHERE imdb_tconst LIKE 'test%'").fetchone()[0]
    fouten = []
    if aantal != 7 or ongeldig:
        fouten.append(f"{aantal} extra indexen ({ongeldig} ongeldig), verwacht 7 geldige")
    if uit:
        fouten.append(f"{uit} trigger(s) staan uit")
    if testrijen:
        fouten.append(f"{testrijen} testrijen in title")
    return fouten


# ---------------------------------------------------------------------------
# Hoofdprogramma
# ---------------------------------------------------------------------------

def main():
    dsn = import_imdb.standaard_dsn()
    if not dsn:
        sys.exit("Geen IMDB_DSN gevonden in .env of de omgeving.")
    (UIT / "plans").mkdir(parents=True, exist_ok=True)
    start = datetime.now()

    with psycopg.connect(dsn, autocommit=True) as beheer, psycopg.connect(dsn) as meet:
        print("ANALYZE ...", flush=True)
        beheer.execute(f"ANALYZE {', '.join(DOELTABELLEN)}")

        csv_rijen, medianen = [], []
        for meting, geval, variant, voorbereiding, sql, vacuum in alle_gevallen():
            sql = " ".join(sql.split())                          # een regel, zelfde tekst elke run
            begin = time.perf_counter()
            runs = []
            for run in range(RUNS + 1):                          # run 0 = opwarmen
                plan = meet_een_run(meet, beheer, voorbereiding, sql, vacuum)
                s = samenvatting(plan)
                csv_rijen.append({"meting": meting, "geval": geval, "variant": variant, "run": run,
                                  "opwarmen": "ja" if run == 0 else "nee", **s})
                if run > 0:
                    runs.append((s, plan))
            runs.sort(key=lambda r: r[0]["execution_ms"])
            mediaan_s, mediaan_plan = runs[RUNS // 2]
            tijden = [r[0]["execution_ms"] for r in runs]
            assert mediaan_s["execution_ms"] == statistics.median(tijden)
            bestand = f"{slug(meting)}__{slug(geval)}__{slug(variant)}.json"
            (UIT / "plans" / bestand).write_text(json.dumps(mediaan_plan, indent=2, ensure_ascii=False),
                                                 encoding="utf-8")
            medianen.append({"meting": meting, "geval": geval, "variant": variant,
                             "min": tijden[0], "max": tijden[-1], "plan": bestand, **mediaan_s})
            print(f"{meting:16} {geval[:42]:42} {variant[:44]:44} mediaan {getal(mediaan_s['execution_ms'])} ms"
                  f"  ({time.perf_counter() - begin:.0f} s)", flush=True)

        fouten = controle(beheer)
        info = databank_info(beheer)

    with open(UIT / "benchmark.csv", "w", newline="", encoding="utf-8") as f:
        schrijver = csv.DictWriter(f, fieldnames=list(csv_rijen[0].keys()))
        schrijver.writeheader()
        schrijver.writerows(csv_rijen)

    schrijf_md(start, info, hardware(), medianen)
    if fouten:
        sys.exit("CONTROLE MISLUKT: " + "; ".join(fouten))
    print(f"\nKlaar in {(datetime.now() - start).seconds} s. Controle: alle indexen geldig, alle triggers aan, "
          "geen testrijen. Uitvoer in results/benchmark/.")


def schrijf_md(start, info, hw, medianen):
    regels = [
        "# Benchmark: alle metingen op de eindtoestand van de databank",
        "",
        f"Gemeten op {start:%Y-%m-%d} om {start:%H:%M} met `python tests/benchmark.py`. "
        f"Per geval een opwarmrun (niet meegeteld) en {RUNS} runs met `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`; "
        "in de tabel staat de **mediaan** van de Execution Time, met de kleinste en grootste van de "
        f"{RUNS} runs. Elke run staat in `benchmark.csv`, het volledige plan van de mediaanrun in `plans/`.",
        "",
        "## Omgeving",
        "",
        f"- PostgreSQL: {info['versie']}",
        f"- CPU: {hw['CPU']}",
        f"- RAM: {hw['RAM']}",
        f"- Schijf: {hw['Schijf']}",
        "- Instellingen: " + ", ".join(f"{k} = {v}" for k, v in info["instellingen"].items()),
        "",
        "| Tabel | Rijen | Tabel | Indexen |",
        "|---|---:|---:|---:|",
    ]
    for tabel, rijen, tabel_b, index_b in info["tabellen"]:
        regels.append(f"| {tabel} | {getal(rijen, 0)} | {grootte(tabel_b)} | {grootte(index_b)} |")
    regels += [
        "",
        "## Werkwijze",
        "",
        "- Eerst `ANALYZE` op alle tabellen hierboven.",
        "- **Zonder extra indexen**: `DROP INDEX` binnen een transactie die met ROLLBACK eindigt. "
        "Na de ROLLBACK is de index er weer, ongewijzigd. Zo blijven de primary keys en UNIQUE-indexen "
        "gewoon bruikbaar, zoals in de oorspronkelijke meting zonder extra indexen.",
        "- **Zonder trigger**: `ALTER TABLE ... DISABLE TRIGGER` binnen dezelfde transactie, ook teruggedraaid.",
        "- Elke schrijfrun (naam wijzigen, titels invoegen) wordt teruggedraaid, gevolgd door "
        "`VACUUM (INDEX_CLEANUP ON)` op de geraakte tabellen, zodat elke run op dezelfde toestand start.",
        "- Na alle metingen controleert het script dat alle extra indexen geldig zijn, alle triggers aanstaan "
        "en er geen testrijen achterbleven.",
        "",
        "## Medianen",
        "",
        "| Meting | Geval | Variant | Mediaan (ms) | Min–max (ms) | Triggers (ms) | Buffers hit / read | Rijen |",
        "|---|---|---|---:|---:|---:|---:|---:|",
    ]
    for m in medianen:
        regels.append(
            f"| {m['meting']} | {m['geval']} | {m['variant']} | **{getal(m['execution_ms'])}** | "
            f"{getal(m['min'])} – {getal(m['max'])} | {getal(m['trigger_ms']) if m['trigger_ms'] else '–'} | "
            f"{getal(m['shared_hit'], 0)} / {getal(m['shared_read'], 0)} | {getal(m['rijen'], 0)} |")

    regels += ["",
               "Rijen = de rijen die de bovenste stap van het plan teruggeeft. Een UPDATE of INSERT zonder "
               "RETURNING geeft zelf geen rijen terug, vandaar 0. Triggers = de tijd in de triggers "
               "(zit al in de mediaan).", ""]

    # Verhoudingen: binnen elk geval elk paar varianten, de snelste eerst.
    regels += ["## Verhoudingen (uit de medianen)", "",
               "| Geval | Snelste variant | Traagste variant | Zo veel keer sneller |", "|---|---|---|---:|"]
    per_geval = {}
    for m in medianen:
        per_geval.setdefault((m["meting"], m["geval"]), []).append(m)
    for (meting, geval), varianten in per_geval.items():
        for i, a in enumerate(varianten):
            for b in varianten[i + 1:]:
                snel, traag = sorted((a, b), key=lambda m: m["execution_ms"])
                regels.append(f"| {geval} | {snel['variant']} | {traag['variant']} | "
                              f"{getal(traag['execution_ms'] / snel['execution_ms'], 1)} |")

    oud = UIT / "benchmark.md"
    handgeschreven = ""
    if oud.exists() and MARKERING in oud.read_text(encoding="utf-8"):
        handgeschreven = oud.read_text(encoding="utf-8").split(MARKERING, 1)[1]
    else:
        handgeschreven = "\n\n## Vergelijking met eerdere metingen\n\n(nog in te vullen)\n"
    oud.write_text("\n".join(regels) + "\n\n" + MARKERING + handgeschreven, encoding="utf-8")


if __name__ == "__main__":
    main()
