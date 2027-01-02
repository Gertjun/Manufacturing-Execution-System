# Batch input GUI – proof of concept op je laptop

Dit pakket draait het hele platform op één Windows-laptop: invoerscherm, portalen Kwaliteit, Productie, Planning en Beheer, het wandscherm, de server en de database. **Je hoeft niets te installeren en geen beheerdersrechten te hebben**: Node.js en PostgreSQL zitten in het pakket. Er is geen internet nodig.

Bij de start staan er 90 dagen fictieve productie in. Je kunt ook met een lege fabriek beginnen en zelf stappen en velden inrichten.

## Starten

1. **Pak de zip uit** naar een vaste map, bijvoorbeeld `C:\MES`. Zegt Windows dat een pad te lang is, breek dan af en kies een kortere map. Gebruik een korte lokale map, niet in OneDrive (Bureaublad en Documenten worden vaak gesynchroniseerd) en niet vanuit het zip-venster zelf starten.
2. **Dubbelklik op `START.bat`.** De eerste keer maakt hij de database aan en laadt de testdata; dat duurt minder dan een minuut.
3. De browser opent vanzelf op http://localhost:3000/ met links naar het invoerscherm, de portalen en de API-documentatie.

Bij een Windows-beveiligingsmelding: stop en beoordeel de herkomst en het lokale IT-beleid; omzeil geen beveiligingsbeleid.

**Stoppen:** druk **Ctrl+C** in het zwarte venster en beantwoord de vraag "Batchtaak beëindigen (J/N)?" met **J** (of sluit gewoon het venster). De database wordt netjes afgesloten; je gegevens blijven bewaard en de volgende keer start alles direct.

## Testaccounts

Uitsluitend voor de nieuwe fictieve database: alle onderstaande persoonlijke MES-testaccounts gebruiken het demowachtwoord `demo`. De actuele MES-grants bepalen welke functies beschikbaar zijn. Historische identiteiten kunnen in een nieuwe fictieve Windows-installatie niet inloggen. Bij een upgrade worden geen demoaccounts of grants toegevoegd.

| Account | Rol |
| --- | --- |
| `mes.operator` | Operator |
| `mes.operator.b` t/m `mes.operator.g` | Fictieve collega-operators |
| `mes.supervisor.b` | Fictieve tweede ploegleider en operator |
| `mes.supervisor` | Ploegleider en operator |
| `mes.manager` | Manufacturing Manager |
| `mes.planner` | Productieplanner |
| `mes.engineer` | Procesengineer |
| `mes.eng.approver` | Engineering-beoordelaar |
| `mes.quality` | Kwaliteitsmedewerker |
| `mes.quality.approver` | Kwaliteitsbeoordelaar |
| `mes.maintenance` | Onderhoudsmedewerker, middelenbeheer en technische status |
| `mes.system` | Technisch beheer |
| `mes.security.a` | Autorisatiebeheer A, scopemapping middelen |
| `mes.security.b` | Autorisatiebeheer B |
| `mes.analyst` | Analist |
| `mes.display` | Stilstanddisplay |

**Fase 6.1 (kandidaat):** de aanvullende middelenrechten gelden bij nieuw opgebouwde fictieve testdata. Security B behoudt de onafhankelijke securityrol zonder scopemapping of technisch accountbeheer. Het persoonlijke securitykanaal vereist afzonderlijke IT-inrichting en geverifieerde TLS (zie docs/SERVER.md in de repository); het lokale pakket levert die niet standaard. Voor bestaande fictieve W46-praktijkdata (schema 0186) is een afzonderlijke kandidaat-herstelroute toegevoegd; technische en fysieke validatie staan nog open. Gebruik niet TESTDATA OPNIEUW. Stop de applicatie volledig, bewaar de originele pakketmap met data en instellingen.json en voer in de nieuwe pakketmap `runtime\\node.exe opstarten.mjs --demo-grants-herstellen` uit. Bevestig uitsluitend voor fictieve praktijkdata met `FICTIEVE W46`. Het hulpmiddel maakt eerst een offline back-up en weigert afwijkende accounts, historische/introkken of scoped grants en eerdere aanvragen voor ontbrekende rollen. Alleen de drie vaste demo-grants kunnen worden toegevoegd; gewone upgrades blijven ongewijzigd. Dit is een lokale eigenaar-fixturecorrectie, geen reguliere vierogenautorisatie. Na succes start je normaal met START.bat. De controles op demo-identiteiten vormen geen bewijs dat alle gegevens fictief zijn; die bevestiging blijft de verantwoordelijkheid van de uitvoerder.

## Wat je kunt uitproberen

- **Invoerscherm:** log in als `mes.operator`, kies bijvoorbeeld PC-01, start een stap voor een batch, vul waarden in (probeer een waarde buiten de grens) en rond af.
- **Offline:** stop de applicatie terwijl het invoerscherm open is. Het invoerscherm blijft werken en verstuurt alles zodra je START.bat weer start.
- **Kwaliteit:** de batches die op een keurresultaat wachten, de trend van S5.1 die langzaam oploopt, het lotpaspoort.
- **Productie:** werkvoorraad, doorlooptijden en de correcties.
- **Planning:** log in als `mes.planner`, maak productieorders, work requests en job orders; plan bezetting, laat de ploegleider werk vrijgeven en bekijk Weekplanning en Stappen plannen. Nieuwe batches ontstaan alleen bij werkvrijgave.
- **Wandscherm:** log in als `mes.display` voor het overzicht dat later op een tv in de hal komt.
- **Beheer:** log in als `mes.system` en bekijk onder **Server** de versie en laatste back-up. Inhoudelijke instellingen zijn uitsluitend voor afzonderlijk bevoegde MES-rollen.

## Je eigen proces inrichten

**LEGE FABRIEK.bat** maakt een lege fictieve fabriek met configuratie en zonder testaccounts. Gebruik een aparte map: deze handeling vervangt de database. Als de bootstrap is afgebroken nadat de lege database is aangemaakt, start dan `START.bat` om de initialisatie te hervatten zonder de database opnieuw op te bouwen. Vul de reden in en gebruik drie verschillende wachtwoorden. De gecontroleerde MES-bootstrap vraagt een reden en drie verschillende persoonlijke identiteiten: een System Administrator en twee Security Administrators. Iedere accounthouder kiest zelf zijn wachtwoord. Technische en inhoudelijke bevoegdheden worden niet automatisch gecombineerd.

## Wachtwoord vergeten

**BEHEERDER HERSTELLEN.bat** biedt op een bestaande identiteitsadministratie uitsluitend een hersteldiagnose; de oude directe wachtwoordreset is geblokkeerd. Gecontroleerd herstel vereist de afzonderlijke procedure in `tools/beheerder.mjs --herstel-account` en onafhankelijke persoonlijke bevestigingen. Een uitzonderlijk noodherstel vereist organisatorische escalatie.

## Databasebeveiliging

De ingebouwde PostgreSQL gebruikt afzonderlijke willekeurige wachtwoorden voor `mes_app` (applicatie) en `postgres` (technisch onderhoud), met SCRAM-SHA-256. De API weigert een verhoogde runtime-identiteit. Oude ingebouwde trust-configuraties worden offline omgezet; bij een fout stopt de starter. Bewaar de databasemap en instellingen altijd samen. Externe databases vereisen vooraf ingerichte afzonderlijke verbindingen (`db` en `beheerDb`); IT beheert authenticatie en toegangsrechten.

**PoC-grens:** de instellingen bevatten lokale databasegeheimen. Beveilig de volledige pakketmap, instellingen en back-ups met passende Windows-bestandsrechten. Deze lokale onderhoudsgrens biedt geen isolatie tegen een beheerder van de laptop of een proces met dezelfde bestandsrechten. Gebruik uitsluitend fictieve gegevens. Deel instellingen of onbeoordeelde logboeken niet.

## Back-ups

- De allereerste start maakt de database aan; dan is er nog niets om te bewaren en dus nog geen back-up. Bij **elke volgende start** maakt het pakket eerst een back-up van de database in `data\backups`. De laatste 5 blijven bewaard, en daarnaast één per dag van de laatste 7 dagen waarop je hebt gestart (samen hoogstens 12, ongeveer 1 GB).
- **Terugzetten:** dubbelklik op **`BACKUP TERUGZETTEN.bat`** en kies een nummer. De database van daarvoor blijft bewaard in de map `data`.
- Wil je de gegevens veilig stellen of meenemen? Stop de applicatie en kopieer de hele map `data` én het bijbehorende bestand `instellingen.json` naar een afgeschermde locatie.

## Opnieuw beginnen

- **`TESTDATA OPNIEUW.bat`**: verse fictieve testdata (90 dagen).
- **`LEGE FABRIEK.bat`**: alleen de configuratie, geen batches en geen testaccounts; je doorloopt de gecontroleerde bootstrap met drie persoonlijke beheeridentiteiten.

Bij beide wordt eerst een back-up gemaakt van wat er nu in staat.

## Nieuwe versie

Pak de nieuwe zip uit naar een **nieuwe map** en kopieer uit de oude map de map **`data`** en het bestand **`instellingen.json`** mee. Bij het starten wordt de database automatisch bijgewerkt; je gegevens blijven staan. Bewaar de oude map totdat de upgrade en het gegevensbehoud zijn gecontroleerd. Recepten waarvan de stapkoppelingen zijn gemaakt vóór databaseversie 0195 moet je na de upgrade opnieuw koppelen in Process Engineering; lopende batches met zo'n oud recept kunnen niet verder (alleen oude fictieve testgegevens, D97, D154).

**Middelen na de upgrade:** had een middel nog geen technische status, dan heet het "Onbekend" en kan er geen nieuw werk mee worden uitgegeven. Dat herstelt het pakket nooit vanzelf. Log in als `mes.maintenance`, open Maintenance → Middelen en status en leg per middel vast of het beschikbaar is, met een reden. Verse testdata heeft al een status. Staat er nog een oude stilstand open die niet meer klopt, beëindig die dan in het invoerscherm in de stap waar hij is gemeld; hij blijft in de historie.

Oude trust-back-ups worden bij herstel opnieuw beveiligd. Een al beveiligde back-up met andere beheercredentials vereist de bijbehorende instellingen; bij een mismatch stopt de starter zonder trust-fallback.

## Laten meekijken vanaf een tablet of andere pc

Standaard is alles alleen op de laptop zelf bereikbaar. Om in hetzelfde netwerk mee te laten kijken:

1. Stop de applicatie. Open `instellingen.json` in Kladblok en verander `"adres": "127.0.0.1"` in `"adres": "0.0.0.0"`.
2. Start opnieuw. Het venster toont het adres voor andere apparaten, bijvoorbeeld `http://192.168.1.23:3000/`.
3. Windows vraagt of Node.js het netwerk mag gebruiken: kies alleen **Privénetwerken**. Mag dat op een bedrijfslaptop niet, dan blijft het bij de laptop zelf.

Op een ander apparaat kun je de **portalen** gebruiken. Het **invoerscherm** opent daar wel, maar verstuurt niets: er staat dan "Browser niet ondersteund: niets verstuurd". De browser staat veilig versturen alleen toe op de laptop zelf of via een beveiligd adres (https). Dat regelen we bij de echte server.

## Problemen

| Melding | Oplossing |
| --- | --- |
| De ingebouwde database start niet | Draait de applicatie al in een ander venster? Sluit alle vensters en start opnieuw. Anders: poort 54329 is bezet; stel dezelfde vrije poort in onder `db.port` en `beheerDb.port` in `instellingen.json`. |
| Poort 3000 is al in gebruik | De applicatie draait al, of een ander programma gebruikt 3000; kies een andere `"poort"` in `instellingen.json`. |
| De database reageert niet | Sluit alle vensters van de applicatie, wacht even en start opnieuw. |
| Het pakket is niet volledig uitgepakt | Pak de zip opnieuw uit naar een lege, korte map, bijvoorbeeld `C:\MES`. Kopieer `data` en `instellingen.json` mee als je die al had. |
| Melding over OneDrive | Verplaats de map naar bijvoorbeeld `C:\batch-gui`. |

Lukt het niet, deel uitsluitend gecontroleerde en zo nodig geanonimiseerde foutmeldingen; deel geen wachtwoorden of instellingen.json.

## Wat zit erin

| Map of bestand | Inhoud |
| --- | --- |
| `START.bat` | Starten |
| `LEGE FABRIEK.bat`, `TESTDATA OPNIEUW.bat`, `BACKUP TERUGZETTEN.bat` | Opnieuw beginnen of terugzetten |
| `BEHEERDER HERSTELLEN.bat` | Gecontroleerde bootstrap of alleen-lezen hersteldiagnose |
| `opstarten.mjs` | Start de database, maakt back-ups, start de applicatie |
| `runtime\` | Node.js 26 LTS (officiële versie) |
| `postgres\` | PostgreSQL 18, alleen bereikbaar op deze laptop |
| `server\`, `web\` | De applicatie: server, invoerscherm en portalen |
| `db\`, `tools\` | Databaseschema, updates en fictieve testdata |
| `data\` | Wordt bij de eerste start gemaakt: jouw database, back-ups en logboek |
| `instellingen.json` | Wordt bij de eerste start gemaakt: poorten, databasegeheimen en geheime sleutel voor het inloggen |
