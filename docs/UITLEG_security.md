# UITLEG security: gebruikers, rollen en rechten (kaart 9)

Korte vragen en antwoorden over de beveiliging: wat het verschil is tussen een gebruiker en een rol, hoe GRANT en REVOKE werken, waarom elke rol zo weinig mogelijk krijgt, waarom de applicatie alleen views ziet en hoe de audittrigger blijft werken zonder dat de editor zelf in de log mag schrijven. Alle uitvoer staat in `results/security/`.

## Wat is er gebouwd?

| Bestand | Wat | Draait als |
|---|---|---|
| `05_roles.sql` | de zes rollen en wie lid is van wat | `postgres` (superuser) |
| `05_security.sql` | alle GRANTs en REVOKEs op databank, schema, tabellen, views, sequences en functies | `imdb_owner` |
| `04_triggers.sql` | `fn_rating_audit` is nu `SECURITY DEFINER` | `imdb_owner` |
| `tests/security.sql` | per rol een statement dat lukt en een dat "permission denied" geeft | `imdb_owner` (met `SET ROLE`) |
| `tests/privileges.sql` | wie heeft welk recht op welk object, uit de systeemcatalogus | `imdb_owner` |
| `results/security/security_output.txt` | uitvoer van de test | |
| `results/security/privileges_output.txt` | uitvoer van de catalogusquery | |

| Rol | Soort | Mag |
|---|---|---|
| `app_read` | groep (NOLOGIN) | verbinden en SELECT op de drie views van kaart 7. Niets op tabellen. |
| `editor` | groep (NOLOGIN) | alle doeltabellen en views lezen, UPDATE op alleen `rating.average_rating` en `rating.num_votes` |
| `dba` | groep (NOLOGIN) | alle rechten op alle objecten in de databank |
| `app_user` | login, lid van `app_read` | de Laravel-site (kaart 11) |
| `editor_user` | login, lid van `editor` | iemand die scores bijwerkt |
| `admin_user` | login, lid van `dba` | de beheerder |

## Hoe doe je de live demo?

```
psql -X -v ON_ERROR_STOP=1 -h localhost -p 5432 -U postgres -d imdb -f 05_roles.sql   eenmalig, als postgres
python tests/psql.py -1 -f 05_security.sql     rechten uitdelen (mag opnieuw)
python tests/psql.py -f tests/security.sql     de test, alles met ROLLBACK
python tests/psql.py -f tests/privileges.sql   overzicht uit de catalogus
```

Wachtwoorden staan nergens in een bestand. Je zet ze zelf, als postgres:

```
psql -X -h localhost -U postgres -d imdb -c "\password app_user"
psql -X -h localhost -U postgres -d imdb -c "\password editor_user"
psql -X -h localhost -U postgres -d imdb -c "\password admin_user"
```

`\password` vraagt het wachtwoord twee keer en stuurt het al versleuteld (SCRAM) naar de server. Het komt dus niet in je shellgeschiedenis en niet in de serverlog, wat bij `ALTER ROLE ... PASSWORD '...'` wel kan.

## Gebruikers en rollen

### Wat is het verschil tussen een gebruiker en een rol?

In PostgreSQL bestaat alleen het begrip **rol**. Een "gebruiker" is een rol met het attribuut `LOGIN`: daarmee kan je verbinden. Een rol zonder `LOGIN` is een **groep**: je kan er niet mee inloggen, je bundelt er rechten in.

We geven de rechten altijd aan de groep, nooit aan de gebruiker. Komt er een tweede editor bij, dan maak je een loginrol en doe je `GRANT editor TO nieuwe_editor`. Je hoeft geen enkele GRANT op een tabel te herhalen, en je kan niet per ongeluk een recht vergeten. Iemand weg? `DROP ROLE` van de login, de groep blijft.

### Hoe krijgt `editor_user` de rechten van `editor`?

Door het lidmaatschap met `INHERIT` (de standaard): een lid krijgt automatisch alle rechten van de groep. De test bewijst dat met `has_table_privilege('editor_user', ...)`: `editor_user` heeft zelf geen enkele GRANT, en toch geeft PostgreSQL `t` voor SELECT op `title` en UPDATE op `rating.num_votes`.

### Waarom een apart script `05_roles.sql`, uitgevoerd als postgres?

Een rol aanmaken is serverbeheer: een rol bestaat voor de hele server, niet voor een databank. Daarvoor heb je superuser of het attribuut `CREATEROLE` nodig. `imdb_owner` heeft dat bewust niet.

| Optie | Waarom wel / niet |
|---|---|
| `imdb_owner` krijgt `CREATEROLE` | Afgewezen. Dan kan de eigenaar van de applicatiedata ook loginrollen maken en wachtwoorden zetten. Dat is meer macht dan hij nodig heeft (least privilege). |
| alles in een script, als postgres | Afgewezen. Dan worden alle tabellen en views gecontroleerd door de superuser. Een fout in een GRANT wordt dan nooit door de rechten tegengehouden. |
| **rollen als postgres, rechten als `imdb_owner`** | Gekozen. Postgres doet alleen wat echt superuser vraagt (6 rollen, 4 lidmaatschappen). Al het andere doet de eigenaar van de objecten, en die mag de rechten op zijn eigen objecten uitdelen. |

`05_roles.sql` mag twee keer draaien: een `DO`-blok maakt een rol alleen als hij nog niet bestaat (`IF NOT EXISTS (SELECT 1 FROM pg_roles ...)`), en een GRANT van een lidmaatschap dat al bestaat geeft alleen een NOTICE.

### Waarom is `imdb_owner` lid van de drie groepen, met SET maar zonder INHERIT?

Om de test te kunnen draaien zonder wachtwoorden van de loginrollen. Sinds PostgreSQL 16 heeft een lidmaatschap twee aparte opties:

- `INHERIT`: krijgt het lid de rechten van de groep automatisch?
- `SET`: mag het lid met `SET ROLE` de groep aannemen?

`GRANT app_read, editor, dba TO imdb_owner WITH INHERIT FALSE, SET TRUE` betekent: `imdb_owner` krijgt er niets bij, maar mag tijdelijk zijn rechten "inruilen" voor die van een groep. Na `SET ROLE editor` controleert PostgreSQL elk recht tegen `editor` en niet meer tegen `imdb_owner`. Daarom bewijst de test echt wat `editor` mag.

INHERIT staat uit omdat het niets toevoegt (de eigenaar heeft al alles op zijn eigen objecten) en omdat een lidmaatschap dat geen rechten geeft het duidelijkst is: je ziet in `pg_auth_members` meteen dat het alleen voor `SET ROLE` is (`tests/privileges.sql`, deel 2).

### Waarom test je met SET ROLE en niet door echt in te loggen als `editor_user`?

`SET ROLE` is genoeg voor de rechten: elk recht wordt gecontroleerd tegen `current_user`, en dat is na `SET ROLE` de groep. Echt inloggen vraagt een wachtwoord, en dat mag niet in een bestand. Wat SET ROLE niet toont:

- dat de loginrollen de rechten erven. Dat bewijst het laatste deel van de test met `has_..._privilege('editor_user', ...)`.
- wat er in `changed_by` komt. Met `SET ROLE` blijft `session_user` = `imdb_owner`. Log je echt in als `editor_user`, dan staat daar `editor_user`. Dat kan je zelf proberen nadat je een wachtwoord gezet hebt:

```
psql -h localhost -U editor_user -d imdb
BEGIN;
UPDATE rating SET num_votes = num_votes + 1 WHERE title_id = 86933;
SELECT changed_by FROM rating_audit;     -- editor_user
ROLLBACK;
```

## GRANT en REVOKE

### Hoe werken GRANT en REVOKE?

`GRANT recht ON object TO rol` geeft een recht, `REVOKE recht ON object FROM rol` neemt het weg. Een recht hoort altijd bij een soort object:

| Object | Rechten die we gebruiken |
|---|---|
| databank | `CONNECT` (verbinden), `TEMPORARY`, `CREATE` |
| schema | `USAGE` (objecten bij naam aanspreken), `CREATE` |
| tabel / view | `SELECT`, `INSERT`, `UPDATE`, `DELETE`, ... |
| kolom | `SELECT`, `UPDATE`, ... op een deel van de kolommen |
| functie | `EXECUTE` |

Je hebt ze allemaal samen nodig: `app_read` heeft `CONNECT` op de databank, `USAGE` op het schema en `SELECT` op de view. Zonder `USAGE` vindt hij de view niet eens, ook al heeft hij er SELECT op.

De eigenaar van een object heeft altijd alle rechten. Alleen de eigenaar (of een superuser) mag het object droppen of wijzigen en rechten erop uitdelen.

### Wat is PUBLIC en waarom REVOKE je ervan?

PUBLIC is "iedereen": alle rollen, ook die later nog komen. Standaard geeft PostgreSQL aan PUBLIC `CONNECT` en `TEMPORARY` op elke databank, `EXECUTE` op elke functie, en (in oude versies) `CREATE` op schema public. Zonder REVOKE kan dus elke rol op de server verbinden met `imdb`, ook een rol die niets met dit project te maken heeft.

Na `REVOKE ALL ON DATABASE imdb FROM PUBLIC` en `REVOKE ALL ON SCHEMA public FROM PUBLIC` kan een nieuwe rol niets, tot hij expliciet iets krijgt. Bewijs: in `privileges_output.txt` komt PUBLIC nergens voor, en in de test geeft de rij `public` overal `f`.

### Hoe werkt het kolomrecht van editor?

`GRANT UPDATE (average_rating, num_votes) ON rating TO editor`. PostgreSQL kijkt bij een UPDATE naar de kolommen in de `SET`-lijst. Staat daar een kolom zonder recht, dan weigert hij de hele UPDATE. Daarom faalt `UPDATE rating SET title_id = title_id` met "permission denied for table rating", ook al verandert de waarde niet.

*Alternatief:* een trigger die controleert welke kolom verandert. Afgewezen: een kolomrecht is één regel, staat in de catalogus (`pg_attribute.attacl`) en wordt al gecontroleerd voordat er een rij gelezen wordt.

### Waarom krijgt editor geen rechten op de staging-tabellen?

Dat is ruwe importdata (alleen text, ongecontroleerd); een editor heeft er niets aan. `05_security.sql` doet zelfs een expliciete `REVOKE ALL ... FROM editor` op de zes `stg_`-tabellen: na een nieuwe `01_schema.sql` zou de default privilege (zie verder) editor anders SELECT geven op de nieuwe staging-tabellen.

## Least privilege

### Wat betekent least privilege hier?

Elke rol krijgt alleen wat hij nodig heeft voor zijn taak, en niets "voor het gemak". Als een wachtwoord uitlekt of de applicatie een fout heeft, bepalen de rechten hoeveel schade er kan zijn.

| Wie lekt | Wat kan de aanvaller |
|---|---|
| `app_user` (bv. SQL-injectie in de site) | de drie views lezen. Geen tabel, geen enkele wijziging, geen auditlog. |
| `editor_user` | scores aanpassen. Geen titels, personen of genres. Elke wijziging komt in de log met zijn naam, en die log kan hij niet aanpassen. |
| `admin_user` | alle data in deze databank. Geen andere databanken, geen rollen, geen tabellen droppen. |

### Wat kan `dba` niet?

- Geen rollen maken: de test geeft "permission denied to create role". Dat is serverbeheer.
- Onze tabellen niet droppen of hun structuur wijzigen (`ALTER TABLE`): dat mag alleen de eigenaar `imdb_owner`. Schemawijzigingen gaan via de genummerde scripts.
- Niets buiten `imdb`.

`dba` kan wel in schema public nieuwe objecten maken (`CREATE` op het schema). Die zijn dan van `dba`, en de default privileges hieronder gelden er niet voor: die gaan alleen over objecten van `imdb_owner`.

### Wat doet ALTER DEFAULT PRIVILEGES?

`GRANT ... ON ALL TABLES IN SCHEMA public` geldt alleen voor wat nu bestaat. Een tabel die later komt (bv. de zoektabel van kaart 10) zou dan voor `editor` en `dba` onzichtbaar zijn. `ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO editor` zegt: "elk object dat `imdb_owner` voortaan in public maakt, krijgt automatisch dit recht". Het staat in `pg_default_acl` (`tests/privileges.sql`, deel 3).

`ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC` staat zonder `IN SCHEMA`: een default per schema kan alleen rechten toevoegen, niet wegnemen. Het wegnemen van de standaard van PUBLIC moet dus globaal.

### Waarom geen default privilege voor app_read?

`ON TABLES` geldt voor tabellen én views; PostgreSQL maakt daar geen onderscheid. Een default voor `app_read` zou hem dus SELECT geven op elke nieuwe tabel, precies wat hij niet mag. Een nieuwe view voor de site krijgt daarom een expliciete GRANT in `05_security.sql`. Dat is ook duidelijker: je ziet in één bestand wat de site mag.

### Waarom GRANT op de functies van dba alleen op onze drie?

`GRANT ALL ON ALL FUNCTIONS IN SCHEMA public` probeert ook de functies van de extensie pg_trgm (kaart 6). Die zijn eigendom van de superuser, dus `imdb_owner` kan er geen rechten op geven: dat gaf een WARNING per functie. Ze houden hun standaard `EXECUTE` voor PUBLIC; `dba` kan ze dus gewoon gebruiken.

## Waarom de applicatie alleen views krijgt

### Hoe kan app_read een view lezen zonder rechten op de tabellen eronder?

Een view draait met de rechten van zijn **eigenaar**, niet met die van wie hem leest. PostgreSQL controleert twee dingen:

1. Heeft `app_read` SELECT op de view? Ja (GRANT).
2. Heeft de eigenaar van de view (`imdb_owner`) SELECT op `title`, `rating`, `genre`, ...? Ja, hij is er eigenaar van.

`app_read` zelf wordt nooit tegen de tabellen gecontroleerd. De test toont het: `SELECT ... FROM v_film_detail` geeft Inception, `SELECT ... FROM title` geeft "permission denied for table title". `pg_views.viewowner` = `imdb_owner`.

De tegenproef in de test: met `ALTER VIEW v_film_detail SET (security_invoker = on)` (sinds PostgreSQL 15) controleert PostgreSQL de tabellen tegen wie de view leest. Dan geeft dezelfde SELECT door de view ook "permission denied for table title". Daarna zet de test het terug.

### Waarom is dat beter dan de site SELECT op de tabellen te geven?

- **Minder zichtbaar.** De view bepaalt welke kolommen en rijen de site ziet. `rating_audit`, de staging-tabellen of `person.birth_year` komen niet in de views, dus de site kan ze nooit lezen, ook niet via een fout of SQL-injectie.
- **Een vast contract.** De site hangt af van de views, niet van de tabelstructuur. Verandert een tabel, dan pas je de view aan en de site merkt niets.
- **Alleen lezen.** `app_read` heeft alleen SELECT. Zelfs als een view automatisch updatable zou zijn, kan hij er niets in schrijven.

*Alternatief:* `security_invoker = on` en de site SELECT op de tabellen geven. Afgewezen: dan ziet de site alle kolommen van die tabellen, en de view beschermt niets meer.

## De audittrigger en SECURITY DEFINER

### Wat was het probleem?

`trg_rating_audit` (kaart 8) schrijft bij elke UPDATE op `rating` een rij in `rating_audit`. Een trigger draait normaal met de rechten van wie de UPDATE doet. `editor` heeft geen INSERT op `rating_audit`, dus de UPDATE van de editor zou mislukken op de INSERT in de log.

### Welke oplossingen waren er?

| Optie | Gevolg |
|---|---|
| `GRANT INSERT ON rating_audit TO editor` (smalle grant) | Afgewezen. Dan kan de editor ook zelf rijen in de log schrijven, bv. een valse rij met `changed_by = 'iemand_anders'`. De log is dan niets meer waard: wie een wijziging doet, moet de log ervan niet kunnen vervalsen. |
| **`SECURITY DEFINER` op `fn_rating_audit`** | Gekozen. De functie draait met de rechten van haar eigenaar `imdb_owner`. De auditrij komt er, en de editor heeft zelf nog altijd geen INSERT. |

De test bewijst beide kanten: de UPDATE van `editor` schrijft een auditrij, en een rechtstreekse `INSERT INTO rating_audit` als `editor` geeft "permission denied for table rating_audit".

### SECURITY DEFINER is gevaarlijk, wat doe je ertegen?

Een SECURITY DEFINER-functie is een kleine "sudo": wie haar kan laten draaien, doet dat met de rechten van `imdb_owner`. Drie voorzorgen:

1. **`SET search_path = pg_catalog, pg_temp`** op de functie, en `public.rating_audit` voluit. Anders kan iemand een eigen tabel of functie met dezelfde naam maken in een schema vooraan zijn search_path, en dan gebruikt de functie die, met de rechten van `imdb_owner`. `pg_temp` staat bewust laatst: anders zou een tijdelijke tabel `rating_audit` voorgaan.
2. **`REVOKE EXECUTE ... FROM PUBLIC`** op de functie. Wie EXECUTE heeft, mag de functie als trigger aan een eigen tabel hangen en zo valse auditrijen laten schrijven. Een trigger die afgaat, vraagt geen EXECUTE van wie de UPDATE doet: `editor` heeft geen EXECUTE, en de audit werkt toch (zie de test).
3. **De functie doet één ding:** een vaste INSERT met OLD en NEW. Geen dynamische SQL, geen parameters van buiten.

### Waarom staat er session_user in changed_by en niet current_user?

Binnen een SECURITY DEFINER-functie is `current_user` de eigenaar, dus voor iedereen `imdb_owner`. Dan zegt de log niets meer. `session_user` is de gebruiker die ingelogd is, en die verandert niet binnen de functie en ook niet met `SET ROLE`. Daarom vult de functie `changed_by` expliciet met `session_user`, en is ook de kolomdefault in `01_schema.sql` veranderd naar `session_user`.

In de test staat `changed_by = imdb_owner`, omdat de test als `imdb_owner` inlogt en dan `SET ROLE editor` doet. Logt `editor_user` echt in, dan staat er `editor_user`.

## De rechten bekijken in de catalogus

### Waar staan de rechten?

PostgreSQL bewaart rechten als een ACL (access control list) in een kolom van de systeemcatalogus: `pg_database.datacl`, `pg_namespace.nspacl`, `pg_class.relacl` (tabellen, views, sequences), `pg_attribute.attacl` (kolommen) en `pg_proc.proacl` (functies). Een ACL ziet er zo uit: `{editor=r/imdb_owner,dba=arwdDxtm/imdb_owner}`, dus rol=letters/wie het gaf (`r` = SELECT, `w` = UPDATE, `a` = INSERT, `d` = DELETE, ...).

`tests/privileges.sql` zet die lijsten met `aclexplode()` om naar een leesbare rij per rol en object, en toont ook `pg_auth_members` (lidmaatschappen met hun INHERIT/SET-opties) en `pg_default_acl`. In psql kan het ook kort met `\dp` (tabellen), `\l` (databanken) en `\du` (rollen).

## Opgelet

- **Na een DROP zijn de rechten weg.** Draai je `01_schema.sql` opnieuw (DROP TABLE ... CASCADE, ook de views verdwijnen) of doe je een `DROP VIEW`, dan heeft het nieuwe object alleen de default privileges. Draai daarna `05_security.sql` opnieuw. `03_views.sql` opnieuw draaien kan wel: `CREATE OR REPLACE VIEW` houdt de rechten.
- **`imdb_test` is niet beveiligd.** `05_security.sql` heeft alleen op `imdb` gedraaid; op `imdb_test` mag PUBLIC nog verbinden. `imdb_test` is alleen voor de importtest en heeft geen views of triggerfuncties, dus `05_security.sql` zou daar mislukken op de GRANTs op de views. De rollen zelf bestaan wel voor de hele server.
- **Sequences tellen door.** De test rolt alles terug, maar `rating_audit_id_seq` gaat bij elke run 1 verder (een gat, zoals in kaart 8 uitgelegd).
