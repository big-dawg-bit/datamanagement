# Metingen indexen

Databank `imdb` (films vanaf 2000: 391.307 films, 1.811.131 personen, 4.921.435 rijen in title_principal), PostgreSQL 17.12 lokaal op Windows, standaardinstellingen (shared_buffers 128 MB, work_mem 4 MB). Gemeten op 2026-11-30.

Werkwijze: eerst `ANALYZE`, daarna `tests/queries_indexes.sql` drie keer na elkaar uitgevoerd met `EXPLAIN (ANALYZE, BUFFERS)`.
- **voor**: alleen de indexen van PRIMARY KEY en UNIQUE (ruwe uitvoer in `before/run_1.txt` t.e.m. `run_3.txt`)
- **na**: na `02_indexes.sql` (ruwe uitvoer in `after/run_1.txt` t.e.m. `run_3.txt`)

De tijd is de **mediaan** van de drie runs (de middelste waarde), afgelezen uit "Execution Time". Pagina's = `shared hit + read` van de bovenste plan node (1 pagina = 8 kB).

## Resultaat per query

| Query | Tijd voor | Tijd na | Factor | Plan node voor | Plan node na | Pagina's voor | Pagina's na |
|---|---:|---:|---:|---|---|---:|---:|
| Q1 exacte titel `lower(primary_title) = lower('Inception')` | 89,630 ms | 0,095 ms | 943x | Parallel Seq Scan on title | Index Scan using idx_title_lower_primary_title | 4.407 | 4 |
| Q2 titel begint met `lower(primary_title) LIKE 'harry potter%'` | 119,818 ms | 0,160 ms | 749x | Parallel Seq Scan on title | Index Scan using idx_title_lower_primary_title | 4.407 | 22 |
| Q3 titel bevat `primary_title ILIKE '%zombie%'` | 146,731 ms | 2,061 ms | 71x | Parallel Seq Scan on title | Bitmap Heap Scan on title + Bitmap Index Scan on idx_title_primary_title_trgm | 4.407 | 473 |
| Q4 persoon op naam `lower(primary_name) = lower('Christopher Nolan')` | 300,508 ms | 0,026 ms | 11.558x | Parallel Seq Scan on person | Index Scan using idx_person_lower_primary_name | 13.560 | 4 |
| Q5 alle films van nm0634240 (Christopher Nolan) | 202,488 ms | 0,410 ms | 494x | Parallel Seq Scan on title_principal (+ Hash Join) | Index Scan using idx_title_principal_person_id (+ Nested Loop) | 33.649 | 285 |

## Alle runs (Execution Time in ms)

| Query | voor run 1 | voor run 2 | voor run 3 | na run 1 | na run 2 | na run 3 |
|---|---:|---:|---:|---:|---:|---:|
| Q1 | 149,917 | 85,453 | 89,630 | 0,172 | 0,091 | 0,095 |
| Q2 | 119,818 | 98,690 | 141,287 | 0,254 | 0,101 | 0,160 |
| Q3 | 146,731 | 132,066 | 152,248 | 3,755 | 2,061 | 2,009 |
| Q4 | 300,508 | 296,439 | 327,217 | 0,060 | 0,023 | 0,026 |
| Q5 | 200,497 | 202,488 | 273,429 | 0,558 | 0,410 | 0,383 |

## Wat valt op

- **Aantal pagina's**: zonder index leest elke titelquery de hele tabel `title` (4.407 pagina's = 34 MB), hoeveel rijen er ook gevonden worden. Met de B-tree zijn het er 4 (Q1): enkele indexpagina's van de wortel naar het juiste blad, en de tabelpagina met de rij zelf.
- **Q3 wint minder** (71x) dan Q1/Q2: de GIN-index levert 488 kandidaat-rijen verspreid over 459 tabelpagina's ("Heap Blocks: exact=459"), en elke kandidaat wordt nog eens gecontroleerd (Recheck).
- **Q4 wint het meest**: `person` (13.560 pagina's) is drie keer zo groot als `title`, maar met de index blijven het 4 pagina's voor 1 treffer. Hoe groter de tabel, hoe groter de winst van een index.
- **Q5**: zonder index leest PostgreSQL alle 4,9 miljoen rijen van title_principal om er 42 te vinden (Hash Join). Met de index op `person_id` springt hij meteen naar die 42 rijen (Nested Loop met Index Scan).
- **Betere schattingen**: voor Q1 schatte de planner zonder index `rows=1957` (een vaste gok van 0,5%, want er waren geen statistieken op `lower(primary_title)`). Na de expressie-index en ANALYZE schat hij `rows=1`, en dat klopt.
- **read tegenover hit**: zonder index blijven de Seq Scans in alle drie de runs "read" tonen. Een Seq Scan van een tabel groter dan een kwart van shared_buffers gebruikt een kleine ringbuffer, zodat hij de cache niet leegveegt. Die pagina's komen dan waarschijnlijk uit de bestandscache van Windows; PostgreSQL kan dat verschil zelf niet zien. Met index zit alles vanaf run 2 in "hit".
- **Schommelingen**: met index is run 1 telkens het traagst (koude cache: de indexpagina's moesten nog ingelezen worden). Zonder index schommelen de tijden zonder vast patroon (bv. Q5: 200, 202 en 273 ms). Daarom de mediaan en niet het gemiddelde: een uitschieter trekt de mediaan niet mee.

## Kost 1: ruimte op schijf

Bron: `tests/index_sizes.sql`, ruwe uitvoer in `index_sizes.txt`.

| Extra index | Soort | Grootte | Tabel | % van de tabel |
|---|---|---:|---:|---:|
| idx_title_lower_primary_title | btree | 14 MB | title 34 MB | 41% |
| idx_title_primary_title_trgm | gin | 21 MB | title 34 MB | 62% |
| idx_person_lower_primary_name | btree | 56 MB | person 106 MB | 53% |
| idx_title_principal_person_id | btree | 66 MB | title_principal 260 MB | 25% |
| idx_title_genre_genre_id | btree | 3.896 kB | title_genre 20 MB | 19% |
| idx_person_profession_profession_id | btree | 20 MB | person_profession 104 MB | 19% |
| **Totaal 6 indexen** | | **181 MB** | | |

Opvallend: de GIN-index op titels (21 MB) is groter dan de B-tree op dezelfde kolom (14 MB), want elke titel levert tientallen trigrammen op. De tabel `title` (34 MB) heeft nu samen 56 MB aan indexen: meer index dan data.

Aanmaaktijd (bron: `create_indexes.log`): van 0,2 s (title_genre) tot 2,3 s (trigram-GIN).

## Kost 2: trager schrijven (10.000 rijen, ROLLBACK)

Bron: `tests/index_insert_cost.sql`, drie keer uitgevoerd, ruwe uitvoer in `insert_cost/run_1.txt` t.e.m. `run_3.txt`. "Zonder" = de extra indexen gedropt binnen dezelfde transactie (PK/UNIQUE blijven). Mediaan van drie runs.

- **Insert-node** = de tijd van de stap "Insert on ..." in het plan: rijen in de tabel en in alle indexen schrijven.
- **Execution Time** = de hele query, inclusief de foreign-keycontroles ("Trigger for constraint ...").

| Tabel | Insert-node met | Insert-node zonder | Execution Time met | Execution Time zonder | WAL met | WAL zonder |
|---|---:|---:|---:|---:|---:|---:|
| title (lower-B-tree + trigram-GIN) | 212,995 ms | 68,559 ms | 213,046 ms | 68,579 ms | 7.489.327 bytes | 2.720.643 bytes |
| title_principal (B-tree person_id) | 36,250 ms | 16,943 ms | 230,281 ms | 184,592 ms | 2.087.114 bytes | 1.446.994 bytes |

Alle runs (Insert-node / Execution Time in ms):

| Test | run 1 | run 2 | run 3 |
|---|---|---|---|
| title met | 212,995 / 213,046 | 180,508 / 180,568 | 286,157 / 286,205 |
| title zonder | 68,559 / 68,579 | 68,381 / 68,402 | 79,688 / 79,740 |
| title_principal met | 48,359 / 271,753 | 35,457 / 219,011 | 36,250 / 230,281 |
| title_principal zonder | 19,806 / 207,377 | 16,943 / 184,592 | 16,588 / 184,436 |

Wat valt op:
- **title**: 10.000 titels toevoegen duurt met de twee extra indexen 3,1 keer zo lang (213 tegenover 69 ms) en schrijft 2,8 keer zoveel naar de WAL. We hebben de twee indexen samen gemeten, niet apart. De GIN-index krijgt per titel tientallen ingangen (een per trigram), de B-tree maar een.
- **title_principal**: het eigenlijke invoegen duurt met de index op person_id 2,1 keer zo lang (36 tegenover 17 ms). Op de hele query is het verschil kleiner (230 tegenover 185 ms, +25%), want de meeste tijd gaat naar de drie foreign-keycontroles (samen 166 tot 221 ms per run). Die staan in beide gevallen aan.
- **WAL** is het meest stabiele getal: op een paar bytes na hetzelfde in elke run, terwijl de tijden schommelen.
- **Teller van de sleutel**: elke titeltest verbruikt 10.000 nummers van de teller van `title.title_id`, ook al wordt de INSERT teruggedraaid. Na de metingen stond de teller op 511.307 terwijl `max(title_id)` 391.307 is.

Eerdere poging, niet gebruikt: de eerste versie van het script deed gewoon `VACUUM` na elke test. VACUUM sloeg toen het opkuisen van de indexen over ("index scan bypassed: 416 pages from table (1.23% of total) have 60000 dead item identifiers"), zodat elke run met meer dode indexverwijzingen startte. Het script gebruikt nu `VACUUM (INDEX_CLEANUP ON)` en alle runs hierboven zijn opnieuw gemeten. De oude uitvoer staat nog in de git-geschiedenis (commit 12236de).

## Wanneer PostgreSQL een index bewust negeert

Bron: `tests/index_ignored.sql`, drie keer uitgevoerd, ruwe uitvoer in `ignored/run_1.txt` t.e.m. `run_3.txt`. "Afgedwongen" = met `SET enable_seqscan = off` (en voor B3 ook `enable_bitmapscan = off`).

| Geval | Rijen | Plan | Geschatte kost | Tijd (mediaan) | Pagina's (run 3) |
|---|---:|---|---:|---:|---:|
| A. `person_id <= 100` | 1.547 (0,03%) | Bitmap Heap Scan via idx_title_principal_person_id | 5.847,52 | 9,862 ms | 1.174 |
| **B. `person_id > 100000`** | 4.280.324 (87%) | **Seq Scan** (keuze planner) | 95.228,59 | **502,566 ms** | 33.704 |
| B2. idem, afgedwongen | 4.280.324 | Bitmap Heap Scan via de index | 149.193,31 | 711,204 ms | 40.858 |
| B3. idem, afgedwongen | 4.280.324 | Index Scan via de index | 229.128,63 | 7.554,125 ms | 3.192.409 |
| C. genre Western | 987 (0,2%) | Bitmap Heap Scan via idx_title_genre_genre_id | 1.520,49 | 3,875 ms | 793 |
| **D. zes grootste genres** | 405.662 (71%) | **Seq Scan** (keuze planner) | 12.510,55 | **59,435 ms** | 2.525 |
| D2. idem, afgedwongen | 405.662 | Bitmap Heap Scan via de index | 13.772,09 | 38,007 ms | 2.881 |

Alle runs (Execution Time in ms):

| Geval | run 1 | run 2 | run 3 |
|---|---:|---:|---:|
| A | 9,862 | 10,303 | 8,029 |
| B | 479,356 | 570,273 | 502,566 |
| B2 | 711,204 | 877,727 | 651,679 |
| B3 | 8.191,939 | 7.554,125 | 7.438,620 |
| C | 4,263 | 3,875 | 3,605 |
| D | 66,363 | 53,298 | 59,435 |
| D2 | 38,856 | 36,396 | 38,007 |

Wat valt op:
- **B: de planner heeft gelijk.** Voor 87% van de tabel kiest hij een Seq Scan (503 ms). Met de index afgedwongen duurt het langer: 711 ms als Bitmap Heap Scan en 7.554 ms (15 keer zo traag) als Index Scan. De Index Scan bezoekt 3,2 miljoen pagina's tegenover 33.704 voor de Seq Scan: per gevonden rij springt hij naar de tabelpagina van die rij, en dezelfde pagina wordt telkens opnieuw bezocht, omdat de tabel op film gesorteerd is en niet op persoon.
- **Zelfde index, andere keuze**: A en B gebruiken dezelfde kolom, dezelfde index en dezelfde soort voorwaarde. Alleen het aantal rijen verschilt, en dat schat de planner vooraf uit zijn statistieken (A: geschat 1.793, echt 1.547; B: geschat 4.265.525, echt 4.280.324).
- **D: grensgeval, hier zit de planner ernaast.** Bij 71% van title_genre kiest hij een Seq Scan (59 ms), maar de afgedwongen Bitmap Heap Scan is sneller (38 ms). De geschatte kosten lagen dicht bij elkaar (12.511 tegenover 13.772). Bij 56% (drie genres) koos de planner in een eerste verkennende test een Seq Scan en na een nieuwe ANALYZE een Bitmap Heap Scan (geschatte kosten 10.371 tegenover 10.252; die verkennende uitvoer is niet bewaard). Rond dat punt kantelt zijn keuze al door een kleine verandering in de steekproef van ANALYZE. Waarschijnlijke oorzaken: de planner rekent met `random_page_cost = 4` (bedoeld voor een draaiende harde schijf) terwijl hier alles in het geheugen zit, en een Seq Scan moet de `IN (...)`-lijst met zes waarden voor alle 570.603 rijen testen. Les: de planner kiest op basis van een kostenmodel, niet op basis van een echte meting. Meestal is dat juist, maar bij twee bijna gelijke plannen kan hij ernaast zitten. Het verschil is dan klein (20 ms), terwijl een verkeerd plan in geval B 7 seconden kost.
