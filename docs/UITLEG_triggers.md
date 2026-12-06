# UITLEG triggers en sequences (kaart 8)

Korte vragen en antwoorden over de drie triggers en over de sequences: wat er gebouwd is, hoe een trigger werkt, waarom het geen CHECK-constraint kon zijn, waarom drie kleine triggers, waarom eigen sequences en waarom gaten normaal zijn. Alle uitvoer staat in `results/triggers/`.

## Wat is er gebouwd?

| Bestand | Wat |
|---|---|
| `04_triggers.sql` | drie triggers, elk met een eigen functie |
| `tests/triggers.sql` | per trigger een toegelaten en een geblokkeerde wijziging, alles teruggedraaid met ROLLBACK |
| `tests/sequences.sql` | nextval en currval, OWNED BY, een gat na ROLLBACK |
| `results/triggers/triggers_output.txt` | uitvoer van de triggertest |
| `results/triggers/sequences_output.txt` | uitvoer van de sequencedemo |

| Trigger | Tabel | Wanneer | Taak |
|---|---|---|---|
| `trg_rating_votes_guard` | rating | BEFORE UPDATE | weigeren als `num_votes` daalt |
| `trg_rating_audit` | rating | AFTER UPDATE | oude en nieuwe waarden, gebruiker en tijdstip naar `rating_audit` (niet als er niets verandert) |
| `trg_title_tconst_lock` | title | BEFORE UPDATE | weigeren als `imdb_tconst` verandert |

`rating_audit` bestond al in `01_schema.sql` met alle kolommen die nodig zijn. `changed_at` (`DEFAULT now()`) vult PostgreSQL zelf in. `changed_by` vult de trigger in met `session_user` (sinds kaart 9, zie hieronder); ook de kolomdefault is nu `session_user`.

## Hoe doe je de live demo?

```
python tests/psql.py -1 -f 04_triggers.sql       triggers aanmaken (mag opnieuw)
python tests/psql.py -f tests/triggers.sql       zes tests, daarna ROLLBACK
python tests/psql.py -f tests/sequences.sql      sequencedemo
```

## Wat toonde de test?

Uit `results/triggers/triggers_output.txt` (testfilm Inception, title_id 86933):

| Test | Wijziging | Resultaat |
|---|---|---|
| A1 audit, mag | score 8.8 -> 8.9, stemmen +100 | `UPDATE 1`, een auditrij met oud en nieuw, `changed_by = imdb_owner` |
| A2 audit, overgeslagen | `SET average_rating = average_rating, num_votes = num_votes` | `UPDATE 1`, maar geen nieuwe auditrij (blijft 1) |
| V1 stemmen, mag | stemmen +10 | `UPDATE 1`, tweede auditrij |
| V2 stemmen, geblokkeerd | stemmen naar 1000 | `ERROR: num_votes mag niet dalen (title_id 86933: van 2893897 naar 1000)`, geen auditrij |
| T1 tconst, mag | `primary_title` wijzigen | `UPDATE 1` |
| T2 tconst, geblokkeerd | `imdb_tconst` naar tt9999999 | `ERROR: imdb_tconst mag niet wijzigen (title_id 86933: tt1375666 -> tt9999999)` |

Na de ROLLBACK staat alles terug: 8.8, 2.893.787 stemmen, titel "Inception", 0 auditrijen.

---

## Triggers

### Wat is een trigger?

Een functie die PostgreSQL zelf oproept wanneer er iets met een tabel gebeurt (INSERT, UPDATE, DELETE of TRUNCATE). Je roept hem nooit zelf op. Daarom kan niemand hem vergeten: een UPDATE uit de applicatie, uit psql of uit een ander script gaat er allemaal door, ook van de eigenaar van de tabel.

In PostgreSQL bestaat een trigger uit twee delen:

1. een **functie** met `RETURNS trigger` (in PL/pgSQL), die zegt *wat* er gebeurt;
2. de **trigger** zelf (`CREATE TRIGGER`), die zegt *wanneer*: op welke tabel, BEFORE of AFTER, bij welke actie.

### Wat is het verschil tussen BEFORE en AFTER?

- **BEFORE** draait *voordat* de rij gewijzigd wordt. De trigger kan de wijziging nog tegenhouden (`RAISE EXCEPTION`) of de nieuwe waarden aanpassen (NEW wijzigen). Daarom zijn de twee bewakers BEFORE-triggers: ze moeten een slechte wijziging stoppen voor ze in de tabel komt.
- **AFTER** draait *nadat* de rij gewijzigd is. De wijziging is dan gelukt: alle BEFORE-triggers lieten haar toe en de constraints zijn in orde. Daarom is de audit een AFTER-trigger: hij logt alleen wat echt in de tabel staat.

Test V2 toont het verschil: de BEFORE-trigger weigert de UPDATE, dus de AFTER-trigger draait nooit en er komt geen auditrij bij.

Als de audit een BEFORE-trigger was, zou hij een rij kunnen loggen voor een UPDATE die daarna nog door een constraint geweigerd wordt. Dan rolt PostgreSQL de auditrij wel mee terug, maar AFTER is de duidelijkere keuze: "log wat gebeurd is".

### Wat zijn OLD en NEW?

Twee variabelen die een rij-trigger krijgt:

- **OLD** = de rij zoals ze was *voor* de UPDATE;
- **NEW** = de rij zoals ze *na* de UPDATE wordt.

Bij een UPDATE bestaan ze allebei. Bij een INSERT bestaat alleen NEW (er was nog geen rij), bij een DELETE alleen OLD (er komt geen rij meer). Alle drie onze triggers vergelijken OLD met NEW: `NEW.num_votes < OLD.num_votes`, `NEW.imdb_tconst IS DISTINCT FROM OLD.imdb_tconst`, en in de audit oud en nieuw tegenover elkaar.

### Wat geeft een triggerfunctie terug?

- Een **BEFORE**-trigger geeft `NEW` terug: "ga door met deze rij". `NULL` teruggeven zou de rij stilletjes overslaan, zonder foutmelding. Dat willen we niet: wie iets verbodens doet, moet een fout krijgen.
- Bij een **AFTER**-trigger wordt de terugkeerwaarde genegeerd, want de rij is al gewijzigd. We geven `NULL` terug.

### Wat is FOR EACH ROW?

Een rij-trigger: de functie draait een keer per gewijzigde rij. Een UPDATE op 100 ratings geeft 100 auditrijen. Het alternatief, `FOR EACH STATEMENT`, draait een keer per UPDATE-statement, ook als er 0 of een miljoen rijen veranderen, en kent OLD en NEW niet. Voor onze regels is per rij nodig.

### Waarom slaat de audit updates over die niets veranderen?

Een UPDATE die `SET num_votes = num_votes` doet, is voor PostgreSQL toch een UPDATE (test A2 geeft `UPDATE 1`) en de trigger draait. Zonder controle zou de log volstromen met rijen waarin oud gelijk is aan nieuw. Bijvoorbeeld als de applicatie bij elke "opslaan" alle kolommen terugschrijft.

De functie vergelijkt `(OLD.average_rating, OLD.num_votes) IS DISTINCT FROM (NEW.average_rating, NEW.num_votes)`. Waarom `IS DISTINCT FROM` en niet `<>`: `NULL <> 5` geeft NULL (onbekend), niet true. `IS DISTINCT FROM` behandelt NULL als een gewone waarde. Onze kolommen zijn NOT NULL, maar zo blijft het juist als dat ooit verandert.

*Alternatief:* een `WHEN (OLD.* IS DISTINCT FROM NEW.*)` op de trigger zelf. Dan roept PostgreSQL de functie niet eens op. Dat is iets sneller, maar de regel staat dan op een andere plaats dan de rest van de logica. Met de IF in de functie lees je alles op een plek.

### Wie staat er in changed_by?

`session_user`: de gebruiker die ingelogd is (in de test `imdb_owner`).

In kaart 8 was dat eerst `current_user` (via de kolomdefault). Kaart 9 maakte de auditfunctie `SECURITY DEFINER`: ze draait met de rechten van haar eigenaar, zodat een editor de auditrij niet zelf hoeft te mogen schrijven. Maar binnen zo'n functie is `current_user` de eigenaar (`imdb_owner`), voor iedereen. Dan zou de log niets meer zeggen. `session_user` blijft de ingelogde gebruiker, ook binnen de functie en ook na `SET ROLE`. Zo kan bv. `admin_user` zich met `SET ROLE editor` ook niet als iemand anders laten loggen. Meer uitleg in `UITLEG_security.md`.

### Wat gebeurt er als de transactie later teruggedraaid wordt?

Dan verdwijnt de auditrij mee. De trigger draait in dezelfde transactie als de UPDATE. Log en tabel zijn dus altijd in overeenstemming: er is nooit een auditrij voor een wijziging die niet gebeurd is. `tests/triggers.sql` bewijst dat: na de ROLLBACK zijn er weer 0 auditrijen.

---

## Waarom een trigger en geen CHECK?

### Waarom kunnen de twee bewakers geen CHECK-constraint zijn?

Een CHECK-constraint ziet alleen de **nieuwe** rij. Hij beantwoordt de vraag "is deze rij geldig?", bijvoorbeeld `num_votes >= 0` (die staat al in `01_schema.sql`).

Onze regels gaan over een **verandering**: "het aantal stemmen mag niet dalen" en "imdb_tconst mag niet anders worden". Daarvoor moet je de oude waarde kennen. Een CHECK kent geen OLD. Een rij met 1.000 stemmen is op zich perfect geldig, ze is alleen fout als ze er eerst 2.893.897 had. Dat kan alleen een trigger zien.

### Waarom niet gewoon in de applicatie controleren?

Omdat de applicatie niet de enige is die schrijft. Een UPDATE in psql, een ander script of een fout in de code gaat voorbij aan een controle in Laravel. Een trigger zit in de databank zelf en geldt voor iedereen. Hetzelfde principe als bij constraints: de databank bewaakt haar eigen regels.

### Kan tconst-slot niet met rechten (kaart 9)?

Gedeeltelijk: je kunt `UPDATE` op de kolom `imdb_tconst` intrekken voor een gebruiker. Maar de eigenaar van de tabel (`imdb_owner`) kun je zo niet echt tegenhouden: ook als hij zijn eigen recht intrekt, kan hij het zichzelf altijd opnieuw geven. Een trigger geldt voor iedereen, ook voor de eigenaar. Rechten en trigger vullen elkaar aan: rechten bepalen *wie* mag schrijven, de trigger *wat* geldig is.

### Kan iemand een trigger omzeilen?

Ja, maar niet per ongeluk. De eigenaar kan `ALTER TABLE rating DISABLE TRIGGER ...` doen. En `TRUNCATE` of een `INSERT` laten de UPDATE-triggers niet afgaan. Daarom vertraagt de importer niet (die doet TRUNCATE en INSERT). Let op: `INSERT ... ON CONFLICT DO UPDATE` laat de UPDATE-triggers wel afgaan.

---

## Drie kleine triggers

### Waarom drie kleine triggers in plaats van een grote?

- **Een taak per functie.** Elke functie is een paar regels en je ziet meteen wat ze doet. Een grote functie met "als ... dan audit, als ... dan fout, als het title is dan ..." is moeilijker te lezen en te testen.
- **Duidelijke foutmelding.** In de fout staat welke functie weigerde (`CONTEXT: PL/pgSQL function fn_rating_votes_guard()`).
- **Apart aan en uit.** Je kunt de audit uitzetten zonder de bewakers uit te zetten.
- **Andere momenten.** De bewakers moeten BEFORE draaien, de audit AFTER. Een trigger is BEFORE *of* AFTER, dus een grote trigger kan dat niet allebei.
- **Andere tabellen.** Een trigger hoort bij een tabel. De tconst-regel staat op `title`, de andere twee op `rating`.

### In welke volgorde draaien triggers op dezelfde tabel?

Eerst alle BEFORE-triggers, dan de wijziging zelf, dan alle AFTER-triggers. Als er meerdere BEFORE-triggers op dezelfde tabel en actie zijn, draait PostgreSQL ze in alfabetische volgorde van hun naam. Op `rating` is er een BEFORE- en een AFTER-trigger, dus de volgorde ligt vast: eerst de bewaker, dan de audit.

### Waarom alleen UPDATE en geen INSERT of DELETE?

Omdat de kaart dat vraagt en het de wijzigingen zijn die ertoe doen: scores worden bijgewerkt. Een nieuwe rating komt alleen uit de import. De CHECK op `rating_audit.operation` laat INSERT en DELETE al toe, dus de audit kan later uitgebreid worden zonder het schema te wijzigen.

---

## Sequences

### Wat is een sequence?

Een object in de databank dat nummers uitdeelt: 1, 2, 3, ... `nextval('genre_id_seq')` geeft het volgende nummer. De sleutelkolommen hebben `DEFAULT nextval('...')`, dus wie een rij invoegt zonder id, krijgt automatisch het volgende nummer.

### Wat is het verschil tussen nextval en currval?

- `nextval` telt op en geeft het nieuwe nummer.
- `currval` geeft het nummer dat **deze sessie** het laatst met nextval kreeg, zonder op te tellen.

`currval` voor de eerste `nextval` geeft een fout (`currval of sequence "teller_seq" is not yet defined in this session`, uit S3). currval is per sessie: als een andere gebruiker intussen nextval doet, verandert jouw currval niet. Daarom is het veilig om na een INSERT met currval te vragen welke id je net kreeg (S4: INSERT geeft 28, currval geeft 28). In de praktijk gebruiken we `INSERT ... RETURNING`, dat doet hetzelfde in een stap.

### Wat doet OWNED BY?

Het koppelt de sequence aan een kolom. `tests/sequences.sql` toont de gevolgen:

- `pg_get_serial_sequence('title', 'title_id')` vindt de sequence van de kolom (S2a, voor alle zes);
- `TRUNCATE ... RESTART IDENTITY` zet de sequence terug op 1 (S2b). De importer gebruikt dat;
- verdwijnt de tabel, dan verdwijnt de sequence mee (S2b: 1 voor de DROP, 0 erna). Zonder OWNED BY blijft er een verweesde sequence achter.

### Waarom eigen sequences en niet SERIAL?

`SERIAL` is geen echt type maar een afkorting. `title_id serial` doet achter de schermen precies onze drie stappen: `CREATE SEQUENCE`, `DEFAULT nextval(...)` en `ALTER SEQUENCE ... OWNED BY`. Het resultaat is hetzelfde. Wij schrijven ze uit omdat sequences een van de concepten zijn die we moeten tonen: zo staat de sequence zichtbaar in het script, met een naam die we zelf kozen, en kunnen we uitleggen wat er gebeurt.

*Afgewezen alternatief:* `GENERATED ALWAYS AS IDENTITY`. Dat is de SQL-standaard en vandaag de aanbevolen manier in PostgreSQL. Het verbergt de sequence net als SERIAL, en ALWAYS verbiedt ook zelf een id invullen. Voor een echt project zou dat een goede keuze zijn, maar het toont het concept sequence minder.

### Waarom zijn gaten in een sequence normaal?

Omdat `nextval` nooit teruggedraaid wordt, ook niet bij een ROLLBACK. S4 toont het: de eerste INSERT kreeg 28 en werd teruggedraaid, de tweede kreeg 29 en niet opnieuw 28. Er zijn nog altijd 27 genres, maar de sequence staat op 29. De volgende echte genre krijgt 30.

Waarom zo gebouwd: als een ROLLBACK zijn nummer zou teruggeven, zou een tweede transactie moeten wachten tot de eerste klaar is om te weten of 28 nog vrij is. Dan kan er maar een INSERT tegelijk. Door nummers nooit terug te geven, krijgt elke transactie meteen een uniek nummer zonder op een ander te wachten.

Andere oorzaken van gaten: een verwijderde rij (het nummer wordt niet hergebruikt) en een crash van de server (PostgreSQL reserveert sequencenummers vooraf, en die kunnen na een crash verloren gaan).

### Is dat een probleem?

Nee. Een sleutel moet **uniek** zijn, niet **aaneensluitend**. Niemand mag betekenis geven aan het getal 391.307 ("er zijn 391.307 films"). Tel daarvoor de rijen. In onze databank staan echte voorbeelden (S1):

| Sequence | last_value | max(id) | Oorzaak |
|---|---:|---:|---|
| `title_id_seq` | 511.307 | 391.307 | teruggedraaide insert-tests van kaart 6 |
| `rating_audit_id_seq` | 2 | (leeg) | teruggedraaide audittest van `tests/triggers.sql` |
| `genre_id_seq` | 29 | 27 | de twee teruggedraaide INSERTs van S4 |

Als je wel een doorlopende nummering nodig hebt (bv. factuurnummers, die wettelijk geen gaten mogen hebben), is een sequence het verkeerde hulpmiddel. Dan heb je een tabel met een teller nodig die je vergrendelt, en dat betekent dat INSERTs op elkaar wachten.
