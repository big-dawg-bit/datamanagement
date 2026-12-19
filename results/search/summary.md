# Meting: zoeken via de relationele tabellen vs via film_search

Script: `tests/search_plans.sql`, 3 keer gedraaid op `imdb` (391.307 films) op 2026-12-13, na `ANALYZE`. Ruwe uitvoer met de volledige plannen (`EXPLAIN (ANALYZE, BUFFERS)`): `run_1.txt`, `run_2.txt`, `run_3.txt`. Hieronder de Execution Time per run en de mediaan.

## Zoeken op "washington"

| Query | run 1 | run 2 | run 3 | mediaan |
|---|---|---|---|---|
| Q1 relationeel: ILIKE op titel, originele titel en naam (acteur, actrice, regisseur), met joins | 605,533 ms | 617,954 ms | 640,279 ms | **617,954 ms** |
| Q2 film_search: `document @@ websearch_to_tsquery('simple', 'washington')` | 2,162 ms | 8,217 ms | 7,988 ms | **7,988 ms** |

Mediaan: film_search is ongeveer **77 keer** sneller (617,954 / 7,988).

Treffers (in elke run gelijk): relationeel 536 films, film_search 534 films. Het verschil is geen fout: ILIKE zoekt een stuk tekst (`'%washington%'` vindt ook een langer woord dat "washington" bevat), de tsvector zoekt een heel woord.

Waarom Q1 traag is (zie het plan in `run_1.txt`):

- `Parallel Seq Scan on person` met `Filter: (primary_name ~~* '%washington%')`: alle 1,8 miljoen personen worden gelezen. Een `ILIKE '%...%'` met een `%` vooraan kan de B-tree op `lower(primary_name)` niet gebruiken, en voor namen is er geen trigramindex.
- `Parallel Seq Scan on title` voor het titeldeel: er is een trigramindex op `primary_title` (`02_indexes.sql`), maar door `OR original_title ILIKE ...` (zonder index) leest PostgreSQL toch de hele tabel.
- Daarna joins naar `title_principal`, `role_category` en `title`, en `Unique` om dubbels weg te halen.

Waarom Q2 snel is: `Bitmap Index Scan on idx_film_search_document`. De GIN-index geeft meteen de lijst van rijen met het woord "washington"; PostgreSQL leest alleen die 534 rijen.

Waarom Q2 in run 2 en 3 trager is dan in run 1: elke run eindigt met K4 (de volledige herbouw, 177 MB schrijven, teruggedraaid). Daarna zat film_search niet meer in het geheugen: in run 1 kwam alles uit het geheugen (`Buffers: shared hit=882`), in run 2 en 3 kwam het meeste van schijf (`read=883` en `read=923`). Ook dan blijft Q2 onder 10 ms.

## De prijs: een naam wijzigen, met en zonder synchronisatie-trigger

UPDATE van `person.primary_name`, in een transactie met ROLLBACK. "Zonder" = `ALTER TABLE person DISABLE TRIGGER trg_person_search` in dezelfde transactie.

| Geval | run 1 | run 2 | run 3 | mediaan |
|---|---|---|---|---|
| K1 Doris Day, 1 film, MET trigger | 1,706 ms | 1,380 ms | 1,254 ms | **1,380 ms** |
| K1 Doris Day, 1 film, ZONDER trigger | 0,123 ms | 0,105 ms | 0,128 ms | **0,123 ms** |
| K2 Denzel Washington, 38 films, MET trigger | 38,853 ms | 47,109 ms | 48,393 ms | **47,109 ms** |
| K2 Denzel Washington, 38 films, ZONDER trigger | 0,107 ms | 0,118 ms | 0,107 ms | **0,107 ms** |
| K3 Jordan Hill, 888 films, MET trigger | 836,085 ms | 876,423 ms | 874,927 ms | **874,927 ms** |
| K3 Jordan Hill, 888 films, ZONDER trigger | 0,197 ms | 0,118 ms | 0,127 ms | **0,127 ms** |
| K0 eerste aanroep in de sessie (Doris Day, MET trigger) | 6,554 ms | 9,900 ms | 10,615 ms | **9,900 ms** |

- Zonder trigger kost een naamwijziging ongeveer 0,1 ms, hoeveel films de persoon ook heeft: het is een rij in `person`.
- Met trigger groeit de kost met het aantal films, want elke film wordt apart opnieuw opgebouwd: ongeveer 1,24 ms per film bij K2 ((47,109 - 0,107) / 38) en 0,99 ms per film bij K3 ((874,927 - 0,127) / 888).
- Voor een gewone persoon (de mediaan is 1 film per persoon) is het verschil 1,4 ms tegen 0,1 ms. Voor de persoon met de meeste films (888) duurt een naamwijziging bijna een seconde.
- K0: de eerste keer in een sessie compileert PostgreSQL de PL/pgSQL-functies en plant hij de queries erin. Die eenmalige kost (hier 6,5 tot 10,6 ms) zit niet in K1 t.e.m. K3.

## De prijs bij een import: de hele tabel opnieuw vullen

| | run 1 | run 2 | run 3 | mediaan |
|---|---|---|---|---|
| K4 `SELECT rebuild_film_search()` (391.307 rijen, met de GIN-index aanwezig) | 53.710,937 ms | 49.800,907 ms | 50.531,419 ms | **50.531,419 ms** |

Ongeveer 50 seconden extra per import. Rij per rij via de triggers zou de importer 391.307 keer `refresh_film_search` aanroepen voor title, en daarna nog eens per rij van title_genre (570.603) en title_principal (4.921.435), telkens voor een film die al opgebouwd was. Dat is niet gemeten; daarom zet de importer de triggers uit en roept hij een keer `rebuild_film_search()` aan.

## De prijs in schijfruimte

Gemeten na de runs (uitvoer onderaan `run_3.txt`):

| | grootte |
|---|---|
| film_search (tabel) | 177 MB |
| idx_film_search_document (GIN) | 57 MB |
| film_search_pkey | 13 MB |

Ter vergelijking: de tien doeltabellen samen zijn 834 MB (`results/tabelgroottes_minyear2000.txt`). De zoektabel is dus ongeveer een vijfde van dat volume extra (177 / 834), plus haar indexen.
