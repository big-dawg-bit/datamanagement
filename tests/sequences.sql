-- =====================================================================
-- sequences.sql - demonstratie van de sequences uit 01_schema.sql
--
--   S1  welke sequences er zijn, en hoe ver ze staan t.o.v. max(id)
--   S2  OWNED BY: elke sequence hoort bij een kolom
--   S3  nextval en currval
--   S4  een teruggedraaide INSERT laat een gat in de nummering
--
-- Effect op de echte data: geen enkele rij verandert. S4 verbruikt wel
-- twee nummers van genre_id_seq (precies wat we willen tonen). S2 en S3
-- werken met tijdelijke (TEMP) objecten die verdwijnen aan het einde van
-- de sessie.
--
-- De verwachte waarden in de commentaren gelden voor de eerste run na
-- kaart 8. Elke volgende run telt genre_id_seq 2 verder.
--
-- Uitvoeren:
--   python tests/psql.py -f tests/sequences.sql > results/triggers/sequences_output.txt 2>&1
-- =====================================================================

-- S3 toont bewust een fout (currval voor nextval).
\set ON_ERROR_STOP off
\set ECHO queries

-- ---------------------------------------------------------------------
-- S1. De sequences en hoe ver ze staan
-- ---------------------------------------------------------------------

\echo '=== S1: elke sequence naast de hoogste id in zijn tabel ==='
-- Verwacht: genre, person, profession en role_category: last_value = max_id.
-- title_id_seq 511307 tegenover max 391307: 120.000 nummers verbruikt door
-- de teruggedraaide insert-tests van kaart 6.
-- rating_audit_id_seq 2 tegenover max NULL (lege tabel): verbruikt door de
-- teruggedraaide audittest van tests/triggers.sql.
SELECT 'genre_id_seq' AS sequence, (SELECT last_value FROM genre_id_seq) AS last_value,
       (SELECT max(genre_id) FROM genre) AS max_id
UNION ALL
SELECT 'person_id_seq', (SELECT last_value FROM person_id_seq),
       (SELECT max(person_id) FROM person)
UNION ALL
SELECT 'profession_id_seq', (SELECT last_value FROM profession_id_seq),
       (SELECT max(profession_id) FROM profession)
UNION ALL
SELECT 'rating_audit_id_seq', (SELECT last_value FROM rating_audit_id_seq),
       (SELECT max(rating_audit_id) FROM rating_audit)
UNION ALL
SELECT 'role_category_id_seq', (SELECT last_value FROM role_category_id_seq),
       (SELECT max(role_category_id) FROM role_category)
UNION ALL
SELECT 'title_id_seq', (SELECT last_value FROM title_id_seq),
       (SELECT max(title_id) FROM title);

-- ---------------------------------------------------------------------
-- S2. OWNED BY: de sequence hoort bij een kolom
-- ---------------------------------------------------------------------

\echo '=== S2a: bij welke kolom hoort elke sequence, en de DEFAULT van die kolom ==='
-- pg_get_serial_sequence(tabel, kolom) geeft de sequence die OWNED BY die
-- kolom is. Hij werkt dus alleen dankzij ALTER SEQUENCE ... OWNED BY.
-- Verwacht: 6 rijen, telkens public.<tabel>_<kolom>_seq en een default
-- nextval('<naam>'::regclass).
SELECT c.table_name, c.column_name,
       pg_get_serial_sequence(c.table_name, c.column_name) AS owned_sequence,
       c.column_default
FROM information_schema.columns c
WHERE c.table_schema = 'public'
  AND c.column_default LIKE 'nextval%'
ORDER BY c.table_name;

\echo '=== S2b: wat OWNED BY doet, op een tijdelijke tabel ==='
-- Zelfde drie stappen als in 01_schema.sql, maar TEMP: dit verdwijnt
-- vanzelf en raakt de echte tabellen niet.
CREATE TEMP SEQUENCE demo_id_seq;
CREATE TEMP TABLE demo (
    demo_id integer PRIMARY KEY DEFAULT nextval('demo_id_seq'),
    naam    text
);
ALTER SEQUENCE demo_id_seq OWNED BY demo.demo_id;

-- Verwacht: id 1, 2, 3.
INSERT INTO demo (naam) VALUES ('a'), ('b'), ('c') RETURNING demo_id, naam;

-- Gevolg 1 van OWNED BY: TRUNCATE ... RESTART IDENTITY zet de sequence
-- terug op het begin (zo doet de importer het ook).
-- Verwacht: de volgende rij krijgt weer id 1.
TRUNCATE demo RESTART IDENTITY;
INSERT INTO demo (naam) VALUES ('d') RETURNING demo_id, naam;

-- Gevolg 2 van OWNED BY: de sequence verdwijnt mee met de tabel.
-- Verwacht: 1 voor de DROP, 0 erna.
SELECT count(*) AS sequence_bestaat FROM pg_class WHERE relname = 'demo_id_seq';
DROP TABLE demo;
SELECT count(*) AS sequence_bestaat FROM pg_class WHERE relname = 'demo_id_seq';

-- ---------------------------------------------------------------------
-- S3. nextval en currval
-- ---------------------------------------------------------------------

\echo '=== S3: nextval en currval op een tijdelijke sequence ==='
CREATE TEMP SEQUENCE teller_seq;

-- currval = de laatste waarde die DEZE SESSIE met nextval kreeg. Zolang
-- deze sessie nog geen nextval deed, bestaat die niet.
-- Verwacht: ERROR:  currval of sequence "teller_seq" is not yet defined in this session
SELECT currval('teller_seq');

-- nextval telt op en geeft het nieuwe nummer. currval verandert niets.
-- Verwacht: 1, dan 1 en 1 (currval leest alleen), dan 2.
SELECT nextval('teller_seq');
SELECT currval('teller_seq') AS eerste_keer, currval('teller_seq') AS tweede_keer;
SELECT nextval('teller_seq');

-- currval is per sessie: zelfs als een andere gebruiker intussen nextval
-- doet, blijft currval in deze sessie 2. Daarom is currval veilig om
-- "de id die ik net kreeg" op te vragen.
DROP SEQUENCE teller_seq;

-- ---------------------------------------------------------------------
-- S4. Een teruggedraaide INSERT laat een gat
-- ---------------------------------------------------------------------

\echo '=== S4: twee INSERTs in genre, allebei teruggedraaid ==='
-- Verwacht: genre_id 28. currval geeft hetzelfde: 28.
BEGIN;
INSERT INTO genre (name) VALUES ('Testgenre A') RETURNING genre_id, name;
SELECT currval('genre_id_seq');
ROLLBACK;

-- Verwacht: genre_id 29, niet 28. De ROLLBACK heeft de rij verwijderd,
-- maar niet het nummer teruggegeven.
BEGIN;
INSERT INTO genre (name) VALUES ('Testgenre B') RETURNING genre_id, name;
ROLLBACK;

\echo '=== S4: resultaat: geen nieuwe rijen, maar de sequence staat 2 verder ==='
-- Verwacht: 27 genres, max_id 27, last_value 29. De nummers 28 en 29
-- zijn voorgoed weg: de volgende echte genre krijgt 30.
SELECT count(*) AS genres, max(genre_id) AS max_id,
       (SELECT last_value FROM genre_id_seq) AS last_value
FROM genre;
