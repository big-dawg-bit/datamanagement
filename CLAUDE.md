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
- Numbered SQL scripts: 01_schema.sql, 02_indexes.sql, 03_views.sql, 04_triggers.sql, 05_security.sql, 06_search.sql. On an empty database: run 01, then the import, then 02 to 06 in order.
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
- At the end of a card: update "Current state" below and list which checklist items of the card are done.

## Current state
Project setup only (2026-11-29). Nothing is built yet.
- Exists: git repository, .gitignore (.env, data/, import.log, __pycache__/, vendor/, node_modules/), this CLAUDE.md, and the empty folders data/, results/, tests/, docs/.
- Does not exist yet: 01_schema.sql to 06_search.sql, import_imdb.py, .env, any UITLEG file, the Laravel site.
- No database has been created and no IMDb files have been downloaded. Nothing has been run or measured.
