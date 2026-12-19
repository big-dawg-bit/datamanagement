# Werkstuk Data Management: IMDb-filmdatabank

Arnaud Raspé, Data Management TI3, Erasmushogeschool Brussel

Academiejaar 2026-2027. Ingediend in januari 2027.

## Waar staat wat

De rubriek heeft vijf criteria. Elk criterium heeft een eigen deel.

| Criterium | Deel |
|---|---|
| Use-case en context | 1 |
| Databaseontwerp | 2 |
| Toepassing concepten | 4 (indexen, views, triggers, zoektabel) en 5 (security) |
| Dataset en performantie | 3 (dataset en import) en 6 (metingen) |
| Security en toegangscontrole | 5 |
| DDL en heropbouw | 9 |
| Bronvermelding | 11 |

Primary keys, foreign keys en constraints staan in het ontwerp (deel 2). Ik tel ze niet als concept.

## 1. Use-case en context

### Waarvoor dient de databank

De databank is een filmcatalogus. Ze bevat films, hun score op IMDb, hun genres en de mensen die eraan meewerkten. De data komt uit de IMDb Non-Commercial Datasets. De databank bevat alleen films (geen series of korte films) vanaf het jaar 2000: 391.307 films, 1.811.131 personen en 4.921.435 koppelingen tussen een persoon en een film.

Een website leest de catalogus: een film opzoeken, de beste films per genre, de filmografie van een persoon, en zoeken op een woord dat in de titel, bij de acteurs, bij de regisseurs of in het genre mag staan. Een kleine redactie verbetert scores met de hand.

Ik kijk zelf veel films en gebruik IMDb vooral om te zien welke score andere mensen aan een film geven. Daarom koos ik voor een filmcatalogus: een databank waarin je films, personen en scores opzoekt. Zo'n catalogus wordt gebruikt door een website of app waar bezoekers films zoeken, en door redacteurs die de scores beheren.

### Wie heeft toegang

| Wie | Loginrol | Groepsrol | Wat mag die |
|---|---|---|---|
| De website | `app_user` | `app_read` | lezen uit drie views en zoeken met de functie `search_films`. Geen enkele tabel. |
| Een redacteur | `editor_user` | `editor` | alle doeltabellen lezen, van `rating` alleen de score en het aantal stemmen wijzigen |
| Een beginnende redacteur | `junior_user` | `junior_editor` | zoals de redacteur, maar alleen voor films van dit jaar en vorig jaar |
| De beheerder van de data | `admin_user` | `dba` | alle data in deze databank lezen en wijzigen, geen tabellen aanpassen of verwijderen |
| De eigenaar | `imdb_owner` | | maakt de tabellen, draait de import en de scripts. Geen superuser. |

De uitwerking staat in deel 5.

### Welke features zijn nodig

| Nood | Oplossing | Deel |
|---|---|---|
| Een film of persoon snel vinden in miljoenen rijen | indexen, gekozen aan de hand van het uitvoeringsplan | 4.1 |
| De website mag de joins niet kennen en geen tabellen lezen | views | 4.2 |
| Regels die een CHECK niet kan afdwingen, en weten wie een score wijzigde | triggers | 4.3 |
| Zoeken in titel, acteurs, regisseurs en genre met een zoekterm | platte zoektabel, met triggers gelijk gehouden | 4.4 |
| Elke gebruiker alleen wat hij nodig heeft | rollen, kolomrechten en row-level security | 5 |

### Waarom deze structuur past

De IMDb-bestanden zijn niet genormaliseerd: genres en beroepen staan als een lijst met komma's in een kolom. In de databank staat elk gegeven een keer, in een eigen tabel. Zo kan een genre of een naam op een plaats gewijzigd worden en controleert de databank de verwijzingen zelf. Voor het zoeken is dat model te traag (deel 6). Daarom staat er een afgeleide zoektabel naast.

## 2. Databaseontwerp

### ERD

```mermaid
erDiagram
    title ||--o| rating : "heeft score"
    title ||--o{ rating_audit : "wijzigingen van de score"
    title ||--o{ title_genre : ""
    genre ||--o{ title_genre : ""
    title ||--o{ title_principal : ""
    person ||--o{ title_principal : ""
    role_category ||--o{ title_principal : ""
    person ||--o{ person_profession : ""
    profession ||--o{ person_profession : ""
    title ||--o| film_search : "afgeleide zoekrij"

    title {
        integer title_id PK
        text imdb_tconst UK
        text primary_title
        text original_title
        boolean is_adult
        smallint start_year
        integer runtime_minutes
    }
    rating {
        integer title_id PK, FK
        numeric average_rating
        integer num_votes
    }
    rating_audit {
        bigint rating_audit_id PK
        integer title_id FK
        text operation
        numeric old_average_rating
        numeric new_average_rating
        integer old_num_votes
        integer new_num_votes
        text changed_by
        timestamptz changed_at
    }
    genre {
        integer genre_id PK
        text name UK
    }
    title_genre {
        integer title_id PK, FK
        integer genre_id PK, FK
    }
    person {
        integer person_id PK
        text imdb_nconst UK
        text primary_name
        smallint birth_year
        smallint death_year
    }
    profession {
        integer profession_id PK
        text name UK
    }
    person_profession {
        integer person_id PK, FK
        integer profession_id PK, FK
    }
    role_category {
        integer role_category_id PK
        text name UK
    }
    title_principal {
        integer title_id PK, FK
        smallint ordering PK
        integer person_id FK
        integer role_category_id FK
        text job
        text characters
    }
    film_search {
        integer title_id PK, FK
        text primary_title
        text original_title
        text genres
        text directors
        text actors
        tsvector document
    }
```

### De tabellen

| Tabel | Wat | Rijen |
|---|---|---:|
| `title` | een film | 391.307 |
| `rating` | de score van een film, hoogstens een per film | 217.255 |
| `rating_audit` | logboek van wijzigingen aan een score | 0 |
| `genre` | lijst van genres | 27 |
| `title_genre` | welke film heeft welk genre | 570.603 |
| `person` | iemand die aan minstens een film meewerkt | 1.811.131 |
| `profession` | lijst van beroepen | 46 |
| `person_profession` | welke persoon heeft welk beroep | 3.003.280 |
| `role_category` | lijst van rollen in een film (actor, director, ...) | 13 |
| `title_principal` | wie werkte mee aan welke film, in welke rol | 4.921.435 |
| `film_search` | platte zoektabel, een rij per film (deel 4.4) | 391.307 |

Daarnaast zijn er zes staging-tabellen (`stg_...`) voor de ruwe bestanden (deel 3).

### Data dictionary

Elke tabel en elke kolom heeft een beschrijving in de databank zelf (`07_comments.sql`, met `COMMENT ON`). De data dictionary is daaruit gemaakt met een query op de systeemcatalogus (`tests/data_dictionary.sql`), niet met de hand:

```
python tests/psql.py -f tests/data_dictionary.sql -o docs/data_dictionary.md
```

Resultaat: [data_dictionary.md](data_dictionary.md).

### Ontwerpkeuzes

**Normalisatie.** In `title.basics` staan de genres van een film als `Drama,Comedy` in een kolom. Dat breekt de eerste normaalvorm. In de databank is dat een tabel `genre` en een koppeltabel `title_genre`. Hetzelfde voor de beroepen van een persoon (`profession` en `person_profession`). Een genrenaam staat zo een keer in de databank.

**Eigen sleutels naast de IMDb-codes.** Elke film en persoon heeft een eigen `integer` als sleutel. De IMDb-code (`tt...`, `nm...`) blijft bewaard in `imdb_tconst` en `imdb_nconst`, met een UNIQUE-constraint. De koppeltabellen verwijzen naar de integer. `title_principal` heeft 4,9 miljoen rijen met twee zulke verwijzingen per rij; een integer van 4 bytes is daar kleiner dan een tekstcode.

**`rating` apart van `title`.** Niet elke film heeft een score: 174.052 van de 391.307 films staan niet in het ratingbestand. `rating` is een eigen tabel met dezelfde sleutel als `title`. De primary key is tegelijk de foreign key, dus er is hoogstens een score per film. Zo kunnen de rechten en de row-level security op de score apart geregeld worden (deel 5).

**`profession` en `role_category` zijn twee dingen.** `profession` is wat iemand in het algemeen doet. `role_category` is de rol van iemand in een bepaalde film. Iemand kan acteur van beroep zijn en in een film regisseur.

**Primary key van `title_principal`.** De sleutel is `(title_id, ordering)` en niet `(title_id, person_id)`. Een persoon kan twee keer in dezelfde film staan, bijvoorbeeld als regisseur en als schrijver. `ordering` is het volgnummer van IMDb binnen de film en is wel uniek per film.

**Constraints.** `NOT NULL` waar een waarde verplicht is, en `CHECK` voor wat altijd moet kloppen: `start_year BETWEEN 1870 AND 2100`, `runtime_minutes > 0`, `average_rating BETWEEN 1 AND 10`, `num_votes >= 0`, `ordering > 0`. Waar een waarde onbekend is, staat `NULL` (bv. `runtime_minutes`, `birth_year`).

**Staging-tabellen.** De ruwe bestanden komen eerst ongewijzigd in tabellen met alleen `text`-kolommen. Laden kan dan niet mislukken op een kapot jaartal. De tabellen zijn `UNLOGGED`: PostgreSQL schrijft er geen WAL voor, dus laden gaat sneller. Na een crash is de inhoud weg, maar die kan altijd opnieuw uit de bestanden geladen worden.

**Identity-kolommen voor de sleutels.** De zes eigen sleutels (`title_id`, `person_id`, `genre_id`, `profession_id`, `role_category_id`, `rating_audit_id`) zijn identity-kolommen. PostgreSQL deelt de nummers zelf uit:

```sql
CREATE TABLE title (
    title_id        integer  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    imdb_tconst     text     NOT NULL UNIQUE,
    ...
);
```

Dat is de standaardmanier voor een gewone oplopende sleutel. Een aparte sequence met `DEFAULT nextval(...)` is daar niet voor nodig.

`ALWAYS` en niet `BY DEFAULT`: een INSERT die zelf een id meegeeft, wordt geweigerd. Zo kan niemand een nummer kiezen dat de teller later opnieuw uitdeelt. De importer geeft nooit een id mee, dus dat kan hier. De importer leegt de tabellen met `TRUNCATE ... RESTART IDENTITY`. De teller begint dan weer bij 1 en een nieuwe import geeft dezelfde sleutels.

`tests/sequences.sql` toont dat een eigen id geweigerd wordt, en dat een teruggedraaide INSERT toch een nummer verbruikt. Een sleutel moet uniek zijn, niet aaneensluitend.

## 3. Dataset en import

### De dataset

Bron: de IMDb Non-Commercial Datasets (https://datasets.imdbws.com/), export van 29 november 2026. Vier bestanden:

| Bestand | Inhoud | Rijen in staging |
|---|---|---:|
| `title.basics.tsv.gz` | alle titels (films, series, afleveringen, ...) | 13.011.112 |
| `title.ratings.tsv.gz` | score en aantal stemmen per titel | 1.737.692 |
| `name.basics.tsv.gz` | alle personen | 15.851.937 |
| `title.principals.tsv.gz` | wie werkte mee aan welke titel | 103.072.950 |

De rijen komen uit `results/import_minyear2022.log`, de import die de staging-tabellen geladen heeft.

`title.akas` (titels per land) gebruik ik niet. De oorspronkelijke titel staat al in `title.basics` als `originalTitle`.

### De subset: films vanaf 2000

De databank bevat alleen titels van het type `movie` met een startjaar vanaf 2000. De importer kiest ze met de parameter `--min-year`:

```sql
INSERT INTO stg_title_subset
SELECT DISTINCT ON (tconst) *
FROM stg_title_basics
WHERE title_type = 'movie'
  AND tconst IS NOT NULL
  AND primary_title IS NOT NULL
  AND CASE WHEN start_year ~ '^[0-9]{4}$' THEN start_year::int END >= %s
ORDER BY tconst, primary_title
```

Alleen personen die in minstens een van die films meewerken, komen in `person`.

De eerste import gebruikte `--min-year 2022` om de importer te testen. Daarna is de subset vergroot naar 2000, op dezelfde staging (`--skip-staging`). Het resultaat: de doeltabellen zijn samen 834 MB, de staging-tabellen 10 GB (`results/tabelgroottes_minyear2000.txt`). De grootste tabel, `title_principal`, heeft 4.921.435 rijen. Dat is groot genoeg om het verschil tussen een index en een volledige scan te meten.

Ik nam alleen films vanaf 2000. Dat zijn nog altijd 391.307 films en 4.921.435 rijen in `title_principal`, dus groot genoeg om te tonen dat de indexen en de zoektabel echt verschil maken. Zonder de extra indexen duurt een zoekopdracht 86,566 tot 257,039 ms, met de indexen minder dan een milliseconde (deel 6).

### Het importproces

`import_imdb.py` doet de import in stappen. Elke stap is een eigen transactie en wordt gelogd met het aantal rijen en de duur.

1. De bestanden controleren: bestaan ze, en klopt de kopregel met de verwachte kolommen.
2. Met `--init`: `01_schema.sql` uitvoeren.
3. De ruwe bestanden ongewijzigd met `COPY` in de staging-tabellen laden.
4. De doeltabellen leegmaken met `TRUNCATE ... RESTART IDENTITY`.
5. De subset kiezen.
6. Normaliseren, in een volgorde die nooit een foreign key breekt: `title`, `rating`, `genre`, `title_genre`, de principals van de subset, `person`, `profession`, `person_profession`, `role_category`, `title_principal`.
7. De zoektabel in een keer opnieuw vullen (als ze bestaat).
8. Controles.
9. `ANALYZE`.

Het opkuisen gebeurt bij het normaliseren, niet bij het laden. Een voorbeeld: een speelduur die geen getal is of 0, wordt `NULL`.

```sql
CASE WHEN runtime_minutes ~ '^[0-9]{1,6}$'
     THEN nullif(runtime_minutes::int, 0) END   -- 0 of onzin -> NULL
```

De import is herhaalbaar. De rijen worden gesorteerd op IMDb-code ingevoegd, dus een tweede run geeft dezelfde sleutels.

De import van de subset vanaf 2000 duurde 215,4 seconden zonder het laden van staging (`results/import_minyear2000.log`). De controles op het einde meldden:

| Controle | Aantal |
|---|---:|
| films zonder rating | 174.052 |
| films zonder genre | 19.128 |
| films zonder principals | 7.847 |
| principals weggevallen omdat de persoon niet in `name.basics` staat | 765 |

Dat zijn geen fouten in de import maar gaten in de bron. De harde controles (bv. geen verwijzing naar een ontbrekende rij) zijn allemaal geslaagd.

De importer heeft een eigen test met een mini-dataset van een paar rijen per bestand (`tests/fixtures/`). Daarin zitten bewust foute gevallen: een dubbele sleutel, een kapot jaartal, een persoon die niet in `name.basics` staat, een rating van 11. De test draait op een aparte databank `imdb_test` (`tests/test_import.py`).

## 4. Toepassing van de concepten

### 4.1 Indexen en uitvoeringsplannen

**Wat.** `02_indexes.sql` maakt zes extra indexen, samen 181 MB (`results/indexes/summary.md`). De indexen van de primary keys en UNIQUE-constraints bestonden al.

```sql
CREATE INDEX IF NOT EXISTS idx_title_lower_primary_title
    ON title (lower(primary_title) text_pattern_ops);

CREATE INDEX IF NOT EXISTS idx_person_lower_primary_name
    ON person (lower(primary_name) text_pattern_ops);

CREATE INDEX IF NOT EXISTS idx_title_primary_title_trgm
    ON title USING gin (primary_title gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_title_principal_person_id
    ON title_principal (person_id);
```

De andere twee zijn B-trees op `title_genre (genre_id)` en `person_profession (profession_id)`.

**Waarom nuttig voor deze databank.** De website zoekt een film op titel en een persoon op naam, en toont alle films van een persoon. Zonder index leest PostgreSQL daarvoor telkens de hele tabel. Voor "alle films van Christopher Nolan" zijn dat alle 4,9 miljoen rijen van `title_principal` om er 42 te vinden.

- B-tree op `lower(...)` met `text_pattern_ops`: een index dient voor een exacte titel zonder hoofdlettergevoeligheid en voor "titel begint met". De query moet dan wel dezelfde expressie gebruiken: `WHERE lower(primary_title) = lower('Inception')`.
- Trigram-GIN op de titel: voor `ILIKE '%zombie%'`. Een B-tree is gesorteerd op het begin van de tekst en kan niets met een wildcard vooraan.
- B-tree op de tweede kolom van een koppeltabel: de primary key `(title_id, ordering)` helpt alleen als je op `title_id` zoekt, niet op `person_id`. PostgreSQL maakt geen index voor een foreign key.

**Afgewezen.**

- Een gewone index op `primary_title`: alleen hoofdlettergevoelig, en bij de collatie van deze databank niet bruikbaar voor `LIKE 'begin%'`.
- Een index op `title_principal (role_category_id)`: er zijn maar 13 rollen en de website zoekt nooit op rol alleen. De index zou alleen ruimte en schrijftijd kosten.

**Hoe ik toon dat het werkt.** Vijf testqueries, telkens met `EXPLAIN (ANALYZE, BUFFERS)` met en zonder de extra indexen. Het plan verandert van `Parallel Seq Scan` naar `Index Scan` of `Bitmap Heap Scan`, en het aantal gelezen pagina's daalt van 4.407 naar 4 voor een exacte titel (`results/indexes/summary.md`). De tijden van de eindmeting staan in deel 6.

**Wanneer een index niet helpt.** Voor een voorwaarde die 87% van `title_principal` teruggeeft, kiest de planner zelf een Seq Scan (502,566 ms). Met de index afgedwongen duurt dezelfde query 7.554,125 ms (`tests/index_ignored.sql`, `results/indexes/summary.md`). De planner kiest op basis van een schatting van het aantal rijen uit de statistieken van `ANALYZE`.

**De prijs.** Ruimte (181 MB) en trager schrijven (deel 6).

### 4.2 Views

**Wat.** `03_views.sql` maakt drie views:

| View | Geeft |
|---|---|
| `v_top_films_per_genre` | per genre de films gerangschikt op score, alleen films met minstens 25.000 stemmen |
| `v_filmografie` | een rij per medewerking: persoon, film en rol |
| `v_film_detail` | een rij per film met score, genres en de belangrijkste acteurs |

```sql
CREATE OR REPLACE VIEW v_top_films_per_genre AS
SELECT g.name            AS genre,
       rank() OVER (PARTITION BY g.name
                    ORDER BY r.average_rating DESC, r.num_votes DESC) AS rang,
       t.title_id,
       t.imdb_tconst,
       t.primary_title,
       t.start_year,
       r.average_rating,
       r.num_votes
FROM genre g
JOIN title_genre tg ON tg.genre_id = g.genre_id
JOIN title t        ON t.title_id  = tg.title_id
JOIN rating r       ON r.title_id  = t.title_id
WHERE r.num_votes >= 25000;
```

**Waarom nuttig voor deze databank.**

- De website moet de joins niet kennen. Ze vraagt `SELECT * FROM v_film_detail WHERE imdb_tconst = ...`.
- Security: de website krijgt alleen SELECT op de views en op geen enkele tabel (deel 5). Een view leest zijn tabellen met de rechten van zijn eigenaar.
- De regel "alleen films met minstens 25.000 stemmen" staat op een plaats. Zonder die grens staat een film met weinig stemmen en een score van 10,0 bovenaan.

**Afgewezen.** Materialized views. Die bewaren een momentopname en zijn pas weer juist na `REFRESH MATERIALIZED VIEW`. De gewone views lezen altijd de actuele tabellen en zijn snel genoeg, omdat PostgreSQL de WHERE van de query in de view duwt.

In `v_film_detail` zijn genres en acteurs veel-op-veel. Met gewone joins zou een film met 3 genres en 5 acteurs 15 rijen geven. Een subquery in de SELECT met `string_agg` houdt het op een rij per film.

**Hoe ik toon dat het werkt.** `tests/views.sql` controleert dat elke view rijen geeft, dat de stemmengrens klopt en dat `v_film_detail` een rij per film heeft. `tests/views_pushdown.sql` toont in het plan dat de WHERE als `Index Cond` op de tabel `title` terechtkomt. De tegenproef dwingt PostgreSQL om eerst de hele view te berekenen (deel 6).

### 4.3 Triggers

**Wat.** `04_triggers.sql` maakt drie triggers, elk met een eigen functie.

| Trigger | Wanneer | Doet |
|---|---|---|
| `trg_rating_votes_guard` | BEFORE UPDATE op `rating` | weigert een UPDATE die het aantal stemmen laat dalen |
| `trg_title_tconst_lock` | BEFORE UPDATE op `title` | weigert een UPDATE die `imdb_tconst` wijzigt |
| `trg_rating_audit` | AFTER UPDATE op `rating` | schrijft de oude en nieuwe waarden naar `rating_audit` |

De triggers die de zoektabel gelijk houden, staan in deel 4.4.

```sql
CREATE OR REPLACE FUNCTION fn_rating_votes_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.num_votes < OLD.num_votes THEN
        RAISE EXCEPTION 'num_votes mag niet dalen (title_id %: van % naar %)',
                        OLD.title_id, OLD.num_votes, NEW.num_votes
              USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_rating_votes_guard
BEFORE UPDATE ON rating
FOR EACH ROW
EXECUTE FUNCTION fn_rating_votes_guard();
```

**Waarom nuttig voor deze databank (integriteit).**

- Een aantal stemmen kan alleen stijgen. Een daling is een tikfout. Een CHECK kan dat niet afdwingen, want een CHECK ziet alleen de nieuwe rij. Alleen een trigger kent de oude waarde (`OLD`).
- `imdb_tconst` is de link met de IMDb-bestanden. Als die code verandert, koppelt de volgende import scores en personen aan de verkeerde film.

Een trigger geldt voor elke UPDATE, ook voor een query in psql of een fout in een applicatie.

**De audit op `rating`.** De docent merkt op dat een audit op elke wijziging vaak niet nuttig is, alleen bij een concrete nood. Hier is de audit beperkt tot twee kolommen van een tabel: de score en het aantal stemmen. Dat zijn de enige gegevens die de redacteurs mogen wijzigen (de rollen `editor` en `junior_editor`, deel 5). De rest van de data komt uit de import. Een score die met de hand gewijzigd is, verschilt van de bron, en zonder logboek is niet meer te zien wie dat deed, wanneer, en wat de oude waarde was.

De functie is `SECURITY DEFINER`: ze schrijft de auditrij met de rechten van de eigenaar. De redacteur heeft zelf geen INSERT-recht op `rating_audit` en kan het logboek dus niet vervalsen. `changed_by` is `session_user`, de rol die ingelogd is. Een UPDATE die niets verandert, wordt niet gelogd.

Ik houd de audit alleen bij op `rating`, niet op alle tabellen. De rest van de data komt uit de IMDb-import en verandert niet. De score en het aantal stemmen zijn de enige kolommen die redacteurs met de hand kunnen aanpassen. Juist die score is waar gebruikers naar kijken om te kiezen welke film ze bekijken. Als iemand een score verkeerd of bewust aanpast, wil ik kunnen zien wie dat deed, wanneer, en wat de oude waarde was, zodat ik het kan terugzetten.

**Afgewezen.**

- Een audit op alle tabellen: de redacteurs kunnen alleen de twee kolommen van `rating` wijzigen. De andere tabellen vult de import.
- `BEFORE UPDATE OF imdb_tconst`: die vorm draait alleen als de kolom in de SET-lijst staat. De trigger vergelijkt `OLD` en `NEW` bij elke UPDATE.
- Triggers op INSERT: de importer vult de tabellen met TRUNCATE en INSERT. Deze drie triggers reageren alleen op UPDATE, dus een import wordt er niet trager van.

**Hoe ik toon dat het werkt.** `tests/triggers.sql` doet in een transactie met ROLLBACK een toegelaten en een geweigerde wijziging per trigger. De uitvoer staat in `results/triggers/triggers_output.txt`. De geweigerde wijziging geeft:

```
ERROR:  num_votes mag niet dalen (title_id 86933: van 2893897 naar 1000)
```

### 4.4 De platte zoektabel met synchronisatie

Dit deel is het antwoord op de feedback op mijn voorstel: een flat table voor titel, inhoud en acteurs, met synchronisatie tussen de relationele tabellen en de zoektabel.

**Wat.** `06_search.sql` maakt de tabel `film_search`: een rij per film met de titel, de originele titel, de genres, de regisseurs en de eerste tien acteurs als tekst. Dat is denormalisatie voor performantie: dezelfde gegevens staan ook in `title`, `title_genre`, `genre`, `title_principal` en `person`. Triggers houden de kopie gelijk. De docent noemt een trigger die een berekend veld bijhoudt een goed gebruik van triggers; `film_search` is zo'n geval.

```sql
CREATE TABLE film_search (
    title_id       integer PRIMARY KEY
                   REFERENCES title (title_id) ON DELETE CASCADE,
    primary_title  text    NOT NULL,
    original_title text    NOT NULL,
    genres         text,                  -- NULL = geen genres
    directors      text,                  -- NULL = geen regisseur bekend
    actors         text,                  -- NULL = geen acteurs bekend
    document tsvector GENERATED ALWAYS AS (
        setweight(to_tsvector('simple', primary_title || ' '
                              || coalesce(nullif(original_title, primary_title), '')), 'A')
        || setweight(to_tsvector('simple', coalesce(actors, '')), 'B')
        || setweight(to_tsvector('simple', coalesce(directors, '')), 'B')
        || setweight(to_tsvector('simple', coalesce(genres, '')), 'C')
    ) STORED
);
```

(De commentaarregels tussen de kolommen zijn hier weggelaten.)

De kolom `document` is een `tsvector` die PostgreSQL zelf berekent uit de tekstkolommen van dezelfde rij. Er staat een GIN-index op. De gewichten bepalen de volgorde van de resultaten: een woord in de titel weegt zwaarder dan een woord bij de acteurs.

**Waarom nuttig voor deze databank.** Een bezoeker typt een woord en weet niet of het een titel, een acteur of een genre is. In het relationele model is dat een query met joins en `ILIKE '%...%'`, die de tabellen `title` en `person` volledig leest. Via de zoektabel is het een opzoeking in een index (deel 6).

**De synchronisatie.** Wat er per film in de zoektabel hoort, staat een keer, in de view `v_film_search_bron`. Alle synchronisatie loopt via een functie:

```sql
CREATE OR REPLACE FUNCTION refresh_film_search(p_title_id integer)
RETURNS void
LANGUAGE sql
AS $$
    DELETE FROM film_search WHERE title_id = p_title_id;
    INSERT INTO film_search (title_id, primary_title, original_title, genres, directors, actors)
    SELECT title_id, primary_title, original_title, genres, directors, actors
    FROM v_film_search_bron
    WHERE title_id = p_title_id;
$$;
```

De triggers roepen die functie aan voor elke film die geraakt is:

| Trigger | Op | Wanneer |
|---|---|---|
| `trg_title_search_insert` | `title` | nieuwe film |
| `trg_title_search_update` | `title` | titel of originele titel gewijzigd |
| `trg_title_principal_search` | `title_principal` | medewerking toegevoegd, gewijzigd of verwijderd |
| `trg_title_genre_search` | `title_genre` | genre toegevoegd, gewijzigd of verwijderd |
| `trg_person_search` | `person` | naam gewijzigd: elke film van die persoon |
| `trg_genre_search` | `genre` | genrenaam gewijzigd: elke film van dat genre |

Een verwijderde film heeft geen trigger nodig: de foreign key met `ON DELETE CASCADE` verwijdert de zoekrij. De triggers zijn `AFTER ... FOR EACH ROW`. Mislukt de synchronisatie, dan mislukt ook de wijziging zelf. De twee kunnen dus niet uit elkaar lopen.

De trigger op `person` staat hieronder. Hij gebruikt de index op `title_principal (person_id)` uit deel 4.1.

```sql
CREATE OR REPLACE TRIGGER trg_person_search
    AFTER UPDATE OF primary_name ON person
    FOR EACH ROW
    WHEN (OLD.primary_name IS DISTINCT FROM NEW.primary_name)
    EXECUTE FUNCTION fn_search_sync_person();
```

**Zoeken.** De website zoekt met de functie `search_films(zoekterm, max_aantal)`. Die gebruikt `websearch_to_tsquery`, sorteert op `ts_rank` en bij gelijke rang op het aantal stemmen. Het aantal stemmen komt bij het zoeken uit `rating` en staat niet in de zoektabel. Zo is er geen synchronisatie nodig als een score wijzigt.

**Bulkimport.** Bij een import zou elke ingevoegde rij de zoekrij van haar film opnieuw opbouwen. De importer zet de drie triggers op `title`, `title_genre` en `title_principal` daarom uit binnen de transactie van de stap, en vult de zoektabel op het einde in een keer met `rebuild_film_search()`.

**Afgewezen.**

- Zoeken met `ILIKE` in de relationele tabellen: dat is de vergelijking in deel 6, en het is te traag.
- De triggers tijdens een import uitzetten met `SET session_replication_role = replica`: dat mag alleen een superuser, en het zet ook de controle van de foreign keys uit. `ALTER TABLE ... DISABLE TRIGGER` binnen de transactie mag de eigenaar, en een ROLLBACK zet de trigger weer aan.
- Het aantal stemmen in de zoektabel bewaren: dan moet ook elke wijziging aan `rating` gesynchroniseerd worden.
- De zoekconfiguratie `english`: die past stamming en stopwoorden toe. Namen en titels in andere talen worden dan fout behandeld. De configuratie is `simple`.

**Hoe ik toon dat het werkt.** `tests/search_sync.sql` wijzigt in een transactie een naam, een titel, een genre en een medewerking, verwijdert een film, en controleert na elke stap de zoekrij. De test vergelijkt daarna `film_search` met `v_film_search_bron` in beide richtingen: er mag geen enkel verschil zijn. De uitvoer staat in `results/search/search_sync_output.txt`.

**De prijs.** Schijfruimte: de tabel is 177 MB, de GIN-index 57 MB en de primary key 13 MB (`results/search/summary.md`). En trager schrijven op de brontabellen (deel 6).

## 5. Security en toegangscontrole

### Rollen

`05_roles.sql` maakt vier groepsrollen zonder login en vier loginrollen die er lid van zijn. De rechten hangen aan de groepsrol. Een nieuwe gebruiker krijgt zijn rechten door lid te worden van een groep.

```sql
GRANT app_read TO app_user;
GRANT editor   TO editor_user;
GRANT dba      TO admin_user;
GRANT junior_editor TO junior_user;
```

Dit is het enige script dat als `postgres` draait: `imdb_owner` mag geen rollen aanmaken. De wachtwoorden staan in geen enkel bestand van de repository. Ze worden met `\password` gezet en de connecties staan in `.env`, dat niet gecommit wordt.

### Least privilege

`05_security.sql` neemt eerst de standaardrechten van PUBLIC weg. Een nieuwe rol kan daarna niets, tot hij expliciet rechten krijgt.

```sql
REVOKE ALL ON DATABASE :"db" FROM PUBLIC;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
```

| Rol | Rechten |
|---|---|
| `app_read` | CONNECT, USAGE op het schema, SELECT op de drie views, EXECUTE op `search_films`. Geen enkele tabel. |
| `editor` | SELECT op de tien doeltabellen en de views. UPDATE alleen op `rating.average_rating` en `rating.num_votes`. Niets op de staging-tabellen. |
| `junior_editor` | SELECT op `rating` en `title`, dezelfde UPDATE op twee kolommen, beperkt tot recente films door row-level security. |
| `dba` | alle rechten op de data in deze databank. Geen DROP of ALTER van de tabellen (dat mag alleen de eigenaar) en niets buiten deze databank. |

Het kolomrecht van de redacteur:

```sql
GRANT UPDATE (average_rating, num_votes) ON rating TO editor;
```

**Waarom nuttig voor deze databank.** De website is de toegang voor bezoekers van buiten. Ze kan alleen lezen, en alleen wat de views tonen. Een redacteur verbetert scores; hij heeft geen reden om een titel te wijzigen of een rij te verwijderen. De staging-tabellen bevatten ruwe data waar niemand behalve de importer iets mee doet.

Twee functies zijn `SECURITY DEFINER`: de audittrigger en `search_films`. Ze draaien met de rechten van de eigenaar. Beide hebben een vaste `search_path` (`pg_catalog, pg_temp`) en gebruiken volledige namen (`public.film_search`), zodat niemand ze een eigen tabel met dezelfde naam kan laten gebruiken. PUBLIC heeft geen EXECUTE op de functies van het project.

`ALTER DEFAULT PRIVILEGES` geeft `editor` en `dba` automatisch rechten op tabellen die de eigenaar later maakt. Voor `app_read` is er bewust geen standaard: die zou hem ook SELECT geven op elke nieuwe tabel.

### Row-level security

`05b_rls.sql` zet row-level security aan op `rating`. GRANT bepaalt welke tabellen en kolommen een rol mag gebruiken. Een policy bepaalt welke rijen.

De regel: een beginnende redacteur mag alle scores lezen, maar alleen de scores wijzigen van films van dit jaar en vorig jaar.

```sql
CREATE POLICY rating_junior_recent ON rating
    FOR UPDATE
    TO junior_editor
    USING (
        EXISTS (SELECT 1 FROM title t
                WHERE t.title_id = rating.title_id
                  AND t.start_year >= extract(year FROM current_date) - 1)
    )
    WITH CHECK (
        EXISTS (SELECT 1 FROM title t
                WHERE t.title_id = rating.title_id
                  AND t.start_year >= extract(year FROM current_date) - 1)
    );
```

Er zijn vier policies: iedereen met leesrecht ziet alle rijen (`rating_lezen`), `editor` mag elke rij wijzigen, `dba` mag alles, en `junior_editor` alleen de recente films. Een rol zonder policy ziet op deze tabel geen enkele rij. De eigenaar slaat de policies over, dus de importer en de views werken zoals voordien.

Een UPDATE van een beginnende redacteur op een oudere film geeft `UPDATE 0` en geen fout: de rij bestaat voor hem niet als rij die hij mag wijzigen.

Een beginnende redacteur mag alleen scores van recente films aanpassen: films van het lopende of het vorige jaar (in 2026 dus films vanaf 2025). Oudere films zijn al lang bekend en hun score steunt op veel stemmen: een fout daar valt bij veel gebruikers op. Zo kan een nieuwe redacteur eerst leren op recente films, terwijl een ervaren redacteur alles mag aanpassen. Dat is least privilege: iemand krijgt alleen de rechten die hij nodig heeft.

**Afgewezen.**

- Een trigger die bij een oude film een fout geeft: dat kan ook, maar dan staat de regel in een functie. Met een policy staat de regel bij de tabel en bij de rol, en bepaalt hij ook welke rijen de rol te zien krijgt. Het nadeel van de policy: er komt geen fout, dus een applicatie moet het aantal gewijzigde rijen controleren.
- `FORCE ROW LEVEL SECURITY`: dan gelden de policies ook voor de eigenaar en heeft de importer een eigen policy nodig.

### Hoe ik toon dat het werkt

- `tests/security.sql`: per rol een statement dat moet lukken en statements die `permission denied` moeten geven (bv. `app_read` leest rechtstreeks uit een tabel, `editor` wijzigt een andere kolom of schrijft zelf een auditrij).
- `tests/rls.sql`: `junior_editor` wijzigt een recente film (UPDATE 1; de test kiest zelf de meest gestemde film van het lopende of het vorige jaar) en een film uit 2010 (UPDATE 0), en een rol met GRANT maar zonder policy ziet 0 rijen.
- `tests/privileges.sql`: leest de rechten uit de systeemcatalogus, zodat ook zichtbaar is wat een rol niet heeft.

De uitvoer staat in `results/security/`.

## 6. Performantie

### Werkwijze

Alle metingen zijn op het einde opnieuw gedaan op de volledige databank, met een commando: `python tests/benchmark.py`. Eerdere metingen dateren van voor de zoektabel en haar triggers bestonden.

- Eerst `ANALYZE`.
- Per geval een opwarmrun die niet meetelt, en dan 5 runs met `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`.
- In de tabel staat de mediaan van de 5 uitvoeringstijden. Een uitschieter trekt de mediaan niet mee.
- "Zonder extra indexen" is `DROP INDEX` binnen een transactie die met ROLLBACK eindigt. De databank blijft dus nooit zonder indexen achter, en de primary keys blijven bruikbaar. "Zonder trigger" is `ALTER TABLE ... DISABLE TRIGGER` in dezelfde transactie.
- Alles wat data wijzigt, wordt teruggedraaid.

Omgeving: PostgreSQL 17.12 op Windows, Intel Core i9-11900KF (8 kernen, 16 threads), 32 GB RAM, NVMe-SSD, standaardinstellingen (`shared_buffers = 128MB`, `work_mem = 4MB`).

Elke run staat in `results/benchmark/benchmark.csv`, het volledige plan van de mediaanrun per geval in `results/benchmark/plans/`. De benchmark is drie keer na elkaar gedraaid; de vergelijking tussen de runs en met de oudere metingen staat in `results/benchmark/benchmark.md`.

### Medianen

| Meting | Geval | Variant | Mediaan (ms) | Triggers (ms) | Buffers hit / read |
|---|---|---|---:|---:|---:|
| Indexen | Titel is precies 'Inception' | met indexen | **0,011** | – | 4 / 0 |
| Indexen | Titel is precies 'Inception' | zonder extra indexen | **86,566** | – | 828 / 3.683 |
| Indexen | Titel begint met 'harry potter' | met indexen | **0,043** | – | 22 / 0 |
| Indexen | Titel begint met 'harry potter' | zonder extra indexen | **90,433** | – | 1.671 / 2.840 |
| Indexen | Titel bevat 'zombie' | met indexen | **0,946** | – | 473 / 0 |
| Indexen | Titel bevat 'zombie' | zonder extra indexen | **120,142** | – | 2.186 / 2.325 |
| Indexen | Persoon heet precies 'Christopher Nolan' | met indexen | **0,017** | – | 4 / 0 |
| Indexen | Persoon heet precies 'Christopher Nolan' | zonder extra indexen | **257,039** | – | 1.179 / 12.382 |
| Indexen | Alle films van Christopher Nolan | met indexen | **0,191** | – | 279 / 0 |
| Indexen | Alle films van Christopher Nolan | zonder extra indexen | **208,153** | – | 1.474 / 32.590 |
| Views | v_film_detail voor een film | WHERE in de view geduwd | **0,120** | – | 38 / 0 |
| Views | v_film_detail voor een film | eerst de hele view (MATERIALIZED CTE) | **12.406,932** | – | 8.319.971 / 388.968 |
| Views | top 10 Horror | WHERE op genre en rang | **36,302** | – | 6.661 / 0 |
| Zoeken | zoekterm 'washington' | relationeel (ILIKE met joins) | **616,732** | – | 9.383 / 12.562 |
| Zoeken | zoekterm 'washington' | film_search (tsvector, GIN) | **0,279** | – | 527 / 0 |
| Zoeken | zoekterm 'washington' | search_films (beste 20, op rang) | **2,719** | – | 4.650 / 0 |
| Prijs zoektabel | naam wijzigen: Doris Day, 1 film | met synchronisatie-trigger | **1,619** | 1,482 | 21 / 0 |
| Prijs zoektabel | naam wijzigen: Doris Day, 1 film | zonder synchronisatie-trigger | **0,170** | – | 24 / 0 |
| Prijs zoektabel | naam wijzigen: Denzel Washington, 38 films | met synchronisatie-trigger | **39,260** | 39,199 | 21 / 0 |
| Prijs zoektabel | naam wijzigen: Denzel Washington, 38 films | zonder synchronisatie-trigger | **0,190** | – | 24 / 0 |
| Prijs zoektabel | naam wijzigen: Jordan Hill, 888 films | met synchronisatie-trigger | **715,274** | 715,190 | 21 / 0 |
| Prijs zoektabel | naam wijzigen: Jordan Hill, 888 films | zonder synchronisatie-trigger | **0,182** | – | 24 / 0 |
| Schrijven | 10.000 titels invoegen | alles aan (2 extra indexen + synchronisatie-trigger) | **7.936,431** | 7.748,112 | 113.128 / 97 |
| Schrijven | 10.000 titels invoegen | zonder synchronisatie-trigger | **176,011** | – | 113.225 / 0 |
| Schrijven | 10.000 titels invoegen | zonder trigger en zonder de 2 extra indexen | **62,856** | – | 61.214 / 0 |

Buffers = pagina's van 8 kB: "hit" zat al in het geheugen van PostgreSQL, "read" moest ingelezen worden. Triggers = de tijd in de triggers, die al in de mediaan zit.

### Wat de metingen tonen

**Indexen.** Met de extra index leest PostgreSQL een handvol pagina's in plaats van de hele tabel. Een exacte titel gaat van 86,566 ms naar 0,011 ms, een persoon op naam van 257,039 ms naar 0,017 ms, alle films van een persoon van 208,153 ms naar 0,191 ms. De kleinste winst is "titel bevat zombie": van 120,142 ms naar 0,946 ms. De trigramindex geeft daar 488 kandidaten die elk nog gecontroleerd worden.

**Views.** Een film uit `v_film_detail` kost 0,120 ms, omdat de WHERE in de view geduwd wordt. Dezelfde vraag waarbij eerst de hele view berekend wordt, kost 12.406,932 ms.

**Zoeken.** Het woord "washington" zoeken via de relationele tabellen kost 616,732 ms. Rechtstreeks in `film_search` is het 0,279 ms. De functie `search_films`, die ook rangschikt, het aantal stemmen ophaalt en sorteert, doet er 2,719 ms over.

**Waar een index niet hielp.** De relationele zoekopdracht gebruikt de trigramindex op `primary_title` niet. In dezelfde voorwaarde staat `OR original_title ILIKE ...`, en op die kolom is er geen index. PostgreSQL leest dan de hele tabel. Voor `ILIKE '%...%'` op de naam van een persoon is er ook geen bruikbare index.

**De prijs van de zoektabel.** Een naam wijzigen kost zonder trigger ongeveer 0,2 ms. Met de trigger is het 1,619 ms voor een persoon met 1 film, 39,260 ms voor 38 films en 715,274 ms voor 888 films. De kost groeit met het aantal films, want elke film wordt apart opnieuw opgebouwd.

**De prijs bij schrijven.** 10.000 titels invoegen kost 62,856 ms zonder extra indexen en zonder trigger, 176,011 ms met de twee extra indexen op `title`, en 7.936,431 ms met ook de synchronisatie-trigger. Van die laatste tijd zit 7.748,112 ms in de trigger. Daarom zet de importer de trigger uit en vult hij de zoektabel in een keer.

**Besluit.** Ja, de indexen en triggers zijn het waard. Lezen gaat veel sneller: zoeken op "washington" duurt 616,732 ms via de gewone tabellen en 0,279 ms via `film_search`. Schrijven wordt wel trager: 10.000 nieuwe films invoegen duurt 176,011 ms zonder de zoektrigger en 7.936,431 ms met. Maar in deze databank wordt veel meer gelezen dan geschreven. Bezoekers zoeken de hele dag, terwijl er maar af en toe een film bijkomt of een naam verandert. Grote imports zijn het enige moment waarop schrijven zwaar weegt, en daarom zet de importer de triggers uit en bouwt hij de zoektabel op het einde in een keer opnieuw op.

## 7. Tests

Alle tests draaien met een commando:

```
python tests/run_all.py
```

Het script start elke test, leest de uitvoer en geeft per test PASS of FAIL. De exitcode is 1 als er iets faalt.

| Test | Bewijst |
|---|---|
| `verify_import.sql` | de foreign keys zijn gevalideerd, geen enkele verwijzing wijst naar een ontbrekende rij, alle doeltabellen zijn gevuld |
| `triggers.sql` | de audit logt een wijziging en slaat een lege over; een dalend aantal stemmen en een nieuwe `imdb_tconst` worden geweigerd |
| `sequences.sql` | de zes sleutels zijn identity-kolommen (`ALWAYS`); een INSERT met een eigen id wordt geweigerd; een teruggedraaide INSERT laat een gat |
| `security.sql` | per rol lukt wat mag en geeft de rest `permission denied` |
| `rls.sql` | `junior_editor` wijzigt een recente film en geen oude; zonder policy 0 rijen |
| `privileges.sql` | de rechten in de catalogus zijn precies wat de scripts geven; PUBLIC heeft niets |
| `views.sql` | de drie views geven rijen; de stemmengrens klopt; een rij per film |
| `search_sync.sql` | de zoektabel volgt elke wijziging; geen verschil tussen `film_search` en de bron |
| data ongewijzigd | het aantal rijen per tabel en de som van scores en stemmen zijn voor en na de tests gelijk |

Elke test die data wijzigt, doet dat in een transactie met ROLLBACK. Alleen de tellers van de identity-kolommen lopen door.

Met `--met-import` draait ook `tests/test_import.py`: de importer op de mini-dataset, op de databank `imdb_test`.

## 8. De demowebsite

`demo/` bevat een kleine website in Flask voor de verdediging. De site heeft geen eigen databanklogica. Elke pagina toont de SQL die draait, de rol die ze uitvoert, het resultaat of de foutmelding, en de tijd. De site verbindt met de vier loginrollen, nooit als eigenaar. Alles wat data wijzigt, wordt teruggedraaid.

| Pagina | Toont |
|---|---|
| `/` | met welke loginrollen de site kan verbinden |
| `/indexen` | de vijf testqueries met hun uitvoeringsplan, met en zonder indexscans |
| `/views` | de drie views, gelezen als `app_user` |
| `/triggers` | een score en een aantal stemmen wijzigen als redacteur, en `imdb_tconst` wijzigen als beheerder |
| `/rechten` | per loginrol wat lukt en wat `permission denied` geeft, ook de row-level security |
| `/zoeken` | `search_films` als `app_user`, naast de relationele zoekquery |
| `/sync` | een naam of een titel wijzigen en de zoekrij voor en na |

Starten: `python demo/app.py`, daarna http://127.0.0.1:5000. `python demo/smoke_test.py` vraagt elke pagina een keer op. Als de site niet werkt, staan dezelfde demo's als gewone SQL in `tests/demo_fallback.sql`.

## 9. DDL en heropbouw

### De structuur opbouwen zonder de data

De DDL staat in genummerde SQL-scripts. De volledige data (10 GB in staging) is daar niet voor nodig.

| Volgorde | Script | Maakt | Als |
|---:|---|---|---|
| 1 | `01_schema.sql` | staging-tabellen, de tien doeltabellen met hun sleutels en constraints | `imdb_owner` |
| 2 | `02_indexes.sql` | de extra indexen en de extensie `pg_trgm` | `imdb_owner` |
| 3 | `03_views.sql` | de drie views | `imdb_owner` |
| 4 | `04_triggers.sql` | de drie triggers | `imdb_owner` |
| 5 | `05_roles.sql` | de groepsrollen en loginrollen | `postgres` |
| 6 | `05_security.sql` | de rechten | `imdb_owner` |
| 7 | `05b_rls.sql` | row-level security | `imdb_owner` |
| 8 | `06_search.sql` | de zoektabel, haar functies en triggers | `imdb_owner` |
| 9 | `07_comments.sql` | de beschrijvingen | `imdb_owner` |

Voorbereiding, als `postgres`:

```sql
CREATE ROLE imdb_owner LOGIN;
\password imdb_owner
CREATE DATABASE imdb OWNER imdb_owner ENCODING 'UTF8';
```

Kopieer `.env.example` naar `.env` en vul het wachtwoord in. Daarna, vanuit de projectmap:

```
python -m pip install -r requirements.txt
python tests/psql.py -1 -f 01_schema.sql
python tests/psql.py -f 02_indexes.sql
python tests/psql.py -1 -f 03_views.sql
python tests/psql.py -1 -f 04_triggers.sql
psql -X -v ON_ERROR_STOP=1 -h localhost -p 5432 -U postgres -d imdb -f 05_roles.sql
python tests/psql.py -1 -f 05_security.sql
python tests/psql.py -1 -f 05b_rls.sql
python tests/psql.py -1 -f 06_search.sql
python tests/psql.py -1 -f 07_comments.sql
```

`tests/psql.py` start `psql` met de connectie uit `.env`.

Deze volgorde is getest op de lege databank `imdb_test`, zonder import: alle scripts lopen zonder fouten en geven dezelfde 17 tabellen, 4 views, 23 indexen, 9 triggers en 4 policies als de volledige databank. `05_roles.sql` hoeft maar een keer per server: rollen horen bij de server, niet bij een databank.

### Met een kleine dataset

`tests/fixtures/` bevat een mini-dataset in het formaat van IMDb (een paar rijen per bestand). `python tests/test_import.py` maakt de databank `imdb_test` opnieuw aan met `01_schema.sql` en laadt die dataset. De databank `imdb_test` moet daarvoor bestaan (`CREATE DATABASE imdb_test OWNER imdb_owner ENCODING 'UTF8';`).

### Met de volledige data

1. Download de vier bestanden van https://datasets.imdbws.com/ naar de map `data/`.
2. `python import_imdb.py --init --min-year 2000`
3. De scripts 02 tot en met 07 zoals hierboven.

Benodigde schijfruimte: ongeveer 10 GB voor staging en 834 MB voor de doeltabellen.

### Export met pg_dump

`docs/ddl_export.sql` is een export van de structuur van de databank zoals ze nu is, zonder data:

```
python tests/ddl_export.py
```

Dat script voert `pg_dump --schema-only --encoding=UTF8 --file=docs/ddl_export.sql` uit met de connectie uit `.env`. De export bevat de 17 tabellen, de identity-kolommen, indexen, views, functies, triggers, policies, rechten en beschrijvingen in een bestand. Om hem in te laden moeten de rollen al bestaan (`imdb_owner` en de rollen van `05_roles.sql`), want de export bevat `OWNER TO` en `GRANT`.

De export is getest: ingeladen in een nieuwe, lege databank loopt hij zonder fouten. Die databank telt daarna dezelfde objecten als `imdb`: 17 tabellen, 4 views, 23 indexen, 9 triggers, 4 policies, 6 identity-kolommen en 107 beschrijvingen. De lege databank zelf is aangemaakt door `postgres`, want `imdb_owner` mag geen databank aanmaken.

## 10. Indienen

Het zip-bestand komt rechtstreeks uit git. Alleen wat gecommit is, zit erin:

```
git archive --format=zip -o ..\werkstuk.zip HEAD
```

Controleren dat `.env`, de map `data/` en `import.log` er niet in zitten (dit commando mag niets tonen):

```
tar -tf ..\werkstuk.zip | Select-String -Pattern '^\.env$|^data/|^import\.log$'
```

Die drie staan in `.gitignore` en zijn nooit gecommit. De IMDb-bestanden zelf worden dus niet meegeleverd; de docent downloadt ze bij de bron of gebruikt de mini-dataset.

## 11. Bronvermelding

**Dataset**

- IMDb Non-Commercial Datasets, https://datasets.imdbws.com/, gedownload op 29 november 2026. Beschrijving van de bestanden en voorwaarden: https://developer.imdb.com/non-commercial-datasets/. De data mag alleen voor persoonlijk en niet-commercieel gebruik dienen. Information courtesy of IMDb (https://www.imdb.com). Used with permission.

**Software**

- PostgreSQL 17.12, met de extensie `pg_trgm`. Documentatie: https://www.postgresql.org/docs/17/
- Python 3 met psycopg 3.3.9 (https://www.psycopg.org/psycopg3/docs/) en Flask 3.1.3 (https://flask.palletsprojects.com/)

**Cursus**

Lesmateriaal Data Management TI3 (Erasmushogeschool Brussel, Canvas, academiejaar 2026-2027), modules:

- Database security (users, privileges and roles)
- Views
- Sequences
- Optimizing SQL Queries (indexes, query optimizer, execution plan)
- PL/SQL: Triggers
- Denormalisation (relational vs. hierarchical models)
- Feedback van de docent op het projectvoorstel (flat table voor de zoekfunctie)

**PostgreSQL-documentatie** (versie 17, geraadpleegd december 2026)

- Indexen: CREATE INDEX: https://www.postgresql.org/docs/17/sql-createindex.html
- Indextypes (B-tree, GIN): https://www.postgresql.org/docs/17/indexes-types.html
- Indexen op een expressie (`lower(...)`): https://www.postgresql.org/docs/17/indexes-expressional.html
- Operatorklassen (`text_pattern_ops`): https://www.postgresql.org/docs/17/indexes-opclass.html
- Extensie pg_trgm: https://www.postgresql.org/docs/17/pgtrgm.html
- EXPLAIN: https://www.postgresql.org/docs/17/sql-explain.html
- Een uitvoeringsplan lezen (Using EXPLAIN): https://www.postgresql.org/docs/17/using-explain.html
- CREATE VIEW: https://www.postgresql.org/docs/17/sql-createview.html
- CREATE TRIGGER: https://www.postgresql.org/docs/17/sql-createtrigger.html
- Triggerfuncties in PL/pgSQL: https://www.postgresql.org/docs/17/plpgsql-trigger.html
- CREATE FUNCTION (`SECURITY DEFINER`): https://www.postgresql.org/docs/17/sql-createfunction.html
- Identity-kolommen: https://www.postgresql.org/docs/17/ddl-identity-columns.html
- Gegenereerde kolommen (de `tsvector` in `film_search`): https://www.postgresql.org/docs/17/ddl-generated-columns.html
- Full text search: https://www.postgresql.org/docs/17/textsearch.html
- CREATE ROLE: https://www.postgresql.org/docs/17/sql-createrole.html
- GRANT: https://www.postgresql.org/docs/17/sql-grant.html
- ALTER DEFAULT PRIVILEGES: https://www.postgresql.org/docs/17/sql-alterdefaultprivileges.html
- Row security policies: https://www.postgresql.org/docs/17/ddl-rowsecurity.html
- CREATE POLICY: https://www.postgresql.org/docs/17/sql-createpolicy.html
- COPY: https://www.postgresql.org/docs/17/sql-copy.html
- COMMENT: https://www.postgresql.org/docs/17/sql-comment.html
- pg_dump: https://www.postgresql.org/docs/17/app-pgdump.html

## 12. Gebruik van AI

TODO Arnaud: paragraaf over AI-gebruik
