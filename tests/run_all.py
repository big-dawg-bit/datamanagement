"""
run_all.py - een regressierun over alle tests van het project.

Voert de bestaande tests uit, in deze volgorde:
  (test_import.py op imdb_test, alleen met --met-import)
  verify_import.sql, triggers.sql, sequences.sql, security.sql, rls.sql,
  privileges.sql, views.sql, search_sync.sql
en beoordeelt elke test met een regel die zegt wat hij moet bewijzen.
De SQL-tests zelf blijven ongewijzigd: dit script start ze via
tests/psql.py (zelfde connectie uit .env) en leest hun uitvoer.

Veiligheid:
  - Elke SQL-test die data wijzigt, doet dat in een transactie die hij zelf
    met ROLLBACK terugdraait. Dit script voegt niets toe dat data wijzigt.
  - Als extra controle telt het script voor en na alle tests de rijen en
    bekijkt het de testfilms: is er iets blijvend veranderd, dan FAIL.
  - Het draait nooit de echte import en dropt niets. test_import.py doet
    dat wel (01_schema.sql via --init, alleen op imdb_test), daarom draait
    die alleen als je er expliciet om vraagt met --met-import.

Gebruik:
  python tests/run_all.py                 de acht SQL-tests op imdb
  python tests/run_all.py --met-import    ook test_import.py (bouwt imdb_test opnieuw op)

Uitvoer: een regel per test (PASS of FAIL met de reden), een totaal, en
exitcode 1 als er iets faalde.
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

PROJECT_DIR = Path(__file__).resolve().parent.parent
PSQL_PY = "tests/psql.py"
# Hier komt de volledige uitvoer van een test die faalt, om na te lezen.
UITVOER_DIR = Path(tempfile.gettempdir()) / "imdb_run_all"


# ---------------------------------------------------------------------
# Uitvoeren
# ---------------------------------------------------------------------

def draai(*args):
    """Start een Python-script uit het project; geeft (exitcode, uitvoer).

    stdout en stderr komen samen in een stroom, zodat een ERROR van psql
    op de juiste plaats tussen de resultaten staat (zoals met 2>&1).
    """
    omgeving = dict(os.environ, PYTHONIOENCODING="utf-8")
    proces = subprocess.run([sys.executable, *args], cwd=PROJECT_DIR, env=omgeving,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return proces.returncode, proces.stdout.decode("utf-8", errors="replace")


def draai_sql(bestand):
    return draai(PSQL_PY, "-f", f"tests/{bestand}")


# ---------------------------------------------------------------------
# De uitvoer van psql lezen
# ---------------------------------------------------------------------

# Een kop die het testscript zelf met \echo schrijft: "=== ...", "== ..."
# of "--- ...". Een scheidingslijn van een tabel ("-----+----") heeft geen
# spatie na de streepjes en telt dus niet mee.
KOP = re.compile(r"^(={2,}|-{3}) \S")
SCHEIDING = re.compile(r"-+(\+-+)*")
VOET = re.compile(r"\(\d+ rows?\)")


def sectie(uitvoer, begin):
    """De tekst vanaf de kop die met `begin` start tot de volgende kop."""
    regels = uitvoer.splitlines()
    for i, regel in enumerate(regels):
        if KOP.match(regel) and regel.startswith(begin):
            einde = next((j for j in range(i + 1, len(regels)) if KOP.match(regels[j])),
                         len(regels))
            return "\n".join(regels[i:einde])
    raise ValueError(f"sectie {begin!r} niet gevonden in de uitvoer")


def tabellen(tekst):
    """Alle psql-tabellen in de tekst, elk als een lijst van dicts.

    De kolomgrenzen komen uit de scheidingslijn onder de kop: op elke '+'
    staat in de rijen een '|'. Zo breekt een '|' in een waarde niets.
    """
    regels = tekst.splitlines()
    resultaat = []
    for i in range(1, len(regels)):
        if not SCHEIDING.fullmatch(regels[i]):
            continue
        grenzen = [j for j, teken in enumerate(regels[i]) if teken == "+"]

        def knip(regel):
            stukken, start = [], 0
            for grens in grenzen:
                stukken.append(regel[start:grens].strip())
                start = grens + 1
            stukken.append(regel[start:].strip())
            return stukken

        kolommen = knip(regels[i - 1])
        rijen = []
        k = i + 1
        while k < len(regels) and not VOET.fullmatch(regels[k]):
            rijen.append(dict(zip(kolommen, knip(regels[k]))))
            k += 1
        resultaat.append(rijen)
    return resultaat


def tabel(uitvoer, begin, nummer=0):
    """De zoveelste tabel in een sectie."""
    alle = tabellen(sectie(uitvoer, begin))
    if nummer >= len(alle):
        raise ValueError(f"sectie {begin!r} heeft geen tabel nummer {nummer + 1}")
    return alle[nummer]


def waarde(uitvoer, begin, kolom, nummer=0):
    """De waarde in de eerste rij van een tabel in een sectie."""
    rijen = tabel(uitvoer, begin, nummer)
    if not rijen:
        raise ValueError(f"sectie {begin!r}: tabel zonder rijen")
    return rijen[0][kolom]


def fouten_in(tekst):
    """De ERROR-regels van psql, zonder het 'psql:bestand:regel:'-begin."""
    return [regel.split("ERROR:", 1)[1].strip()
            for regel in tekst.splitlines() if "ERROR:" in regel]


def resultaatregel(tekst, verwacht):
    """Staat er een regel als 'UPDATE 1' (de bevestiging van psql)?"""
    return re.search(rf"^{re.escape(verwacht)}$", tekst, re.MULTILINE) is not None


# ---------------------------------------------------------------------
# Beoordelen
# ---------------------------------------------------------------------

class Controle:
    """Verzamelt de eisen van een test; elke eis die faalt, is een reden."""

    def __init__(self):
        self.redenen = []

    def eis(self, voorwaarde, reden):
        if not voorwaarde:
            self.redenen.append(reden)

    def exitcode(self, code):
        self.eis(code == 0, f"exitcode {code} (verwacht 0)")

    def precies_deze_fouten(self, uitvoer, verwacht):
        """Elke verwachte fout komt, in volgorde, en er is geen andere."""
        gekregen = fouten_in(uitvoer)
        ok = len(gekregen) == len(verwacht) and all(
            stuk in fout for stuk, fout in zip(verwacht, gekregen))
        self.eis(ok, f"fouten {gekregen} (verwacht {len(verwacht)}: {verwacht})")

    def fout_in_sectie(self, uitvoer, begin, verwacht):
        fouten = fouten_in(sectie(uitvoer, begin))
        self.eis(any(verwacht in f for f in fouten),
                 f"{begin!r}: verwachtte fout '{verwacht}', kreeg {fouten}")

    def resultaat_in_sectie(self, uitvoer, begin, verwacht):
        self.eis(resultaatregel(sectie(uitvoer, begin), verwacht),
                 f"{begin!r}: verwachtte '{verwacht}'")


# Elke test geeft (samenvatting bij PASS, Controle). Elke eis staat er
# met de reden waarom ze bestaat.

def test_import():
    code, uitvoer = draai("tests/test_import.py")
    c = Controle()
    c.exitcode(code)
    c.eis("GESLAAGD" in uitvoer, "geen 'GESLAAGD' in de uitvoer")
    for regel in uitvoer.splitlines():
        if regel.strip().startswith("FOUT"):
            c.redenen.append(regel.strip())
    return uitvoer, "5 importrondes op de mini-dataset: tellingen, randgevallen, herhaalbaar, foute rating teruggedraaid", c


def test_verify_import():
    code, u = draai_sql("verify_import.sql")
    c = Controle()
    c.exitcode(code)
    # Elke doeltabel is gevuld (rating_audit mag leeg zijn: alleen tests wijzigen ratings).
    leeg = [r["tabel"] for r in tabel(u, "== 1.")
            if r["rijen"] == "0" and r["tabel"] != "rating_audit"]
    c.eis(not leeg, f"lege doeltabellen: {leeg}")
    # Elke foreign key is gevalideerd ...
    fks = tabel(u, "== 2a.")
    c.eis(fks and all(r["convalidated"] == "t" for r in fks),
          "niet elke foreign key is gevalideerd")
    # ... en elke verwijzing is nageteld en heeft 0 ontbrekende ouders.
    telling = tabel(u, "== 2b.")
    c.eis(len(telling) == len(fks), f"{len(telling)} verwijzingen nageteld voor {len(fks)} foreign keys")
    fout = [f"{r['verwijzing']}={r['ontbrekend']}" for r in telling if r["ontbrekend"] != "0"]
    c.eis(not fout, f"ontbrekende rijen: {fout}")
    # Joins over alle tabellen geven de drie voorbeeldfilms.
    records = sectie(u, "== 3.").count("-[ RECORD")
    c.eis(records == 3, f"{records} voorbeeldfilms (verwacht 3)")
    # Dezelfde persoon twee keer in een film bestaat: reden voor PK (title_id, ordering).
    dubbel = int(waarde(u, "== 4.", "combinaties_film_persoon_meer_dan_een_keer"))
    c.eis(dubbel > 0, "geen persoon die twee keer in dezelfde film staat")
    return u, f"{len(fks)} foreign keys gevalideerd, elke verwijzing 0 ontbrekend, alle doeltabellen gevuld", c


def test_triggers():
    code, u = draai_sql("triggers.sql")
    c = Controle()
    c.exitcode(code)
    # Precies de twee geblokkeerde wijzigingen geven een fout, en geen andere.
    c.precies_deze_fouten(u, ["num_votes mag niet dalen", "imdb_tconst mag niet wijzigen"])
    # A1: een echte wijziging geeft een auditrij met de tijd van de transactie.
    c.resultaat_in_sectie(u, "=== A1", "UPDATE 1")
    audit = tabel(u, "=== A1")
    c.eis(len(audit) == 1 and audit[0]["changed_at_is_now"] == "t"
          and audit[0]["old_average_rating"] != audit[0]["new_average_rating"],
          "A1: geen correcte auditrij na de wijziging")
    # A2: een UPDATE die niets verandert, logt niets.
    c.eis(waarde(u, "=== A2", "auditrijen") == "1", "A2: lege update toch gelogd")
    # V1: stemmen mogen stijgen (en worden gelogd).
    c.resultaat_in_sectie(u, "=== V1", "UPDATE 1")
    stemmen_v1 = waarde(u, "=== V1", "num_votes")
    c.eis(waarde(u, "=== V1", "auditrijen", 1) == "2", "V1: stijging niet gelogd")
    # V2: dalen wordt geweigerd; de waarde blijft en er komt geen auditrij bij.
    c.fout_in_sectie(u, "=== V2", "num_votes mag niet dalen")
    c.eis(waarde(u, "=== V2", "num_votes") == stemmen_v1, "V2: num_votes toch gewijzigd")
    c.eis(waarde(u, "=== V2", "auditrijen", 1) == "2", "V2: geweigerde wijziging toch gelogd")
    # T1/T2: een andere kolom van title mag, imdb_tconst niet.
    c.resultaat_in_sectie(u, "=== T1", "UPDATE 1")
    c.fout_in_sectie(u, "=== T2", "imdb_tconst mag niet wijzigen")
    begin = tabellen(sectie(u, "=== Begintoestand"))
    c.eis(waarde(u, "=== T2", "imdb_tconst") == begin[0][0]["imdb_tconst"], "T2: tconst toch gewijzigd")
    # Na de ROLLBACK is alles weer zoals in het begin.
    c.eis(tabellen(sectie(u, "=== Eindtoestand")) == begin, "eindtoestand verschilt van begintoestand")
    return u, "audit logt een wijziging en slaat een lege over; dalende stemmen en nieuwe tconst geweigerd; ROLLBACK herstelt alles", c


def test_sequences():
    code, u = draai_sql("sequences.sql")
    c = Controle()
    c.exitcode(code)
    # Enige verwachte fout: zelf een id meegeven aan een GENERATED ALWAYS-kolom.
    c.precies_deze_fouten(u, ["cannot insert a non-DEFAULT value into column"])
    # I1: de zes eigen sleutels zijn identity-kolommen, ALWAYS, met een eigen teller
    # en zonder DEFAULT (geen nextval meer).
    i1 = tabel(u, "=== I1")
    fout = [r["table_name"] for r in i1
            if r["identity_generation"] != "ALWAYS" or not r["teller"] or r["column_default"]]
    c.eis(len(i1) == 6 and not fout, f"{len(i1)} identity-kolommen (verwacht 6); niet in orde: {fout}")
    # I2: geen enkele teller staat achter op de hoogste id in zijn tabel.
    i2 = tabel(u, "=== I2")
    achter = [r["tabel"] for r in i2 if r["max_id"] and int(r["last_value"]) < int(r["max_id"])]
    c.eis(len(i2) == 6 and not achter, f"teller achter op max(id): {achter}")
    # I3: de geweigerde INSERT heeft niets ingevoegd.
    c.fout_in_sectie(u, "=== I3", "cannot insert a non-DEFAULT value into column")
    c.eis(waarde(u, "=== I3", "genres_met_id_999") == "0", "I3: rij met eigen id toch ingevoegd")
    # I4: TRUNCATE ... RESTART IDENTITY begint terug bij 1; DROP TABLE neemt de teller mee.
    i4 = tabellen(sectie(u, "=== I4"))
    c.eis([r["demo_id"] for r in i4[0]] == ["1", "2", "3"], "I4: eerste ids niet 1, 2, 3")
    c.eis([r["demo_id"] for r in i4[1]] == ["1"], "I4: RESTART IDENTITY begint niet bij 1")
    c.eis(i4[2][0]["teller_bestaat"] == "1" and i4[3][0]["teller_bestaat"] == "0",
          "I4: teller verdwijnt niet mee met de tabel")
    # I5: een teruggedraaide INSERT laat een gat: het tweede nummer is het eerste + 1.
    i5 = tabellen(sectie(u, "=== I5: twee"))
    a, currval, b = int(i5[0][0]["genre_id"]), int(i5[1][0]["currval"]), int(i5[2][0]["genre_id"])
    c.eis(currval == a, "I5: currval is niet het nummer van de INSERT")
    c.eis(b == a + 1, f"I5: tweede nummer {b}, verwacht {a + 1}")
    eind = tabel(u, "=== I5: resultaat")[0]
    genre_max = next(r["max_id"] for r in i2 if r["tabel"] == "genre")
    c.eis(eind["max_id"] == genre_max and int(eind["last_value"]) == b,
          "I5: rijen niet teruggedraaid of teller niet verder geteld")
    return u, f"{len(i1)} identity-kolommen (ALWAYS); eigen id geweigerd; RESTART IDENTITY begint bij 1; teruggedraaide INSERTs lieten gat {a}-{b}", c


def test_security():
    code, u = draai_sql("security.sql")
    c = Controle()
    c.exitcode(code)
    # Elk geweigerd statement faalt met "permission denied", en verder faalt niets.
    c.precies_deze_fouten(u, ["permission denied for table title",
                              "permission denied for table title",
                              "permission denied for table rating",
                              "permission denied for table rating_audit",
                              "permission denied to create role"])
    # app_read: SET ROLE werkt; de view mag, de tabel niet.
    c.eis(waarde(u, "=== app_read", "current_user") == "app_read", "SET ROLE app_read werkt niet")
    c.eis(len(tabel(u, "--- app_read, mag")) == 1, "app_read leest geen rij uit de view")
    c.fout_in_sectie(u, "--- app_read, geweigerd", "permission denied for table title")
    # Een view draait met de rechten van zijn eigenaar; met security_invoker niet meer.
    c.eis(waarde(u, "=== bewijs", "viewowner") == "imdb_owner", "view niet van imdb_owner")
    c.fout_in_sectie(u, "=== bewijs", "permission denied for table title")
    # editor: kolomrecht op rating; de audittrigger schrijft voor hem (SECURITY DEFINER).
    c.resultaat_in_sectie(u, "--- editor, mag", "UPDATE 1")
    c.eis(len(tabel(u, "--- editor, mag")) == 1, "geen auditrij na de UPDATE van editor")
    c.fout_in_sectie(u, "--- editor, geweigerd: een andere kolom", "permission denied for table rating")
    c.fout_in_sectie(u, "--- editor, geweigerd: zelf", "permission denied for table rating_audit")
    # dba: alles in de databank, geen serverbeheer.
    c.resultaat_in_sectie(u, "--- dba, mag", "UPDATE 1")
    c.fout_in_sectie(u, "--- dba, geweigerd", "permission denied to create role")
    # Loginrollen erven de rechten van hun groep; PUBLIC heeft niets.
    verwacht = {
        "app_user":    "t t f f f f",
        "editor_user": "t t t t f f",
        "admin_user":  "t t t t t t",
        "public":      "f f f f f f",
    }
    kolommen = ["connect", "select_view", "select_title", "upd_num_votes", "upd_title_id", "insert_audit"]
    gekregen = {r["rol"]: " ".join(r[k] for k in kolommen) for r in tabel(u, "=== rechten per loginrol")}
    c.eis(gekregen == verwacht, f"rechten per loginrol {gekregen}")
    # Na de ROLLBACK: geen auditrij, titel niet gewijzigd door dba.
    eind = tabel(u, "=== eindtoestand")[0]
    c.eis(eind["auditrijen"] == "0" and eind["primary_title"] == "Inception",
          f"eindtoestand niet hersteld: {eind}")
    return u, "per rol het toegelaten statement gelukt en elk geweigerd statement 'permission denied'; loginrollen erven correct", c


def test_rls():
    code, u = draai_sql("rls.sql")
    c = Controle()
    c.exitcode(code)
    # Enige fout: de GRANT-tegenproef (kolom zonder kolomrecht).
    c.precies_deze_fouten(u, ["permission denied for table rating"])
    # RLS staat aan (zonder FORCE) en de vier policies bestaan.
    status = tabel(u, "=== RLS staat aan")[0]
    c.eis(status["rls"] == "t" and status["force"] == "f", f"RLS-status {status}")
    c.eis("(4 rows)" in sectie(u, "=== RLS staat aan"), "niet precies 4 policies op rating")
    # junior_editor leest alles, wijzigt een recente film (1) en geen oude (0, geen fout).
    begin = {r["primary_title"]: (r["average_rating"], r["num_votes"])
             for r in tabel(u, "--- junior_editor, mag: alle ratings lezen")}
    c.eis(len(begin) == 2, "junior_editor ziet niet beide testfilms")
    c.resultaat_in_sectie(u, "--- junior_editor, mag: rating van een recente film", "UPDATE 1")
    c.resultaat_in_sectie(u, "--- junior_editor, oude film", "UPDATE 0")
    c.eis(not fouten_in(sectie(u, "--- junior_editor, oude film")), "oude film gaf een fout in plaats van UPDATE 0")
    c.fout_in_sectie(u, "--- junior_editor, tegenproef", "permission denied for table rating")
    # Alleen de recente film is gewijzigd, met een auditrij.
    na = {r["primary_title"]: (r["average_rating"], r["num_votes"])
          for r in tabel(u, "--- resultaat van junior_editor")}
    gewijzigd = sorted(t for t in begin if na.get(t) != begin[t])
    # De recente film kiest rls.sql zelf (meeste stemmen, lopend of vorig jaar).
    gekozen = tabel(u, "=== gekozen recente film")
    c.eis(len(gekozen) == 1, "geen recente film met een rating gevonden (data te oud voor deze test)")
    recent = [r["recent_titel"] for r in gekozen]
    c.eis(gewijzigd == recent, f"gewijzigde films na junior_editor: {gewijzigd}, verwacht {recent}")
    c.eis(len(tabel(u, "--- resultaat van junior_editor", 1)) == 1, "niet precies 1 auditrij")
    # Default deny: GRANT zonder policy ziet 0 rijen.
    c.eis(waarde(u, "=== default deny", "zichtbare_ratings") == "0", "default deny: rijen zichtbaar zonder policy")
    # editor en dba werken zoals voor RLS; app_read ziet via de view alles.
    c.resultaat_in_sectie(u, "=== editor:", "UPDATE 1")
    c.resultaat_in_sectie(u, "=== dba:", "UPDATE 1")
    view = tabel(u, "=== app_read: via de view")
    c.eis(len(view) == 2 and all(r["average_rating"] for r in view), "app_read ziet niet beide ratings via de view")
    # Na de ROLLBACK: dezelfde waarden als in het begin, 0 auditrijen.
    eind = tabel(u, "=== eindtoestand")
    c.eis({r["primary_title"]: (r["average_rating"], r["num_votes"]) for r in eind} == begin
          and all(r["auditrijen"] == "0" for r in eind), "eindtoestand verschilt van begin")
    return u, "junior_editor: UPDATE 1 op recente film, UPDATE 0 op oude; default deny 0 rijen; editor, dba en view ongewijzigd", c


def test_privileges():
    code, u = draai_sql("privileges.sql")
    c = Controle()
    c.exitcode(code)
    rechten = tabel(u, "=== 1.")
    # PUBLIC heeft nergens een recht.
    c.eis(not [r for r in rechten if r["wie"] == "PUBLIC"], "PUBLIC heeft nog rechten")
    # app_read: alleen verbinden, SELECT op de views en EXECUTE op
    # search_films; op geen enkele tabel en geen andere functie.
    app = [r for r in rechten if r["wie"] == "app_read"]
    vreemd = [r["object"] for r in app
              if r["soort"] not in ("database", "schema")
              and not (r["soort"] == "view" and r["rechten"] == "SELECT")
              and not (r["soort"] == "functie" and r["object"] == "search_films()" and r["rechten"] == "EXECUTE")]
    c.eis(not vreemd, f"app_read heeft meer dan SELECT op views en EXECUTE op search_films: {vreemd}")
    c.eis(any(r["object"] == "search_films()" for r in app), "app_read mag search_films niet uitvoeren")
    views = sum(1 for r in app if r["soort"] == "view")
    # editor en junior_editor: UPDATE alleen op de twee kolommen van rating,
    # en nergens INSERT, DELETE of TRUNCATE.
    toegelaten = {"rating.average_rating", "rating.num_votes"}
    for rol in ("editor", "junior_editor"):
        eigen = [r for r in rechten if r["wie"] == rol]
        c.eis(eigen, f"{rol} heeft geen rechten")
        upd = {r["object"] for r in eigen if "UPDATE" in r["rechten"]}
        c.eis(upd == toegelaten, f"{rol} UPDATE op {sorted(upd)}")
        c.eis(not [r for r in eigen if re.search(r"INSERT|DELETE|TRUNCATE", r["rechten"])],
              f"{rol} heeft INSERT, DELETE of TRUNCATE")
    junior_tabellen = {r["object"] for r in rechten if r["wie"] == "junior_editor" and r["soort"] == "tabel"}
    c.eis(junior_tabellen == {"rating", "title"}, f"junior_editor leest tabellen {sorted(junior_tabellen)}")
    # Lidmaatschap: nooit ADMIN; imdb_owner alleen SET (geen INHERIT);
    # elke groep heeft een loginrol die de rechten erft.
    leden = tabel(u, "=== 2.")
    c.eis(all(r["admin"] == "f" for r in leden), "een lidmaatschap heeft ADMIN OPTION")
    owner = [r for r in leden if r["lid"] == "imdb_owner"]
    c.eis(len(owner) == 4 and all(r["inherit"] == "f" and r["set"] == "t" for r in owner),
          "imdb_owner niet in alle 4 groepen met INHERIT f, SET t")
    zonder_login = [r["rol"] for r in owner
                    if not any(l["rol"] == r["rol"] and l["lid"] != "imdb_owner" and l["inherit"] == "t" for l in leden)]
    c.eis(not zonder_login, f"groep zonder erfende loginrol: {zonder_login}")
    # Standaardrechten: nieuwe tabellen voor editor leesbaar, niets automatisch voor app_read.
    standaard = " ".join(r["acl"] for r in tabel(u, "=== 3."))
    c.eis("editor=r/" in standaard and "app_read" not in standaard,
          f"standaardrechten {standaard}")
    return u, f"PUBLIC niets; app_read alleen {views} views en search_films; UPDATE alleen op 2 kolommen van rating; imdb_owner overal SET zonder INHERIT", c


def test_views():
    code, u = draai_sql("views.sql")
    c = Controle()
    c.exitcode(code)   # views.sql stopt bij de eerste fout (ON_ERROR_STOP)
    # Elke view geeft rijen voor de voorbeeldqueries.
    for begin in ("=== T1", "=== T2", "=== F1", "=== F2", "=== F3", "=== D2"):
        c.eis(len(tabel(u, begin)) >= 1, f"{begin}: geen rijen")
    c.eis("-[ RECORD 1 ]" in sectie(u, "=== D1"), "D1: geen detailrij voor Inception")
    # v_top_films_per_genre respecteert de stemmengrens.
    c.eis(waarde(u, "=== T3", "films_onder_grens") == "0", "T3: films onder de stemmengrens")
    # v_film_detail heeft precies een rij per film.
    d3 = tabel(u, "=== D3")[0]
    c.eis(d3["films_in_title"] == d3["rijen_in_view"],
          f"D3: {d3['rijen_in_view']} rijen in de view voor {d3['films_in_title']} films")
    return u, "alle drie views geven rijen; stemmengrens gerespecteerd; een rij per film in v_film_detail", c


def test_search_sync():
    code, u = draai_sql("search_sync.sql")
    c = Controle()
    c.exitcode(code)
    # Enige fouten: app_read mag film_search niet lezen en niet synchroniseren.
    c.precies_deze_fouten(u, ["permission denied for table film_search",
                              "permission denied for function refresh_film_search"])
    # Begin: een zoekrij per film en geen drift (volledige vergelijking met de bron).
    begin = tabel(u, "=== Begintoestand")[0]
    c.eis(begin["zoekrijen"] == begin["films"], f"begin: {begin['zoekrijen']} zoekrijen voor {begin['films']} films")
    c.eis(begin["drift"] == "0", f"begin: drift {begin['drift']}")
    inception_begin = tabel(u, "=== Begintoestand", 1)
    # S1: search_films sorteert op rang, dan meeste stemmen (zonder rating laatst).
    s1 = tabellen(sectie(u, "=== S1"))
    volgorde = s1[0][0]
    c.eis(volgorde["rang_stijgt"] == "0" and volgorde["stemmen_fout"] == "0",
          f"S1: volgorde fout (rang_stijgt {volgorde['rang_stijgt']}, stemmen_fout {volgorde['stemmen_fout']})")
    c.eis(0 < int(volgorde["zonder_rating"]) < int(volgorde["treffers"]),
          "S1: niet zowel films met als zonder rating bij de treffers, de controle bewijst dan niets")
    groep = [int(r["num_votes"]) for r in s1[1] if r["num_votes"]]
    c.eis(len(groep) >= 2 and groep == sorted(groep, reverse=True),
          f"S1: films met dezelfde rang als Inception niet op stemmen gesorteerd: {groep}")
    # P1: een nieuwe naam staat in elke film van de persoon, de oude nergens meer als acteur.
    p1 = tabellen(sectie(u, "=== P1"))
    c.eis(p1[0][0]["treffers_hernoemd"] == "0", "P1: nieuwe naam al gevonden voor de wijziging")
    na = p1[2][0]
    c.eis(int(na["treffers_hernoemd"]) > 0 and na["treffers_hernoemd"] == na["verwacht"],
          f"P1: {na['treffers_hernoemd']} treffers, verwacht {na['verwacht']}")
    c.eis(na["oude_naam_bij_acteurs"] == "0", "P1: oude naam nog bij de acteurs")
    c.eis("Leonardo Hernoemd" in p1[3][0]["actors"], "P1: nieuwe naam niet in de rij van Inception")
    # A1-A3: acteur toevoegen, verhuizen (oude en nieuwe film), verwijderen.
    a1 = tabellen(sectie(u, "=== A1"))
    c.eis("Zoekmans" not in a1[0][0]["actors"] and "Zoekmans" in a1[2][0]["actors"],
          "A1: Zoekmans niet toegevoegd aan Antichrist")
    c.eis([r["title_id"] for r in a1[3]] == ["31171"], "A1: zoeken vindt Antichrist niet")
    a2 = {r["title_id"]: r["actors"] for r in tabellen(sectie(u, "=== A2"))[1]}
    c.eis("Zoekmans" not in a2.get("31171", "") and "Zoekmans" in a2.get("178383", ""),
          "A2: verhuizing niet in beide films verwerkt")
    c.eis([r["title_id"] for r in tabellen(sectie(u, "=== A2"))[2]] == ["178383"], "A2: zoeken vindt Creep niet")
    a3 = tabellen(sectie(u, "=== A3"))
    c.eis("Zoekmans" not in a3[0][0]["actors"] and a3[1][0]["treffers_zoekmans"] == "0",
          "A3: verwijderde acteur nog in film_search")
    # T1/T2: titel en originele titel.
    t1 = tabellen(sectie(u, "=== T1"))
    c.eis(t1[0][0]["treffers_titeltest"] == "0" and t1[1][0]["primary_title"] == "Inception Titeltest"
          and [r["title_id"] for r in t1[2]] == ["86933"], "T1: nieuwe titel niet gesynchroniseerd")
    t2 = tabellen(sectie(u, "=== T2"))
    c.eis(t2[0][0]["inception_bij_origen"] == "0" and t2[1][0]["original_title"] == "Origen"
          and t2[2][0]["inception_bij_origen"] == "1", "T2: originele titel niet gesynchroniseerd")
    # G1/G2: genre toevoegen en weghalen, genre hernoemen.
    g1 = tabellen(sectie(u, "=== G1"))
    c.eis("Western" not in g1[0][0]["genres"] and "Western" in g1[1][0]["genres"]
          and g1[2][0]["genres"] == g1[0][0]["genres"], "G1: genre niet toegevoegd en weer weggehaald")
    g2 = tabellen(sectie(u, "=== G2"))
    c.eis(g2[0][0]["treffers_spelshow"] == "0" and int(g2[1][0]["films_met_genre"]) > 0
          and g2[1][0]["treffers_spelshow"] == g2[1][0]["films_met_genre"], "G2: hernoemd genre niet in alle films")
    # F1: film verwijderen neemt de zoekrij mee.
    f1 = tabellen(sectie(u, "=== F1"))
    c.eis(len(f1[0]) == 1 and f1[1][0]["zoekrijen_a_thin_life"] == "0", "F1: zoekrij blijft na het verwijderen")
    # D1: een wijziging door dba synchroniseert ook.
    c.resultaat_in_sectie(u, "=== D1", "UPDATE 1")
    d1 = tabellen(sectie(u, "=== D1"))
    c.eis(d1[1][0]["directors"] == "Christopher Dbatest", "D1: wijziging door dba niet in film_search")
    c.eis(int(d1[2][0]["treffers_dbatest"]) > 0 and d1[2][0]["treffers_dbatest"] == d1[2][0]["verwacht"],
          "D1: niet elke film van de persoon gesynchroniseerd")
    # R1: app_read mag zoeken, maar film_search niet lezen of synchroniseren.
    c.eis(len(tabel(u, "=== R1")) >= 1, "R1: app_read vindt niets met search_films")
    c.fout_in_sectie(u, "=== R1", "permission denied for table film_search")
    c.fout_in_sectie(u, "=== R1", "permission denied for function refresh_film_search")
    # Na alle wijzigingen (nog voor de ROLLBACK): geen drift in de geraakte films.
    controle = tabel(u, "=== Controle")[0]
    c.eis(int(controle["geraakte_films"]) > 0 and controle["drift"] == "0",
          f"drift {controle['drift']} in {controle['geraakte_films']} geraakte films")
    # Na de ROLLBACK: zoals in het begin.
    eind = tabellen(sectie(u, "=== Eindtoestand"))
    c.eis(eind[0][0]["zoekrijen"] == begin["films"] and eind[0][0]["films"] == begin["films"],
          "eindtoestand: aantal zoekrijen of films verschilt van het begin")
    c.eis(eind[1] == inception_begin, "eindtoestand: rij van Inception verschilt van het begin")
    c.eis(eind[2][0]["treffers_testnamen"] == "0", "eindtoestand: testnamen nog vindbaar")
    return u, (f"geen drift ({begin['zoekrijen']} rijen); volgorde rang + stemmen; naam, acteur (toevoegen, verhuizen, weg), titel, "
               f"genre en verwijderde film gesynchroniseerd; ook door dba; app_read alleen zoeken"), c


# ---------------------------------------------------------------------
# Data voor en na: is er blijvend iets veranderd?
# ---------------------------------------------------------------------

MOMENTOPNAME_SQL = """
SELECT (SELECT count(*) FROM title), (SELECT count(*) FROM rating),
       (SELECT count(*) FROM rating_audit), (SELECT count(*) FROM genre),
       (SELECT count(*) FROM title_genre), (SELECT count(*) FROM person),
       (SELECT count(*) FROM profession), (SELECT count(*) FROM person_profession),
       (SELECT count(*) FROM role_category), (SELECT count(*) FROM title_principal),
       (SELECT count(*) FROM film_search),
       (SELECT sum(num_votes) FROM rating), (SELECT sum(average_rating) FROM rating),
       (SELECT string_agg(t.imdb_tconst || ' ' || t.primary_title || ' '
                          || r.average_rating || ' ' || r.num_votes, '; ' ORDER BY t.title_id)
        FROM title t JOIN rating r USING (title_id)
        WHERE t.title_id = 86933
           OR t.title_id = (SELECT r2.title_id FROM rating r2 JOIN title t2 USING (title_id)
                            WHERE t2.start_year >= extract(year FROM current_date) - 1
                            ORDER BY r2.num_votes DESC, r2.title_id LIMIT 1))
"""


def momentopname():
    """Rijen per tabel, som van scores en stemmen, en de twee testfilms."""
    code, uitvoer = draai(PSQL_PY, "-A", "-t", "-c", MOMENTOPNAME_SQL)
    if code != 0:
        raise RuntimeError(f"momentopname mislukt: {uitvoer.strip()}")
    return uitvoer.strip()


# ---------------------------------------------------------------------
# Hoofdprogramma
# ---------------------------------------------------------------------

SQL_TESTS = [
    ("verify_import.sql", test_verify_import),
    ("triggers.sql", test_triggers),
    ("sequences.sql", test_sequences),
    ("security.sql", test_security),
    ("rls.sql", test_rls),
    ("privileges.sql", test_privileges),
    ("views.sql", test_views),
    ("search_sync.sql", test_search_sync),
]


def main(argv):
    parser = argparse.ArgumentParser(description="Regressierun over alle tests.")
    parser.add_argument("--met-import", action="store_true",
                        help="ook test_import.py (bouwt imdb_test opnieuw op met 01_schema.sql)")
    args = parser.parse_args(argv)

    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")

    tests = ([("test_import.py", test_import)] if args.met_import else []) + SQL_TESTS
    print("Regressierun IMDb-filmdatabank"
          + ("" if args.met_import else " (test_import.py overgeslagen: gebruik --met-import)"))

    resultaten = []   # (naam, geslaagd)
    breedte = max(len(naam) for naam, _ in tests) + 2

    def meld(naam, geslaagd, tekst, seconden=None):
        duur = "" if seconden is None else f" ({seconden:.1f} s)"
        print(f"{'PASS' if geslaagd else 'FAIL'}  {naam:<{breedte}}{tekst}{duur}", flush=True)
        resultaten.append((naam, geslaagd))

    voor = momentopname()

    for naam, test in tests:
        start = time.perf_counter()
        uitvoer = ""
        try:
            uitvoer, samenvatting, controle = test()
            geslaagd, tekst = not controle.redenen, None
            tekst = samenvatting if geslaagd else "; ".join(controle.redenen)
        except Exception as fout:   # uitvoer niet zoals verwacht (sectie of kolom ontbreekt)
            geslaagd, tekst = False, f"uitvoer niet te lezen: {fout}"
        if not geslaagd:
            UITVOER_DIR.mkdir(exist_ok=True)
            pad = UITVOER_DIR / f"{naam}.txt"
            pad.write_text(uitvoer, encoding="utf-8")
            tekst += f" [volledige uitvoer: {pad}]"
        meld(naam, geslaagd, tekst, time.perf_counter() - start)

    na = momentopname()
    meld("data ongewijzigd", voor == na,
         "rijen per tabel, som van scores en stemmen en de testfilms gelijk voor en na"
         if voor == na else f"voor: {voor} | na: {na}")

    geslaagd = sum(1 for _, ok in resultaten if ok)
    gefaald = len(resultaten) - geslaagd
    print(f"\nTotaal: {geslaagd} PASS, {gefaald} FAIL")
    return 1 if gefaald else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
