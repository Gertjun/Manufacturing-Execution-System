# Samenwerking Chat, Work en Codex

Akkoord opdrachtgever 2 december 2026. Deze werkwijze verandert geen MES-scope of formele acceptatiecriteria.

## Verantwoordelijkheden
- Chat: centrale technische regie, functioneel ontwerp, ISA-88/95, architectuur, implementatie waar uitvoerbaar, technische eindbeoordeling en Windows-begeleiding. Ontvangt expliciete acceptatie en merge-/release-toestemming van opdrachtgever, registreert deze in GitHub en voert alleen de goedgekeurde actie uit.
- Codex: specialistische implementatie en lokale testcycli indien Chat niet doelmatig kan uitvoeren, op een eigen taakbranch; geen zelfstandig integreren, mergen, publiceren of tags zetten.
- Work: onafhankelijke, leesgerichte voortgangs- en bewijscontrole, documentatievoorstellen en signalering. Mag beoordelingsrapporten als afzonderlijke PR-commentaren plaatsen volgens de opdracht; geen bronwijzigingen, commits, labels, PR-statuswijzigingen, formele PR-goedkeuring, CI-start, merges of releases. Bestaande projectsite-automatisering blijft eigenaar van de gepubliceerde momentopname.
- Opdrachtgever: ontwerpwijzigingen, acceptatie, integratie/merge en release expliciet goedkeuren.

## Overdracht
Begin iedere taak met actuele PR-head/base en CI, AGENTS.md, CLAUDE.md, ROADMAP.md, DECISIONS.md, relevante acceptatiecriteria en het actieve werkpakket. Leg uitgangscommit, doel, grenzen, gewijzigde bestanden, tests met resultaten, ontbrekend bewijs, risico's en volgende stap vast in taakrapport/PR. Geen parallelle schrijvers op dezelfde branch. Bij uitputting tegoed: stop veilig, bewaar overdraagbare commits op taakbranch of exporteer patch; Chat kan alleen vastgelegde inhoud overnemen. GitHub is de bron van waarheid, niet een gedeelde chatsessie.

**Voortgang standaard op GitHub (D159).** Zodat Claude en ChatGPT elkaar op elk moment kunnen opvolgen: tussenverslag van de Windows-test op PR #18 na elk testblok en zodra Geert uitkomsten deelt; taakrapport op de taak-PR na elke afgeronde bouwstap; open adviezen met opties bij de taak-PR. Elk commentaar eindigt met "Volgende stap". Een opvolgende AI begint bij het laatste commentaar op PR #18 en de taak-PR, en bij ROADMAP #160.

## Teststrategie
Volg [TEST-STRATEGY.md](TEST-STRATEGY.md); dit document regelt alleen samenwerking en overdracht.

## Gestandaardiseerde overdracht (definitief na pilot #19)

- Chat maakt per afgebakende opdracht een GitHub-issue met doel, actuele integratie-head/base, scope en niet-doelen, ISA-randvoorwaarden, acceptatiecriteria, lokaal testplan, opleverings- en stopvoorwaarden. Bij iedere overdracht geeft Chat omgeving, nieuwe/bestaande chat, aanbevolen model/Effort en korte startopdracht.
- Codex: één chat per issue, eigen taakbranch vanaf actuele integratie-head, concept-PR naar integratiebranch (niet main). Herstelcycli en reviewcorrecties in dezelfde chat/PR. PR-rapport bevat issue, head/base/tree, diff, commando's, runtimes, uitkomsten, duur/herstelcycli indien beschikbaar, niet-uitgevoerde tests, risico's en resterend CI-bewijs. Nieuwe correctierapporten als PR-commentaar; eerdere rapporten behouden.
- Work: nieuwe chat per wezenlijke onafhankelijke audit, vervolgvragen in dezelfde audit-chat. Plaats rapport als afzonderlijk PR-commentaar met titel 'Onafhankelijke kwaliteitsbeoordeling – ChatGPT Work', beoordeelde head/base/tree, oordeel per criterium, onderscheid tussen eigen verificatie en gerapporteerd bewijs, ernst, beperkingen en integratieadvies. Alleen commentaarschrijfbevoegdheid voor de opgedragen audit. Chat haalt het rapport rechtstreeks uit GitHub; opdrachtgever hoeft geen rapporten te kopiëren.
- Chat: één gesprek per logisch hoofdwerkpakket/fase; nieuw gesprek bij wezenlijke onderwerpwisseling of veilige overdracht na lang gesprek. Begin nieuwe gesprekken met actuele GitHub-status, niet met verouderde chatsamenvatting. Chat legt correctieopdracht als PR-commentaar vast; Codex leest deze en de Work-review. Geen parallelle schrijvers op dezelfde branch.
- Acceptatie: opdrachtgever geeft akkoord in Chat met exacte head, scope, beperkingen en toegestane actie. Chat registreert verklaring in PR, controleert actuele head/base, onafhankelijke CI en beoogde merge-tree, haalt PR zo nodig uit conceptstatus en voert uitsluitend toegestane merge uit met head-controle. Verifieer na merge de werkelijke tree tegen geteste tree en sluit issue pas na geslaagde integratie. Geen automatische toestemming voor main, release of volgende fase.
- CI: volg de centrale teststrategie. Indien connector geen dispatch biedt, opdrachtgever start op exact benoemde branch; controleer werkelijke runmetadata/jobs via run-ID.
- Effort per taak: Light voor bekende, afgebakende correcties, documentatie en eenvoudige voortgang; Medium voor reguliere ontwikkeling en samenhangende controles; High voor migraties, autorisaties, offline, receptarchitectuur en complexe regels; Extra High selectief voor integrale audits of hardnekkige hoogrisicoproblemen, voor zover beschikbaar. Chat kiest en motiveert per overdracht; Codex standaard Medium, Work standaard Light voor eenvoudige controles. Opschalen bij complexiteit of onvoldoende resultaat; geen claim over exacte tegoedbesparing zonder meting.
- Automatisering: bestaande MES Projectomgeving blijft ongewijzigd. Gebeurtenisgestuurde PR-audits zijn nog niet ingericht of gevalideerd; alleen na afzonderlijk akkoord en gericht op betekenisvolle opleveringen, niet iedere commit. Handmatige start van Codex/Work blijft voorlopig de bewezen route.

## Historisch bewijs
De eerste Codex-pilot is afgesloten via [PR #20](https://github.com/Gertjun/Manufacturing-Execution-System/pull/20), inclusief audit, CI en acceptatie; de oorspronkelijke evaluatie staat in de [vastgelegde historische bron](https://github.com/Gertjun/Manufacturing-Execution-System/blob/552c1c97c92916d7c3ba2d6dd2215d597c99a264/docs/project/WORKFLOW.md). Geen actuele instructie.

## Eindpoort
Fase 6.1 volledig technisch afronden inclusief UX, alle bevindingen afhandelen of expliciet geaccepteerd uitstellen, relevante integrale CI en documentatie, kandidaatpakket met gecontroleerde upgrade vanaf 0186 zonder reset. Pas daarna Windows W46 hervatten volgens docs/PRAKTIJKTESTS.md. Geen fase 7/9 vooruitbouwen, geen merge of publicatie zonder akkoord.

## Budgetbewuste werkwijze (2 december 2026)

Opdrachtgever akkoord met Chat-first, Codex-on-demand en Work-on-demand. Chat implementeert afgebakende wijzigingen op eigen taakbranch waar uitvoerbaar. Codex alleen wanneer lokale interactieve uitvoering of complexe herstelcycli wezenlijke meerwaarde bieden. Lichtste geschikte effort, opschalen op concrete aanleiding; Work alleen risicogestuurd of bij kritieke mijlpalen, geen dubbele volledige bronreview. Compact bewijs, checkpoints, geen parallelle schrijvers, onafhankelijke CI en alle bestaande acceptatiepoorten behouden. Geen gemeten budgetbesparing claimen.
