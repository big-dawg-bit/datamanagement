# UITLEG import (kaarten 4 en 5: import_imdb.py en de eerste import)

Korte vragen en antwoorden over de importer: wat hij doet, waarom elke keuze zo is gemaakt, en welk alternatief is afgewezen. Het schema zelf staat in `UITLEG_schema.md`.

## Hoe gebruik je de importer?

```
python import_imdb.py --init --min-year 2022        eerste keer: schema + alles laden
python import_imdb.py --skip-staging --min-year 2015  andere subset, staging hergebruiken
python tests/test_import.py                          test op de mini-dataset (imdb_test)
python tests/psql.py -f tests/verify_import.sql      controle na de import
```

| Vlag | Betekenis |
|---|---|
| `--init` | voert eerst `01_schema.sql` uit (wist alle tabellen) |
| `--data-dir` | map met de `.tsv.gz`-bestanden (standaard `data/`) |
| `--min-year` | alleen films met `startYear >= dit jaar` (verplicht) |
| `--skip-staging` | staging niet opnieuw laden |
| `--dsn` | connectiestring (standaard `IMDB_DSN` uit de omgeving of `.env`) |

## Welke stappen doet de importer, in welke volgorde?

1. `bestanden_controleren`: bestaan de vier bestanden en is de kopregel precies wat we verwachten?
2. `schema_aanmaken` (alleen met `--init`)
3. `stg_title_basics`, `stg_title_ratings`, `stg_name_basics`, `stg_title_principals`: elk bestand met COPY in staging
4. `doeltabellen_legen`: `TRUNCATE ... RESTART IDENTITY`
5. `subset_films`: `titleType = 'movie'` en `startYear >= --min-year`
6. `title`, `rating`, `genre`, `title_genre`, `principals_subset`, `person`, `profession`, `person_profession`, `role_category`, `title_principal`
7. `controles`
8. `analyze`

De volgorde in stap 6 breekt nooit een foreign key: een tabel wordt pas gevuld als de tabellen waarnaar ze verwijst al gevuld zijn. `title` voor `rating`, `genre` voor `title_genre`, `person` en `role_category` voor `title_principal`.

---

## De beslissingen die vooraf vastlagen

### Waarom eerst staging-tabellen, UNLOGGED, met alleen text-kolommen?

Laden en opkuisen blijven gescheiden. COPY laadt de bestanden ongewijzigd; daarna maakt SQL er nette tabellen van. Omdat alles text is, kan het laden niet mislukken op een vuile waarde zoals `20x5`. UNLOGGED betekent: geen WAL, dus sneller laden; na een crash is staging leeg, maar het is wegwerpdata die we altijd opnieuw uit de bestanden kunnen laden.

*Afgewezen:* in Python elke rij lezen, opkuisen en met INSERT in de doeltabellen schrijven. Trager, en het opkuisen zit dan verspreid in Python in plaats van in SQL die ik kan tonen.

### Waarom COPY in plaats van INSERT?

COPY stuurt de data als een stroom naar de server: een commando voor miljoenen rijen. INSERT is een statement per rij (of per batch), met telkens een round-trip en parsewerk. Voor ruim 100 miljoen rijen in `title.principals` is dat veel sneller (zelf niet vergeleken; gemeten met COPY: 70,8 s voor dat bestand).

*Afgewezen:* `executemany` met INSERT. Werkt, maar is veel trager.

### Waarom een transactie per stap?

Als een stap faalt, draait PostgreSQL alleen die stap terug (ROLLBACK). Wat de vorige stappen deden blijft staan, en de log toont precies welke stap faalde, met de volledige foutmelding en de naam van de constraint. In Python is dat `with conn.transaction():`: bij een uitzondering volgt automatisch een ROLLBACK.

De test bewijst het: met een rating van 11.0 in staging faalt de stap `rating` op `rating_average_rating_check`; `rating` blijft leeg, maar de 4 films uit de stap `title` blijven staan.

*Afgewezen:* een grote transactie voor de hele import. Bij een fout aan het eind ben je alles kwijt, en die ene transactie houdt miljoenen rijen open.

### Waarom een principals-subset, een keer opgebouwd?

`title.principals` is veruit het grootste bestand (ruim 100 miljoen rijen). De stappen `person`, `role_category` en `title_principal` hebben alleen de rijen van onze films nodig. Door die rijen een keer te selecteren in `stg_principals_subset`, moet maar een stap door het hele bestand.

*Afgewezen:* in elke stap opnieuw filteren op `stg_title_principals`. Drie keer door 100 miljoen rijen.

### Waarom DISTINCT en waardecontroles bij het normaliseren?

De ruwe data kan dubbele rijen en onzin bevatten. Daarom:
- `DISTINCT ON (tconst)` en `DISTINCT ON (nconst)`: elke film en persoon maar een keer;
- `DISTINCT ON (tconst, ordering)` voor de principals: dat wordt de primary key;
- een jaar telt alleen als het uit 4 cijfers bestaat (`^[0-9]{4}$`), anders NULL of de film valt uit de subset;
- een looptijd van 0 of geen getal wordt NULL;
- een rating telt alleen met een geldig formaat.

### Waarom expliciete sequences met OWNED BY in plaats van SERIAL?

Sequences zijn een concept van het vak, dus ze moeten zichtbaar zijn. Zie `UITLEG_schema.md`.

### Waarom primary key (title_id, ordering) voor title_principal?

Een persoon kan twee keer in een film staan. Zie `UITLEG_schema.md`; de test laadt `nm0000003` twee keer in `tt0000001`.

### Waarom geen extra indexen in het schema?

Kaart 6 heeft een nulmeting zonder indexen nodig.

### Waarom ANALYZE op het einde?

De planner kiest een execution plan op basis van statistieken: hoeveel rijen een tabel heeft, welke waarden vaak voorkomen. Na een grote import zijn die statistieken leeg of verouderd. Zonder ANALYZE schat de planner er flink naast en kiest hij misschien een slecht plan; dan zeggen de EXPLAIN ANALYZE-metingen van kaart 6 niets. Autovacuum doet het ook, maar pas later en niet op een voorspelbaar moment.

### Waarom TRUNCATE ... RESTART IDENTITY bij het begin?

Zo geeft een tweede run exact hetzelfde resultaat. TRUNCATE leegt alle tien de tabellen in een keer (de foreign keys zijn dan geen probleem omdat ze allemaal tegelijk geleegd worden). RESTART IDENTITY zet de sequences terug op 1; dat werkt omdat ze met OWNED BY aan hun kolom hangen.

*Afgewezen:* DELETE FROM. Veel trager (rij per rij) en de sequences lopen gewoon door, dus de id's zouden bij elke run anders zijn.

---

## Keuzes die ik zelf maakte

### Waarom COPY in FORMAT csv met QUOTE E'\x01', en niet FORMAT text?

In FORMAT text is een backslash een escape-teken: `\t` wordt een tab, `\"` wordt `"`. IMDb bedoelt de backslash echter letterlijk. Nagegaan op de echte bestanden: 79 regels in `title.basics`, 3 in `name.basics` en 755 in `title.principals` bevatten een backslash die geen `\N` is. Voorbeelden: de naam `1\2 Orchestra` zou `12 Orchestra` worden, de rol `["\"Flo\""]` zou `["Flo"]` worden.

In FORMAT csv is de backslash gewoon een teken. Als QUOTE nemen we teken 0x01, dat nooit in de data voorkomt: zo wordt ook een `"` in een titel niet als aanhalingsteken gelezen. `NULL '\N'` zorgt dat IMDb's `\N` NULL wordt. Resultaat: elke waarde komt byte voor byte ongewijzigd in staging. De test controleert dat met `Film Drie \ Deel 1`, `1\2 Orkest` en `["\"De Baas\""]`.

### Waarom een extra tussentabel stg_title_subset?

De opdracht kiest eerst de subset en normaliseert dan. In `stg_title_subset` staan de gekozen films, al ontdubbeld. `title`, `genre` en `title_genre` lezen er alle drie uit, dus ze zijn het altijd eens over welke rij van een dubbele tconst gekozen werd. Ook zo moeten die stappen niet telkens door alle 13 miljoen rijen van `title.basics`.

### Waarom staat er overal ORDER BY bij de INSERTs?

De sequence deelt id's uit in de volgorde waarin de rijen binnenkomen. Met `ORDER BY tconst` krijgt dezelfde film bij elke run dezelfde `title_id`. Zonder ORDER BY hangt de volgorde af van hoe PostgreSQL de tabel toevallig leest. De test vergelijkt een md5 van de volledige inhoud van elke tabel na drie runs: identiek.

### Waarom CASE WHEN ... THEN cast END en niet "regex AND cast"?

```sql
-- FOUT (kan crashen):
WHERE start_year ~ '^[0-9]{4}$' AND start_year::int >= 2022
-- GOED:
WHERE CASE WHEN start_year ~ '^[0-9]{4}$' THEN start_year::int END >= 2022
```

SQL garandeert niet dat de linkerkant van AND eerst wordt geëvalueerd. PostgreSQL mag `'20x5'::int` dus eerst proberen, en dan crasht de stap. CASE garandeert de volgorde wel: de cast gebeurt alleen als de regex klopt; anders is het resultaat NULL, en `NULL >= 2022` is niet waar.

### Waarom alleen personen die in een van onze films voorkomen?

`name.basics` heeft bijna 16 miljoen personen. De meeste hebben niets met onze films te maken. We nemen alleen wie in `stg_principals_subset` staat. Een harde controle checkt achteraf dat elke persoon in minstens een film staat.

### Wat gebeurt er met een principal waarvan de persoon niet in name.basics staat?

Die rij valt weg (inner join), anders zou de foreign key breken. De controles tellen hoeveel rijen zo wegvallen en zetten dat in de log.

### Waarom SET work_mem = '256MB'?

`work_mem` is het geheugen dat PostgreSQL per sorteer- of hash-operatie mag gebruiken (standaard 4MB). Is het te weinig, dan schrijft PostgreSQL tussenresultaten naar tijdelijke bestanden op schijf. Met miljoenen rijen in DISTINCT en joins helpt meer geheugen. De instelling geldt alleen voor de sessie van de importer, niet voor de hele server.

### Waarom leest de importer .env zelf in, zonder extra pakket?

Een `.env`-lezer is tien regels Python. Het pakket python-dotenv zou een extra afhankelijkheid zijn voor iets dat zo klein is. De lezer gebruikt `utf-8-sig`, zodat een BOM die Kladblok of PowerShell soms vooraan zet geen probleem geeft.

### Waarom wordt --init niet gecombineerd met --skip-staging?

`--init` voert `01_schema.sql` uit, en dat wist ook de staging-tabellen. Met `--skip-staging` zou de import dan op lege staging verder werken. De importer weigert die combinatie meteen.

### Waarom een aparte testdatabank imdb_test?

De test draait `--init`, en dat wist alles. In een aparte databank kan de test nooit de echte data raken. Het testscript neemt `IMDB_DSN` en vervangt alleen de databanknaam, en weigert te starten als die naam niet `imdb_test` is.

### Waarom tests/psql.py?

Om psql te starten met de connectie uit `.env`, zonder het wachtwoord te typen of op de opdrachtregel te zetten. Het wachtwoord gaat alleen als omgevingsvariabele `PGPASSWORD` naar het psql-proces zelf.

---

## Wat test de mini-dataset (tests/fixtures/)?

Met `--min-year 2000`:

| Vuile of speciale rij | Verwacht | Resultaat |
|---|---|---|
| `tt0000002` twee keer in title.basics | een rij, "Film Twee" | OK |
| `tt0000005` met jaar `20x5` | niet geladen | OK |
| `tt0000003` (1990), `tt0000004` (tvSeries) | niet geladen | OK |
| `nm0000004` speelt in geen enkele film | niet in person | OK |
| `nm0000005` speelt alleen in een te oude film | niet in person | OK |
| `nm0000002` met geboortejaar `19x0` | birth_year NULL | OK |
| `nm9999999` staat niet in name.basics | principal valt weg, gelogd | OK |
| (`tt0000002`, ordering 1) twee keer | een rij | OK |
| `nm0000003` twee keer in `tt0000001` | twee rijen | OK |
| looptijd `abc` en `0` | NULL | OK |
| rating `x` | geen rating | OK |
| backslashes in titel, naam en characters | ongewijzigd | OK |

Daarna: een tweede run, een run met `--skip-staging` en een herstelrun geven exact dezelfde inhoud (md5 per tabel). Een rating van 11.0 laat de stap `rating` falen met `rating_average_rating_check` in de log.

---

## Resultaten van de echte import (29 november 2026)

Alle cijfers komen uit de logs en uitvoer in `results/`; niets is geschat.

### Eerste import: --init --min-year 2022

Zonder fouten, in 224 s (`results/import_minyear2022.log`). Staging laden:

| Bestand | Rijen | Duur |
|---|---|---|
| title.basics | 13.011.112 | 10,8 s |
| title.ratings | 1.737.692 | 0,5 s |
| name.basics | 15.851.937 | 13,1 s |
| title.principals | 103.072.950 | 70,8 s |

Resultaat: 105.630 films, 661.130 personen, 1.337.964 rijen in `title_principal`.

### Vergrote subset: --skip-staging --min-year 2000

Zonder fouten, in 215 s (`results/import_minyear2000.log`). Staging werd niet opnieuw geladen.

| Tabel | Rijen | Totaal op schijf |
|---|---|---|
| title_principal | 4.921.435 | 366 MB |
| person_profession | 3.003.280 | 168 MB |
| person | 1.811.131 | 199 MB |
| title_genre | 570.603 | 32 MB |
| title | 391.307 | 55 MB |
| rating | 217.255 | 14 MB |
| profession | 46 | 48 kB |
| genre | 27 | 48 kB |
| role_category | 13 | 48 kB |
| rating_audit | 0 | 16 kB |

Grootte gemeten met `pg_total_relation_size` (tabel + indexen + TOAST), zie `results/tabelgroottes_minyear2000.txt` en `tests/table_sizes.sql`. Samen 834 MB; de staging-tabellen nemen 10 GB in.

### Waarom --min-year 2000?

Gekozen op basis van een telling in staging (films en principals per startjaar): vanaf 2000 geeft het ongeveer 4,9 miljoen principals, "een paar miljoen" zoals gevraagd. Vanaf 2010 zou het 3,9 miljoen zijn. 2000 is bovendien een rond jaartal dat makkelijk uit te leggen is.

### Wat viel er weg, en is dat een fout?

Uit de controles van de run met min-year 2000:

| Info | Aantal | Verklaring |
|---|---|---|
| films zonder rating | 174.052 | niet elke film heeft stemmen, zeker aangekondigde films niet |
| films zonder genre | 19.128 | genres is `\N` in title.basics |
| films zonder principals | 7.847 | IMDb vermeldt geen principals voor die film |
| principals weggevallen | 765 | de persoon staat niet in name.basics; de foreign key laat dat niet toe |

Geen van deze is een fout van de importer: het is wat de bron bevat.

### Hoe is gecontroleerd dat alles klopt?

`tests/verify_import.sql` (uitvoer in `results/verificatie_minyear2000.txt`):

1. aantal rijen per tabel;
2. de 9 foreign keys bestaan en zijn gevalideerd, en een anti-join (LEFT JOIN ... IS NULL) per verwijzing telt 0 ontbrekende rijen;
3. drie voorbeeldfilms (de drie met de meeste stemmen) met genres, rating en top cast via joins;
4. hoe vaak dezelfde persoon meer dan een keer in dezelfde film staat.

### Waarom staat Robert Pattinson twee keer in de top cast van The Batman?

Omdat IMDb hem twee keer vermeldt: ordering 1 als "Bruce Wayne" en ordering 2 als "The Batman". Dat staat zo in de ruwe staging-data, het is geen fout van de import. Het komt 465.079 keer voor in de subset vanaf 2000. Dit is precies waarom de primary key van `title_principal` `(title_id, ordering)` is en niet `(title_id, person_id)`: met die laatste zouden al die rijen geweigerd worden.
