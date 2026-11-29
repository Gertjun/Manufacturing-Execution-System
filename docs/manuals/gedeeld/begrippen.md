# Begrippen

Gedeeld hoofdstuk voor alle handleidingen. Volgt [docs/mes/TERMINOLOGY.md](../../mes/TERMINOLOGY.md) (ISA-88/95, D89); hier staat hoe een begrip in de schermen heet en wat je ermee doet.

| In de schermen | Begrip (ISA) | Wat het is |
|---|---|---|
| Product | Product | Wat de fabriek maakt, met een route van processtappen (PS1–PS18, keuringen TK/EK). Planning → Producten. |
| Processtap, invoerveld | Process segment, parameter | Stap op de vloer met zijn velden. Beheer → Stappen en velden. |
| Master Recipe, revisie | Master Recipe | Het recept van een product. Elke revisie doorloopt concept → ter beoordeling → goedgekeurd → vrijgegeven. Process Engineering → Master Recipes. |
| MBR | Master Batch Record | Master Recipe plus de registratie- en kwaliteitseisen (parameters, grenzen, vereisten, instructies, lotnorm). |
| Procedure, deelprocedure, bewerking, receptfase | Procedure / Unit Procedure / Operation / Phase | De opbouw van het recept in vier niveaus. Een **receptfase** wordt in één processtap uitgevoerd. |
| Koppeling met de uitvoering | Binding | Welke receptfase in welke processtap gebeurt en welke parameter in welk invoerveld wordt geregistreerd. Zonder koppeling kan een verplichte fase of parameter niet worden vrijgegeven. |
| Doelwaarde, bedrijfstolerantie, procesgrens, specificatiegrens, statistische regelgrens | Vijf grenscategorieën | Elk apart vastgelegd. Veiligheidsgrenzen staan buiten het MES. |
| Schaalregel | Scaling rule | Hoe een waarde meeschaalt met de batch: vast, lineair of een berekening (complexe regel, in SI-eenheden). |
| Middelenvereiste, personeelsvereiste | Equipment / personnel requirement | Welke middelklasse (met minimale capaciteit) en welke kwalificatie een receptfase nodig heeft. |
| Lotnorm | Lot rule | Hoeveel batches een lot normaal telt (1–50) en of een afwijkend aantal goedkeuring van de ploegleider vraagt. |
| MOC-dossier | Management of Change | Reden en impact van een nieuwe revisie. Zonder MOC-dossier geen beoordeling. |
| Receptbeoordeling | Review | Engineering, Production en Quality keuren dezelfde momentopname goed of af. |
| Formele vrijgave | Release | Het recept geldt vanaf een tijdstip; intrekken kan, terugval op een oudere revisie gebeurt niet vanzelf. |
| Productieorder | Production Order | Hoeveelheid, eenheid en gereeddatum van een product. |
| Lot (in de planning) | Work Request | Eén lot van één productieorder, in één gebied, met de lotnorm van een vrijgegeven receptrevisie. |
| Batch (in de planning), Bezetting | Job Order | Eén batch van een lot met hoeveelheid, begin en eind, middelen en personeel. |
| Werkvrijgave | Dispatching | De ploegleider geeft een batch vrij met zijn wachtwoord; dan krijgt de batch zijn batchnummer en ontstaat de Control Recipe. Nieuwe batches ontstaan alleen zo (D98, D130). |
| Control Recipe, revisie, baseline | Control Recipe | Het recept van één batch, vast bij de vrijgave (vrijgavebaseline), opnieuw vastgelegd bij de start (startbaseline); latere goedgekeurde wijzigingen worden nieuwe revisies. |
| Lot uit een work request | Lot formation | In de lotstap vormt de operator het lot uit alle voltooide batches van het work request; afwijken van de lotnorm met reden en zo nodig goedkeuring. |
| Batchuitvoering, vasthouden | Execution state, hold | ISA-88-status van een batch (klaar voor start, actief, vastgehouden, voltooid, afgebroken). Vasthouden door de ploegleider staat los van de kwaliteitsbeoordeling. |
| Technische status, stilstand | Equipment status | Een geblokkeerd middel houdt de start tegen van de stap waarvoor het is toegewezen. |
