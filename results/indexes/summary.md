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
- **Eerste run trager**: run 1 is telkens het traagst (koude cache). Daarom de mediaan en niet het gemiddelde.
