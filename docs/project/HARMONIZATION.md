# Harmonisatie #29 — consolidatie en acceptatiebewijs

Status: concept, geen acceptatie/merge. Normatieve testprocedure: [TEST-STRATEGY.md](TEST-STRATEGY.md). [Bestandsregister](harmonization-register.json) is bewijsadministratie, geen tweede normatief contract.

| Werkpakket | Gewicht | Afgerond bewijs | Nog vereist |
| --- | ---: | --- | --- |
| A Documenten | 15% | 36 Markdown-bestanden geclassificeerd | Lokale padlinkcontrole, resterende conflicten en externe links/ankers |
| B Tests/fixtures | 20% | 56 test-/helper-/fixturebestanden en 6 workflows gekoppeld aan bestaande groepen; acht domeinreviews | Definitieve suitebewijs en onafhankelijke inhoudelijke review |
| C Centrale strategie | 10% | TEST-STRATEGY, AGENTS/CLAUDE/WORKFLOW, D138, T1–T4 | Eindbeoordeling |
| D Modularisatie | 25% | Vier extractiemodules, zeven cumulatieve grenzen, 2834/2834 geordende runtimecontroles gelijk | AST-multiset op huidige head, integrale regressie |
| E CI-selectie | 15% | Shadowmanifest, gerichte labels, geverifieerde Git-diff | Volledige afhankelijkheidsclosure en runtimefingerprint ontbreken; geen automatische selectie/skip geactiveerd |
| F Documentopschoning | 10% | Verouderde actieve passages verwijderd, TESTDATA-regeneratieregel gecentraliseerd, status/uitkomstregistratie verduidelijkt | Laatste link- en normatieve review |
| G Eindvalidatie | 5% | Historische SQL-vergelijking en catalogusbewijs | Onafhankelijke eindcontrole en actuele integrale CI; werkelijke runnerduur |

## Exacte SQL-vergelijking

[Baseline 46966069960](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46966069960), job 143767522058, head 88487ede1e5a9ebca09930a6a83c4bf2d84e515e; [full 46990115016](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46990115016), job 143854574999, head 36f59e29db74ceceaf3bfad8288cdb506cae5c78. Werkelijke logs op beide jobs: 2834 van 2834 controles geslaagd. Exact dezelfde geordende reeks van 2834 OK-labels (2815 unieke schrijfwijzen; duplicaten op gelijke posities). Het oorspronkelijke tests/test_regels.py is inhoudelijk gelijk aan dat op integratiebase 552c1c97c92916d7c3ba2d6dd2215d597c99a264. Geen bestaande SQL-controle wegens redundantie verwijderd. Historische runtimevergelijking bewijst geen huidige regressieacceptatie. De nieuwe broncontrole vergelijkt de volledige multiset van Python-AST-aanroepen check/faalt (ook duplicaten), niet de werking van controleflow of fixtures.

## Grenzen en beslissingen

- Cumulatieve groepen blijven op eigen exclusieve fictieve cluster; rolmutaties, vaste database-/poortnamen en fixturevolgorde niet parallel op dezelfde omgeving. Default full bevat de WP3/WP5-stabilisatietail. Vrijgavepoort 0188 en beperking 0201 blijven behouden.
- Bestaande volledige CI en D115 exact-head/base of exacte-tree bewijsbeleid ongewijzigd. De nieuwe impactreportage wordt alleen in shadowmodus uitgevoerd, is nooit een jobvoorwaarde en geeft geen regressievrijstelling. Nieuwe cross-commit- of partiële bewijsreuse niet geactiveerd. Runtime-identiteit van floating runner images en package-/databaseversies niet volledig gebonden.
- Geen complete Markdown-file redundant bevonden. Verwijder verouderde normatieve tekst, behoud unieke handleidingen, architectuur en historische bewijsinhoud. Linkscan is lexicaal en alleen lokale bestandspaden.
- Voorbereidend D137-register: 4.948 DB-identiteiten, 238 gescande bronbestanden en 21 bronvoorstelankers; volledige semantische mapping en migratieontwerp blijven WP7 na WP5/WP6. Geen hernoeming of runtimecompatibiliteitsclaim.
- Bewijsbundel uit label ci-policy-test: harmonization-review.json, shadow-impact.json; actuele base/head/tree, inventaris, AST-vergelijking, linkkandidaten. Geen automatische acceptatie.
