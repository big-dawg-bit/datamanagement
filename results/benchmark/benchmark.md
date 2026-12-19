# Benchmark: alle metingen op de eindtoestand van de databank

Gemeten op 2026-12-13 om 18:51 met `python tests/benchmark.py`. Per geval een opwarmrun (niet meegeteld) en 5 runs met `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`; in de tabel staat de **mediaan** van de Execution Time, met de kleinste en grootste van de 5 runs. Elke run staat in `benchmark.csv`, het volledige plan van de mediaanrun in `plans/`.

## Omgeving

- PostgreSQL: PostgreSQL 17.12 on x86_64-windows, compiled by msvc-19.44.35230, 64-bit
- CPU: 11th Gen Intel(R) Core(TM) i9-11900KF @ 3.50GHz (8 kernen, 16 threads)
- RAM: 32 GB
- Schijf: KINGSTON SNV2S1000G (SSD, NVMe, 1000 GB)
- Instellingen: shared_buffers = 128MB, work_mem = 4MB, effective_cache_size = 4GB, max_parallel_workers_per_gather = 2, jit = on

| Tabel | Rijen | Tabel | Indexen |
|---|---:|---:|---:|
| title | 391.307 | 35,3 MB | 60,9 MB |
| rating | 217.255 | 9,2 MB | 4,7 MB |
| rating_audit | 0 | 32,0 kB | 16,0 kB |
| genre | 27 | 16,0 kB | 32,0 kB |
| title_genre | 570.603 | 19,8 MB | 16,1 MB |
| person | 1.811.131 | 106,0 MB | 149,1 MB |
| profession | 46 | 16,0 kB | 32,0 kB |
| person_profession | 3.003.280 | 103,9 MB | 84,3 MB |
| role_category | 13 | 16,0 kB | 32,0 kB |
| title_principal | 4.921.435 | 263,4 MB | 171,7 MB |
| film_search | 391.307 | 174,5 MB | 73,0 MB |

## Werkwijze

- Eerst `ANALYZE` op alle tabellen hierboven.
- **Zonder extra indexen**: `DROP INDEX` binnen een transactie die met ROLLBACK eindigt. Na de ROLLBACK is de index er weer, ongewijzigd. Zo blijven de primary keys en UNIQUE-indexen gewoon bruikbaar, zoals in de oorspronkelijke meting zonder extra indexen.
- **Zonder trigger**: `ALTER TABLE ... DISABLE TRIGGER` binnen dezelfde transactie, ook teruggedraaid.
- Elke schrijfrun (naam wijzigen, titels invoegen) wordt teruggedraaid, gevolgd door `VACUUM (INDEX_CLEANUP ON)` op de geraakte tabellen, zodat elke run op dezelfde toestand start.
- Na alle metingen controleert het script dat alle extra indexen geldig zijn, alle triggers aanstaan en er geen testrijen achterbleven.

## Medianen

| Meting | Geval | Variant | Mediaan (ms) | Min–max (ms) | Triggers (ms) | Buffers hit / read | Rijen |
|---|---|---|---:|---:|---:|---:|---:|
| Indexen | Titel is precies 'Inception' | met indexen | **0,011** | 0,009 – 0,012 | – | 4 / 0 | 1 |
| Indexen | Titel is precies 'Inception' | zonder extra indexen | **86,566** | 85,463 – 148,803 | – | 828 / 3.683 | 1 |
| Indexen | Titel begint met 'harry potter' | met indexen | **0,043** | 0,026 – 0,057 | – | 22 / 0 | 19 |
| Indexen | Titel begint met 'harry potter' | zonder extra indexen | **90,433** | 84,257 – 91,503 | – | 1.671 / 2.840 | 19 |
| Indexen | Titel bevat 'zombie' | met indexen | **0,946** | 0,830 – 1,307 | – | 473 / 0 | 488 |
| Indexen | Titel bevat 'zombie' | zonder extra indexen | **120,142** | 115,393 – 150,738 | – | 2.186 / 2.325 | 488 |
| Indexen | Persoon heet precies 'Christopher Nolan' | met indexen | **0,017** | 0,012 – 0,022 | – | 4 / 0 | 1 |
| Indexen | Persoon heet precies 'Christopher Nolan' | zonder extra indexen | **257,039** | 253,092 – 321,885 | – | 1.179 / 12.382 | 1 |
| Indexen | Alle films van Christopher Nolan | met indexen | **0,191** | 0,131 – 0,298 | – | 279 / 0 | 42 |
| Indexen | Alle films van Christopher Nolan | zonder extra indexen | **208,153** | 205,118 – 282,855 | – | 1.474 / 32.590 | 42 |
| Views | v_film_detail voor een film | WHERE in de view geduwd | **0,120** | 0,107 – 0,187 | – | 38 / 0 | 1 |
| Views | v_film_detail voor een film | eerst de hele view (MATERIALIZED CTE) | **12.406,932** | 12.304,509 – 12.712,284 | – | 8.319.971 / 388.968 | 1 |
| Views | top 10 Horror | WHERE op genre en rang | **36,302** | 35,743 – 139,108 | – | 6.661 / 0 | 10 |
| Zoeken | zoekterm 'washington' | relationeel (ILIKE met joins) | **616,732** | 598,511 – 669,024 | – | 9.383 / 12.562 | 536 |
| Zoeken | zoekterm 'washington' | film_search (tsvector, GIN) | **0,279** | 0,214 – 0,435 | – | 527 / 0 | 534 |
| Zoeken | zoekterm 'washington' | search_films (beste 20, op rang) | **2,719** | 2,547 – 3,383 | – | 4.650 / 0 | 20 |
| Prijs zoektabel | naam wijzigen: Doris Day, 1 film | met synchronisatie-trigger | **1,619** | 1,112 – 1,834 | 1,482 | 21 / 0 | 0 |
| Prijs zoektabel | naam wijzigen: Doris Day, 1 film | zonder synchronisatie-trigger | **0,170** | 0,150 – 0,193 | – | 24 / 0 | 0 |
| Prijs zoektabel | naam wijzigen: Denzel Washington, 38 films | met synchronisatie-trigger | **39,260** | 37,123 – 42,530 | 39,199 | 21 / 0 | 0 |
| Prijs zoektabel | naam wijzigen: Denzel Washington, 38 films | zonder synchronisatie-trigger | **0,190** | 0,172 – 0,226 | – | 24 / 0 | 0 |
| Prijs zoektabel | naam wijzigen: Jordan Hill, 888 films | met synchronisatie-trigger | **715,274** | 704,821 – 780,843 | 715,190 | 21 / 0 | 0 |
| Prijs zoektabel | naam wijzigen: Jordan Hill, 888 films | zonder synchronisatie-trigger | **0,182** | 0,153 – 0,238 | – | 24 / 0 | 0 |
| Schrijven | 10.000 titels invoegen | alles aan (2 extra indexen + synchronisatie-trigger) | **7.936,431** | 7.721,857 – 8.606,136 | 7.748,112 | 113.128 / 97 | 0 |
| Schrijven | 10.000 titels invoegen | zonder synchronisatie-trigger | **176,011** | 166,124 – 212,391 | – | 113.225 / 0 | 0 |
| Schrijven | 10.000 titels invoegen | zonder trigger en zonder de 2 extra indexen | **62,856** | 61,007 – 66,990 | – | 61.214 / 0 | 0 |

Rijen = de rijen die de bovenste stap van het plan teruggeeft. Een UPDATE of INSERT zonder RETURNING geeft zelf geen rijen terug, vandaar 0. Triggers = de tijd in de triggers (zit al in de mediaan).

## Verhoudingen (uit de medianen)

| Geval | Snelste variant | Traagste variant | Zo veel keer sneller |
|---|---|---|---:|
| Titel is precies 'Inception' | met indexen | zonder extra indexen | 7.869,6 |
| Titel begint met 'harry potter' | met indexen | zonder extra indexen | 2.103,1 |
| Titel bevat 'zombie' | met indexen | zonder extra indexen | 127,0 |
| Persoon heet precies 'Christopher Nolan' | met indexen | zonder extra indexen | 15.119,9 |
| Alle films van Christopher Nolan | met indexen | zonder extra indexen | 1.089,8 |
| v_film_detail voor een film | WHERE in de view geduwd | eerst de hele view (MATERIALIZED CTE) | 103.391,1 |
| zoekterm 'washington' | film_search (tsvector, GIN) | relationeel (ILIKE met joins) | 2.210,5 |
| zoekterm 'washington' | search_films (beste 20, op rang) | relationeel (ILIKE met joins) | 226,8 |
| zoekterm 'washington' | film_search (tsvector, GIN) | search_films (beste 20, op rang) | 9,7 |
| naam wijzigen: Doris Day, 1 film | zonder synchronisatie-trigger | met synchronisatie-trigger | 9,5 |
| naam wijzigen: Denzel Washington, 38 films | zonder synchronisatie-trigger | met synchronisatie-trigger | 206,6 |
| naam wijzigen: Jordan Hill, 888 films | zonder synchronisatie-trigger | met synchronisatie-trigger | 3.930,1 |
| 10.000 titels invoegen | zonder synchronisatie-trigger | alles aan (2 extra indexen + synchronisatie-trigger) | 45,1 |
| 10.000 titels invoegen | zonder trigger en zonder de 2 extra indexen | alles aan (2 extra indexen + synchronisatie-trigger) | 126,3 |
| 10.000 titels invoegen | zonder trigger en zonder de 2 extra indexen | zonder synchronisatie-trigger | 2,8 |

<!-- HANDGESCHREVEN: alles hieronder blijft staan als benchmark.py opnieuw draait -->

## Herhaalbaarheid

De benchmark is drie keer na elkaar gedraaid. De CSV van elke run staat in `herhaling/` (`run_3.csv` is dezelfde als `benchmark.csv`; daaruit komen alle getallen hierboven). In alle drie de runs staan de varianten van elk geval in dezelfde volgorde, en het verschil tussen de snelste en de traagste variant is telkens van dezelfde grootte. Twee medianen van run 1 wijken duidelijk af van run 2 en 3:

- **film_search, zoekterm 'washington'**: 1,833 ms in run 1, 0,264 en 0,279 ms in run 2 en 3. In run 1 las de query 1.129 pagina's, in run 2 en 3 ongeveer 525, voor dezelfde 534 treffers. Oorzaak: de *pending list* van de GIN-index. Nieuwe ingangen in een GIN-index komen eerst in een aparte lijst, die elke zoekopdracht volledig moet lezen, tot VACUUM ze in de index verwerkt. Eerdere tests en demo's hadden (teruggedraaide) rijen in `film_search` geschreven; de VACUUM na elke schrijfrun van run 1 heeft die lijst leeggemaakt. Nagegaan met een aparte proef: een teruggedraaide hernoeming van 888 films zette 31 pagina's in de lijst, dezelfde zoekopdracht las daarna 558 in plaats van 525 buffers, en na `gin_clean_pending_list` weer 527.
- **10.000 titels invoegen zonder synchronisatie-trigger**: 359,985 ms in run 1, 188,391 en 176,011 ms in run 2 en 3. In run 1 waren de eerste drie runs van die reeks traag (360 tot 407 ms) en de laatste twee snel (178 en 194 ms), met exact dezelfde buffers (113.225 hit, 0 read). Lezen is dus niet de oorzaak. Mogelijk viel een checkpoint (elke 5 minuten) samen met die runs, maar dat kan ik met deze gegevens niet aantonen: **niet met zekerheid te verklaren**.

## Vergelijking met eerdere metingen

Vergeleken met de mediaan van de eerdere metingen in `results/indexes/summary.md`, `results/views/pushdown/summary.md` en `results/search/summary.md` (die bestanden zijn niet gewijzigd). Alle getallen die meer dan een factor 2 verschillen:

| Meting | Eerder | Nu | Factor | Verklaring |
|---|---:|---:|---:|---|
| Titel is precies 'Inception', met indexen | 0,095 ms | 0,011 ms | 8,6 sneller | A |
| Titel begint met 'harry potter', met indexen | 0,160 ms | 0,043 ms | 3,7 sneller | A |
| Titel bevat 'zombie', met indexen | 2,061 ms | 0,946 ms | 2,2 sneller | A en B |
| Alle films van Christopher Nolan, met indexen | 0,410 ms | 0,191 ms | 2,1 sneller | A en B |
| v_film_detail, WHERE in de view geduwd | 0,402 ms | 0,120 ms | 3,4 sneller | A en B |
| top 10 Horror | 79,328 ms | 36,302 ms | 2,2 sneller | B |
| film_search, zoekterm 'washington' | 7,988 ms | 0,279 ms | 28,6 sneller | B en C |
| 10.000 titels invoegen, "alles aan" | 213,046 ms | 7.936,431 ms | 37,3 trager | D |

**A. Eerste uitvoering in een nieuwe sessie.** De eerdere metingen draaiden elke run in een nieuwe psql-sessie, en elke query een keer per sessie. De eerste uitvoering van een query in een sessie moet de catalogusgegevens van de tabel en de index nog inlezen; dat zit mee in de Execution Time. De benchmark gooit precies die eerste uitvoering weg (de opwarmrun) en meet daarna vijf keer in dezelfde sessie. Bewijs: voor 'Inception' had de oude meting in run 2 en 3 al alle 4 pagina's in het geheugen (`shared hit=4`) en duurde toch 0,091 en 0,095 ms; de opwarmrun van de benchmark duurt 0,105 ms, de vijf gemeten runs 0,009 tot 0,012 ms, met dezelfde 4 pagina's.

**B. Koude cache.** In de eerdere metingen kwamen pagina's nog van schijf: `v_film_detail` las in elke oude run 11 tot 13 pagina's (`read`), top 10 Horror in elke oude run 4.869 pagina's, omdat de query ervoor, de hele view (in de benchmark ruim 8 miljoen bufferbezoeken), de cache van PostgreSQL had leeggeveegd. In de benchmark leest de opwarmrun ze in (top 10 Horror: 4.866 pagina's gelezen, 60,365 ms, ongeveer de oude tijd) en lezen de gemeten runs niets meer van schijf (36,302 ms).

**C. Pending list van de GIN-index.** De oude meting van `film_search` las 882 tot 923 pagina's, de benchmark 527. Run 2 en 3 van de oude meting draaiden bovendien vlak na een volledige herbouw van de zoektabel (ook B). Zie Herhaalbaarheid voor het mechanisme en de proef.

**D. De databank is veranderd.** De eerdere insertmeting gebeurde voordat de synchronisatie-trigger op `title` bestond. De variant die daarmee overeenkomt (twee extra indexen, geen trigger) is nu 176,011 ms tegenover 213,046 ms eerder: binnen een factor 2. Het verschil van 37 keer komt volledig van de trigger, die voor elke nieuwe titel een zoekrij opbouwt. Precies daarom is deze meting op de eindtoestand herhaald.

Alle andere vergelijkbare getallen liggen binnen een factor 2, ook alle metingen zonder extra indexen, de relationele zoekopdracht (617,954 tegenover 616,732 ms), de hele view (15.682,464 tegenover 12.406,932 ms) en alle hernoemingen.

## Conclusies (KLADVERSIE, nog na te lezen)

> Kladversie. Alle getallen zijn medianen uit `benchmark.csv` (5 runs, na een opwarmrun), of verhoudingen die daaruit berekend zijn.

**Indexen.** Elke testquery wordt met de extra index veel sneller: een titel opzoeken van 86,566 naar 0,011 ms, een titel die begint met 'harry potter' van 90,433 naar 0,043 ms, een persoon op naam van 257,039 naar 0,017 ms en alle films van een persoon van 208,153 naar 0,191 ms. Zonder index leest PostgreSQL de hele tabel (bv. 12.382 pagina's van schijf voor de persoon), met index een handvol pagina's (4). De kleinste winst is 'titel bevat zombie' (120,142 naar 0,946 ms, 127 keer): de trigramindex levert 488 kandidaten, en voor die rijen leest PostgreSQL samen 473 pagina's (index en tabel). De prijs zit bij het schrijven: 10.000 titels invoegen duurt met de twee extra indexen 176,011 ms, zonder 62,856 ms (2,8 keer zo lang).

**Waar een index niet hielp.** De relationele zoekopdracht op 'washington' (616,732 ms) gebruikt de trigramindex op `primary_title` niet: door de `OR original_title ILIKE ...` in dezelfde voorwaarde leest PostgreSQL de hele tabel `title`, en voor `ILIKE '%...%'` op namen is er helemaal geen bruikbare index, dus ook `person` wordt volledig gelezen (12.080 tot 14.706 pagina's van schijf per run). Een index helpt alleen als de voorwaarde in de vorm staat die de index kent.

**Views.** Een WHERE op een view wordt in de view geduwd: een film uit `v_film_detail` kost 0,120 ms. Dezelfde vraag waarbij eerst de hele view berekend wordt, kost 12.406,932 ms, ruim 100.000 keer zoveel. Een view kost dus niets extra, zolang PostgreSQL de filter kan doorgeven.

**Zoektabel.** Zoeken via `film_search` kost 0,279 ms tegenover 616,732 ms via de relationele tabellen (2.210 keer sneller). De functie `search_films` doet er 2,719 ms over: ze rangschikt alle treffers, haalt titel en stemmen op en sorteert, en is daarmee nog altijd 227 keer sneller dan relationeel. De prijs: een naam wijzigen kost met de synchronisatie-trigger 1,619 ms voor een persoon met 1 film (zonder trigger 0,170 ms), 39,260 ms voor 38 films en 715,274 ms voor 888 films; zonder trigger blijft het rond 0,2 ms. De kost groeit dus met het aantal films van de persoon. 10.000 titels invoegen kost met de trigger 7.936,431 ms tegenover 176,011 ms zonder (45 keer), waarvan 7.748,112 ms in de trigger zelf. Daarom zet de importer de trigger uit en bouwt hij de zoektabel op het einde in een keer op.

**Meten.** De opwarmrun is de traagste in 12 van de 25 gevallen: bij de korte queries waarvan de pagina's in het geheugen passen. Daar leest de opwarmrun de pagina's van schijf (bv. `film_search`: 526 pagina's gelezen, 3,083 ms) en de gemeten runs niet meer (0 gelezen, 0,279 ms). Bij queries die een hele tabel lezen (alle varianten zonder extra indexen, de relationele zoekopdracht) maakt opwarmen geen verschil: die lezen in elke run duizenden pagina's van schijf, want een volledige scan van een grote tabel gebruikt maar een kleine ringbuffer in het geheugen van PostgreSQL. Eerdere metingen zonder opwarmrun gaven voor korte queries tot 8,6 keer hogere tijden (zie Vergelijking).
