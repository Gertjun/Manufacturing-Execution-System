# Samenwerking Chat, Work en Codex

Akkoord opdrachtgever 2 december 2026. Deze werkwijze verandert geen MES-scope of formele acceptatiecriteria.

## Verantwoordelijkheden
- Chat: functioneel ontwerp, ISA-88/95, architectuur, onafhankelijke review, keuzes en Windows-begeleiding.
- Codex: implementatie en lokale testcycli op een eigen taakbranch; geen zelfstandig integreren, mergen, publiceren of tags zetten.
- Work: leesgerichte voortgangs- en bewijscontrole, documentatievoorstellen en signalering; geen gelijktijdige bronwijzigingen. Bestaande projectsite-automatisering blijft eigenaar van de gepubliceerde momentopname.
- Opdrachtgever: ontwerpwijzigingen, acceptatie, integratie/merge en release expliciet goedkeuren.

## Overdracht
Begin iedere taak met actuele PR-head/base en CI, AGENTS.md, CLAUDE.md, ROADMAP.md, DECISIONS.md, relevante acceptatiecriteria en het actieve werkpakket. Leg uitgangscommit, doel, grenzen, gewijzigde bestanden, tests met resultaten, ontbrekend bewijs, risico's en volgende stap vast in taakrapport/PR. Geen parallelle schrijvers op dezelfde branch. Bij uitputting tegoed: stop veilig, bewaar overdraagbare commits op taakbranch of exporteer patch; Chat kan alleen vastgelegde inhoud overnemen. GitHub is de bron van waarheid, niet een gedeelde chatsessie.

## Teststrategie
T1 lokale gerichte ontwikkeltests; T2 samenhangend deelwerkpakket lokaal valideren; T3 onafhankelijke GitHub Actions op actuele head/base en relevante uiteindelijke tree; T4 fysieke Windows-acceptatie. Gebruik bestaande scripts en CI-configuratie als contract. Geen testversoepeling of stilzwijgende skips. Alleen fictieve gegevens. Behoud alle D135/D136-schemaregels. Rapporteer versies van PostgreSQL, Node, Python en browser; afwijkende runtime is alleen ontwikkelbewijs. Indien lokale voorziening ontbreekt, expliciet melden en relevante CI inzetten. Geen zware CI per kleine wijziging.

## Eerste Codex-pilot
PR #18, integratiebranch feature/windows-acceptance-4-6. Actuele head bij start opnieuw ophalen. Eerst omgeving valideren zonder functionele wijzigingen: PostgreSQL 18, Node 26 en 22, Python/psycopg, Chrome/Chromium, npm ci, schemavoorcontrole en bestaande testcommando's. Geen echte data, geen credentials, geen externe productieverbinding. Onderzoek bestaande mislukte workflow 46861276796 (afgeleide databasedocumentatie), zonder acceptatie te claimen. Volgende functionele taak pas na omgevingsrapport en opdracht: WP5.2b toepassingsgebonden pogingregistratie; zie docs/mes/WP5-ROUTE-LOT-MATERIAL.md. Houd 0188-vrijgaveblokkade actief tot volledige keten bewezen is.

## Eindpoort
Fase 6.1 volledig technisch afronden inclusief UX, alle bevindingen afhandelen of expliciet geaccepteerd uitstellen, relevante integrale CI en documentatie, kandidaatpakket met gecontroleerde upgrade vanaf 0186 zonder reset. Pas daarna Windows W46 hervatten volgens docs/PRAKTIJKTESTS.md. Geen fase 7/9 vooruitbouwen, geen merge of publicatie zonder akkoord.
