"""
smoke_test.py - vraagt elke pagina van de demosite op met de testclient van
Flask, met een realistische invoer per formulier, en drukt PASS of FAIL af.

Een pagina faalt bij:
  - een andere status dan 200, of een Python-fout;
  - een verbinding die niet lukt (klasse verbindingsfout of rol-fout);
  - een stap die een fout gaf terwijl ze moest lukken (onverwachte-fout),
    of die lukte terwijl de demo een fout wilde tonen (onverwacht-gelukt).
Een fout van PostgreSQL die de pagina wil tonen (bv. "permission denied"),
is dus GEEN fout van de test.

Alles wat de pagina's wijzigen, draait in een transactie met ROLLBACK.

Gebruik (vanuit de projectmap):  python demo/smoke_test.py
"""

import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from app import app  # noqa: E402

app.config["PROPAGATE_EXCEPTIONS"] = True     # een Python-fout komt hier boven

FORM_TRIGGERS = {"tconst": "tt1375666", "score": "9.0", "nieuwe_tconst": "tt9999999"}

# (methode, pad, formulier, moet een demo tonen, tekst die erin moet staan)
PAGINAS = [
    ("GET", "/", None, False, []),
    ("GET", "/indexen?query=q5", None, True,
     ["Seq Scan", "Index Scan", "Alle films van Christopher Nolan: plan met indexen",
      'class="vergelijking"']),
    ("GET", "/views?genre=Animation&film=Inception&persoon=Christopher+Nolan", None, True,
     ["Top 10 van het genre Animation", "Details van de film Inception via de view",
      "De film Inception rechtstreeks uit de tabel title", "Filmografie van Christopher Nolan",
      "Verwacht: PostgreSQL weigert dit", "permission denied for table title"]),
    ("GET", "/triggers", None, False, []),
    ("POST", "/triggers", {**FORM_TRIGGERS, "actie": "score"}, True,
     ["UPDATE 1", "Score van Inception wordt 9.0"]),
    ("POST", "/triggers", {**FORM_TRIGGERS, "actie": "stemmen"}, True,
     ["num_votes mag niet dalen", "Stemmen van Inception verlagen met 1000"]),
    ("POST", "/triggers", {**FORM_TRIGGERS, "actie": "tconst"}, True,
     ["imdb_tconst mag niet wijzigen", "IMDb-code van Inception wijzigen naar tt9999999"]),
    ("POST", "/rechten", {"rol": "app"}, True,
     ["permission denied for table film_search", "Overzicht voor app_user", 'class="overzicht"']),
    ("POST", "/rechten", {"rol": "editor"}, True, ["permission denied for table rating_audit"]),
    ("POST", "/rechten", {"rol": "junior"}, True, ["UPDATE 1", "UPDATE 0"]),
    ("POST", "/rechten", {"rol": "admin"}, True, ["permission denied to create role"]),
    ("GET", "/zoeken?q=washington", None, True,
     ["Zoeken op &#39;washington&#39; via de zoektabel", "treffers, de beste 20 getoond",
      'class="vergelijking"']),
    ("GET", "/sync", None, False, []),
    ("POST", "/sync", {"actie": "naam", "naam": "Leonardo Hernoemd"}, True,
     ["Leonardo DiCaprio heet nu Leonardo Hernoemd", "Na de ROLLBACK", "<mark>Leonardo Hernoemd</mark>"]),
    ("POST", "/sync", {"actie": "titel", "titel": "Inception Titeltest"}, True,
     ["Inception heet nu Inception Titeltest", "Na de ROLLBACK", "<mark>Inception Titeltest</mark>"]),
]

PROBLEEMKLASSEN = ["verbindingsfout", "rol-fout", "onverwachte-fout", "onverwacht-gelukt"]


def tekst_van(html, klasse):
    """De tekst van het eerste element met deze klasse, zonder HTML-tags."""
    m = re.search(rf'class="[^"]*\b{klasse}\b[^"]*"[^>]*>(.*?)</', html, re.S)
    return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", m.group(1))).strip()[:160] if m else ""


def test_pagina(client, methode, pad, formulier, moet_demo, moet_bevatten):
    try:
        antwoord = client.post(pad, data=formulier) if methode == "POST" else client.get(pad)
    except Exception as fout:                 # Python-fout in de pagina
        return f"Python-fout: {type(fout).__name__}: {fout}"
    if antwoord.status_code != 200:
        return f"status {antwoord.status_code}"
    html = antwoord.get_data(as_text=True)
    for klasse in PROBLEEMKLASSEN:
        if f'{klasse}' in html and re.search(rf'class="[^"]*\b{klasse}\b', html):
            return f"{klasse}: {tekst_van(html, klasse)}"
    if moet_demo and 'class="stap"' not in html:
        return "geen enkele stap uitgevoerd"
    ontbreekt = [t for t in moet_bevatten if t not in html]
    if ontbreekt:
        return f"ontbreekt in de pagina: {ontbreekt}"
    return None


def main():
    client = app.test_client()
    gefaald = 0
    for methode, pad, formulier, moet_demo, moet_bevatten in PAGINAS:
        begin = time.perf_counter()
        fout = test_pagina(client, methode, pad, formulier, moet_demo, moet_bevatten)
        extra = f" {formulier}" if formulier else ""
        duur = time.perf_counter() - begin
        if fout:
            gefaald += 1
            print(f"FAIL  {methode:4} {pad}{extra}: {fout} ({duur:.1f} s)")
        else:
            print(f"PASS  {methode:4} {pad}{extra} ({duur:.1f} s)")
    print(f"\nTotaal: {len(PAGINAS) - gefaald} PASS, {gefaald} FAIL")
    return 1 if gefaald else 0


if __name__ == "__main__":
    sys.exit(main())
