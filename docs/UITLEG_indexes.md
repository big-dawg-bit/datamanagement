# UITLEG indexen (kaart 6: indexen en uitvoeringsplannen)

Korte vragen en antwoorden over de indexen: wat er gebouwd is, hoe een B-tree en een GIN-index werken, hoe je een uitvoeringsplan leest, waarom een index niet gratis is, en welk alternatief is afgewezen. Alle getallen komen uit `results/indexes/summary.md`. Daar staan ook de ruwe metingen bij.

## Wat is er gebouwd?

| Bestand | Wat |
|---|---|
| `02_indexes.sql` | zes indexen en de extensie `pg_trgm` |
| `tests/queries_indexes.sql` | de vijf testqueries, elk in `EXPLAIN (ANALYZE, BUFFERS)` |
| `tests/btree_keuze.sql` | bewijs voor de keuze van de B-tree (drie kandidaten, ROLLBACK) |
| `tests/index_sizes.sql` | grootte van elke index op schijf |
| `tests/index_insert_cost.sql` | 10.000 inserts met en zonder indexen (ROLLBACK) |
| `tests/index_ignored.sql` | gevallen waarin PostgreSQL een index bewust niet gebruikt |
| `tests/drop_indexes.sql` | de zes indexen weer verwijderen, voor de live demo |
| `results/indexes/` | alle ruwe uitvoer en `summary.md` |

De zes indexen:

| Index | Op | Voor |
|---|---|---|
| `idx_title_lower_primary_title` | `title (lower(primary_title) text_pattern_ops)` | exacte titel, titel begint met |
| `idx_person_lower_primary_name` | `person (lower(primary_name) text_pattern_ops)` | persoon op naam |
| `idx_title_primary_title_trgm` | `title USING gin (primary_title gin_trgm_ops)` | titel bevat een woord |
| `idx_title_principal_person_id` | `title_principal (person_id)` | alle films van een persoon |
| `idx_title_genre_genre_id` | `title_genre (genre_id)` | alle films van een genre |
| `idx_person_profession_profession_id` | `person_profession (profession_id)` | alle personen met een beroep |

## Hoe doe je de live demo?

```
python tests/psql.py -f tests/drop_indexes.sql       indexen weg
python tests/psql.py -f tests/queries_indexes.sql    plannen met Seq Scan
python tests/psql.py -f 02_indexes.sql               indexen terug (ongeveer 8 s)
python tests/psql.py -f tests/queries_indexes.sql    plannen met Index Scan
```

## Wat leverde het op?

Mediaan van drie runs, uit `results/indexes/summary.md`:

| Query | Zonder index | Met index | Plan zonder | Plan met |
|---|---:|---:|---|---|
| Q1 exacte titel | 89,630 ms | 0,095 ms | Parallel Seq Scan | Index Scan |
| Q2 titel begint met | 119,818 ms | 0,160 ms | Parallel Seq Scan | Index Scan |
| Q3 titel bevat | 146,731 ms | 2,061 ms | Parallel Seq Scan | Bitmap Heap Scan (GIN) |
| Q4 persoon op naam | 300,508 ms | 0,026 ms | Parallel Seq Scan | Index Scan |
| Q5 films van een persoon | 202,488 ms | 0,410 ms | Parallel Seq Scan + Hash Join | Index Scan + Nested Loop |

---

## B-tree

### Wat is een index?

Een aparte, gesorteerde structuur naast de tabel. Hij verwijst per waarde naar de plaats van de rij in de tabel. Zonder index moet PostgreSQL elke rij van de tabel bekijken (Seq Scan). Met index zoekt hij de waarde op en springt hij meteen naar de juiste rij.

Vergelijk met een telefoonboek: omdat het op naam gesorteerd is, vind je "Peeters" zonder alle bladzijden te lezen.

### Hoe werkt een B-tree?

Een B-tree is een boom van pagina's van 8 kB:
- **bladpagina's** onderaan: alle waarden gesorteerd, elk met een verwijzing naar de rij in de tabel. De bladeren zijn aan elkaar gekoppeld, links naar rechts.
- **tussenpagina's** en een **wortel** bovenaan: per pagina een paar honderd grenswaarden ("alles tot 'harry' staat links, de rest rechts").

Opzoeken: begin bij de wortel, kies telkens de juiste tak, tot je in een blad bent. Omdat elke pagina honderden takken heeft, blijft de boom heel ondiep: voor 391.307 titels zijn het maar enkele niveaus. Q1 las met index 4 pagina's (een paar indexpagina's en de tabelpagina met de rij), zonder index alle 4.407 pagina's van `title`.

Een B-tree kan:
- `=` (gelijk aan)
- `<`, `>`, `BETWEEN` (een bereik: zoek het begin, loop dan langs de gekoppelde bladeren)
- `LIKE 'begin%'`: dat is ook een bereik (`>= 'harry potter'` en `< 'harry pottes'`, zie het plan van Q2), maar alleen met `text_pattern_ops` of de collatie C.
- `ORDER BY` op de geïndexeerde kolom zonder sorteerstap.

### Waarom kan een B-tree geen `ILIKE '%zombie%'` gebruiken?

Een B-tree is gesorteerd op het **begin** van de tekst. Bij `'%zombie%'` is het begin onbekend: "Zombieland", "The Zombie Diaries" en "Night of the Zombies" staan op totaal verschillende plaatsen in de sortering. Er is geen startpunt in de boom, dus blijft alleen alles doorlopen over. Zoals in een telefoonboek iedereen zoeken van wie de naam "eet" bevat: dan moet je toch elke bladzijde lezen.

### Waarom `lower(primary_title) text_pattern_ops` en niet een gewone index?

Twee problemen met een gewone index `ON title (primary_title)`:

1. **Hoofdletters**: een gebruiker typt "inception", de titel is "Inception". Een gewone index vindt alleen exact dezelfde tekens. Daarom indexeren we `lower(primary_title)`: de index bevat de titels al in kleine letters.
2. **LIKE 'begin%'**: onze databank heeft de collatie `English_United Kingdom.1252`. Die sorteert volgens taalregels (hoofdletters, accenten en leestekens tellen anders mee), en dan klopt "alles wat met 'harry' begint staat naast elkaar" niet meer gegarandeerd. PostgreSQL gebruikt een gewone index daarom niet voor LIKE. `text_pattern_ops` sorteert byte per byte, en dan kan het wel.

Bewezen in `results/indexes/btree_keuze.txt`: drie kandidaten, telkens dezelfde vijf queries:

| Query | gewone index | text_pattern_ops | lower + text_pattern_ops |
|---|---|---|---|
| `primary_title = 'Inception'` | Index Scan | Index Scan | Seq Scan |
| `primary_title LIKE 'Harry Potter%'` | Seq Scan | Index Scan | Seq Scan |
| `lower(primary_title) = 'inception'` | Seq Scan | Seq Scan | Bitmap Index Scan |
| `lower(primary_title) LIKE 'harry potter%'` | Seq Scan | Seq Scan | Bitmap Index Scan |
| `primary_title ILIKE 'harry potter%'` | Seq Scan | Seq Scan | Seq Scan |

Onze keuze dient met een index twee zoekopdrachten: exacte titel en titel begint met, beide hoofdletterongevoelig.

*Afgewezen:*
- gewone index: alleen hoofdlettergevoelig `=`.
- `text_pattern_ops` zonder `lower`: wel LIKE, maar hoofdlettergevoelig.
- `ILIKE 'harry%'`: kan geen enkele B-tree gebruiken.
- het type `citext` (hoofdletterongevoelige tekst): een extra extensie en een ander kolomtype, voor iets wat `lower()` ook doet.

Nadeel van onze keuze: `ORDER BY primary_title` en `<` / `>` volgens de collatie kunnen deze index niet gebruiken. Dat hebben we niet nodig.

### Waarom moet de query `lower(primary_title)` schrijven?

Een index op een expressie wordt alleen gebruikt als de query **exact dezelfde expressie** gebruikt. `WHERE primary_title = 'Inception'` kan `idx_title_lower_primary_title` niet gebruiken (zie de laatste kolom in de tabel hierboven). De website moet dus altijd `lower(primary_title) = lower(?)` schrijven.

Voor de naam van een persoon geldt precies hetzelfde: `idx_person_lower_primary_name`.

---

## GIN en trigrammen

### Hoe werkt de trigramindex voor "titel bevat een woord"?

`pg_trgm` knipt tekst in **trigrammen**, stukjes van 3 tekens. Het zet de tekst eerst in kleine letters en zet spaties rond elk woord:

```
SELECT show_trgm('Zombie');
{"  z"," zo",bie,"ie ",mbi,omb,zom}
```

Een **GIN-index** (Generalized Inverted Index) is een "omgekeerde" index, zoals het register achteraan een boek: per trigram een lijst van alle rijen die het bevatten.

Bij `primary_title ILIKE '%zombie%'`:
1. **Bitmap Index Scan**: PostgreSQL zoekt de trigrammen van "zombie" op en neemt de rijen die ze **allemaal** bevatten. Het resultaat is een bitmap: een lijst van tabelpagina's waar kandidaten staan.
2. **Bitmap Heap Scan**: die pagina's lezen, in volgorde van hun plaats op schijf.
3. **Recheck Cond**: elke kandidaat nog eens echt testen met ILIKE. Dat alle trigrammen erin zitten, betekent niet altijd dat het woord er in die volgorde in staat.

Q3 met index: 488 rijen gevonden op 459 tabelpagina's ("Heap Blocks: exact=459"), 473 pagina's in totaal, tegenover 4.407 zonder index. Het werkt ook met `ILIKE`, zonder `lower()`, omdat de trigrammen al in kleine letters staan.

### Waarom wint Q3 minder dan Q1 (71x tegenover 943x)?

Q1 vindt 1 rij op 1 pagina. Q3 vindt 488 rijen, verspreid over 459 verschillende pagina's van de tabel, en test elke kandidaat opnieuw. Een index helpt het meest als hij naar weinig rijen leidt.

### Wat kan de trigramindex niet?

- Een zoekwoord korter dan 3 tekens heeft geen volledig trigram, dus helpt de index niet.
- Hij kent geen woorden of meervouden, alleen letterlijke stukjes tekst. Zoeken op `'%zombie%'` vindt ook "Zombies" (488 films), maar zoeken op `'%zombies%'` vindt er maar 156 en mist de 332 titels met alleen "zombie". Woorden herkennen is werk voor full-text search (kaart 10).

*Afgewezen:* een B-tree voor `%...%` (onmogelijk, zie hoger), en full-text search (`tsvector`) voor deze kaart, omdat dat over woorden gaat en niet over stukjes tekst. Dat komt aan bod bij de zoektabel van kaart 10.

---

## Foreign keys in de koppeltabellen

### Waarom een index op `title_principal(person_id)`?

PostgreSQL maakt automatisch een index voor `PRIMARY KEY` en `UNIQUE`, maar **niet** voor een `FOREIGN KEY`. De primary key `(title_id, ordering)` helpt alleen als je zoekt op `title_id`, de **eerste** kolom. Zoals een telefoonboek gesorteerd op (familienaam, voornaam) je niet helpt om alle "Jan"s te vinden.

"Alle films van Christopher Nolan" las zonder index alle 4,9 miljoen rijen (33.649 pagina's) om er 42 te vinden. Met index 285 pagina's, 0,410 ms in plaats van 202 ms.

Zo'n index helpt ook bij `DELETE FROM person`: de foreign key moet dan controleren of er nog rijen in `title_principal` naar die persoon verwijzen, en zonder index is dat telkens een Seq Scan van de hele tabel.

Om dezelfde reden: `title_genre(genre_id)` en `person_profession(profession_id)`.

### Waarom geen index op `title_principal(role_category_id)`?

Er zijn maar 13 rollen; "actor" alleen is al 27% van de tabel. We zoeken nooit op rol alleen, altijd via een film of een persoon, en een rol wordt nooit verwijderd. De index zou 4,9 miljoen ingangen hebben, schijfruimte kosten en elke insert vertragen, zonder dat een query er ooit sneller van wordt.

---

## Uitvoeringsplannen lezen

### Wat is het verschil tussen EXPLAIN en EXPLAIN ANALYZE?

- `EXPLAIN`: toont het plan dat de planner **kiest**, met **geschatte** kosten en aantallen. De query wordt niet uitgevoerd.
- `EXPLAIN ANALYZE`: voert de query **echt uit** en zet de **echte** tijden en aantallen naast de schattingen.
- `BUFFERS`: toont hoeveel pagina's van 8 kB gelezen zijn.
- `WAL`: toont hoeveel er naar het transactielogboek geschreven is (alleen zinvol bij schrijven).

Let op: `EXPLAIN ANALYZE INSERT ...` voegt de rijen echt toe. Daarom staan onze insert-metingen in `BEGIN ... ROLLBACK`.

### Hoe lees je een plan?

Een plan is een boom. Elke regel met `->` is een stap (een "node"). Lees **van binnen naar buiten**: de diepst ingesprongen nodes lopen eerst en geven hun rijen door aan de node erboven. Voorbeeld: Q5 met index (ingekort):

```
Sort  (actual time=0.357..0.359 rows=42 loops=1)
  Sort Key: t.start_year, t.primary_title
  ->  Nested Loop  (... rows=42 ...)
        ->  Nested Loop  (... rows=42 ...)
              ->  Nested Loop  (... rows=42 ...)
                    ->  Index Scan using person_imdb_nconst_key on person p  (... rows=1 loops=1)
                          Index Cond: (imdb_nconst = 'nm0634240'::text)
                    ->  Index Scan using idx_title_principal_person_id on title_principal tp  (... rows=42 loops=1)
                          Index Cond: (person_id = p.person_id)
              ->  Index Scan using title_pkey on title t  (... rows=1 loops=42)
                    Index Cond: (title_id = tp.title_id)
        ->  Index Scan using role_category_pkey on role_category rc  (... rows=1 loops=42)
Execution Time: 0.383 ms
```

In woorden: zoek de persoon via de UNIQUE-index (1 rij), zoek zijn 42 rijen in `title_principal` via onze nieuwe index, zoek voor elk van die 42 de film op (`loops=42`), en daarna de rol. Sorteer op het einde.

### Wat betekenen de getallen?

| Onderdeel | Betekenis |
|---|---|
| `cost=0.42..8.44` | **geschatte** kost in een eigen eenheid (geen ms): kost tot de eerste rij .. kost tot alle rijen. 1 eenheid is ongeveer een pagina sequentieel lezen. |
| `rows=1957` (in cost) | **geschat** aantal rijen |
| `actual time=0.027..0.027` | **echte** tijd in ms: tot de eerste rij .. tot de laatste rij, per keer |
| `rows=1` (in actual) | **echt** aantal rijen, per keer |
| `loops=42` | hoe vaak deze node uitgevoerd is. Totale tijd = time × loops. |
| `Buffers: shared hit=4` | pagina's gevonden in het geheugen van PostgreSQL |
| `Buffers: shared read=3429` | pagina's die niet in dat geheugen zaten (van schijf of uit de bestandscache van Windows) |
| `Index Cond` | voorwaarde die de index gebruikt om te zoeken |
| `Filter` | voorwaarde die op elke gelezen rij getest wordt (zonder index) |
| `Rows Removed by Filter` | rijen gelezen en weggegooid: verspild werk |
| `Recheck Cond` | bij een Bitmap Heap Scan: de kandidaten nog eens echt testen |
| `Planning Time` / `Execution Time` | tijd om het plan te kiezen / om het uit te voeren |

Een groot verschil tussen het **geschatte** en het **echte** aantal rijen is een waarschuwing: dan kiest de planner misschien een slecht plan (zie "Waarom ANALYZE?").

### Welke nodes komen voor?

| Node | Wat |
|---|---|
| **Seq Scan** | de hele tabel lezen, pagina na pagina, en elke rij testen |
| **Parallel Seq Scan** + **Gather** | hetzelfde, maar verdeeld over meerdere processen ("Workers Launched: 2"). Gather voegt hun resultaten samen. In het plan staat `loops=3`: twee workers en het hoofdproces. |
| **Index Scan** | in de index zoeken en voor elke gevonden ingang meteen de rij in de tabel ophalen |
| **Index Only Scan** | alles wat de query nodig heeft zit al in de index, dus de tabel wordt (bijna) niet gelezen |
| **Bitmap Index Scan** + **Bitmap Heap Scan** | eerst in de index alle treffers verzamelen (bitmap van pagina's), dan die pagina's in volgorde van hun plaats op schijf lezen. Het midden tussen Index Scan (weinig rijen) en Seq Scan (veel rijen). |
| **Nested Loop** | voor elke rij links: zoek de passende rijen rechts (goed als links weinig rijen heeft en rechts een index) |
| **Hash Join** | bouw een hashtabel van de kleinste kant, en loop de andere kant een keer door (goed bij veel rijen, geen index nodig) |
| **Sort** | sorteren, bv. voor ORDER BY. "quicksort Memory: 26kB" = in het geheugen. |

---

## Waarom is een index niet gratis?

### Wat kost een index?

Gemeten in `results/indexes/summary.md`:

1. **Schijfruimte**: de zes indexen samen 181 MB. `title` is 34 MB groot en heeft nu 56 MB aan indexen: meer index dan data. De trigramindex (21 MB) is groter dan de B-tree op dezelfde kolom (14 MB), want elke titel heeft tientallen trigrammen.
2. **Trager schrijven**: elke INSERT moet ook in **elke** index een ingang toevoegen, op de juiste gesorteerde plaats.
   - 10.000 titels: 213 ms met de twee nieuwe indexen, 69 ms zonder (3,1 keer zo traag).
   - 10.000 rijen in `title_principal`: het invoegen zelf 36 ms met, 17 ms zonder index op person_id.
   - Hetzelfde geldt voor UPDATE van een geïndexeerde kolom en voor DELETE (opkuisen door VACUUM).
3. **Meer WAL**: elke indexwijziging wordt ook in het transactielogboek geschreven. 10.000 titels: 7,5 MB WAL met, 2,7 MB zonder.
4. **Aanmaaktijd**: 0,2 s tot 2,3 s per index op onze data (`create_indexes.log`). Op een grote productietabel kan dat minuten duren, en een gewone `CREATE INDEX` blokkeert intussen schrijven naar de tabel.
5. **Onderhoud**: VACUUM moet ook de indexen opkuisen, en de planner heeft meer plannen om te vergelijken.

Een index is dus een ruil: lezen wordt sneller, schrijven trager. Voor een filmcatalogus die vooral gelezen wordt (zoeken op de website) en zelden geschreven (een import) is dat een goede ruil. Een index op een kolom waar nooit op gezocht wordt, kost alleen maar.

### Hoe meet je "zonder index" zonder de indexen echt te verwijderen?

In PostgreSQL is DDL **transactioneel**: `DROP INDEX` binnen een `BEGIN ... ROLLBACK` wordt mee teruggedraaid. Het script doet:

```sql
BEGIN;
DROP INDEX idx_title_lower_primary_title, idx_title_primary_title_trgm;
EXPLAIN (ANALYZE, BUFFERS, WAL) INSERT INTO title ... 10.000 rijen ...;
ROLLBACK;     -- de rijen weg, de indexen terug, zonder ze opnieuw op te bouwen
```

De meting "met" doet hetzelfde zonder de DROP. Na elke test volgt `VACUUM (INDEX_CLEANUP ON)`: de teruggedraaide rijen blijven als dode rijen staan tot VACUUM ze opruimt. Zonder `INDEX_CLEANUP ON` sloeg VACUUM het opkuisen van de indexen over (minder dan ongeveer 2% van de pagina's had dode rijen) en bleven er verwijzingen naar de testrijen in de indexen staan. Dat zagen we toen in een plan: de index gaf 1.631 ingangen, de tabel 1.547 rijen. Daarom is de meting opnieuw gedaan.

### Waarom verbruikt de test waarden van de sequence, ook na ROLLBACK?

`nextval()` wordt nooit teruggedraaid. Een sequence moet snel nummers kunnen uitdelen aan veel transacties tegelijk; als een teruggedraaide transactie haar nummer zou teruggeven, zou elke andere transactie moeten wachten tot ze weet of dat gebeurt. Gevolg: `title_id_seq` staat nu op 511.307, terwijl de hoogste `title_id` 391.307 is (12 tests × 10.000). Dat geeft gaten, maar een primary key moet alleen uniek zijn, niet aaneensluitend. Een nieuwe import (`TRUNCATE ... RESTART IDENTITY`) zet de sequence terug op 1.

---

## Wanneer negeert PostgreSQL een index?

### Waarom gebruikt PostgreSQL de index soms niet, ook al bestaat hij?

De planner schat voor elk mogelijk plan de kost en kiest het goedkoopste. Een index is goedkoop als hij naar **weinig** rijen leidt. Leidt hij naar het grootste deel van de tabel, dan is alles in een keer doorlezen goedkoper.

Gemeten op `title_principal` (4,9 miljoen rijen), telkens met dezelfde index op `person_id`:

| Voorwaarde | Rijen | Plan van de planner | Tijd |
|---|---:|---|---:|
| `person_id <= 100` | 1.547 (0,03%) | Bitmap Heap Scan via de index | 9,862 ms |
| `person_id > 100000` | 4.280.324 (87%) | **Seq Scan** | 502,566 ms |
| idem, Seq Scan verboden | | Bitmap Heap Scan via de index | 711,204 ms |
| idem, ook bitmap verboden | | Index Scan via de index | 7.554,125 ms |

### Waarom heeft de planner gelijk?

- Een **Seq Scan** leest elke pagina precies een keer, in volgorde: 33.704 pagina's. Sequentieel lezen is het snelst wat een schijf kan.
- Een **Index Scan** leest eerst de index, en springt dan **per rij** naar de tabelpagina van die rij. De tabel is gesorteerd op film, niet op persoon, dus opeenvolgende ingangen in de index wijzen naar willekeurige pagina's. Dezelfde pagina wordt zo keer op keer bezocht: 3,2 miljoen pagina-bezoeken in plaats van 33.704, en 15 keer zo traag.
- Een **Bitmap Heap Scan** vermijdt dat herhaald bezoeken, maar moet eerst 4,3 miljoen ingangen uit de index lezen om de bitmap te bouwen. Daarna leest hij toch bijna alle pagina's. Dat is extra werk bovenop een Seq Scan.

Vuistregel: een index loont als hij naar een klein deel van de tabel leidt (een paar procent). Waar precies de grens ligt, hangt af van hoe breed de rijen zijn en hoe de rijen op schijf liggen.

### Hoe weet de planner vooraf hoeveel rijen er zijn?

Uit **statistieken** die `ANALYZE` verzamelt in `pg_stats`: een steekproef van de tabel, met per kolom de meest voorkomende waarden en hun frequentie, en een histogram van de verdeling. Voor `person_id > 100000` schatte hij 4.265.525 rijen; het waren er 4.280.324.

### Heeft de planner altijd gelijk?

Nee. Op `title_genre` met de zes grootste genres (71% van de rijen) koos hij een Seq Scan (59 ms), terwijl de afgedwongen Bitmap Heap Scan sneller was (38 ms). De geschatte kosten lagen dicht bij elkaar (12.511 tegenover 13.772). Waarschijnlijke oorzaken:
- de planner rekent met `random_page_cost = 4` (een pagina op een willekeurige plaats lezen = 4 keer zo duur als de volgende pagina). Dat is bedoeld voor een draaiende harde schijf, maar hier zit de hele tabel in het geheugen;
- een Seq Scan moet `genre_id IN (zes waarden)` testen voor alle 570.603 rijen.

De planner werkt met een kostenmodel, niet met een echte meting. Bij twee bijna gelijke plannen kan hij ernaast zitten, maar dan is het verschil ook klein (20 ms). In het duidelijke geval (87% van title_principal) bespaart zijn keuze 7 seconden.

*Afgewezen:* de planner dwingen met `enable_seqscan = off` in de applicatie. Dat is alleen een testinstrument: het geldt voor alle queries van de sessie en breekt de gevallen waar de Seq Scan wel de beste keuze is. `random_page_cost` aanpassen aan een SSD of veel geheugen zou wel kunnen, maar dat is een instelling voor de hele server, en die hebben we voor dit project niet aangepast.

---

## Meten

### Waarom eerst ANALYZE?

De planner kiest op basis van statistieken. Zonder recente statistieken schat hij verkeerd. Opvallend voorbeeld: voor `lower(primary_title) = 'inception'` schatte de planner **zonder** index `rows=1957` (een vaste gok van 0,5% van de tabel), want er bestonden geen statistieken over de expressie `lower(primary_title)`. Na het aanmaken van de expressie-index en `ANALYZE` verzamelt PostgreSQL ook statistieken over die expressie, en schat hij `rows=1`. Daarom eindigen `02_indexes.sql` en `tests/drop_indexes.sql` met `ANALYZE`.

### Waarom elke query drie keer, en waarom de mediaan?

De eerste keer zitten de pagina's vaak nog niet in het geheugen (koude cache) en is de query trager. Andere programma's op de laptop zorgen ook voor schommelingen. De mediaan (de middelste van drie) wordt niet meegetrokken door een uitschieter, het gemiddelde wel. Alle losse runs staan ook in `summary.md`.

### Waarom blijft een Seq Scan "read" tonen, ook na drie runs?

Een Seq Scan van een tabel groter dan een kwart van `shared_buffers` (128 MB) gebruikt een kleine ringbuffer van 256 kB in plaats van de hele cache. Zo veegt een grote scan de cache niet leeg voor andere queries. Die pagina's komen dan waarschijnlijk uit de bestandscache van Windows, en PostgreSQL telt ze als "read". Met index zat alles vanaf run 2 in "hit".

### Waarom zoekt Q5 de persoon op `imdb_nconst` en niet op naam?

Op `imdb_nconst` bestond al een UNIQUE-index. Zo meet Q5 alleen het effect van de nieuwe index op `title_principal(person_id)`, en niet nog eens dat van de naamindex uit Q4.

### Hoe zorg je ervoor dat de planner bij de genre-demo de echte waarde ziet?

Met `\gset` zet psql het resultaat van `SELECT genre_id ... WHERE name = 'Western'` in een variabele, en vult het die als vaste waarde in de volgende query in. Met een JOIN op `genre.name` zou de planner de `genre_id` pas tijdens het uitvoeren kennen en zijn statistieken over de meest voorkomende waarden niet kunnen gebruiken.
