# UITLEG views (kaart 7)

Korte vragen en antwoorden over de views: wat een view is, waarom we ze gebruiken, hoe PostgreSQL ze uitvoert, de keuzes per view, en het verschil tussen een view, een tabel en een materialized view. De getallen komen uit `results/views/`. Daar staat ook de ruwe uitvoer.

## Wat is er gebouwd?

| Bestand | Wat |
|---|---|
| `03_views.sql` | de drie views |
| `tests/views.sql` | twee of drie voorbeeldqueries per view, plus controles |
| `tests/views_pushdown.sql` | EXPLAIN ANALYZE die laat zien dat de WHERE in de view geduwd wordt |
| `results/views/views_output.txt` | uitvoer van `tests/views.sql` |
| `results/views/pushdown/` | 3 runs van `tests/views_pushdown.sql` en `summary.md` |

| View | Een rij per | Voor |
|---|---|---|
| `v_top_films_per_genre` | film per genre (minstens 25.000 stemmen) | top 10 van een genre, nummer 1 per genre |
| `v_filmografie` | meewerking (rij in `title_principal`) | alle films van een persoon, of alle mensen van een film |
| `v_film_detail` | film | detailpagina en zoekresultaten |

## Hoe doe je de live demo?

```
python tests/psql.py -1 -f 03_views.sql              views aanmaken (mag opnieuw)
python tests/psql.py -f tests/views.sql              voorbeeldqueries
python tests/psql.py -f tests/views_pushdown.sql     plannen: met en zonder pushdown (ongeveer 15 s)
```

---

## Wat is een view?

### Wat is een view?

Een opgeslagen query met een naam. Er zit **geen data** in. PostgreSQL bewaart alleen de tekst van de SELECT. Elke keer dat iemand uit de view leest, voert PostgreSQL die SELECT uit op de tabellen van dat moment.

Bewijs: de grootte op schijf (`pg_relation_size`) is 0 bytes voor elke view, tegenover 36.954.112 bytes voor de tabel `title`.

```sql
SELECT relname, relkind, pg_relation_size(oid)
FROM pg_class WHERE relname IN ('title', 'v_film_detail');
-- title          r  36954112
-- v_film_detail  v         0
```

`relkind` `r` is een tabel (relation), `v` is een view. De definitie zie je met `\d+ v_film_detail` in psql.

### Is de data in een view dan altijd actueel?

Ja. Er is niets om te verversen: de view leest altijd rechtstreeks uit de tabellen. Als een trigger (kaart 8) een score aanpast, ziet de volgende SELECT op `v_film_detail` meteen de nieuwe score.

### Kun je in een view schrijven (INSERT, UPDATE)?

In PostgreSQL alleen bij een eenvoudige view op een tabel, zonder join, GROUP BY of window function. Onze drie views hebben allemaal joins, dus ze zijn alleen-lezen (`information_schema.views` geeft `is_updatable = NO`). Dat is goed: de applicatie leest alleen uit de views. Schrijven gebeurt op de tabellen.

---

## Waarom views?

### Waarom gebruik je hier views?

Om drie redenen:

1. **De joins verbergen.** De detailpagina van een film heeft data nodig uit zeven tabellen: title, rating, title_genre, genre, title_principal, person en role_category. De applicatie schrijft alleen `SELECT * FROM v_film_detail WHERE imdb_tconst = ...`. Geen enkele query in `tests/views.sql` bevat een JOIN. Als het schema later verandert, passen we de view aan en blijft de applicatie werken.
2. **Een definitie.** Regels als "pas vanaf 25.000 stemmen telt een score mee" of "de cast is actor, actress en self met ordering <= 5" staan op een plaats. Zonder view zou elke pagina van de website die regel zelf moeten herhalen, en vroeg of laat staat er ergens 10.000 in plaats van 25.000.
3. **De basis voor security (kaart 9).** We kunnen een gebruiker `SELECT` geven op de views en geen rechten op de tabellen zelf. Hij ziet dan alleen de kolommen en rijen die de view toont. Een view draait standaard met de rechten van zijn eigenaar (`imdb_owner`), daarom werkt dat.

### Is een view trager dan de query zelf schrijven?

Nee. PostgreSQL vouwt de view uit: hij plakt de definitie van de view in de query van de gebruiker en plant alles samen als een query. Het plan is hetzelfde als wanneer je de joins zelf had geschreven. Zie de volgende vraag.

---

## Hoe voert PostgreSQL een view uit?

### Berekent PostgreSQL eerst de hele view en filtert hij daarna?

Nee. Omdat de view wordt uitgevouwen, kan de planner de WHERE van de gebruiker naar onder duwen, tot op de tabel (*predicate pushdown*). Bewijs uit `results/views/pushdown/summary.md`:

| Query | Mediaan van 3 runs |
|---|---:|
| P1 `SELECT * FROM v_film_detail WHERE imdb_tconst = 'tt1375666'` | 0,402 ms |
| P2 dezelfde vraag, maar eerst de hele view berekenen | 15.682,464 ms |

In het plan van P1 staat de filter als `Index Cond` op de tabel `title`:

```
->  Index Scan using title_imdb_tconst_key on title t  (... rows=1 loops=1)
      Index Cond: (imdb_tconst = 'tt1375666'::text)
```

PostgreSQL leest een film uit de unieke index en zoekt alleen voor die film de genres en de cast op.

### Hoe heb je "zonder pushdown" gemeten?

Met een `WITH ... AS MATERIALIZED`. Dat dwingt PostgreSQL om de CTE eerst volledig uit te rekenen en pas daarna te filteren:

```sql
WITH hele_view AS MATERIALIZED (SELECT * FROM v_film_detail)
SELECT * FROM hele_view WHERE imdb_tconst = 'tt1375666';
```

Het plan toont `Seq Scan on title t (rows=391307)`, beide subqueries met `loops=391307` en daarna `Rows Removed by Filter: 391306`. Dit is alleen een vergelijking. Zo schrijf je het niet in de applicatie.

### Werkt pushdown ook bij de window function in v_top_films_per_genre?

Gedeeltelijk, en dat is goed uit te leggen (P3 in de meting):

- `WHERE genre = 'Horror'` **gaat wel naar onder.** `genre` is de `PARTITION BY`-kolom. Een filter daarop verandert de rang binnen Horror niet, dus PostgreSQL filtert eerst (`Filter: (name = 'Horror'::text)` op de tabel `genre`) en rangschikt daarna alleen de Horror-films.
- `WHERE rang <= 10` **kan niet naar onder.** De rang bestaat pas nadat de window function alle rijen van het genre gesorteerd heeft. PostgreSQL 17 maakt er wel een `Run Condition` van op de WindowAgg: die stopt met rekenen zodra rang 10 voorbij is.

Een filter op een kolom die niet in `PARTITION BY` staat, zoals `start_year = 2010`, mag ook niet naar onder. Dan zou de rang veranderen (de beste film van 2010 zou rang 1 krijgen).

---

## Keuzes per view

### v_top_films_per_genre: waarom minstens 25.000 stemmen?

Zonder grens wint een film die weinig mensen gezien hebben. In onze data staat "Sohla: Celebration Under the Grey Sky" op 10,0 met 1.259 stemmen. Een grens van 1.000 is dus niet genoeg. 25.000 is de grens die IMDb zelf gebruikt voor zijn Top 250.

Gevolg: vijf genres (Adult, Game-Show, Reality-TV, Short, Talk-Show) hebben geen enkele film boven de grens en staan dus niet in de view. News heeft er 2, Western 17, alle andere genres meer dan 50. Query T2 toont daarom 22 genres en niet 27.

Afgewezen: een gewogen score zoals IMDb (Bayesiaans gemiddelde). Dat is beter, maar moeilijker uit te leggen. Een vaste grens is eenvoudig en controleerbaar (query T3 telt 0 films onder de grens).

### Wat doet rank() OVER (PARTITION BY ... ORDER BY ...)?

Het is een window function. Ze berekent per rij een waarde over een groep rijen (het "venster"), zonder de rijen samen te voegen:

- `PARTITION BY g.name`: elk genre is een apart venster, de telling begint per genre opnieuw bij 1;
- `ORDER BY r.average_rating DESC, r.num_votes DESC`: hoogste score eerst, bij gelijke score de film met de meeste stemmen.

Verschil met GROUP BY: GROUP BY maakt van alle Horror-films een rij (bv. het gemiddelde). Een window function laat elke film staan en zet er een kolom `rang` bij.

### Waarom rank() en niet row_number() of dense_rank()?

- `row_number()` geeft altijd 1, 2, 3, ... Bij twee films met exact dezelfde score en hetzelfde aantal stemmen kiest hij willekeurig wie eerst komt. Dan kan de top 10 tussen twee runs veranderen.
- `rank()` geeft gelijke films dezelfde rang en slaat daarna een nummer over (1, 1, 3).
- `dense_rank()` slaat niets over (1, 1, 2). Dan kan "top 10" meer dan 10 verschillende rangen bevatten en veel meer films tonen.

Door het aantal stemmen als tweede sorteersleutel zijn gelijke rangen in de praktijk zeldzaam.

### Waarom staat "top 10" niet in de view zelf?

De view rangschikt alle films boven de stemmengrens. De applicatie kiest zelf hoeveel ze er toont (`WHERE rang <= 10` of `<= 20`). Een vaste top 10 in de view zou betekenen dat een top 20 een tweede view nodig heeft. Door de Run Condition kost `rang <= 10` buiten de view niets extra.

### v_filmografie: waarom staat iemand soms twee keer bij dezelfde film?

De view heeft een rij per meewerking, niet per film. Christopher Nolan staat bij Inception drie keer: als director, writer en producer. Dat zijn drie rollen. DISTINCT zou de rolcategorie weggooien, en net die wil de filmografie tonen.

Dezelfde view werkt in twee richtingen: per persoon (F1, F2) en per film (F3, iedereen die aan Inception meewerkte).

### Waarom gewone JOIN in v_filmografie en LEFT JOIN rating in v_film_detail?

In `v_filmografie` is elke kolom waarop gejoind wordt NOT NULL met een foreign key. Elke rij in `title_principal` heeft dus altijd een persoon, een film en een rolcategorie, en een gewone JOIN verliest niets.

In `v_film_detail` heeft niet elke film een score: 174.052 van de 391.307 films hebben er geen. Met een gewone JOIN zouden die films uit de view verdwijnen. Controle D3 toont dat de view precies 391.307 rijen heeft.

### v_film_detail: waarom subqueries in de SELECT voor genres en cast?

Omdat genres en cast veel-op-veel zijn. Als je ze gewoon joint, krijgt een film met 3 genres en 5 acteurs 3 x 5 = 15 rijen. De subquery haalt per film de genres op en `string_agg` plakt ze samen tot een tekst ("Adventure, Sci-Fi, Thriller"). Zo blijft het een rij per film. Bovendien draait de subquery alleen voor de films die de query teruggeeft (`loops=1` in P1).

Afgewezen alternatieven:

- **JOIN alles + GROUP BY + `string_agg(DISTINCT ...)`**: de joins maken eerst de rij-explosie, die GROUP BY daarna weer moet opruimen. Bovendien kan `string_agg(DISTINCT p.primary_name ...)` niet sorteren op `ordering`, dus de cast zou alfabetisch staan in plaats van in de volgorde van IMDb.
- **LEFT JOIN LATERAL**: doet hetzelfde als de subquery, maar is een extra concept om uit te leggen. Een subquery in de SELECT is gewone SQL.

### Wat is de "top 5 cast" precies?

Personen met rolcategorie actor, actress of self en `ordering <= 5`. Alleen `ordering <= 5` is niet genoeg: bij kleinere films staan de regisseur of schrijver vaak al op plaats 1 tot 5 (op plaats 1 staat 54.505 keer een director). Die horen niet bij de cast. Gevolg: een film kan minder dan 5 namen hebben, of NULL als er geen cast is.

Een eigenaardigheid uit de data: bij "Harry Potter and the Stone" (2024) staat Cooper Atkinson drie keer in de cast, omdat hij op plaats 1, 2 en 3 drie verschillende rollen speelt. Dat is wat IMDb zo bewaart, geen fout in de view.

---

## View, tabel of materialized view?

### Wat is het verschil?

| | Tabel | View | Materialized view |
|---|---|---|---|
| Bevat data | ja | nee, alleen de query | ja, het resultaat van de query |
| Ruimte op schijf | ja | 0 bytes | ja, zoals een tabel |
| Actueel | altijd (het is de bron) | altijd (leest de tabellen) | alleen na `REFRESH MATERIALIZED VIEW` |
| Kosten bij lezen | lezen | de query uitvoeren, met pushdown | lezen, zoals een tabel |
| Indexen erop | ja | nee (wel op de tabellen eronder) | ja |
| Schrijven | ja | alleen eenvoudige views | nee |

Een materialized view is dus een tabel die PostgreSQL vult met het resultaat van een query. Lezen is snel, maar de inhoud is een momentopname: wijzigt er een score, dan is de materialized view verouderd tot de volgende `REFRESH`.

### Wanneer zou je wel een materialized view kiezen?

Als alle drie waar zijn:

1. de query is duur, bv. een aggregatie over miljoenen rijen die je niet met een WHERE kunt beperken (een maandrapport, statistieken per genre over alle jaren);
2. hij wordt veel vaker gelezen dan de data verandert;
3. het mag een beetje verouderd zijn, bv. een keer per nacht verversen.

Met `REFRESH MATERIALIZED VIEW CONCURRENTLY` kunnen gebruikers blijven lezen tijdens het verversen, maar daarvoor is een UNIQUE index op de materialized view nodig.

### Waarom hier geen materialized view?

- **De views zijn al snel genoeg.** Door pushdown kost een detailpagina 0,402 ms en een top 10 per genre 79,328 ms (mediaan). Een materialized view zou weinig winnen.
- **De data moet actueel zijn.** In kaart 8 passen triggers scores aan en schrijven ze naar `rating_audit`. Een materialized view zou de oude score blijven tonen tot iemand REFRESH doet. Dan moet je weer regelen wie wanneer ververst.
- **Extra opslag en onderhoud.** `v_film_detail` heeft 391.307 rijen. Als materialized view is dat een kopie van data die al in de tabellen staat.
- **Een refresh is volledig.** PostgreSQL berekent bij REFRESH de hele query opnieuw, zelfs als er maar een score veranderde. De hele `v_film_detail` berekenen kostte in P2 15.682 ms (mediaan). Een REFRESH zelf hebben we niet gemeten, want we maken geen materialized view.

### Waarom dan wel tabellen en niet alles in views?

Een view bevat geen data, dus ergens moet de data wel staan: in de tien genormaliseerde tabellen. De views zijn een leesvenster daarop. Tabellen bewaren, views tonen.

---

## Mogelijke vragen bij de verdediging

### Wat gebeurt er met de view als je een kolom uit de tabel wilt verwijderen?

PostgreSQL weigert dat zolang een view de kolom gebruikt (een view is een afhankelijkheid). Pas met `DROP ... CASCADE` gaat de view mee weg. Daarom zegt `01_schema.sql` dat opnieuw draaien ook de views wist.

### Waarom CREATE OR REPLACE VIEW en niet DROP VIEW + CREATE VIEW?

Met OR REPLACE kan `03_views.sql` opnieuw draaien, en de rechten (GRANT uit kaart 9) op de view blijven bestaan. Beperking: OR REPLACE mag alleen kolommen achteraan toevoegen. Een kolom hernoemen of verwijderen gaat alleen met DROP VIEW, en daarna moet `05_security.sql` opnieuw draaien.

### Gebruikt een view de indexen van kaart 6?

Ja, want het plan wordt gemaakt op de uitgevouwen query. F1 (`WHERE lower(primary_name) = lower('Christopher Nolan')` op `v_filmografie`) gebruikt de B-tree op `lower(primary_name)` en de index op `title_principal(person_id)`. De regel van kaart 6 blijft wel gelden: zonder `lower()` wordt die index niet gebruikt.
