# Demowebsite IMDb-filmdatabank

Een kleine Flask-site die tijdens de verdediging per databankconcept een demo toont: de SQL die draait, de rol die ze uitvoert, het resultaat of de foutmelding, en de tijd. De site heeft geen eigen databanklogica en alles wat data wijzigt, wordt teruggedraaid.

## Installeren

Vanuit de projectmap:

```
python -m pip install -r requirements.txt
```

Dat installeert Flask en psycopg (dezelfde versie als de importer).

## Verbindingen in .env

De site verbindt met vier loginrollen, nooit als `imdb_owner` of `postgres`. Zet deze vier regels in `.env` in de projectmap (zie ook `.env.example`), met je eigen wachtwoorden:

```
DEMO_DSN_APP=host=localhost port=5432 dbname=imdb user=app_user password=...
DEMO_DSN_EDITOR=host=localhost port=5432 dbname=imdb user=editor_user password=...
DEMO_DSN_JUNIOR=host=localhost port=5432 dbname=imdb user=junior_user password=...
DEMO_DSN_ADMIN=host=localhost port=5432 dbname=imdb user=admin_user password=...
```

Heeft een rol nog geen wachtwoord, zet het dan als postgres (het wordt twee keer gevraagd en versleuteld verstuurd):

```
psql -X -h localhost -U postgres -d imdb -c "\password app_user"
psql -X -h localhost -U postgres -d imdb -c "\password editor_user"
psql -X -h localhost -U postgres -d imdb -c "\password junior_user"
psql -X -h localhost -U postgres -d imdb -c "\password admin_user"
```

Ontbreekt een regel of lukt het inloggen niet, dan zegt de startpagina welke; de andere pagina's blijven werken.

## Starten

```
python demo/app.py
```

Open daarna http://127.0.0.1:5000. De site luistert alleen op deze computer (127.0.0.1) en draait zonder debugmodus. Stoppen met Ctrl+C.

## Controleren

```
python demo/smoke_test.py      elke pagina een keer, PASS of FAIL per pagina
python tests/run_all.py        de regressietests: de databank is ongewijzigd
```

## Als de site faalt

`tests/demo_fallback.sql` bevat dezelfde demo's als gewone SQL, in dezelfde volgorde:

```
python tests/psql.py -f tests/demo_fallback.sql
```

Of kopieer in psql een stuk van `BEGIN` tot `ROLLBACK`.
