"""
app.py - demowebsite voor de verdediging.

Een kleine Flask-site die per databankconcept een demo toont. De site heeft
geen eigen databanklogica: ze stuurt vaste SQL naar PostgreSQL en toont wat
terugkomt (de SQL, de rol, het resultaat of de fout, en de tijd).

Regels:
  - een verbinding per loginrol (app_user, editor_user, junior_user,
    admin_user), nooit imdb_owner of postgres;
  - elke waarde uit een formulier gaat als parameter mee (parameter binding),
    nooit in de SQL-tekst; er is geen vrij SQL-veld;
  - elke demo draait in EEN transactie die altijd eindigt met ROLLBACK;
  - statement_timeout van 15 seconden op elke verbinding.

Starten (vanuit de projectmap):  python demo/app.py
Daarna: http://127.0.0.1:5000
"""

import re
import sys
import textwrap
import time
from dataclasses import dataclass
from pathlib import Path

import psycopg
from flask import Flask, render_template, request
from markupsafe import Markup, escape     # hoort bij Flask, geen extra pakket

PROJECT_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PROJECT_DIR))
from import_imdb import lees_env_bestand  # noqa: E402  (zelfde .env-lezer als de importer)

ENV_FILE = PROJECT_DIR / ".env"

# Sleutel -> (variabele in .env, verwachte loginrol, omschrijving)
ROLLEN = {
    "app":    ("DEMO_DSN_APP",    "app_user",    "de website: alleen lezen via views en search_films"),
    "editor": ("DEMO_DSN_EDITOR", "editor_user", "redacteur: tabellen lezen, score en stemmen wijzigen"),
    "junior": ("DEMO_DSN_JUNIOR", "junior_user", "junior redacteur: alleen ratings van recente films (RLS)"),
    "admin":  ("DEMO_DSN_ADMIN",  "admin_user",  "beheerder (dba): alle rechten in de databank, geen superuser"),
}

app = Flask(__name__)


# ---------------------------------------------------------------------------
# Verbinden en uitvoeren
# ---------------------------------------------------------------------------

class VerbindingsFout(Exception):
    """Een rol kan niet verbinden: de pagina toont dit, de rest werkt verder."""


def verbind(rol):
    """Opent een verbinding als de loginrol van `rol`. Toont nooit de connectiestring."""
    variabele, loginrol, _ = ROLLEN[rol]
    dsn = lees_env_bestand(ENV_FILE).get(variabele)
    if not dsn:
        raise VerbindingsFout(f"{variabele} ontbreekt in .env (verbinding voor {loginrol})")
    try:
        # options: statement_timeout geldt voor de hele sessie. Een query die
        # langer dan 15 s duurt, wordt afgebroken met een foutmelding.
        conn = psycopg.connect(dsn, connect_timeout=5, options="-c statement_timeout=15s")
    except psycopg.ProgrammingError:
        # Een kapotte connectiestring: de foutmelding kan stukken ervan
        # bevatten (ook het wachtwoord), dus die tonen we niet.
        raise VerbindingsFout(f"{variabele} in .env is geen geldige connectiestring") from None
    except psycopg.OperationalError as fout:
        # Bv. "password authentication failed for user ...": bevat host,
        # poort en gebruiker, maar nooit het wachtwoord.
        melding = str(fout).strip().splitlines()[-1]
        raise VerbindingsFout(f"{variabele}: inloggen als {loginrol} mislukt: {melding}") from None
    # Veiligheid: de site mag nooit als eigenaar of superuser werken.
    gebruiker = conn.execute("SELECT session_user").fetchone()[0]
    conn.rollback()
    if gebruiker != loginrol:
        conn.close()
        raise VerbindingsFout(f"{variabele} verbindt als {gebruiker}, verwacht {loginrol}")
    return conn


@dataclass
class Stap:
    """Een statement van een demo."""
    titel: str
    sql: str
    params: tuple | None = None
    verwacht: str = "ok"               # "ok" of "fout": wat de demo wil tonen
    max_rijen: int | None = 20         # None = alles tonen (voor een plan)
    markeer: tuple | None = None       # tekst die in het resultaat oplicht (standaard: de parameters)
    verwacht_tekst: str | None = None  # voor het overzicht, bv. "UPDATE 0, geen fout"


def getoonde_sql(stap):
    """De SQL zoals PostgreSQL ze kreeg: psycopg stuurt %s door als $1, $2, ..."""
    sql = textwrap.dedent(stap.sql).strip()
    if stap.params is None:
        return sql
    teller = iter(range(1, len(stap.params) + 1))
    sql = re.sub(r"%s", lambda _: f"${next(teller)}", sql)
    return sql.replace("%%", "%")


SCAN = re.compile(r"(?:Parallel )?(?:Index Only Scan|Index Scan|Bitmap Heap Scan|Bitmap Index Scan|Seq Scan)")


def plan_info(rijen):
    """Uit een EXPLAIN ANALYZE-plan: de Execution Time en de soorten scans (alleen om te tonen)."""
    tekst = "\n".join(r[0] for r in rijen)
    tijd = re.search(r"Execution Time: ([\d.]+) ms", tekst)
    scans = list(dict.fromkeys(SCAN.findall(tekst)))      # uniek, in volgorde
    return {"ms": float(tijd.group(1)) if tijd else None, "scans": scans}


def rijen_tekst(n):
    return "1 rij" if n == 1 else f"{n} rijen"


def vul_uitkomst(resultaat, stap):
    """Een korte uitkomst per stap (het belangrijkste getal), en of ze klopt met de verwachting."""
    if resultaat["fout"]:
        resultaat["uitkomst"] = resultaat["fout"].splitlines()[0].removeprefix("ERROR: ")
        resultaat["soort"] = "verwacht" if stap.verwacht == "fout" else "onverwachte-fout"
        return
    resultaat["soort"] = "onverwacht-gelukt" if stap.verwacht == "fout" else "ok"
    if resultaat["kolommen"] == ["QUERY PLAN"]:
        resultaat["plan"] = plan_info(resultaat["rijen"])
        p = resultaat["plan"]
        tijd = f"{p['ms']:.3f}".replace(".", ",") + " ms" if p["ms"] is not None else "?"
        resultaat["uitkomst"] = f"Execution Time {tijd}: {', '.join(p['scans']) or 'geen scan'}"
    elif resultaat["kolommen"]:
        n, getoond = resultaat["aantal"], len(resultaat["rijen"])
        resultaat["uitkomst"] = rijen_tekst(n) + (f", de eerste {getoond} getoond" if n > getoond else "")
    else:
        resultaat["uitkomst"] = resultaat["status"]


def voer_uit(rol, stappen):
    """
    Voert de stappen uit als `rol`, in EEN transactie die altijd met
    ROLLBACK eindigt. Voor elke stap een SAVEPOINT: faalt een stap, dan
    wordt alleen die stap teruggedraaid en gaan de volgende verder (zoals
    ON_ERROR_ROLLBACK in psql).
    """
    blok = {"rol": rol, "loginrol": ROLLEN[rol][1], "stappen": [], "verbindingsfout": None,
            "current_user": None}
    try:
        conn = verbind(rol)
    except VerbindingsFout as fout:
        blok["verbindingsfout"] = str(fout)
        return blok
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT current_user")          # opent de transactie
            blok["current_user"] = cur.fetchone()[0]
            for stap in stappen:
                resultaat = {"stap": stap, "sql": getoonde_sql(stap), "params": stap.params or (),
                             "markeer": stap.markeer if stap.markeer is not None else (stap.params or ()),
                             "kolommen": [], "rijen": [], "aantal": None, "status": None,
                             "fout": None, "ms": None, "plan": None}
                cur.execute("SAVEPOINT stap")
                begin = time.perf_counter()
                try:
                    cur.execute(stap.sql, stap.params)
                    resultaat["ms"] = (time.perf_counter() - begin) * 1000
                    resultaat["status"] = cur.statusmessage
                    if cur.description:
                        resultaat["kolommen"] = [k.name for k in cur.description]
                        resultaat["aantal"] = cur.rowcount
                        resultaat["rijen"] = (cur.fetchall() if stap.max_rijen is None
                                              else cur.fetchmany(stap.max_rijen))
                    cur.execute("RELEASE SAVEPOINT stap")
                except psycopg.Error as fout:
                    resultaat["ms"] = (time.perf_counter() - begin) * 1000
                    resultaat["fout"] = foutmelding(fout)
                    cur.execute("ROLLBACK TO SAVEPOINT stap")
                vul_uitkomst(resultaat, stap)
                blok["stappen"].append(resultaat)
    except psycopg.Error as fout:               # bv. verbinding weggevallen
        blok["verbindingsfout"] = f"{ROLLEN[rol][1]}: {foutmelding(fout)}"
    finally:
        conn.rollback()                          # ALTIJD: de databank blijft ongewijzigd
        conn.close()
    return blok


def foutmelding(fout):
    """De foutmelding van PostgreSQL, met de foutcode (SQLSTATE) en eventueel DETAIL."""
    diag = fout.diag
    tekst = f"ERROR: {diag.message_primary or str(fout).strip()}"
    if diag.message_detail:
        tekst += f"\nDETAIL: {diag.message_detail}"
    if diag.sqlstate:
        tekst += f"\n(SQLSTATE {diag.sqlstate})"
    return tekst


# ---------------------------------------------------------------------------
# Weergave: getallen in het Nederlands, invoer laten oplichten
# ---------------------------------------------------------------------------

@app.template_filter("ms")
def ms_filter(waarde, decimalen=1):
    """3.24 -> '3,2 ms' (tijd gemeten door de site)."""
    return f"{waarde:.{decimalen}f}".replace(".", ",") + " ms"


@app.template_filter("rijen")
def rijen_filter(n):
    return rijen_tekst(n)


@app.template_filter("markeer")
def markeer_filter(waarde, termen):
    """Zet <mark> rond elke plaats waar een invoerwaarde in een resultaat staat (veilig ge-escaped)."""
    tekst = "" if waarde is None else str(waarde)
    termen = sorted({t for t in termen if isinstance(t, str) and len(t.strip()) >= 3}, key=len, reverse=True)
    if not termen:
        return tekst
    patroon = re.compile("|".join(re.escape(t) for t in termen), re.IGNORECASE)
    delen, positie = [], 0
    for treffer in patroon.finditer(tekst):
        delen.append(escape(tekst[positie:treffer.start()]))
        delen.append(Markup("<mark>") + escape(treffer.group(0)) + Markup("</mark>"))
        positie = treffer.end()
    delen.append(escape(tekst[positie:]))
    return Markup("").join(delen)


# ---------------------------------------------------------------------------
# Pagina's, in de volgorde van de verdediging
# ---------------------------------------------------------------------------

# (pagina, titel) in de volgorde van de verdediging; de lijst nummert zelf.
DEMOS = [
    ("indexen", "Indexen en uitvoeringsplannen"),
    ("views", "Views"),
    ("triggers", "Triggers"),
    ("rechten", "Rechten en row-level security"),
    ("zoeken", "Zoeken: zoektabel tegenover relationeel"),
    ("sync", "Synchronisatie van de zoektabel"),
]


@app.route("/")
def index():
    status = []
    for rol, (variabele, loginrol, omschrijving) in ROLLEN.items():
        try:
            conn = verbind(rol)
            gebruiker = conn.execute("SELECT current_user").fetchone()[0]
            conn.rollback()
            conn.close()
            status.append((loginrol, omschrijving, True, f"verbonden als {gebruiker}"))
        except (VerbindingsFout, psycopg.Error) as fout:
            status.append((loginrol, omschrijving, False, str(fout)))
    return render_template("index.html", demos=DEMOS, status=status)


# --- 1. Indexen -------------------------------------------------------------

# Vijf testqueries uit de indexmetingen, letterlijk. Sleutel -> (omschrijving, SQL).
INDEX_QUERIES = {
    "q1": ("Titel is precies 'Inception'", """
        SELECT title_id, primary_title, start_year
        FROM title
        WHERE lower(primary_title) = lower('Inception')"""),
    "q2": ("Titel begint met 'harry potter'", """
        SELECT title_id, primary_title, start_year
        FROM title
        WHERE lower(primary_title) LIKE 'harry potter%'"""),
    "q3": ("Titel bevat 'zombie'", """
        SELECT title_id, primary_title, start_year
        FROM title
        WHERE primary_title ILIKE '%zombie%'"""),
    "q4": ("Persoon heet precies 'Christopher Nolan'", """
        SELECT person_id, imdb_nconst, primary_name, birth_year
        FROM person
        WHERE lower(primary_name) = lower('Christopher Nolan')"""),
    "q5": ("Alle films van Christopher Nolan", """
        SELECT t.primary_title, t.start_year, rc.name AS rol
        FROM person p
        JOIN title_principal tp ON tp.person_id = p.person_id
        JOIN title t            ON t.title_id = tp.title_id
        JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
        WHERE p.imdb_nconst = 'nm0634240'
        ORDER BY t.start_year, t.primary_title"""),
}


@app.route("/indexen")
def indexen():
    keuze = request.args.get("query", "q1")
    if keuze not in INDEX_QUERIES:          # alleen een van de vaste queries
        keuze = "q1"
    titel, sql = INDEX_QUERIES[keuze]
    explain = "EXPLAIN (ANALYZE, BUFFERS)\n" + textwrap.dedent(sql).strip()
    met = voer_uit("editor", [Stap("Plan met indexen", explain, max_rijen=None)])
    zonder = voer_uit("editor", [
        # Drie instellingen in een stap (zonder parameters mag dat).
        Stap("Indexscans uitzetten, alleen in deze transactie", """
            SET LOCAL enable_indexscan = off;
            SET LOCAL enable_bitmapscan = off;
            SET LOCAL enable_indexonlyscan = off"""),
        Stap("Plan zonder indexscans", explain, max_rijen=None),
    ])
    return render_template("indexen.html", queries=INDEX_QUERIES, keuze=keuze, titel=titel,
                           met=met, zonder=zonder)


# --- 2. Views ---------------------------------------------------------------

@app.route("/views")
def views():
    genre = request.args.get("genre", "Horror")
    film = request.args.get("film", "Inception")
    persoon = request.args.get("persoon", "Christopher Nolan")
    genres = voer_uit("app", [Stap("Genres", "SELECT DISTINCT genre FROM v_top_films_per_genre ORDER BY genre",
                                   max_rijen=None)])
    genrelijst = [r[0] for s in genres["stappen"] for r in s["rijen"]]
    # Elke demo apart, met haar eigen invoer en haar eigen resultaat.
    top = voer_uit("app", [
        Stap("Query op de view v_top_films_per_genre", """
            SELECT rang, primary_title, start_year, average_rating, num_votes
            FROM v_top_films_per_genre
            WHERE genre = %s AND rang <= 10
            ORDER BY rang""", (genre,)),
    ])
    detail = voer_uit("app", [
        Stap("Query op de view v_film_detail", """
            SELECT imdb_tconst, primary_title, start_year, genres, average_rating, num_votes, top_cast
            FROM v_film_detail
            WHERE lower(primary_title) = lower(%s)
            ORDER BY num_votes DESC NULLS LAST""", (film,)),
    ])
    tabel = voer_uit("app", [
        Stap("Dezelfde query, rechtstreeks op de tabel title", """
            SELECT title_id, primary_title, start_year
            FROM title
            WHERE lower(primary_title) = lower(%s)""", (film,), verwacht="fout"),
    ])
    filmografie = voer_uit("app", [
        Stap("Query op de view v_filmografie", """
            SELECT start_year, primary_title, role_category, job
            FROM v_filmografie
            WHERE lower(primary_name) = lower(%s)
            ORDER BY start_year, primary_title, role_category""", (persoon,)),
    ])
    return render_template("views.html", top=top, detail=detail, filmografie=filmografie,
                           tabel=tabel, genres=genrelijst, genre=genre, film=film, persoon=persoon)


# --- 3. Triggers ------------------------------------------------------------

# Films om uit te kiezen: de tconst gaat als parameter mee, de titel is
# alleen om te tonen.
FILMS = {
    "tt1375666": "Inception",
    "tt0816692": "Interstellar",
    "tt0468569": "The Dark Knight",
}


@app.route("/triggers", methods=["GET", "POST"])
def triggers():
    tconst = request.form.get("tconst", "tt1375666")
    if tconst not in FILMS:                 # alleen een van de vaste films
        tconst = "tt1375666"
    score = request.form.get("score", "9.0")
    nieuwe_tconst = request.form.get("nieuwe_tconst", "tt9999999")
    actie = request.form.get("actie")

    def rating(titel):
        return Stap(titel, """
            SELECT t.imdb_tconst, t.primary_title, r.average_rating, r.num_votes
            FROM rating r JOIN title t USING (title_id)
            WHERE t.imdb_tconst = %s""", (tconst,), markeer=())

    blok = None
    if actie == "score":
        blok = voer_uit("editor", [
            rating("Voor de wijziging"),
            Stap("Score wijzigen (en een stem erbij)", """
                UPDATE rating
                SET average_rating = %s::numeric, num_votes = num_votes + 1
                WHERE title_id = (SELECT title_id FROM title WHERE imdb_tconst = %s)""", (score, tconst)),
            rating("Na de wijziging"),
            Stap("De audittrigger schreef een rij in rating_audit", """
                SELECT rating_audit_id, title_id, old_average_rating, new_average_rating,
                       old_num_votes, new_num_votes, changed_by, changed_at
                FROM rating_audit
                ORDER BY rating_audit_id DESC
                LIMIT 5"""),
        ])
    elif actie == "stemmen":
        blok = voer_uit("editor", [
            rating("Voor de poging"),
            Stap("Stemmen verlagen: de trigger weigert", """
                UPDATE rating
                SET num_votes = num_votes - 1000
                WHERE title_id = (SELECT title_id FROM title WHERE imdb_tconst = %s)""", (tconst,),
                 verwacht="fout"),
            rating("Na de poging: niets veranderd"),
        ])
    elif actie == "tconst":
        blok = voer_uit("admin", [
            Stap("Voor de poging", "SELECT imdb_tconst, primary_title FROM title WHERE imdb_tconst = %s",
                 (tconst,), markeer=()),
            Stap("imdb_tconst wijzigen als admin_user: de trigger weigert", """
                UPDATE title SET imdb_tconst = %s WHERE imdb_tconst = %s""", (nieuwe_tconst, tconst),
                 verwacht="fout"),
            Stap("Na de poging: niets veranderd",
                 "SELECT imdb_tconst, primary_title FROM title WHERE imdb_tconst = %s", (tconst,), markeer=()),
        ])
    return render_template("triggers.html", blok=blok, actie=actie, tconst=tconst, films=FILMS,
                           filmtitel=FILMS[tconst], score=score, nieuwe_tconst=nieuwe_tconst)


# --- 4. Rechten -------------------------------------------------------------

# De recente film voor de demo van junior_user: de film met de meeste
# stemmen uit het lopende of het vorige jaar. Dezelfde voorwaarde als de
# policy rating_junior_recent, dus de demo blijft kloppen als het jaar
# verandert. Een vaste film zou een jaar later niet meer "recent" zijn.
RECENTE_FILM = """(SELECT r2.title_id
                             FROM rating r2 JOIN title t2 USING (title_id)
                             WHERE t2.start_year >= extract(year FROM current_date) - 1
                             ORDER BY r2.num_votes DESC, r2.title_id LIMIT 1)"""

# Per loginrol: wat mag en wat PostgreSQL weigert. Vaste SQL, geen invoer.
RECHTEN = {
    "app": [
        Stap("Lezen uit een view", """
            SELECT primary_title, genres, average_rating
            FROM v_film_detail WHERE imdb_tconst = 'tt1375666'"""),
        Stap("Zoeken met search_films", "SELECT primary_title, start_year FROM search_films('inception', 3)"),
        Stap("Rechtstreeks uit de tabel title lezen", """
            SELECT primary_title FROM title WHERE imdb_tconst = 'tt1375666'""", verwacht="fout"),
        Stap("De zoektabel film_search zelf lezen", "SELECT count(*) FROM film_search", verwacht="fout"),
    ],
    "editor": [
        Stap("Score en stemmen wijzigen (kolomrecht)", """
            UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.9
            WHERE title_id = 86933"""),
        Stap("De auditlog lezen (de trigger schreef de rij)", """
            SELECT old_average_rating, new_average_rating, old_num_votes, new_num_votes, changed_by
            FROM rating_audit ORDER BY rating_audit_id DESC LIMIT 1"""),
        Stap("Een andere kolom van rating wijzigen", """
            UPDATE rating SET title_id = title_id WHERE title_id = 86933""", verwacht="fout"),
        Stap("Zelf een auditrij schrijven", """
            INSERT INTO rating_audit (title_id, operation, changed_by)
            VALUES (86933, 'UPDATE', 'iemand_anders')""", verwacht="fout"),
    ],
    "junior": [
        Stap("Alle ratings lezen, oud en recent", f"""
            SELECT t.primary_title, t.start_year, r.average_rating, r.num_votes
            FROM rating r JOIN title t USING (title_id)
            WHERE r.title_id = 86933
               OR r.title_id = {RECENTE_FILM}
            ORDER BY t.start_year"""),
        Stap("Recente film wijzigen (meeste stemmen, lopend of vorig jaar)", f"""
            UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.3
            WHERE title_id = {RECENTE_FILM}""", verwacht_tekst="UPDATE 1"),
        Stap("Oude film wijzigen (Inception, 2010): de policy verbergt de rij", """
            UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.9
            WHERE title_id = 86933""", verwacht_tekst="UPDATE 0, geen fout"),
        Stap("Een kolom zonder kolomrecht wijzigen (GRANT, niet RLS)", f"""
            UPDATE rating SET title_id = title_id WHERE title_id = {RECENTE_FILM}""", verwacht="fout"),
    ],
    "admin": [
        Stap("Een tabel wijzigen", """
            UPDATE title SET primary_title = 'Inception (dba-test)' WHERE title_id = 86933"""),
        Stap("Een rol aanmaken (serverbeheer, geen superuser)", "CREATE ROLE indringer",
             verwacht="fout"),
    ],
}


@app.route("/rechten", methods=["GET", "POST"])
def rechten():
    rol = request.form.get("rol", "app")
    if rol not in RECHTEN:
        rol = "app"
    blok = voer_uit(rol, RECHTEN[rol]) if request.method == "POST" else None
    return render_template("rechten.html", blok=blok, rol=rol, rollen=ROLLEN)


# --- 5. Zoeken --------------------------------------------------------------

@app.route("/zoeken")
def zoeken():
    term = request.args.get("q", "washington")
    zoektabel = voer_uit("app", [
        Stap("search_films: de beste 20, gesorteerd op rang", """
            SELECT primary_title, start_year, directors, round(rang::numeric, 3) AS rang
            FROM search_films(%s, 20)""", (term,)),
        Stap("Aantal treffers in totaal", """
            SELECT count(*) AS treffers
            FROM search_films(%s, 1000000)""", (term,)),
    ])
    # De relationele zoekopdracht uit de zoekmeting, met de zoekterm als
    # parameter. app_user mag de tabellen niet lezen: daarom admin_user.
    relationeel = voer_uit("admin", [
        Stap("Alle treffers, ongesorteerd: ILIKE op titel en naam, met joins", """
            SELECT t.title_id, t.primary_title
            FROM title t
            WHERE t.primary_title ILIKE '%%' || %s || '%%'
               OR t.original_title ILIKE '%%' || %s || '%%'
            UNION
            SELECT t.title_id, t.primary_title
            FROM person p
            JOIN title_principal tp ON tp.person_id = p.person_id
            JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
            JOIN title t            ON t.title_id = tp.title_id
            WHERE p.primary_name ILIKE '%%' || %s || '%%'
              AND rc.name IN ('actor', 'actress', 'director')""", (term, term, term)),
    ])
    return render_template("zoeken.html", term=term, zoektabel=zoektabel, relationeel=relationeel)


# --- 6. Synchronisatie ------------------------------------------------------

@app.route("/sync", methods=["GET", "POST"])
def sync():
    naam = request.form.get("naam", "Leonardo Hernoemd")
    titel = request.form.get("titel", "Inception Titeltest")
    zoekrij = """
        SELECT title_id, primary_title, actors
        FROM film_search
        WHERE title_id = (SELECT title_id FROM title WHERE imdb_tconst = 'tt1375666')"""
    actie = request.form.get("actie")
    blok = na = None
    if actie == "naam":
        blok = voer_uit("admin", [
            Stap("Voor: de zoekrij van Inception", zoekrij, markeer=("Leonardo DiCaprio",)),
            Stap("Leonardo DiCaprio hernoemen (trigger op person)", """
                UPDATE person SET primary_name = %s WHERE imdb_nconst = 'nm0000138'""", (naam,)),
            Stap("Na: de nieuwe naam staat in de zoekrij", zoekrij, markeer=(naam,)),
            Stap("search_films vindt de nieuwe naam", """
                SELECT primary_title, start_year, actors, round(rang::numeric, 3) AS rang
                FROM search_films(%s, 5)""", (naam,)),
        ])
        oud = ("Leonardo DiCaprio",)
    elif actie == "titel":
        blok = voer_uit("admin", [
            Stap("Voor: de zoekrij van Inception", zoekrij, markeer=("Inception",)),
            Stap("Titel van Inception wijzigen (trigger op title)", """
                UPDATE title SET primary_title = %s WHERE imdb_tconst = 'tt1375666'""", (titel,)),
            Stap("Na: de nieuwe titel staat in de zoekrij", zoekrij, markeer=(titel,)),
            Stap("search_films vindt de nieuwe titel", """
                SELECT primary_title, start_year, round(rang::numeric, 3) AS rang
                FROM search_films(%s, 5)""", (titel,)),
        ])
        oud = ("Inception",)
    if blok:
        # Een nieuwe transactie, na de ROLLBACK: alles is terug zoals voorheen.
        na = voer_uit("admin", [Stap("De zoekrij van Inception", zoekrij, markeer=oud)])
    return render_template("sync.html", blok=blok, na=na, naam=naam, titel=titel, actie=actie)


if __name__ == "__main__":
    # Alleen op deze computer bereikbaar, zonder debugmodus (die zou
    # foutpagina's met code tonen en een console openzetten).
    app.run(host="127.0.0.1", port=5000, debug=False)
