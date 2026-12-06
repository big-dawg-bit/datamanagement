# Werkstuk Data Management: IMDb-filmdatabank

## What this is
School project (EhB, course Data Management). A film catalogue built on the IMDb Non-Commercial Datasets (https://datasets.imdbws.com/), films only. The raw files are loaded unchanged into staging tables and then normalised into a relational model. It is graded on database concepts, and there is an oral defence where the teacher asks how and why everything works.

## Stack
- PostgreSQL running locally. No cloud database.
- Python 3 with psycopg for the importer.
- Laravel for a thin demo website (a later card).

## Concepts to demonstrate
1. Indexes and execution plans
2. Views
3. Triggers and sequences
4. Security (users, privileges, roles)
Extra, suggested by the teacher: a flat search table so one search hits title, content and actors at once, kept in sync with the relational tables.

## Data model
Ten tables: title, rating, rating_audit, genre, title_genre, person, profession, person_profession, role_category, title_principal.
- Own integer keys from explicit sequences (CREATE SEQUENCE ... OWNED BY). The IMDb codes are kept as imdb_tconst and imdb_nconst with a UNIQUE constraint.
- title_principal has primary key (title_id, ordering), because one person can appear twice in a film.
- profession is what a person does in general; role_category is their role in one specific film.
- Staging tables are UNLOGGED and have only text columns.

## File layout
- Numbered SQL scripts: 01_schema.sql, 02_indexes.sql, 03_views.sql, 04_triggers.sql, 05_roles.sql, 05_security.sql, 06_search.sql. On an empty database: run 01, then the import, then 02 to 06 in order. 05_roles.sql is the only script that runs as postgres (the user runs it); everything else runs as imdb_owner.
- import_imdb.py is the importer. Raw IMDb files go in data/ and are never committed.
- tests/ holds test and demo scripts, results/ holds saved measurements, docs/ holds documentation.

## Rules for every task
- Write code comments, documentation and UITLEG files in Dutch.
- Keep it simple. This is a school project: plain SQL I can explain beats clever SQL.
- For every card, write UITLEG_<topic>.md in Dutch: short questions and answers on what was built, why each choice was made and which alternative was rejected. I have to explain all of it myself at the defence.
- When you finish a step, explain in a few sentences what you did and why before moving on.
- No passwords in committed files. The connection string lives in .env as IMDB_DSN. Let me type passwords myself.
- Ask before anything destructive: DROP DATABASE, deleting files, or re-running a full import.
- Measurements: run ANALYZE first, run every query at least 3 times, and save the raw EXPLAIN (ANALYZE, BUFFERS) output in results/. Never invent or estimate a number.
- Commit after every finished step, not once per card: one commit per step with a clear Dutch message, and push after every commit. Check with git status that .env and data/ are not included.
- Commit messages never contain a Co-Authored-By trailer.
- At the end of a card: update "Current state" below and list which checklist items of the card are done.

## Current state
Cards 3, 4 and 5 done (2026-11-29): schema, importer and first import. Card 6 done (2026-11-30): indexes and execution plans. Card 7 done (2026-12-05): views. Card 8 done (2026-12-05): triggers and sequences. Card 9 done (2026-12-06): security. Next: card 10 (search table).
- Security: 05_roles.sql has run as postgres (by the user): group roles app_read, editor, dba (NOLOGIN); login roles app_user, editor_user, admin_user (LOGIN INHERIT, no passwords set by me; the user sets them with \password); imdb_owner is member of the three groups WITH INHERIT FALSE, SET TRUE (for SET ROLE in tests). imdb_owner still has no CREATEROLE. 05_security.sql has run on `imdb` only (not on imdb_test, which has no views/functions and where PUBLIC can still connect): PUBLIC revoked on database, schema and the fn_ functions; app_read = CONNECT, USAGE, SELECT on the 3 views only; editor = SELECT on the 10 target tables and the views, UPDATE (average_rating, num_votes) on rating, nothing on stg_; dba = ALL on database, schema, tables, sequences and our 3 functions (not ON ALL FUNCTIONS: pg_trgm functions are superuser-owned). Default privileges for objects imdb_owner creates in public: SELECT on tables to editor, ALL to dba; no default for app_read (ON TABLES also covers tables). New views for the site need an explicit GRANT in 05_security.sql; after DROP/recreate of an object, rerun 05_security.sql.
- fn_rating_audit is SECURITY DEFINER with SET search_path = pg_catalog, pg_temp and writes changed_by = session_user (column default is session_user too), so editor needs no INSERT on rating_audit.
- Card 9 built: 05_roles.sql, 05_security.sql, tests/security.sql (SET ROLE per group, ROLLBACK at the end), tests/privileges.sql (aclexplode, pg_auth_members, pg_default_acl), docs/UITLEG_security.md; results/security/ (security_output.txt, privileges_output.txt).
- Triggers: 04_triggers.sql has run on `imdb` (CREATE OR REPLACE FUNCTION/TRIGGER, all FOR EACH ROW, UPDATE only): trg_rating_votes_guard (BEFORE UPDATE on rating, rejects falling num_votes), trg_rating_audit (AFTER UPDATE on rating, writes to rating_audit unless nothing changed; changed_by = session_user, changed_at via column default), trg_title_tconst_lock (BEFORE UPDATE on title, rejects a changed imdb_tconst). Guards raise ERRCODE check_violation. Card 9 changed the rating_audit.changed_by default to session_user. The importer (TRUNCATE + INSERT) does not fire them. rating_audit is empty.
- Sequence state after card 9 tests (gaps are intended): rating_audit_id_seq at 5 (rolled-back trigger and security tests; each run of tests/security.sql adds 1), genre_id_seq at 29 with max(genre_id) 27 (rolled-back inserts of tests/sequences.sql; each rerun adds 2).
- Card 8 built: 04_triggers.sql, tests/triggers.sql (one transaction, ROLLBACK at the end, uses ON_ERROR_ROLLBACK), tests/sequences.sql, docs/UITLEG_triggers.md; results/triggers/ (triggers_output.txt, sequences_output.txt).
- Views: 03_views.sql has run on `imdb` (CREATE OR REPLACE, no materialized views): v_top_films_per_genre (rank() per genre, only films with num_votes >= 25000; no top-N cut, the app filters rang <= N), v_filmografie (one row per title_principal row), v_film_detail (one row per film, LEFT JOIN rating, genres and top_cast via scalar subqueries with string_agg; top_cast = actor/actress/self with ordering <= 5). All views are owned by imdb_owner and not updatable. 05_security.sql GRANTs SELECT on these views to app_read and editor; a DROP VIEW loses the grants, so rerun 05_security.sql after it.
- Card 7 built: 03_views.sql, tests/views.sql, tests/views_pushdown.sql, docs/UITLEG_views.md; results/views/ (views_output.txt, pushdown/run_1..3.txt, pushdown/summary.md). Pushdown medians: v_film_detail by tconst 0.402 ms vs 15,682 ms when forced to compute the whole view (MATERIALIZED CTE).
- Database: local PostgreSQL 17.12, databases `imdb` and `imdb_test` (UTF8), owner role `imdb_owner` (not a superuser). `.env` holds IMDB_DSN; `.env.example` shows the format.
- Data: title.basics, title.ratings, name.basics and title.principals (IMDb export of 2026-11-29) in data/. title.akas is not downloaded yet (needed for card 10).
- `imdb` holds the subset --min-year 2000: 391,307 films, 1,811,131 persons, 4,921,435 title_principal rows; target tables 834 MB, staging 10 GB. ANALYZE has run.
- Indexes: 02_indexes.sql has run on `imdb` (6 indexes, 181 MB, plus extension pg_trgm): lower(...) text_pattern_ops B-trees on title.primary_title and person.primary_name, a pg_trgm GIN on title.primary_title, and B-trees on title_principal(person_id), title_genre(genre_id), person_profession(profession_id). Queries must use lower(col) to hit the B-trees. tests/drop_indexes.sql removes them for a live demo.
- title_id_seq is at 511,307 while max(title_id) is 391,307: the rolled-back insert tests of card 6 consumed values (harmless gaps).
- Card 6 built: 02_indexes.sql, tests/queries_indexes.sql, tests/btree_keuze.sql, tests/index_sizes.sql, tests/index_insert_cost.sql, tests/index_ignored.sql, tests/drop_indexes.sql, docs/UITLEG_indexes.md; results/indexes/ (before/, after/, insert_cost/, ignored/, summary.md).
- Built: 01_schema.sql, import_imdb.py, tests/test_import.py + tests/fixtures/ (mini dataset, run against imdb_test), tests/verify_import.sql, tests/table_sizes.sql, tests/psql.py (starts psql with the connection from .env), docs/UITLEG_schema.md, docs/UITLEG_import.md, .gitattributes (*.tsv stays LF).
- Results in results/: test output, logs of both imports, verification and table sizes.
- Run order: `python import_imdb.py --init --min-year 2000` on an empty database (or `--skip-staging` to change the subset), then 02 to 06.
- Does not exist yet: 06_search.sql, the Laravel site (card 11).
