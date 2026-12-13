-- =====================================================================
-- 05b_rls.sql  -  row-level security op rating (kaart 9b)
--
-- Voorwaarde: 05_roles.sql (met junior_editor) en 05_security.sql
-- hebben gedraaid.
-- Uitvoeren als imdb_owner:  python tests/psql.py -1 -f 05b_rls.sql
--
-- Het voorbeeld: junior_editor mag ALLE ratings lezen, maar alleen de
-- ratings van films uit de laatste twee jaar wijzigen (dit jaar en
-- vorig jaar: in 2026 dus start_year 2025 en 2026). Het jaar komt uit
-- current_date: in 2027 schuift het venster vanzelf op naar 2026-2027.
--
-- GRANT en row-level security (RLS) werken samen:
--   GRANT  bepaalt WELKE TABELLEN EN KOLOMMEN een rol mag gebruiken
--          (gecontroleerd een keer per statement, fout = "permission
--          denied");
--   RLS    bepaalt WELKE RIJEN van die tabel hij ziet of mag wijzigen
--          (een extra voorwaarde per rij, als een verborgen WHERE).
-- Een rol heeft allebei nodig: zonder GRANT helpt een policy niet, en
-- zonder policy ziet hij op een tabel met RLS geen enkele rij.
--
-- Mag opnieuw draaien: ENABLE is idempotent, en elke policy wordt eerst
-- met DROP POLICY IF EXISTS verwijderd (CREATE POLICY kent geen
-- OR REPLACE). Na een nieuwe 01_schema.sql is de tabel nieuw en is RLS
-- weg: draai dan 05_security.sql en dit script opnieuw.
-- =====================================================================

SELECT current_database() AS db \gset


-- ---------------------------------------------------------------------
-- 1. GRANT: wat mag junior_editor (tabellen en kolommen)
-- ---------------------------------------------------------------------
-- Dezelfde kolomrechten als editor op rating. SELECT op title is nodig
-- voor de policy hieronder: die zoekt het jaar van de film op in title,
-- en een policy draait met de rechten van wie de query doet.
GRANT CONNECT ON DATABASE :"db" TO junior_editor;
GRANT USAGE ON SCHEMA public TO junior_editor;
GRANT SELECT ON rating, title TO junior_editor;
GRANT UPDATE (average_rating, num_votes) ON rating TO junior_editor;


-- ---------------------------------------------------------------------
-- 2. RLS aanzetten op rating
-- ---------------------------------------------------------------------
-- Vanaf nu geldt voor elke rol die NIET de eigenaar is: een rij is
-- onzichtbaar, tenzij een policy hem toelaat ("default deny").
--
-- Niet geraakt:
--   imdb_owner  de eigenaar van de tabel slaat RLS over (behalve met
--               ALTER TABLE ... FORCE ROW LEVEL SECURITY, wat we niet
--               doen). De importer (TRUNCATE + INSERT) en de
--               genummerde scripts draaien als imdb_owner.
--   de views    een gewone view leest zijn tabellen met de rechten van
--               zijn eigenaar, en dat is imdb_owner, de eigenaar van
--               rating. Dus app_read ziet via v_film_detail en
--               v_top_films_per_genre nog altijd elke rating.
--   postgres    een superuser slaat RLS altijd over.
ALTER TABLE rating ENABLE ROW LEVEL SECURITY;


-- ---------------------------------------------------------------------
-- 3. Policies: welke rijen per rol
-- ---------------------------------------------------------------------
-- Meerdere policies voor dezelfde rol en hetzelfde commando worden met
-- OR gecombineerd (PERMISSIVE, de standaard): een rij mag als een van
-- de policies hem toelaat.
--
-- USING       welke BESTAANDE rijen je ziet (SELECT) of mag aanraken
--             (UPDATE, DELETE). Een rij die faalt, wordt stil
--             overgeslagen, alsof hij niet bestaat.
-- WITH CHECK  hoe de NIEUWE rij eruit moet zien na INSERT of UPDATE.
--             Faalt die, dan geeft PostgreSQL een fout.

-- Lezen: editor en junior_editor zien alle ratings, zoals voor RLS.
-- Ook nodig voor een UPDATE: wie in WHERE of SET een kolom leest
-- (bv. num_votes = num_votes + 1), moet de rij ook mogen ZIEN.
DROP POLICY IF EXISTS rating_lezen ON rating;
CREATE POLICY rating_lezen ON rating
    FOR SELECT
    TO editor, junior_editor
    USING (true);

-- editor: mag elke rating wijzigen, zoals voor RLS. Welke kolommen
-- blijft de GRANT bepalen (alleen average_rating en num_votes).
DROP POLICY IF EXISTS rating_editor_wijzigen ON rating;
CREATE POLICY rating_editor_wijzigen ON rating
    FOR UPDATE
    TO editor
    USING (true)
    WITH CHECK (true);

-- dba: alles, op elke rij (SELECT, INSERT, UPDATE, DELETE).
DROP POLICY IF EXISTS rating_dba_alles ON rating;
CREATE POLICY rating_dba_alles ON rating
    FOR ALL
    TO dba
    USING (true)
    WITH CHECK (true);

-- junior_editor: alleen ratings van films uit de laatste twee jaar.
-- USING: welke rijen hij mag wijzigen. Een UPDATE op een oudere film
--        vindt de rij gewoon niet: UPDATE 0, geen fout.
-- WITH CHECK: de rij moet ook NA de wijziging nog bij een recente film
--        horen. Hier kan junior_editor title_id niet wijzigen (geen
--        kolomrecht), dus het kan in de praktijk niet mislukken; het
--        staat er toch voluit, zodat de regel volledig is ook als de
--        rechten later ruimer worden.
DROP POLICY IF EXISTS rating_junior_recent ON rating;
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

-- Geen policy voor app_read: die heeft geen enkel recht op rating zelf,
-- alleen op de views (en die lezen als imdb_owner, zie hierboven).
