-- =====================================================================
-- 02_indexes.sql - extra indexen (kaart 6)
--
-- Volgorde op een lege databank: 01_schema.sql, de import, dan dit script.
-- Herhaalbaar: IF NOT EXISTS slaat een index over die al bestaat.
-- Terug verwijderen voor een demo: tests/drop_indexes.sql
--
-- Al aanwezig zonder dit script (aangemaakt door PRIMARY KEY en UNIQUE):
--   title(title_id), title(imdb_tconst), person(person_id),
--   person(imdb_nconst), title_principal(title_id, ordering),
--   title_genre(title_id, genre_id), person_profession(person_id, profession_id)
--   en de PK/UNIQUE van de kleine opzoektabellen.
--
-- Uitleg en metingen: docs/UITLEG_indexes.md en results/indexes/.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. B-tree voor zoeken op titel en op naam
-- ---------------------------------------------------------------------
-- Keuze: index op lower(kolom) met text_pattern_ops.
--   * lower(...): zoeken is hoofdletterongevoelig ("inception" vindt
--     "Inception"). De index bevat de waarden al in kleine letters.
--     Voorwaarde: de query moet exact dezelfde expressie gebruiken,
--     dus WHERE lower(primary_title) = lower('...').
--   * text_pattern_ops: vergelijkt tekens byte per byte in plaats van
--     volgens de collatie (English_United Kingdom.1252). Alleen zo kan
--     een B-tree LIKE 'begin%' gebruiken. Gelijkheid (=) werkt er ook mee.
-- Zo dient een index twee soorten zoekopdrachten: exacte titel EN
-- "titel begint met". Bewijs: tests/btree_keuze.sql en
-- results/indexes/btree_keuze.txt.
--
-- Afgewezen:
--   * gewone index (primary_title): alleen hoofdlettergevoelig =, geen
--     LIKE 'begin%' bij onze collatie.
--   * (primary_title text_pattern_ops): wel LIKE 'begin%', maar
--     hoofdlettergevoelig.
-- Nadeel van onze keuze: ORDER BY primary_title en < / > volgens de
-- collatie kunnen deze index niet gebruiken. Dat hebben we niet nodig.

CREATE INDEX IF NOT EXISTS idx_title_lower_primary_title
    ON title (lower(primary_title) text_pattern_ops);

CREATE INDEX IF NOT EXISTS idx_person_lower_primary_name
    ON person (lower(primary_name) text_pattern_ops);


-- ---------------------------------------------------------------------
-- 2. GIN-trigramindex voor "titel bevat een woord"
-- ---------------------------------------------------------------------
-- ILIKE '%zombie%' heeft een wildcard VOORAAN. Een B-tree is gesorteerd
-- op het begin van de tekst (zoals een telefoonboek op familienaam);
-- als het begin onbekend is, weet de B-tree niet waar hij moet starten
-- en blijft alleen alles doorlopen over.
--
-- pg_trgm knipt elke titel in trigrammen: stukjes van 3 tekens
-- ("zombie" -> "  z", " zo", "zom", "omb", "mbi", "bie", "ie "). De GIN-
-- index (Generalized Inverted Index) bewaart per trigram de lijst van
-- rijen die het bevatten, zoals de index achteraan een boek. Bij
-- ILIKE '%zombie%' zoekt PostgreSQL de rijen die alle trigrammen van
-- "zombie" bevatten en controleert daarna die kandidaten (Recheck).
-- pg_trgm zet trigrammen in kleine letters, dus ILIKE werkt meteen,
-- zonder lower().
--
-- pg_trgm is een "trusted" extensie: de eigenaar van de databank
-- (imdb_owner) mag ze installeren zonder superuser te zijn.

CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE INDEX IF NOT EXISTS idx_title_primary_title_trgm
    ON title USING gin (primary_title gin_trgm_ops);


-- ---------------------------------------------------------------------
-- 3. Foreign keys in de koppeltabellen
-- ---------------------------------------------------------------------
-- PostgreSQL maakt automatisch een index voor PRIMARY KEY en UNIQUE,
-- maar NIET voor een FOREIGN KEY. Een samengestelde index (a, b) helpt
-- alleen als je zoekt op a (de eerste kolom), niet op b alleen.
--
--   title_principal PK (title_id, ordering): dekt title_id, niet person_id
--     -> "alle films van een persoon" moet anders 4,9 miljoen rijen lezen.
--   title_genre PK (title_id, genre_id): dekt title_id, niet genre_id
--     -> "alle films van een genre".
--   person_profession PK (person_id, profession_id): dekt person_id,
--     niet profession_id -> "alle personen met een beroep".
-- Zo'n index versnelt ook DELETE van een genre/beroep/persoon: de
-- foreign-keycontrole moet dan niet de hele koppeltabel doorzoeken.
--
-- Bewust GEEN index op title_principal(role_category_id): er zijn maar
-- 13 rollen, "actor" alleen is al 27% van de tabel en "director" 8%.
-- We zoeken ook nooit op rol alleen, altijd via een film of een persoon.
-- En een rol wordt nooit verwijderd, dus de foreign-keycontrole heeft
-- de index ook niet nodig. Hij zou alleen schijfruimte en schrijftijd
-- kosten.

CREATE INDEX IF NOT EXISTS idx_title_principal_person_id
    ON title_principal (person_id);

CREATE INDEX IF NOT EXISTS idx_title_genre_genre_id
    ON title_genre (genre_id);

CREATE INDEX IF NOT EXISTS idx_person_profession_profession_id
    ON person_profession (profession_id);


-- ---------------------------------------------------------------------
-- 4. Statistieken bijwerken
-- ---------------------------------------------------------------------
-- Voor een index op een expressie (lower(...)) verzamelt ANALYZE ook
-- statistieken over die expressie. Zonder ANALYZE schat de planner
-- "lower(primary_title) = ..." op een vaste 0,5% van de tabel (1957
-- rijen in plaats van 1) en kiest hij soms een slechter plan.

ANALYZE title, person, title_principal, title_genre, person_profession;
