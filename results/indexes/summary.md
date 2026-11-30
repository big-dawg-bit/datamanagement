# Kaart 6: metingen indexen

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

| Index (kaart 6) | Soort | Grootte | Tabel | % van de tabel |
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

Bron: `tests/index_insert_cost.sql`, drie keer uitgevoerd, ruwe uitvoer in `insert_cost/run_1.txt` t.e.m. `run_3.txt`. "Zonder" = de indexen van kaart 6 gedropt binnen dezelfde transactie (PK/UNIQUE blijven). Mediaan van drie runs.

| Tabel | Insert-node met | Insert-node zonder | Execution Time met | Execution Time zonder | WAL met | WAL zonder |
|---|---:|---:|---:|---:|---:|---:|
| title (lower-B-tree + trigram-GIN) | 191,037 ms | 72,106 ms | 191,091 ms | 72,143 ms | 7.489.327 bytes | 2.720.643 bytes |
| title_principal (B-tree person_id) | 43,430 ms | 21,838 ms | 248,771 ms | 212,529 ms | 2.124.590 bytes | 1.466.464 bytes |

Alle runs (Insert-node / Execution Time in ms):

| Test | run 1 | run 2 | run 3 |
|---|---|---|---|
| title met | 408,257 / 408,347 | 191,037 / 191,091 | 177,832 / 177,881 |
| title zonder | 74,604 / 74,628 | 72,106 / 72,143 | 69,387 / 69,417 |
| title_principal met | 211,060 / 1.008,590 | 43,430 / 225,354 | 42,416 / 248,771 |
| title_principal zonder | 20,820 / 212,529 | 21,838 / 188,289 | 28,694 / 213,738 |

Wat valt op:
- **title**: 10.000 titels toevoegen duurt met de twee extra indexen 2,6 keer zo lang (191 tegenover 72 ms) en schrijft 2,8 keer zoveel WAL. Vooral de GIN-index kost: elke titel geeft tientallen trigrammen, en voor elk trigram moet een lijst bijgewerkt worden.
- **title_principal**: het eigenlijke invoegen (de node "Insert on title_principal") duurt met de index op person_id twee keer zo lang (43 tegenover 22 ms). Op de hele query is het verschil kleiner (249 tegenover 213 ms), want het grootste deel van de tijd gaat naar de drie foreign-keycontroles ("Trigger for constraint ...", samen ongeveer 190 ms). Die staan in beide gevallen aan.
- **Run 1** is telkens veel trager. Daar komen ook "fpi" (full page images) in de WAL voor: de eerste wijziging aan een pagina na een checkpoint schrijft de hele pagina naar de WAL. Bij title_principal met index duurde in run 1 ook de foreign-keycontrole op person_id 660 ms, tegenover ongeveer 70 ms in run 2 en 3 (waarschijnlijk koude cache van `person_pkey`, de index die die controle gebruikt).
