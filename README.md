# IMDb-filmdatabank

Een filmcatalogus in PostgreSQL, gebouwd op de [IMDb Non-Commercial Datasets](https://datasets.imdbws.com/) (alleen films). De ruwe IMDb-bestanden worden ongewijzigd in staging-tabellen geladen en daarna genormaliseerd naar een relationeel model. Daarbovenop: indexen, views, triggers, rollen en rechten met row-level security, een platte zoektabel die met triggers gesynchroniseerd blijft, een regressietest en een kleine demowebsite.

Schoolproject voor het vak Data Management (EhB).

## Inhoud van de repository

| Pad | Wat |
|---|---|
| `01_schema.sql` | staging-tabellen (UNLOGGED, alleen tekst) en de tien doeltabellen met identity-kolommen als sleutel, primary keys, foreign keys en constraints |
| `import_imdb.py` | de importer: laadt de IMDb-bestanden met COPY in staging, kiest de films vanaf een startjaar en normaliseert ze naar de doeltabellen |
| `02_indexes.sql` | extra indexen (B-tree op `lower(...)`, trigram-GIN op titels, indexen op foreign keys) |
| `03_views.sql` | drie views: top films per genre, filmografie, filmdetail |
| `04_triggers.sql` | triggers op `rating` en `title`: auditlog, bewaker op het aantal stemmen, slot op de IMDb-code |
| `05_roles.sql` | groepsrollen en loginrollen (moet als `postgres` draaien) |
| `05_security.sql` | alle GRANTs en REVOKEs |
| `05b_rls.sql` | row-level security op `rating` |
| `06_search.sql` | zoektabel `film_search` met tsvector en GIN-index, de functies `refresh_film_search`, `rebuild_film_search` en `search_films`, en de synchronisatie-triggers |
| `07_comments.sql` | beschrijving van elke tabel en kolom in de databank zelf (`COMMENT ON`) |
| `docs/` | `werkstuk.md` (het verslag), `data_dictionary.md` (gemaakt uit de systeemcatalogus met `tests/data_dictionary.sql`) en `ddl_export.sql` (de structuur zonder data, gemaakt met `tests/ddl_export.py`) |
| `tests/` | testscripts, meetscripts en `run_all.py` (de regressierun); `tests/psql.py` start psql met de connectie uit `.env`; `tests/fixtures/` is een mini-dataset voor de importertest |
| `results/` | bewaarde uitvoer van tests en metingen, per onderwerp (`indexes/`, `views/`, `triggers/`, `security/`, `search/`), de logs van de import, en `benchmark/` met de eindmeting |
| `demo/` | demowebsite in Flask: per databankconcept een pagina die de SQL, de rol, het resultaat en de tijd toont |
| `requirements.txt` | Python-pakketten (Flask en psycopg) |
| `.env.example` | voorbeeld van het bestand `.env` met de connecties |
| `data/` | (niet in de repository) de gedownloade IMDb-bestanden |

## Wat je nodig hebt

- PostgreSQL 17 (gebouwd en getest met 17.12), met `psql` in het PATH.
- Python 3 (getest met 3.12) en de pakketten uit `requirements.txt`:
  ```
  python -m pip install -r requirements.txt
  ```
- Vier IMDb-bestanden van https://datasets.imdbws.com/ in de map `data/`: `title.basics.tsv.gz`, `title.ratings.tsv.gz`, `name.basics.tsv.gz` en `title.principals.tsv.gz`.
- Schijfruimte: met films vanaf 2000 zijn de staging-tabellen ongeveer 10 GB en de doeltabellen 834 MB (`results/tabelgroottes_minyear2000.txt`).

## Databank en connecties

Als `postgres`, eenmalig: een eigenaar en twee databanken (`imdb` voor de echte data, `imdb_test` voor de importertest).

```sql
CREATE ROLE imdb_owner LOGIN;
\password imdb_owner
CREATE DATABASE imdb      OWNER imdb_owner ENCODING 'UTF8';
CREATE DATABASE imdb_test OWNER imdb_owner ENCODING 'UTF8';
```

Kopieer `.env.example` naar `.env` en vul de wachtwoorden in. `IMDB_DSN` is de connectie van `imdb_owner`; de vier `DEMO_DSN_*`-regels zijn alleen nodig voor de demowebsite. `.env` en `data/` worden nooit gecommit.

## Volgorde van de scripts

Op een lege databank, vanuit de projectmap:

1. Schema en import (voert eerst `01_schema.sql` uit, dat alle tabellen opnieuw aanmaakt):
   ```
   python import_imdb.py --init --min-year 2000
   ```
   Een andere subset op dezelfde staging: `python import_imdb.py --skip-staging --min-year 2015`.
2. Indexen, views en triggers, als `imdb_owner`:
   ```
   python tests/psql.py -f 02_indexes.sql
   python tests/psql.py -1 -f 03_views.sql
   python tests/psql.py -1 -f 04_triggers.sql
   ```
3. Rollen, als `postgres`:
   ```
   psql -X -v ON_ERROR_STOP=1 -h localhost -p 5432 -U postgres -d imdb -f 05_roles.sql
   ```
   De loginrollen krijgen nog geen wachtwoord. Zet dat als `postgres`, per rol: `\password app_user`, `\password editor_user`, `\password junior_user`, `\password admin_user`.
4. Rechten, row-level security en de zoektabel, als `imdb_owner`:
   ```
   python tests/psql.py -1 -f 05_security.sql
   python tests/psql.py -1 -f 05b_rls.sql
   python tests/psql.py -1 -f 06_search.sql
   python tests/psql.py -1 -f 07_comments.sql
   ```

`01_schema.sql` dropt alle tabellen (ook `film_search`). Draai na een nieuwe `--init` daarom 02 tot en met 07 opnieuw. Bestaat `film_search` al, dan vult de importer ze op het einde zelf opnieuw.

De data dictionary opnieuw maken (na een wijziging aan het schema of aan `07_comments.sql`):

```
python tests/psql.py -f tests/data_dictionary.sql -o docs/data_dictionary.md
```

De export van de structuur opnieuw maken (`pg_dump --schema-only`):

```
python tests/ddl_export.py
```

## Tests

Alle tests in een keer, met PASS of FAIL per test en exitcode 1 als er iets faalt:

```
python tests/run_all.py
```

Dat draait de controle van de import, de triggers, de identity-kolommen, de rechten, de row-level security, de rechten uit de catalogus, de views en de synchronisatie van de zoektabel. Wat data wijzigt, gebeurt in een transactie met ROLLBACK, en het script controleert op het einde dat de data ongewijzigd is. Alleen de tellers van de identity-kolommen lopen door.

```
python tests/run_all.py --met-import
```

draait daarnaast de importertest op de mini-dataset. Die bouwt `imdb_test` opnieuw op (`--init`) en raakt `imdb` niet.

Een losse test: `python tests/psql.py -f tests/triggers.sql` (en zo voor de andere scripts in `tests/`).

## Metingen

Alle prestatiemetingen in een keer, op de huidige databank:

```
python tests/benchmark.py
```

Per geval een opwarmrun en vijf gemeten runs met `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`; de mediaan telt. Alles wat data of indexen wijzigt, wordt teruggedraaid. Uitvoer in `results/benchmark/`: `benchmark.csv` (elke run), `benchmark.md` (omgeving, groottes, medianen, vergelijking en conclusies) en `plans/` (het plan van de mediaanrun per geval). Drie runs op de computer van de auteur duurden 145 tot 157 seconden.

## Demowebsite

```
python demo/app.py
```

Open daarna http://127.0.0.1:5000. De site verbindt per demo met een van de vier loginrollen (nooit als eigenaar), geeft elke waarde uit een formulier als parameter mee en draait alles in een transactie met ROLLBACK. Controleren of elke pagina werkt:

```
python demo/smoke_test.py
```

Werkt de site niet, dan bevat `tests/demo_fallback.sql` dezelfde demo's als gewone SQL: `python tests/psql.py -f tests/demo_fallback.sql`. Installeren en de connecties van de site staan in `demo/README.md`.
