-- =====================================================================
-- 04_triggers.sql  -  drie kleine triggers, elk met een taak
--
-- Een trigger is een functie die PostgreSQL zelf oproept bij een INSERT,
-- UPDATE of DELETE op een tabel. Niemand kan hem "vergeten": ook een
-- query in psql of een fout in de applicatie gaat erdoor.
--
-- Bevat:
--   1. trg_rating_votes_guard  BEFORE UPDATE op rating: aantal stemmen
--                              mag niet dalen
--   2. trg_rating_audit        AFTER UPDATE op rating: oude en nieuwe
--                              waarden naar rating_audit schrijven
--   3. trg_title_tconst_lock   BEFORE UPDATE op title: imdb_tconst mag
--                              niet veranderen
--
-- Elke trigger heeft zijn eigen functie. Zo doet elke functie een ding,
-- kan je ze apart testen en apart uitzetten, en zie je aan de naam van
-- de trigger meteen welke regel een UPDATE tegenhield.
--
-- Alle drie zijn FOR EACH ROW (rij-trigger): de functie draait een keer
-- per gewijzigde rij en kent dan OLD (de rij voor de UPDATE) en NEW (de
-- rij erna). Een statement-trigger (FOR EACH STATEMENT) draait een keer
-- per UPDATE en kent OLD en NEW niet.
--
-- Alleen UPDATE: de importer leegt de tabellen met TRUNCATE en vult ze
-- met INSERT. Daarop reageren deze triggers niet, een import blijft dus
-- even snel.
--
-- Herhaalbaar: CREATE OR REPLACE FUNCTION en CREATE OR REPLACE TRIGGER
-- (bestaat sinds PostgreSQL 14) overschrijven de vorige versie.
--
-- Uitvoeren: python tests/psql.py -1 -f 04_triggers.sql
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. trg_rating_votes_guard: aantal stemmen mag niet dalen
-- ---------------------------------------------------------------------
-- BEFORE: de controle gebeurt voordat de rij gewijzigd wordt. Een
-- RAISE EXCEPTION breekt de UPDATE af en rolt de hele transactie terug;
-- er komt dan ook geen rij in rating_audit, want de AFTER-trigger
-- draait nooit.
--
-- Waarom geen CHECK-constraint? Een CHECK ziet alleen de nieuwe rij
-- (num_votes >= 0 kan wel). Om te weten of het aantal DAALT, moet je de
-- oude waarde kennen, en die heeft alleen een trigger (OLD).
--
-- ERRCODE check_violation (23514): dezelfde foutcode als een gewone
-- CHECK. De applicatie kan zo alle "regel geschonden"-fouten op een
-- manier opvangen.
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

    -- BEFORE-trigger: NEW teruggeven betekent "ga door met deze rij".
    -- (NULL teruggeven zou de rij stilletjes overslaan.)
    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_rating_votes_guard
BEFORE UPDATE ON rating
FOR EACH ROW
EXECUTE FUNCTION fn_rating_votes_guard();


-- ---------------------------------------------------------------------
-- 2. trg_rating_audit: elke echte wijziging aan rating loggen
-- ---------------------------------------------------------------------
-- AFTER: de functie draait pas als de UPDATE gelukt is, dus nadat de
-- BEFORE-trigger hem heeft toegelaten en de CHECK-constraints van rating
-- in orde zijn. We loggen dus alleen wat echt in de tabel staat. Rolt de
-- transactie later toch terug, dan verdwijnt de auditrij mee: de log
-- en de tabel blijven altijd in overeenstemming.
--
-- Updates die niets veranderen (bv. SET num_votes = num_votes) slaan we
-- over, anders vult de log zich met rijen waarin oud = nieuw.
-- IS DISTINCT FROM in plaats van <>: dat werkt ook met NULL (NULL <> 5
-- geeft NULL, niet true). Onze kolommen zijn NOT NULL, maar zo blijft
-- het juist als dat ooit verandert.
--
-- SECURITY DEFINER (kaart 9): de functie draait met de rechten van haar
-- eigenaar (imdb_owner), niet met die van wie de UPDATE doet. Zo kan de
-- rol editor een score aanpassen en komt de auditrij er toch, terwijl
-- editor zelf GEEN INSERT-recht op rating_audit heeft. Hij kan de log
-- dus niet zelf vervalsen. Zie docs/UITLEG_security.md.
-- Twee voorzorgen die bij SECURITY DEFINER horen:
--   SET search_path = pg_catalog, pg_temp
--       anders zou iemand een eigen object met dezelfde naam in een
--       schema vooraan zijn search_path kunnen zetten, en dan draait DAT
--       met de rechten van imdb_owner. Daarom ook public.rating_audit
--       voluit. pg_temp staat bewust laatst.
--   REVOKE EXECUTE ... FROM PUBLIC (in 05_security.sql)
--       wie EXECUTE heeft, mag de functie aan een EIGEN tabel hangen
--       als trigger en zo valse auditrijen laten schrijven.
--
-- changed_by = session_user, en NIET de kolomdefault current_user:
-- binnen een SECURITY DEFINER-functie is current_user de eigenaar
-- (imdb_owner). session_user is de gebruiker die ingelogd is, en die
-- verandert ook niet met SET ROLE: admin_user kan zich zo niet als
-- editor laten loggen.
-- changed_at vult de kolomdefault now() in: het begin van de transactie,
-- dus alle wijzigingen uit dezelfde transactie krijgen hetzelfde tijdstip.
CREATE OR REPLACE FUNCTION fn_rating_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    IF (OLD.average_rating, OLD.num_votes)
       IS DISTINCT FROM (NEW.average_rating, NEW.num_votes) THEN
        INSERT INTO public.rating_audit (title_id, operation,
                                         old_average_rating, new_average_rating,
                                         old_num_votes, new_num_votes,
                                         changed_by)
        VALUES (NEW.title_id, 'UPDATE',
                OLD.average_rating, NEW.average_rating,
                OLD.num_votes, NEW.num_votes,
                session_user);
    END IF;

    -- Bij een AFTER-trigger wordt de return-waarde genegeerd: de rij is
    -- al gewijzigd. NULL is de gewoonte.
    RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER trg_rating_audit
AFTER UPDATE ON rating
FOR EACH ROW
EXECUTE FUNCTION fn_rating_audit();


-- ---------------------------------------------------------------------
-- 3. trg_title_tconst_lock: imdb_tconst mag nooit veranderen
-- ---------------------------------------------------------------------
-- imdb_tconst is de link met de IMDb-bestanden. Verandert hij, dan
-- koppelt de volgende import scores en mensen aan de verkeerde film.
-- Andere kolommen van title (bv. primary_title) mogen wel wijzigen.
--
-- Waarom geen CHECK-constraint? Zelfde reden als hierboven: "de waarde
-- mag niet veranderen" vergelijkt oud met nieuw, en een CHECK kent de
-- oude waarde niet.
--
-- Dezelfde waarde opnieuw invullen (SET imdb_tconst = imdb_tconst) is
-- geen wijziging en mag dus wel.
--
-- Bewust niet "BEFORE UPDATE OF imdb_tconst": die vorm draait alleen als
-- de kolom in de SET-lijst staat. Als een latere BEFORE-trigger de kolom
-- zou aanpassen, zonder dat hij in de SET staat, glipt dat erdoor. De
-- vergelijking OLD/NEW voor elke UPDATE kost bijna niets en sluit dat uit.
CREATE OR REPLACE FUNCTION fn_title_tconst_lock()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.imdb_tconst IS DISTINCT FROM OLD.imdb_tconst THEN
        RAISE EXCEPTION 'imdb_tconst mag niet wijzigen (title_id %: % -> %)',
                        OLD.title_id, OLD.imdb_tconst, NEW.imdb_tconst
              USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_title_tconst_lock
BEFORE UPDATE ON title
FOR EACH ROW
EXECUTE FUNCTION fn_title_tconst_lock();
