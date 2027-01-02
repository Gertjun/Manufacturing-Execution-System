# Changelog – wat is er per versie veranderd

> **Dit bestand:** per versie wat er nieuw of anders is, in gewone taal. Het is de enige geschiedenis van het project.
> **Niet hier:** waarom iets zo is gekozen → [`DECISIONS.md`](DECISIONS.md); wat er nog komt → [`ROADMAP.md`](ROADMAP.md).

Eén versienummer voor het hele platform (`MAJOR.MINOR.PATCH`, D88). Nog niet uitgegeven wijzigingen staan onder Unreleased. Achter de datum staan de nummers van de roadmappunten die in die versie zijn gebouwd. Alle gegevens zijn fictief.

## Unreleased

- De testreeks werkt weer na de jaarwisseling: de fictieve batches van de invoertest hebben vaste nummers. Het databaseoverzicht en de diagrammen staan op schema 0312. Aan het programma is niets veranderd.
- Gevonden bij het vooraf doorlopen van de Windows-hertest (#196):
  - Start een collega net eerder dezelfde stap, dan zegt "Start geweigerd" nu wie er al bezig is, in plaats van "Gegevens zijn ondertussen gewijzigd; laad opnieuw". Ook de ploegleider leest dat bij Invoer om na te kijken.
  - De uitleg bij het laptoppakket klopt weer: op een ander apparaat werken alleen de portalen. Het invoerscherm verstuurt daar niets, omdat de browser dat zonder beveiligd adres niet veilig toestaat.
- Schermen volgens het goedgekeurde voorbeeld, deel 6: Maintenance, Beheer, startpagina en hulp (D209, #196, #197, migratie 0312):
  - Middelen en status: één lijst met wat aandacht vraagt bovenaan. Klik op een middel voor alles over dat middel; daar wijzig je ook de status.
  - Middelen beheren: links kies je Middelen, Locaties, Klassen of Machines, in plaats van zes blokken onder elkaar. Handelingen staan onder Meer.
  - Eigenschappen en capaciteit: bij het toevoegen zeg je of de waarde de capaciteit is. Middelen zonder capaciteit staan bovenaan.
  - Gewone woorden: machine in plaats van fysieke asset, locatie in plaats van knooppunt, Pc's bij middelen in plaats van Werkstationkoppelingen, Rechten per gebied en middel in plaats van Scopemapping.
  - Een formulier in een venster blijft open als het opslaan niet lukt, met de reden en wat je had ingevuld.
  - Beheer: per regel één of twee knoppen, de rest onder Meer. Lange lijsten schuiven in hun eigen vak, zodat titel en knoppen in beeld blijven.
  - Diensten en ploegen: de vier onderdelen staan naast elkaar.
  - Server: rustiger. Testaccounts en technische gegevens zijn ingeklapt, alle testaccounts worden genoemd, en opgeruimde back-ups staan niet meer in de lijst.
  - Startpagina: Te doen is uitgebreid (vastgehouden batches, werk om uit te geven, afgewezen recepten, middelen zonder status, waarschuwingen van de server) en zegt ook als er niets wacht.
  - Autorisatiebeheerders lezen in gewone woorden waar ze rechten geven.
  - Hulp: in twee kolommen, zonder knoppen die niet bestaan, met nieuwe bladen voor onderhoud, recepten en autorisatiebeheer. De knop Uitleg zegt op elke pagina wat je er ziet en doet.
  - Planning: bij een geannuleerd lot staat wie het annuleerde, wanneer en waarom.
  - Verkeerd wachtwoord bij een bevestiging: "Het wachtwoord klopt niet. Er is niets vastgelegd."
  - Laptoppakket: naast de laatste 5 back-ups blijft er één per dag bewaard van de laatste 7 dagen; bij het bijwerken van de database staat er één regel op het scherm.
- Schermen volgens het goedgekeurde voorbeeld, deel 5: Manufacturing Operations en Process Engineering (D208, #196, #197, geen databasewijziging):
  - Batchuitvoering: één lijst met al het uitgegeven werk, wat aandacht vraagt bovenaan. Klik op een batch voor alle stappen met tijden en personen.
  - Eén woord per stand: Klaar om te starten, Loopt, Vastgehouden door de ploegleider, In beoordeling bij Kwaliteit, Herbewerking open.
  - Werkvoorraad past op één scherm. Doorlooptijden, Productie per week en Stilstand staan naast elkaar in plaats van onder elkaar; lange tabellen zijn ingeklapt.
  - Doorlooptijd per week rekent met minuten in plaats van tienden van uren. Overal "6 min" in plaats van "06 min".
  - Ploegoverdracht: de nieuwste ploeg bovenaan, en bij open werk staat van welk moment die lijst is.
  - "Invoer ter beoordeling" heet "Invoer om na te kijken": per regel wat er gebeurde, waarom het niet verwerkt is en rechts de knoppen.
  - Wijzigingen Control Recipe: open aanvragen eerst, de batch kies je uit een lijst.
  - Process Engineering, Overzicht: welke recepten nog iets nodig hebben en wie aan de beurt is, in plaats van het menu nog eens.
  - Master Recipes: één lijst met alle recepten, en één pagina per revisie met links de onderdelen. Alles laadt vanzelf; Indienen ter beoordeling staat bovenaan. Een vrijgegeven recept staat in tabellen.
  - Een rekenregel staat als één blok: de formule en wat elke code betekent.
  - Receptbeoordelingen: bovenaan wat jij moet doen; per ronde één tabel met wie wat besloot en waarom.
  - Materialen en Eenheden: een lijst met de gegevens van het gekozen materiaal, en omrekeningen als leesbare zin.
- Schermen volgens het goedgekeurde voorbeeld, deel 4: Kwaliteit en regelkaarten (D207, #158, #196, #197, migraties 0310 en 0311):
  - Lotpaspoort: product en order bovenaan, "Waar bestaat dit lot uit?" in één tabel, daaronder de afwijkingen naast de eindkeuring. Een lot met een open herbewerking heet niet meer zomaar gereed.
  - Lotpaspoort op papier: alle kolommen passen op het blad en de kolomkoppen staan op elke bladzijde.
  - Batchpagina: bovenaan wat er nu moet gebeuren, daarnaast één tijdlijn met alles wat er met de batch gebeurde, en een weg terug.
  - Regelkaart: grijs vlak in plaats van gekleurde zones, rood alleen voor buiten de grens, labels nooit over elkaar, cijfers bovenaan en de lijst ernaast. Vanuit een afwijking opent de kaart op dat product, met een cirkel om die meting.
  - Te beoordelen: knoppen Afkeuren, Herbewerken en Vrijgeven; een batch staat en telt er één keer.
  - Afwijkingen: past op het scherm, met eigen kolommen voor ondergrens en bovengrens en de keuze Alles, Proces of Product.
  - Meldingen: alleen wat nog speelt. Dezelfde soort melding over dezelfde batch staat samen, en je krijgt geen melding van je eigen besluit.
  - De knop Herbewerking blijft zichtbaar en zegt waarom hij niet kan.
  - Excel: tijden zoals op het scherm (was een uur vroeger), bredere kolommen en lange codes achteraan.
- Schermen volgens het goedgekeurde voorbeeld, deel 3: Planning (D206, #196, #197, migratie 0309):
  - Weekplanning: de week in één rij, één dag open, en rechts waarom een dag te vol is, met het deel van de dag per product. Producten zonder capaciteit worden genoemd; het percentage heet dan "minstens".
  - Meer batches tegelijk naar een andere dag. Klik op een batchnummer voor opmerking, volgorde en laten vervallen. Een vervallen batch houdt de volgorde niet meer tegen.
  - Stappen plannen en Dagoverzicht tonen ook welke batches volgens de Weekplanning in een stap beginnen, met dezelfde uitleg over de capaciteit. Stappen zonder werk staan op één regel.
  - Productieorders: links de lijst, rechts één order. Klare en geannuleerde lots staan ingeklapt, zoeken wijst de batch aan, en minder gebruikte handelingen staan achter Meer. Ingetrokken werk heet Ingetrokken.
  - Een blokkade bij de uitgifte noemt het middel, de persoon of het andere werk met de tijd.
  - Bezetting: vrije middelen en personen bovenaan, bezet en geblokkeerd apart. Gegevens en één historie staan ernaast; recept en berekeningen zijn ingeklapt.
  - Capaciteit: per product hoeveel stappen nog ontbreken, in plaats van één getal in het menu. Lotnummers: een voorbeeld tijdens het invullen.
- Schermen volgens het goedgekeurde voorbeeld, deel 2: het invoerscherm (D203, D204, #196, #197, migratie 0307):
  - Invullen: nummer en product groot bovenaan, metingen en grondstoffen naast elkaar, de instructie eerst. Onderin staat precies wat er nog te doen is. Technische gegevens staan achter "Meer over deze stap".
  - De uitslag en een foutmelding hebben een vaste plek; niets verspringt. Een korte melding bedekt geen invoervak.
  - Kwaliteit ziet rechtsboven wie aan de beurt is (meten, daarna besluiten) en alle metingen in één tabel met ondergrens en bovengrens. "Nu te doen" telt alleen wat je zelf kunt doen.
  - De lijst van een stap: links wat loopt (eigen werk bovenaan, werk van een ander met de knop Overnemen), rechts wat kan starten, en daaronder wat later is gepland.
  - Een stap start niet tijdens een stilstand van die stap. Eén knop beëindigt de stilstand en start. Invoer die al eerder gedaan was en later binnenkomt, wordt nog aangenomen.
  - Na verversen zonder verbinding blijft de lijst met lopend werk staan. Een openstaande lijst ververst elke minuut.
  - De vaste fictieve testgegevens zijn opnieuw gemaakt; ook daarin start geen stap tijdens een stilstand.
  - Stilstand is te zien op de tegels, de oorzaak is niet meer vooraf ingevuld en alleen een storing is rood.
  - De reden van vasthouden staat erbij, een geweigerde start noemt de batch, en een account zonder medewerker krijgt uitleg bij het inloggen.
- Meldingen voor wie meet bij Kwaliteit (D204, migratie 0306): er staat een keuring klaar, een meting wacht te lang, of de productie staat stil en wacht op Kwaliteit. Zo'n melding blijft staan tot het werk is gedaan.
- Wachttijd keuringen (D205, migratie 0308): nieuw scherm bij Kwaliteit. Per product en keuring stel je in na hoeveel tijd een meting te laat is; zonder eigen instelling is dat 1 uur. Een keuring die klaarstaat en nog niet is gestart, telt nu ook mee.

- Schermen volgens het goedgekeurde voorbeeld, deel 1 (D203, #196):
  - Vaste balk bovenaan in alle portalen en op het invoerscherm, met Meldingen, Hulp, je naam en Afmelden steeds op dezelfde plek. Onder je naam staan Wachtwoord wijzigen en de versie, op het invoerscherm ook Alle portalen.
  - Het menu links toont alleen de onderdelen van het gekozen portaal. Een ander portaal kies je op de startpagina, via "Alle portalen".
  - Rustiger opmaak op alle schermen: geen gekleurde randen zonder betekenis, geen kader in een kader, een status is tekst met een teken.
  - In de portalen zijn alle knoppen even hoog met dezelfde letter; een knop verandert nergens meer van maat als hij bezig is.
  - Een korte melding staat in de portalen op een breed scherm in de balk en bedekt niets.
  - "Geen verbinding" en "ter beoordeling" zijn weer goed leesbaar: donkere letters op geel.
  - Wie met het toetsenbord in de balk staat, blijft daar als het scherm ververst.

- Nacontrole fase 6.1 (D202, migratie 0305, alleen teksten):
  - Toetsenbord: je houdt je plek als een scherm ververst of een venster sluit; velden verdwijnen niet achter de knoppenbalk; regelkaarten zijn met de pijltjes te lezen.
  - Getallen in recept, eenheden, middelen en planning typ je met een komma; "1.500" wordt geweigerd met uitleg.
  - Foutmeldingen bij velden altijd in het Nederlands.
  - Werkuitgifte in alle meldingen, liter als L, juiste enkel- en meervouden, duur in dagen, uren en minuten, gewone namen in het logboek, leesbare lotgenealogie.
  - Vaste proef voor elk scherm op toetsenbord en tekst; meer schermen in de controle op schermformaten.
- Laatste bouwpunten van fase 6.1 (D201, migratie 0304):
  - Metingen op een geweigerde start gaan na afhandeling mee naar "Afgehandeld op de server"; bovenin blijft niets meer rood staan (#195).
  - De server start werk van een latere dag alleen als de ploegleider het naar voren haalde (#188).
  - Lots zonder batches: ook zonder verbinding te starten na opnieuw laden, van papier na te voeren, en zichtbaar als Vastgehouden (#193).
  - Capaciteit per stap rekent met batch of lot en de lotnorm uit het recept (#193).
  - Knop Herbewerken bij een keuring weggehaald; dat gaat via het portaal Kwaliteit (#194).
  - Werkuitgifte meldt het als niemand gekwalificeerd is voor een lotfase (#157).
  - De lijst van een stap blijft staan tijdens het verversen (#190).
  - Werkuitgifte op laptopbreedte: alle knoppen vallen binnen de tabel.

- Eindcontrole fase 6.1 (H6, #160): doorlopende proef voor een geweigerde start met de echte server, proeven voor de lotgeschiedenis in de vaste reeks, en de knop Uitleg naast de titel op Verzenden.

- Stap per batch of per lot (K7, #160, #193, D200, migratie 0303):
  - Een engineer kiest per receptfase of de stap per batch of per lot loopt. Dezelfde stap kan dus voor het ene product batches krijgen en voor het andere lots.
  - Werklijst, werken zonder verbinding, planning, herbewerking en papier nainvoeren volgen die keuze.
  - De testdata heeft product REF-NIV om dit te proberen (order SCN-NIVEAU).
  - Testdata hersteld: de plandag van batches stond in 2028. Hij volgt nu de job order.

- Lots zonder batches (K7, #160, D199, migratie 0302):
  - Een engineer kiest per receptversie: met batches, of rechtstreeks een lot. Grenzen en materialen kunnen meeschalen met de geplande lothoeveelheid.
  - De planner voegt zo'n lot toe met hoeveelheid en tijd; het lotnummer staat meteen vast. De ploegleider geeft het uit zoals een batch.
  - Het lot loopt op het invoerscherm door dezelfde stappen als batches van andere producten. De ploegleider kan het vasthouden of naar voren halen.
  - Het lotpaspoort toont recept, uitgifte en stappen in plaats van een samenstelling.
  - De testdata heeft product REF-DIR met drie zulke lots (order SCN-DIRECT).

- Pakket, testdata en handleidingen (H5, #160, D196 en D197, migratie 0301):
  - Een middel waarvan Maintenance nog nooit de technische status heeft vastgelegd, krijgt geen nieuw werk. Werk dat al is uitgegeven, loopt door. Het scherm Technische middelenstatus zet deze middelen bovenaan en heeft de knop Status wijzigen naast de status.
  - Het laptoppakket heeft kortere bestandsnamen, zodat uitpakken met Verkenner beter lukt. Is het pakket niet volledig uitgepakt, dan zegt START.bat dat.
  - De testdata heeft een recept met een berekende hoeveelheid en een uitvoeringskeuze, een status voor elk middel en Nederlandse stapnamen.
  - De vier handleidingen en de uitleg bij het pakket kloppen weer met de schermen.

- Schermen rustiger en duidelijker (H4, #160, D195, migratie 0300):
  - Startpagina: "Te doen" toont wat er voor jou ligt, met een link.
  - Planning: per batch zie je of de bezetting rond is en of de geplande tijd al voorbij is. In de keuzelijst staat welke middelen en personen in die tijd bezet zijn. De route van een product staat in de echte volgorde, de capaciteit als balk met aantallen.
  - Invoerscherm: de kop toont recept, fase en middel naast elkaar en wie heeft afgerond. Instelling en gemeten staan in kolommen. Het voorschrift van een grondstof staat er één keer. Bij elke batch staan product, recept en order.
  - Afmelden met invoer die nog niet is verstuurd, noemt die invoer en stelt voor om ingelogd te blijven.
  - Kwaliteit: de batchpagina toont recept, order en keuringen, en legt uit waarom herbewerken soms niet kan. Wie meet, ziet het meetwerk bovenaan.
  - Middelen staan als boom met Nederlandse namen. Materialen zijn te doorzoeken. Lange invulvensters staan in twee kolommen, met de knoppen altijd in beeld.
  - Knop Uitleg naast de titel legt begrippen uit, zoals functioneel middel, Control Recipe en werkuitgifte. Werkt ook zonder verbinding.
  - Eén schrijfwijze voor datum, getallen en grenzen. Geel betekent nu alleen nog dat iemand iets moet doen.
  - Een foutmelding bij een recept staat bij het formulier waar je opslaat, in gewone taal.

- Kwaliteit: tikfouten, toelichtingen en grenzen op de regelkaart (H3, #160, #187, #191, D192 t/m D194, migratie 0299):
  - Een tikfout in een meting van Kwaliteit meld je bij de meting. Iemand anders van Kwaliteit keurt de juiste waarde goed met zijn wachtwoord. De oude waarde blijft bewaard.
  - Vrijgeven kan niet zolang er een gemelde tikfout of dubbele invoer openstaat. Na het besluit verandert de waarde niet meer.
  - Bij een waarde buiten de grens kun je een toelichting geven. De lijst Afwijkingen toont die, met het recept en de stand van de beoordeling.
  - De regelkaart toont de grens die bij elke meting is vastgelegd. Verschillen die grenzen, dan staat er geen Cpk.

- Invoerscherm (H4, #183, #184, #185):
  - Een lot met een bestelde herbewerking heet bij Zoeken "Herbewerking open" in plaats van "Gereed".
  - Start je een stap en valt de verbinding daarna weg, dan blijft de batch bij Bezig staan.
  - Is een batch in beoordeling of afgekeurd, dan zegt het scherm vooraf dat je de stap niet kunt afronden.

- Regelkaarten beter leesbaar (H3, #160, bevinding 103):
  - De grenslijnen heten "regelgrens hoog" en "regelgrens laag". Onder de kaart staat dat de punten op volgorde staan en dat rood daar niet afgekeurd betekent.
  - Is er 7 dagen of langer niet gemeten, dan staat er een streep. Eén meting is nu ook te zien.
  - Kies je een product, dan staan alleen de velden in de lijst waarvoor is gemeten.

- Lot goedkeuren met twee personen, en de oude lotvorming weg (H2, #160, #189, D190 en D191, migraties 0297 en 0298):
  - Heeft een lot een ander aantal batches en vraagt het recept akkoord, dan vormt de operator het lot en keurt de ploegleider het in hetzelfde venster goed met eigen naam en wachtwoord. Beide staan bij het lot.
  - Het scherm Lotvoorstellen en het samenstellen van een lot uit 4 losse batches zijn weg, ook van papier. Bestaande lots, batches en historie blijven. Weekplanning blijft.

- Batches later in een lot indelen en lotnummers per product (H2, #160, D188 en D189, migraties 0295 en 0296):
  - Een batch plannen, uitgeven en maken kan nu zonder dat het lot bekend is.
  - De planner of de ploegleider deelt batches in een lot in, wisselt ze of haalt ze eruit, tot het lot is gevormd. Ook batches uit verschillende productieorders kunnen samen, als het product hetzelfde is. Elke wissel staat met persoon en reden bij de batch.
  - Voltooide batches zonder lot staan bij de order en in de lotstap.
  - Een fout wachtwoord bij een bevestiging wordt nu zo genoemd.
  - Per product stel je de vorm van de lotnummers in. Een nieuw lot krijgt dan meteen zijn nummer; de operator typt niets meer. Zonder instelling blijft het zoals het was.

- Stilstand en middelen (H2, #160, D187, migratie 0294):
  - Eén knop Stilstand melden op het invoerscherm: kies de hele stap of een middel.
  - Bij een nieuwe batch ziet de planner hoe lang eerdere batches met dat recept duurden.
  - Nieuw scherm Middelkaart in Maintenance: gegevens, status, stilstand en historie van één middel, met een periode.

- Werk naar voren halen en meldingen per taak (H2, #160, D186, migratie 0293):
  - De ploegleider kan uitgegeven werk van een latere dag naar voren halen, met reden en wachtwoord. De batch kan dan direct starten, tot het eind van de dienst. De planning verandert niet; planner en productieleiding krijgen een melding.
  - Een engineer krijgt een melding als zijn recept is afgewezen.
  - Meldingen volgen je taak én je product. Wie alleen meeleest, krijgt geen meldingen meer.

- Grenzen bewust vastleggen (H2, #186, D185, migratie 0292):
  - Een meetwaarde wordt bij werk volgens een recept alleen nog getoetst aan een grens die in het recept staat, of aan de productspecificatie van Kwaliteit. De algemene stapgrens uit Beheer geldt niet meer vanzelf.
  - In het recept kiest de engineer per meetveld: stapgrens overnemen, eigen grens (vast of meeschalend met de batchgrootte) of bewust geen grens met reden. Zonder keuze kan het recept niet worden vrijgegeven.
  - Is er geen grens, dan toont het invoerscherm "Geen grens" in plaats van "Binnen grenzen".
  - Het certificaat toont de grenzen waaraan echt is getoetst.
  - Een recept met een meeschalende grens kan weer worden gekopieerd.

- Eerste bundel recepten en planning (H2, #160, D184, migratie 0291):
  - Een recept kan niet meer worden vrijgegeven als een ingaand materiaal bij geen receptfase hoort, twee keer in dezelfde receptfase staat of een andere eenheid heeft dan de grondstof. De melding zegt wat er moet gebeuren.
  - De planner kan een leeg lot apart annuleren, zonder de hele order.
  - De planner kan een nog niet uitgegeven batch in tijd verplaatsen.
  - Vijf blokkades bij de werkuitgifte stonden als "Onbekende blokkade" op het scherm; ze staan er nu in gewone woorden.

- Punten uit de vierde controle van dat herstel (G-H1-B7, #160, D183):
  - Sla je iets op terwijl een correctie nog loopt, dan toont het scherm ook bij een trage server alle opgeslagen waarden. Kan de pc de actuele stand niet ophalen, dan zegt de melding dat.
  - Een gekozen middel blijft gekozen als je daarna een instructie bevestigt.
  - Vulde een collega intussen hetzelfde veld in, dan meldt de pc welke waarde van jou niet is opgeslagen.
  - Pas je een veld aan tijdens het opslaan, dan krijg je ook een melding als de grondstof niet kon worden opgeslagen of als een correctie het scherm ververste.
  - Achtergebleven invoer bevestigen en Opnieuw starten gaan door als je zelf opnieuw inlogt.
  - Duidelijkere meldingen als een ander inlogt of als je bent uitgelogd.

- Punten uit de derde controle van dat herstel (G-H1-B6, #160, D182):
  - Logt een ander in terwijl jouw handeling nog loopt, dan komt die niet op naam van de ander. Wat nog niet was verstuurd, stopt met uitleg.
  - De stap waar lots worden gemaakt, verschijnt niet meer over een ander scherm heen als zij laat laadt.
  - Traag inloggen neemt de pc niet meer over van wie intussen is ingelogd.
  - Een waarde van een geweigerde start houdt het label "Eerder ingevoerd" tot je haar opslaat.
  - Een waarde die je opslaat terwijl een correctie nog loopt, blijft zichtbaar. Pas je een veld aan tijdens het opslaan, dan meldt de pc dat die aanpassing niet is meegegaan.
  - Een late foutmelding bij het kiezen van de pc en het venster van "Etiket printen" komen niet meer over een ander scherm heen.

- Punten uit de tweede controle van dat herstel (G-H1-B5, #160, D181):
  - Een lot vormen of samenstellen, je wachtwoord wijzigen, stilstand melden en doorgaan op papier halen je niet meer weg van een ander scherm. Wat je daar typt, blijft staan.
  - Bevestig je een instructie of corrigeer je een waarde, dan blijven andere getypte waarden op hetzelfde scherm staan.
  - Je krijgt ook een melding als je een stap start of een middel kiest en meteen weggaat, zowel gelukt als mislukt.
  - Wijzig je je wachtwoord en logt er intussen een ander in, dan blijft die ingelogd.
  - Batch opzoeken toont na een besluit altijd de nieuwe stand. Kan de lijst van een stap niet worden geladen, dan zie je een uitleg met "Opnieuw proberen".

- Punten uit de onafhankelijke controle van H1 (G-H1-B4, #160, D180):
  - Ga je naar een ander scherm terwijl de server nog bezig is met "Nu versturen", een besluit of een correctie, dan verschijnt het oude scherm er niet meer overheen. Wat je intussen typt, blijft staan.
  - "Waarden gecontroleerd" komt ook vrij als eerder opgeslagen invoer is verstuurd terwijl er nog iets getypt staat.
  - Logt een ander in terwijl jouw Opnieuw starten loopt, dan krijgt die een duidelijke uitleg en een bijgewerkte lijst.

- Kleine punten na de laatste beoordeling van H1 (G-H1-B3, #160, D179):
  - "Waarden gecontroleerd" werkt ook als je na een verbroken verbinding opnieuw inlogt in een ander tabblad. Wat je had getypt, blijft staan.
  - Verlaat je Verzenden terwijl het nog laadt, dan verschijnt het niet meer over het volgende scherm heen.
  - Weigert de server Opnieuw starten terwijl je opnieuw inlogt, dan krijg je altijd de melding.

- Herstel na de herbeoordeling van H1 (G-H1-B2, #160, D178, migratie 0290):
  - Zonder verbinding toont een stap de nieuwste opdracht die de pc kent. Een terechte start wordt daardoor niet meer geweigerd omdat de lijst verouderd was.
  - Log je opnieuw in terwijl een venster openstaat, dan gaat je besluit, middelstilstand of middelkeuze gewoon door. Stil stoppen gebeurt niet meer.
  - Een vastgehouden batch blijft vastgehouden als de herbewerking wordt ingetrokken, en is dan nog vrij te geven in Batchuitvoering.
  - "Waarden gecontroleerd" werkt zodra er weer verbinding is, zonder het scherm opnieuw te openen. De grenzen in die melding zijn afgerond zoals bij het veld.

- Herstel na de beoordeling van H1 (G-H1-B1, #160, D177, migratie 0289):
  - Is een lotweging gecorrigeerd nadat de pc de gegevens ophaalde, dan toont de lotstap de oude en de nieuwe grenzen. De melding blijft tot je bevestigt dat je de waarden hebt gecontroleerd.
  - Een start die op oudere gegevens berust, wordt niet de uitvoering van een herbewerking die daarna is besteld.
  - Log je in een ander tabblad opnieuw in, dan kun je hier gewoon metingen opslaan. Logt iemand anders in, dan wordt opslaan geweigerd met uitleg. Mislukt opslaan geeft altijd een melding.
  - Een open venster of gewijzigde keuzelijst verdwijnt niet meer als de verbinding terugkomt, en een lijst blijft staan als de server traag reageert.
  - De ploegleider kan een batch ook vasthouden bij een herbewerking na voltooiing. Batchuitvoering opent sneller.

- Open herbewerking en lots zonder verbinding (#181, #182, D176, migratie 0288):
  - Een batch met een open herbewerking heet "Herbewerking open", met stap en reden, tot alles opnieuw is gedaan en gekeurd.
  - Een herbewerking van een batch die al voltooid was, kan weer op het invoerscherm starten; eerder ontbrak daarvoor het werkpakket.
  - Een lotstap kun je ook zonder verbinding invullen, met de grenzen en instructies van het recept, als die in het werkpakket op de pc staan. Een middel kiezen blijft alleen met verbinding.

- Rest van uitvoering en werken zonder verbinding (H1), met vier losse punten (#160, #165, #166, #167, #168, D175, migratie 0287):
  - Na verzending toont een open registratie of lijst vanzelf de stand van de server; getypte invoer blijft staan.
  - Direct na een start verschijnt niet meer af en toe "Registratie niet gevonden" terwijl de start is aangenomen.
  - Een lotstap met recept vraagt pas invoer als de receptgegevens er zijn: uit het werkpakket (#182, hierboven) of van de server. Heeft de pc ze niet, dan wordt de start bewaard en volgt de invoer zodra er verbinding is.
  - Vastgehouden en andere niet te starten batches staan apart van "Klaar om te starten"; de tegels tellen ze apart, ook lots die nog niet compleet zijn.
  - Herladen zonder verbinding toont de stappen en batches uit het werkpakket, met herbewerking en reden.
  - Een zaak ter beoordeling noemt batch of lot, stap en receptfase in plaats van een technisch pad.
  - De geschiedenis van een batch of lot toont de receptfase; een herhaalde fase telt niet als nieuwe poging.
  - Een laat antwoord van de server overschrijft geen meting die intussen is ingevoerd (#165).
  - Inloggen in een ander tabblad geldt ook voor de andere tabbladen van die pc (#166).
  - De keuzelijst bij Middelen is breed genoeg (#167).
  - Reageert de server niet, dan verschijnt een melding en gaat het scherm verder op de laatst bekende stand (#168).

- Veilig bijwerken en bewaren, bundel vóór de pilot (#170, #173, #174, #176, #177, #179, #180, D174, migraties 0285 en 0286):
  - Van geweigerde wachtrijinvoer bewaart de server alleen de velden die hij kent (#170).
  - Een antwoord van de server dat niet te lezen is, telt niet meer als weigering: de invoer blijft wachten en gaat later opnieuw (#173).
  - Staat er na een update nog een tabblad met de vorige versie open, dan verstuurt dat tabblad niets meer en vraagt het om herladen (#174).
  - Werkt de opslag op de pc maar half, dan wacht alleen de invoer die er last van heeft; de rest gaat door, met uitleg op het scherm Verzenden (#176).
  - Een afgesloten zaak van een collega houdt het keuringsbesluit niet meer tegen tot die collega weer inlogt; een open zaak wel, met de melding dat het bij de ploegleider ligt (#177).
  - Kleine verbeteringen in de tests van #178 (#179).
  - Een afronding die opnieuw wordt verstuurd omdat het antwoord niet aankwam, geeft geen valse weigering meer (#180, migratie 0286).
  - Ook een leeg antwoord of een foutpagina van een tussenstation telt als onzeker; een vaststaande uitkomst die alleen in het tabblad staat, houdt elke ronde tegen (herstel na G-170-B1).
  - Ook batchnummer en stapcode van geweigerde invoer komen alleen uit bekende velden (herstel na G-170-B2).

- Akkoord op een gemeld middel kijkt naar het moment van ontvangst (#178, D173, migratie 0283): lag het gemelde moment bij ontvangst te ver vooruit, dan telt bij een later Akkoord nog steeds elke blokkade van dat middel tijdens de stap, ook als de klok dat moment inmiddels heeft ingehaald. Eerder kon zo'n melding na een korte blokkade toch Akkoord krijgen. Dat geldt nu ook precies op de grens van 15 minuten (migratie 0284, G-178-B1 T01): bij reden "tijd" kijkt Akkoord altijd naar elke blokkade tijdens de stap.

- "Werk klaar" in een lotstap zonder verbinding (#169 pakket 3, D167, D172, migratie 0282): zonder verbinding meld je bij Middelen welk middel je hebt gebruikt, met de knop "Werk klaar melden". De pc bewaart dat met de tijd van nu; met verbinding controleert de server het middel op dat moment. Klopt het, dan staat het vast als gekozen en rond je de stap af. Klopt het niet of weet de server het niet zeker, dan komt het bij Invoer ter beoordeling, waar een andere ploegleider Akkoord of Niet akkoord kiest. Een middel dat toen geblokkeerd was, kan geen akkoord krijgen. Een middel dat tijdens de stap geblokkeerd was, krijgt nooit akkoord, ook niet als er een andere reden bij staat. Opnieuw starten (pakket 2): een weigering bij een tweede poging laat het ID staan, tenzij de server bevestigt dat de registratie niet bestaat (Q01, S03); extra tests voor "Bezig" en scannen met verbinding (Q02, Q03).

- Opnieuw starten na een geweigerde start (#169 pakket 2, D167, D171): weigert de server je start, dan staat die batch bij jou weer in de werkvoorraad van de stap, met "Start geweigerd" en de knop "Opnieuw starten". Dat kan alleen met verbinding en is een nieuwe start, die de server opnieuw toetst. De geweigerde start en de invoer die erop wachtte, blijven bewaard en geblokkeerd, en de ploegleider ziet de zaak nog. Lukt de nieuwe start, dan staan je eerdere meetwaarden klaar in het formulier, gemarkeerd als "Eerder ingevoerd"; ze gaan pas mee als je zelf opslaat. Valt de verbinding weg tijdens het starten, dan probeer je opnieuw en geldt dat als dezelfde start. Achtergebleven invoer: de herkomst telt niet meer als bevestigd als na die persoon iemand anders op de pc inlogde, of bij een gedeeld account.

- Achtergebleven invoer van een collega (#169 pakket 1, D167, D170): werkte er na jou iemand anders op de pc, dan zie je je niet verstuurde invoer bij Verzenden en bevestig je die met je wachtwoord; daarna gaat hij op jouw naam naar de server. Is de collega er niet, dan stuurt een ploegleider zijn invoer met een reden naar Invoer ter beoordeling. Die waarden tellen niet vanzelf mee en komen nooit op een andere naam; een ander dan de ploegleider sluit de zaak af. Kan de server niet bevestigen dat die collega rond het tijdstip van de invoer als laatste op deze pc ingelogd was, dan staat bij de zaak "Herkomst volgens de pc". Invoer onder een naam zonder eigen account kan ook worden doorgestuurd, als onbevestigde zaak. Database: migratie 0281 (alleen uitbreidingen).

- Weigering die de pc niet kan bewaren (#172, #175, D169): weigert de server een regel en lukt het bewaren van die weigering op de pc niet, dan gaat de regel niet steeds opnieuw naar de server, ook niet vanuit een ander tabblad of na herladen. Werkt de opslag weer, dan wordt de weigering alsnog als geweigerd getoond, zonder nieuwe verzending. De melding "Opslaan op deze pc mislukt" blijft staan zolang zo'n aangenomen of geweigerde regel nog niet is bijgewerkt, ook als andere regels intussen goed gaan. Een geweigerde start die de pc nog niet kon bewaren, houdt vervolginvoer voor die registratie gewoon tegen, en zolang de pc niets kan bijwerken, gaat er niets naar de server.

- Verzonden is niet geweigerd (#171, D168): neemt de server een regel uit de wachtrij aan en lukt daarna het bewaren op de pc niet, dan krijgt die regel niet de status geweigerd en gaat hij niet nog eens naar de server, ook niet vanuit een ander tabblad of na herladen. Werkt de opslag weer, dan wordt de regel alsnog weggehaald zonder te versturen. Een fout op de pc vóór het versturen telt ook niet als weigering; de regel blijft dan gewoon wachten. De balk meldt "Opslaan op deze pc mislukt", met het aantal geweigerde regels erbij als die er zijn. Grens: zie D168.

- Middel kiezen in een lotstap (#163, D165): Kiezen werkt weer. De keuze gaat rechtstreeks naar de server en staat er pas na diens bevestiging; andere, al getypte of nog niet verstuurde invoer blijft staan. Zonder verbinding is de knop uit, met de reden erbij. Blijft het antwoord uit, dan toont het scherm de knop "Controleer" met dat middel; een ander middel kiezen kan pas als dat is uitgezocht, ook na herladen. Houdt niet-verstuurde invoer van een collega op die pc de keuze tegen, dan kan een ploegleider met reden en wachtwoord een uitzondering maken (D166); die staat als open punt bij Invoer ter beoordeling. Geweigerde verzoeken met een wachtwoord worden nergens bewaard.

- Late weigering van een eerdere sessie (#164): antwoordt de server pas na een persoonswissel of nieuwe aanmelding dat de vorige sessie is verlopen, dan vraagt het invoerscherm de nieuwe gebruiker niet meer om opnieuw in te loggen. De wachtende invoer blijft van degene die hem invoerde: bij een nieuwe aanmelding van dezelfde persoon wordt hij alsnog verstuurd, bij een andere persoon nooit onder diens naam. Verloopt de huidige sessie, dan verschijnt "Opnieuw inloggen nodig" zoals voorheen.

- Geweigerde offline invoer (#161, D164, migraties 0275–0278): een actie uit de wachtrij die de server weigert, blijft op de pc staan. Bevestigt de server een eigen centrale zaak voor precies dat verzoek en die inhoud, dan staat hij onder "Centraal ter beoordeling" zonder verwijderknop, met in de statusbalk "Verbonden · n ter beoordeling". Na afwijzing of afhandeling gaat hij definitief naar "Afgehandeld op de server" op de pc: telt nergens meer mee, wordt nooit opnieuw verstuurd en nooit automatisch gewist. Een afgewezen meting maakt een optimistische lokale kopie van die registratie ongeldig tot een nieuwe serverversie; offline verschijnt dan een melding. Nieuwe invoer wordt altijd op de actuele lokale kopie toegepast, zodat een open formulier geen oude, afgewezen waarde terugzet; past de invoer niet meer bij die kopie, dan verschijnt een melding en wordt niets opgeslagen. Een afgewezen start of lotvorming blokkeert verdere invoer, correcties, keuringsbesluiten en conflictoplossing op die registratie voor alle operators op de pc. Zonder bevestiging blijft de regel rood; alleen een gewone, nooit bevestigde weigering kan de operator zelf verwijderen. Verzenden gebeurt alleen nog in browsers met Web Locks (anders de melding "Browser niet ondersteund: niets verstuurd"). Geldt voor alle wachtrijhandelingen; oudere pc's blijven werken.

- Schermregressies PR #35 (#161): het lotpaspoort toont de afwijkingen weer bovenaan, met de lotgenealogie direct daaronder. Verouderde schermtests bijgewerkt na eerdere schermwijzigingen (kolomnamen, "Wacht op Kwaliteit", werkuitgifte, procesregelkaarten, ingeklapte receptfasen, filters en sorteerpijlen). De ERD-diagrammen tonen de H3a-tabellen.

- Herstel H3a-B13 (#160, 82/98/101, migratie 0274): de lotgenealogie controleert bij herwerk ook dat de start van de bron niet later binnenkwam dan haar afronding, en dat de pc-starttijd van de bron en de tijden van keuringen geldige waarden zijn. Geen nieuwe rechten.

- H3a-B12 (#160, 82/98/101, D163): vastgelegd dat de lotgenealogie de herwerkketen zelf bewijst. Overige schrijfregels (open stap of keuring elders in de batch, autorisatie, operator, reden, stap- en batchstatus) zijn operationele poorten die de database bij het schrijven afdwingt. Proeven aangevuld; geen database- of schermwijziging.

- Herstel H3a-B11 (#160, 82/98/101, migratie 0273, D162): bij herwerk controleert de lotgenealogie alle onderdelen van "afgerond" (eerdere pogingen, onbekende pogingen, keuring en ongeldig makend herwerk) op de vastgelegde controlemomenten met de tijden van de server. De tijd op de pc hoeft alleen geldig te zijn. Geen nieuwe rechten.

- Herstel H3a-B10 (#160, 82/98/101, migratie 0272, D162): de database legt voortaan vast wanneer bij een herwerkopdracht en bij de start de bron is gecontroleerd. De lotgenealogie gebruikt die momenten als grens, ook voor de bron zelf. Opdrachten zonder vastgelegd moment gelden als niet eenduidig. Geen scherm-, API- of rechtenwijziging.

- Herstel H3a-B9 (#160, 82/98/101, migratie 0271): bij herwerk telt de lotgenealogie alleen eerdere pogingen die de server op het moment van de opdracht en van de start al had ontvangen, niet de tijd op de pc. Ontbreekt een ontvangsttijd, dan geldt de herwerkgeschiedenis als niet eenduidig. Geen nieuwe rechten.

- Herstel H3a-B8 (#160, 82/98/101, migratie 0270): de lotgenealogie vergelijkt iedere vastgelegde receptregel exact met de regel zoals die bij het vormen is vastgelegd, ook als een leeg veld ontbreekt. De eerdere pogingen vóór herwerk worden zowel op het moment van de opdracht als bij de start gecontroleerd. De browserproef meet een geweigerde afdruk nu in het weigerende scherm zelf. Geen nieuwe rechten.

- Herstel H3a-B7 (#160, 82/98/101, migratie 0269): de lotgenealogie vergelijkt de bevroren schaalregels veld voor veld met het recept, controleert de eenheid van een gemeten lotgrens, de exacte uitgevoerde receptstap en de volledige veldcontext van iedere meetbron, en is bij ontbrekende waarden streng. Herwerk wordt pas na de opdracht gestart en de bronstap moet een eigen plek in de route hebben. Nieuwe proeven voor lotnorm 1/4 en de upgrade vanaf versie 0020. Geen nieuwe rechten.

- Herstel H3a-B6 (#160, 82/98/101, migratie 0268): de lotgenealogie toetst bevroren lotgrenzen en meetbronnen aan de receptregels, het invoerveld, de bevroren revisie en de toestand op het meetmoment, en blijft de momentopname eisen als alleen de batches van het lot nog naar een contractrecept wijzen. Herwerk wordt ook bij de start getoetst; het scherm vergelijkt de vormingsstap van het contract. De fictieve testdata en `naar_nu.sql` verschuiven nu ook de tijden in het bevroren lotcontract mee, zodat de lotgenealogie van de demolots weer leesbaar is (alle 134 lots waren eerder 'niet eenduidig'). Geen nieuwe rechten.

- Herstel H3a-B5 (#160, 82/98/101, migratie 0267): de lotgenealogie eist de momentopname van ieder lot waarvan het recept of de activering een lotcontract vereist, controleert dat de bevroren meetbronnen precies één eigen batch, registratie en meetwaarde per deelnemer zijn, behandelt een ontbrekende sleutel in de latere samenstelling als ontbrekend gegeven, en toetst herwerk aan de toestand op het moment van de opdracht. Het scherm controleert ook vormingsregistratie, toepassing, herwerkstap en dubbele keuringen. Geen nieuwe rechten.

- Herstel H3a-B4 (#160, 82/98/101, migratie 0266): de lotgenealogie controleert nu ook verplichte gegevens van gekoppelde lots, de vastgelegde momentopname bij een lottoepassing en de bronnen van bevroren meetgrenzen; een ontbrekend verplicht gegeven maakt het lot altijd niet beschikbaar. Een eerder afgesloten vasthouding en een ontbrekende oude receptsleutel maken een historisch lot niet langer onterecht onbeschikbaar; herwerk na een receptwijziging wordt correct herkend. Het scherm weigert tegenstrijdige koppelingen tussen registraties, keuringen en herbewerkingen. Geen nieuwe rechten.

- Herstel H3a-B3 (#160, 82/98/101, migratie 0265): de lotgenealogie volgt nu ook rondes, receptfasen, opgeslagen toepassingsgegevens en gekoppelde andere lots; een onvindbare koppeling maakt het lot niet beschikbaar. Strengere bewijsregels voor vorming, afkeur en pogingen. Een lezing duurt nu tientallen milliseconden in plaats van bijna twee seconden.

- Herstel H3a-B2 (#160, 82/98/101, migratie 0264): de lotgenealogie controleert eerst alle gekoppelde batches, opdrachten, recepten en registraties; ontbreekt er één of mag de lezer er één niet zien, dan is het lot niet beschikbaar. Strengere controle van activering, uitsluiting en pogingen, overgang altijd "niet van toepassing", Excel-tijden ook voor losse batchbesluiten, en een vast aantal databasevragen ongeacht het aantal batches. Geen nieuwe rechten.

- Herstel H4/H5 (#160, 37/108/109/110/111/113, tijdelijke taakbranch): duur overal in d/u/min zonder weggevallen minuten, sorteren op de echte minuten; back-up bij start meldt naam, plek en grootte en apart of het vastleggen lukte; Beheer → Server claimt op een laptop geen geteste herstelbaarheid; handmatig terugzetten staat in het onderhoudslogboek als herstel; onderhoudslogboek met vaste kop en leesbare datum en tekst. Geen rekenregels, rechten of migraties gewijzigd.

- H3a (#160, 82/98/101) in ontwikkeling. Het lotpaspoort en de invoer onderscheiden actuele batches van de samenstelling bij vorming. Voor Excel en afdruk wordt het lot opnieuw opgehaald. De controle op een andere lotvrijgave wacht op correctie van het testontwerp.

- Herstel H4 (#160, 89/90/91/94/100/126): kwaliteitswerkstatus en rolhint, bestaande beslistijd, tabelacties gekoppeld aan actuele tabel en uniforme actie bij overname. Geen gewijzigde keuring of rechten.

- Herstel H4 (#160, 45/76/87): duidelijke recept- en middelcontext, eenmalig label voor optionele grondstoffen en L-weergave, afrondbevestiging met concrete batch/lot en opgeslagen afwijkingen. Geen gewijzigde vrijgave- of meetlogica.

- Herstel H3a (#160, 82): lotregistratie en lotkaart tonen op verzoek de actuele batchleden via bestaande persoonlijke lotleestoegang; geen offline terugval of nieuw leesrecht. Historisch contractbewijs en regressies open.

- Herstel H3 (#160, 92/102): invoer belooft geen directe correctie van kwaliteitsmetingen; generieke correctieknop daar verwijderd. Certificaatconcept verduidelijkt getoonde grens en opgeslagen beoordeling, verklaring vóór kenmerken, conceptaanduiding bovenaan en exact gelijke resultaten eenmaal met aantal. Historische herdruk en uitgifteblokkade behouden; gecontroleerde kwaliteitscorrectie, bronbewijs en regressies open.

- Herstel H3a (#160, 82/98/101): lotpaspoort toont opgeslagen vormingsbewijs, batchnorm en afwijkingsreden, vormer en goedkeurder, deelnemende batchreceptrevisies en export. Oude lots zonder bewijs blijven onbekend. Geen nieuwe leesrechten; OpenAPI-generatie en regressies open.

- Herstel H3 (#160, 105): kwaliteitsmeettabellen exporteren numerieke bronwaarden, afzonderlijke eenheden, UTC-datums, oorspronkelijke invoerder en correctie plus selectieblad. Zichtbare sortering/filters behouden; andere exports ongewijzigd. Excel-regressie open.

- Herstel H3a (#160, 97): oorspronkelijke meetinvoer en effectieve correctie als afzonderlijke read-only API-feiten; paspoort en afwijkingen tonen deze in plaats van stapoperator/afronding. Oude velden en bestaande rechten blijven. OpenAPI-generatie en regressies open.

- Herstel H3 (#160, 41/104): procesregelkaart toont vastgelegde meetafwijkingen onafhankelijk van statistische signalen en trekt geen actuele veldgrens als historische receptgrens. Historische beoordeling en rekenmethode ongewijzigd; exacte grensprojectie en regressiebewijs open.

- Herstel H4 (#160, 3/14/15): procedurefasen compact uitklapbaar; Master Recipes toont laatste beoordelingsronde en afwijzingsonderbouwing binnen bestaande persoonlijke leestoegang. Open domeinen en persoonlijke taken duidelijker; bestaande autorisatie en besluitroutes onveranderd. Tests open.

- Herstel H2a/H4 (#160, 4/24/44/62/125): beschikbare bevroren receptmaterialen apart van werkelijk gebruikte grondstoffen; expliciete waarschuwing bij ontbrekende of afwijkende koppeling. Proefberekening toont identieke invoerfeiten eenmaal en behoudt exacte decimale tekst. Geen gewijzigde rekenregel of materiaalacceptatie; tests open.

- Herstel H2b/H4 (#160, K1, 16/23/71): Werkuitgifte in planning en invoerhulp; controle toont nog te bevestigen werk en vervalt bij selectiewijziging. Bestaande rechten en serverroutes ongewijzigd. Regressiebewijs open.

- Herstel H4 (#160, 50/51/75): Invoer ter beoordeling is neutraal benoemd; status en uitklapbare technische details zijn herkenbaarder. Online/offline-herkomst wordt niet gegokt. Visuele en browserregressie nog open.

- Herstel #160: geïsoleerde serverproef voor bindende startuitkomsten en persoonlijke raadpleging (0260/0262), plus geïsoleerde proefbediening voor configureerbare rollen (0261). De normale werkomgeving krijgt geen inschrijving of activering.

- Herstel H1b (#160): een geweigerde start blokkeert nieuwe invoer voor die registratie. Verzenden bewaart de oorspronkelijke start en de weigering voor beoordeling.

- Herstel H1a (bevinding 48, #160): een bekende vastgehouden batch toont geen startknop of receptblokkade-uitweg; ook scannen en rechtstreeks lokaal starten worden bij de bekende hold tegengehouden. De server blijft leidend. Conceptcorrectie, regressiebewijs open.
- Besluiten na de review van 7 december (0259, D155–D158, #160): (1) de planner en de productieleiding kunnen bij Productieorders en werkvrijgave **Gekozen batches controleren**; ze zien per batch waarom die wel of niet vrijgegeven kan worden en "Klaar voor vrijgave door de ploegleider". Vrijgeven blijft bij de ploegleider. (2) Middelstilstand melden kan op elke pc met een gekoppeld middel; de stap hoeft niet meer aan de pc gekoppeld te zijn. Zonder middel zegt het invoerscherm dat Maintenance het middel aan de pc koppelt. (3) Bij een vastgehouden batch op het invoerscherm staat voor wie mag vasthouden de knop **Naar Batchuitvoering**, die alleen die batch toont. Nieuw recht `dispatch.preview`; nieuw veld `may_release` in de controle (oudere schermen negeren het).
- Windows-hertest fase 6.1, ronde 1 (0257–0258, D154, #160): (1) receptbeoordelingen tonen per ronde de uitkomst: "Afgewezen door … · opnieuw ingediend als ronde N" of "Vervangen door ronde N", ook zonder het dossier te laden; (2) Control Recipes en de batchuitvoering tonen receptfasen in de volgorde van de procedure (PS1 … PS18) in plaats van op code; (3) werkvrijgave: kolom **Opdracht**, getallen zonder overbodige nullen en met komma, waarschuwingen geel en blokkades rood, personeel met eerst "Maak een keuze" en een aparte keuze **Zonder naam (later invullen)**, melding "Opgeslagen", uitleg van de berekening inklapbaar; (4) Batchuitvoering: samenvatting "Bezig: … · n van m fasen afgerond", fasen inklapbaar en een filter op stand; (5) invoerscherm: duidelijke tekst als er vandaag geen werk klaarstaat (werk voor later verschijnt op die dag; spoedwerk via de ploegleider) en uitleg als middelstilstand hier niet kan (pc niet aan stap of middel gekoppeld); (6) startpagina: duur in minuten, uren en dagen, en een betere melding voor wie geen portaal heeft; (7) regelkaarten (voorstel 8): geen keuze Soort meer, elke soort in zijn eigen portaal met een link naar het andere; bij een procesparameter wisselen tussen **Verschil met instelling** en **Gemeten waarde**; **Trend per veld** is vervallen, Afwijkingen en het overzicht linken naar de regelkaart.
- Leesbare schermen voor de hertest (0256, D153, W07-UX09/10/11, W12-UX01): receptbeoordelingen tonen bovenaan de actuele status, wie indiende en wie vrijgaf, een beoordelingsmatrix per domein en een besluitenhistorie met moment, besluit, persoon en onderbouwing. De vastgezette receptinhoud is per onderdeel uit te klappen; de server-JSON en alle ID's staan ingeklapt onder Technische gegevens. Vrijgaveblokkades noemen het onderdeel ("Onderdeel: Materiaal LM1") in plaats van code en record-ID. Overal in Process Engineering staan personen als gebruikersnaam en tijden als "22 okt 2026, 18:03". Meldingen hebben een sluitknop, blijven staan zolang de muis erop staat en duren langer (bevestiging 5 s, informatie 10 s, fout 15 s).
- Recept kopiëren (0255, D152, W46-02-I, W07-UX07): Process Engineering kan bij elke revisie kiezen voor **Kopiëren als nieuwe revisie** of **Kopiëren als nieuw recept**. De kopie is een concept met alle receptinhoud, nu ook de lotvorming, lotgrenzen en lotmaterialen; besluiten, vrijgave, MOC-dossier en geschiedenis gaan niet mee. Bij de kopie staat "Kopie van … revisie …". Nieuw: `POST /recipes/versions/:id/copy`; de receptlijst geeft bij een kopie `copied_from`. De hulp voor operators legt de receptmaat bij grondstoffen, Middelen kiezen en "(2e)" bij een herhaalde lotstap uit (de ploegleider krijgt alleen "(2e)", zodat zijn blad op één A4 past).
- Lotketen compleet (0251–0254, D151, #159): (1) middelen in lotstappen: de operator kiest bij de start een vrije, geschikte middel (bijvoorbeeld een verpakkingslijn) in het nieuwe onderdeel Middelen van het invoerscherm; afronden kan pas daarna; afhankelijkheden in lotfasen zijn uitvoerbaar. (2) Materialen in lotstappen met een lotgrondslag (vast, per aantal batches of naar de batchmassa); Process Engineering stelt die in bij Lotmaterialen. (3) Lotgrenzen en lotmaterialen kunnen meeschalen met een weging eerder in het lot; de grens wordt bij de start van de stap vastgezet. (4) Dezelfde lotstap mag twee keer in een recept; het systeem kiest automatisch de volgende en het scherm toont bijvoorbeeld "PS17 (2e)". De testgegevens bevatten van alles een voorbeeld: verpakkingslijnen bij PS18, lotmaterialen in PS16, het lotgewicht in PS18 op de weging bij vorming en bij PRD-B een nacontrole PS17 na het verpakken.
- Opruimen lotketen (0250, D150, #159): de ongebruikte overgangsregeling voor open werk van vóór de lotketen (D139/D141) is verwijderd: overgangsbewijs, activering via een overgang, de vergelijkingsfuncties en de kolommen die ernaar verwezen. Een lot wordt alleen nog gevormd volgens de normvrijgave van het work request zelf. De migratie stopt zonder iets te wijzigen als een database toch overgangsbewijs bevat. De databasetests van het lotcontract gebruiken nu een eigen opzet met een vormingsfase in het recept. `tools/function_sources.py` verwerkt nu ook `DROP FUNCTION`. Schermen en API ongewijzigd.
- WP5.4 materialen (0249, D149, #159): het recept bepaalt per receptfase welk materiaal en hoeveel. Het invoerscherm toont bij de grondstof de receptmaat ("Recept: 120 kg (materiaal MAT-GS-A, revisie 1)"); de operator vult partij en gebruikte hoeveelheid in. Een grondstof die niet bij de receptfase hoort, of een lege hoeveelheid, wordt geweigerd, en afronden kan pas als elk receptmateriaal is vastgelegd. Het offline werkpakket draagt de materialen mee. De vrijgave blokkeert een materiaal zonder gekoppelde grondstof en een schalende hoeveelheid in een lotfase. De testgegevens hebben nu een materiaalcatalogus (grondstof en hulpstof, met eenheid en koppeling) en receptmaterialen: 120 kg per 400 kg voor GS-A en GS-B, vast 2 l HS-C. Nieuwe schermtest `materialen.mjs`.
- WP5 lotketen verder (0247–0248, D148, #159): lotgrenzen kunnen in alle lotfasen meeschalen met de gemeten massa van de deelnemende batches; de vorming berekent en bevriest ze in één keer. Werkinstructies en kwalificaties in lotfasen werken nu: een lotstap toont de instructies, afronden kan pas na bevestiging, en wie een lotstap start of afrondt heeft de vereiste kwalificatie nodig (bewijs per handeling). Vereisten die alleen lotfasen raken, horen niet meer bij de planning van een job order. De testgegevens bevatten een weegkwalificatie bij vorming, een etiketinstructie bij verpakken en lotgewicht op batchmassa.
- WP5 lotvorming (0246, D148): het lot wordt gevormd en uitgevoerd volgens het vrijgegeven recept. Process Engineering wijst in onderdeel 7 de vormingsfase aan en kiest per lotgrens vast, per aantal batches of per gemeten batchmassa; zonder die keuzes kan een recept met lotfasen niet worden vrijgegeven. Lotstappen lopen via de bestaande schermen; de server koppelt iedere registratie aan de juiste lotfase en poging en past de bevroren lotgrenzen toe (bijvoorbeeld 3 van 4 batches: drie kwart van de gewichtsgrens). Het invoerscherm toont bij een lotstap het lotcontract met de geldende grenzen. Een batch is klaar zonder de lotfasen. De testgegevens bevatten nu recepten met lotfasen.
- W46-12-A (0245, D147): regelkaarten zijn gesplitst naar het doel van de meting. Process Engineering heeft **Procesregelkaarten**, Kwaliteit heeft **Productregelkaarten**; wie beide mag lezen, kiest de andere soort met **Soort**. Of een veld een proces- of productmeting is, stel je in bij Beheer → Stappen en velden (en in het Excel-sjabloon, kolom Doel); bestaande velden zijn ingedeeld (keuringsstap of meting door Kwaliteit = product). Nieuwe leesrechten per soort: Process Engineering, Kwaliteit, Manufacturing Manager, ploegleider en analist zien beide, Maintenance alleen procesregelkaarten; operator en planner zien geen regelkaarten meer. Met een recht voor één product kies je eerst dat product. In de hulp heet de productkeuze nu het blauwe vak.
- W46-02-H (tweede deel, 0244): schaalformules schrijf je nu in gewone notatie (`BATCH * AANDEEL / DICHT`, met + − × ÷ ^ en haakjes) in plaats van stap voor stap in postfix; knoppen voegen invoercodes en tekens in, en het scherm meldt meteen wat er niet klopt (rekenteken zonder invoer, haakje, vast getal in plaats van een constante-invoer). Opgeslagen wordt dezelfde reeks als voorheen. Nieuw: **Proefberekening** met een geplande hoeveelheid, via dezelfde rekenregels als de werkvrijgave (`recipe_scaling_trial`, alleen lezen), met uitkomst en SI-invoer of de reden waarom de regel nog niet uit te rekenen is. Handleiding Process Engineer stap 10. Bij de conceptvalidatie staat bij elke blokkade een knop **Naar het onderdeel** (of **Naar de procedure**); de receptinhoud wordt zo nodig eerst geladen.

- #157 deel 2 (D146, 0243): op het invoerscherm staat bij een batch die niet kan starten de knop Blokkade melden (iedereen met uitvoeringsrecht). Gaat het om de receptinstellingen, dan kan de ploegleider meteen Doorgaan op papier vastleggen, met reden; nainvoeren kan pas als het recept is hersteld. Beheer → Startblokkades telt meldingen en uitwijken per reden, product en stap. Meldingen en uitwijken zijn alleen aan te vullen, nooit te wijzigen. Hulp voor operator en ploegleider bijgewerkt.

- #157 (eerste deel): migratie 0242 — een receptrevisie kan niet meer worden vrijgegeven als geen enkele receptfase per batch aan een processtap is gekoppeld, of als een koppeling geen uitvoeringsniveau (batch of lot) heeft. Zulke recepten blokkeerden pas bij de start op de vloer. De melding in het invoerscherm zegt nu wat er mis is en wie het oplost. Uitweg via papier en telling van blokkades volgen.

- D145: migratie 0241 schrijft de 29 databasefuncties die eerder via tekstvervanging waren aangepast volledig uit, zonder gedragswijziging (definities, rechten en eigenaren aantoonbaar identiek). Nieuw: `db/functions/` met per functie de actuele, leesbare tekst, afgeleid door `tools/function_sources.py`; de documentatiecontrole bewaakt dat die map klopt en dat nieuwe migraties geen functietekst meer vervangen, de database-baseline dat elke functie in de database gelijk is aan haar bestand. `db/schema.sql` bijgewerkt tot en met 0241.

- D137: de nieuwe code van 5 december (orders per product, receptonderdelen) gebruikt Engelse technische namen en CSS-klassen (`order-card`, `content-section`, …). Nieuw: `tools/check_new_identifiers.py` meldt nieuwe Nederlandse technische namen in toegevoegde regels; GitHub draait hem bij PR's in de Node 22-taak.

- W46-02-H (eerste deel): de receptinhoud in Process Engineering is opgedeeld in acht genummerde, inklapbare onderdelen (formule en materialen, procesparameters, uitvoeringskeuzes, middelen en personeel, werkinstructies, specificaties, lotnorm, schaalregels) met bovenaan een overzicht: per onderdeel wat er is en wat ontbreekt (bijvoorbeeld geen lotnorm, verplichte parameter zonder invoerveld), met een knop om er direct heen te gaan en Alles openklappen/inklappen. Procesparameters staan per receptfase in procedurevolgorde met de processtap erbij; doelwaarde, grenzen en invoerveld staan al in de regel. Open onderdelen blijven open na opslaan. Handleiding Process Engineer stap 5 en 9 bijgewerkt. Geen API- of databasewijziging.

- W46-02-E (D143): de productkeuze in de filterbalk is structuurblauw in plaats van geel; voller blauw met witte tekst als er een product gekozen is. Geel blijft voor wacht en knelpunt.
- Schermtest planning: de fictieve recepten WV-RECEPT en WZ-RECEPT leggen nu, zoals de persoonlijke API, het uitvoeringsniveau van hun receptfase vast (0195); WV-RECEPT kreeg een receptfase in de eerste batchstap. Zonder dat weigerde het invoerscherm terecht de start ("Geen eenduidige batchtoepassing"). Planning lokaal weer volledig groen (144 controles).

- W46-01-A, W46-02-A/B: Planning → Productieorders en werkvrijgave heeft een filterbalk: product (de gele productkeuze, onthouden op deze computer, ook als voorkeur in Nieuwe productieorder), status (open, concept, vrij voor planning, afgesloten of geannuleerd) en zoeken op ordernummer, externe referentie, lot, batch of batchnummer. Lots en batches per order zijn ingeklapt; ze gaan vanzelf open bij een zoekresultaat erin, een gekozen batch of als er maar één order te zien is. Filteren verbergt alleen kaarten: gekozen batches blijven gekozen en de teller toont hoeveel. Schermteksten noemen niet meer vast "4 batches" waar het recept de lotnorm bepaalt (lotpaspoort, route, Beheer → Stappen en velden, lotstap, hulp); de capaciteit zegt nu eerlijk dat ze met 4 batches per lot schat. De routetekst zegt dat batches met een Control Recipe hun eigen recept volgen. Schermtest planning uitgebreid met tien W46-01-A-controles.

- #32: 0239 T1 groen; concept 0240 projecteert per expliciete massaregel de exacte batch-, revisie-, poging- en meetwaarde-identiteiten vóór lotvorming, zonder runtimegrant.

- #32: onafhankelijke bundel 0238 groen; concept 0239 berekent vaste en aantalgebonden lotgrenzen uit bevroren parameteridentiteit, zonder massa-fallback of runtimegrant.

- #32: officiële 90-daagse dataset en schema 0238 gegenereerd, preflight groen; onafhankelijke bundelvalidatie nog open.

- #32: gerichte T1-controles 0236–0238 groen; één officiële schema-/datasetgeneratie voor deze bundel aangevraagd, nog geen baseline- of acceptatiebewijs.

- #32 (concept) bewaakt nieuwe lotparameterbewijzen bij opslag en leest bronparameters uitsluitend via de exacte bevroren lotpoging en registratie (0238); geen runtimegrant of meetwriter.

- #32 (concept) bevriest exacte parameter-, veldbinding- en grenswaarde-identiteiten per lottoepassing in de interne lotcontractkandidaat (0237); geen meetwriter of runtimegrant.

- #32 (concept) hercontroleert de definitieve geactiveerde lotcontractinhoud vóór atomaire vorming en blokkeert gelijktijdige globale veld-/materiaalmutaties (0236); de nieuwe ingang blijft afgeschermd.

- #32 (concept) legt de lotactivering duurzaam vast per work request en voegt een afzonderlijke afgeschermde vormingsingang toe. Generieke registratie en invoer kunnen het bevroren uitvoeringscontract niet omzeilen (D142, 0233–0235).

- #32 (concept) vormt een lot met een expliciet bevroren contract in één afgeschermde transactie en koppelt de eerste registratie aan de exacte lottoepassing. De bestaande vormingsingang weigert expliciet geconfigureerde contracten en contractreplay via die ingang (0231–0232).

- #32 (concept): append-only lotpogingbewijs per exacte lottoepassing en stapregistratie, interne vormingscapture en conservatieve poginghistorie (0230); bestaande operationele route en indexen ongewijzigd.

- #32 (concept): stabiele lottoepassingsidentiteiten en onveranderlijke procedureprojectie uit de exacte lotbaseline (0229), afgeschermde idempotente capture zonder runtimewriter of historische terugvulling.

- #32 (concept): afgeschermd append-only opslagfundament voor een lotcontract met exacte vrijgave, beoordelingsronde, overgang, deelnemers en vormingsregistratie (0228). Geen automatische historische reconstructie of runtime-write.

- #32 (concept): interne kandidaatprojectie voor het bevroren lotcontract met exacte bron- en toepassingsidentiteiten onder 0225-sloten (0227); geen operationele vrijgave of opslag.

- #32 (concept) toetst bij een persoonlijk bevestigde D141-kandidaat de volledige bevroren batchinhoud tegen de eigen werkvrijgavebaseline en meldt afwijkend of ontbrekend uitvoeringsbewijs (0226). De planningstests gebruiken expliciete fixturedata en de fabrieksdag voor de vandaag-lijst.

- #32 (concept) bundelt de bestaande lotprocedureprojecties en controleert de exacte overgangskandidaat en batchbronnen in een interne diagnose (0220).

- #32 (concept): interne gedeeltelijke materiaalvergelijking (0219) controleert exacte materiaalversie, eenheden, bronhoeveelheid en vaste/lineaire batchomrekening zonder lotvormingsvrijgave.

- #32 (concept): interne gedeeltelijke parametervergelijking (0218) controleert veldbinding, bronwaarden, eenheid en vaste/lineaire batchomrekening zonder lotvormingsvrijgave.

- #32 (concept): interne gedeeltelijke lotprocedurevergelijking voor afhankelijkheden, instructies en personeels-/middelenvereisten (0217); geen toestemming tot lotvorming.

- #32 (concept): interne persoonlijke bevestiging van een lotovergang (0215) en expliciete controle van de actuele kandidaat (0216), zonder lotvorming toe te staan of historische receptbronnen te wijzigen.

- #32 (concept): starten vanuit de werkvoorraad gebruikt de getoonde recepttoepassing. Bij een gewijzigd werkpakket vraagt het invoerscherm om de werkvoorraad te vernieuwen. De lotvoorvertoning en lotvorming controleren dezelfde voltooide batches en receptbronnen. Nieuwe lots bewaren de exacte Control Recipe-revisie en receptvrijgave per batch.

- #29 (concept): centrale teststrategie, zeven cumulatieve SQL-ontwikkelgroepen met full als default, bron-/catalogus-/contractinventarisatie, adviserend fail-closed impactregister en herstel van gerichte documentatie-/diagramcontrole op de integratiebranch. Geen automatische nieuwe testvrijstelling of gewijzigde productiefunctionaliteit.

- WP5.2b (#24, concept): interne toepassingsgebonden voortgang, poging- en keuringsbewijs, downstream-herwerkinvalidatie (0207); vrijgavepoort blijft actief. D137: Engelse technische naamgeving, WP7 gepland.

- Audit #21: batchpogingen vereisen READ COMMITTED, batchreplay volgt het opgeslagen verzoekbewijs en werkvrijgave en annulering nemen het batchslot vóór het jobslot. Persoonlijke accountsloten laten bestaande FK-controles door.

- GitHub-issue #21: schema 0203 legt bij expliciete batchstart de recepttoepassing en exacte Control Recipe-stap vast vóór pogingvalidatie. Pogingnummers zijn uniek per batchtoepassing. Codegebaseerde batchstarts en lotregistraties behouden hun afzonderlijke pogingcontracten. Herhaalde toepassingen blijven geblokkeerd voor gebruikers.
- GitHub-issue #19: B+-classificatie en fysieke domeinindeling aangevuld voor productie-uitvoering. Het databaseoverzicht en de fysieke diagrammen zijn opnieuw gegenereerd uit schema 0202.
- #151: representatieve MES-testdata (D132, D133). Eén vaste fictieve dataset `tools/pakket/testdata.sql` voor het laptoppakket en de schermtests, gemaakt met `tools/testdata/maak.sh` via de echte API: recepten met MOC, beoordeling en vrijgave (ook een tweede revisie en een afgekeurde ronde), weekorders met work requests en job orders, werkvrijgave en Control Recipe, uitvoering met instructies en meetpatronen, lots uit work requests met keuringen, beoordelingen, afkeur en herbewerkingen, stilstand en overdrachten. Referentieset REF- (product, recept, mengers, order met één lot) en `tools/testdata/vergelijk.ts` voor de Windows-praktijktest. Nieuwe fictieve demo-identiteiten `mes.operator.b` t/m `g` en `mes.supervisor.b`. Het laptoppakket schuift de dataset op tot nu met `naar_nu.sql`; geplande toekomst telt daarbij niet mee. De oude Python-generator vervalt.
- #154: het menu en scherm Batches plannen in het Portaal Planning heten nu **Weekplanning**; daar ontstaan sinds #147 geen nieuwe batches meer.
- #152/#153: Bezetting batch en de lotstapkaart "Lots uit een work request" worden in acht schermformaten getest. De API-test draait alleen nog met de beperkte databasegebruiker van de applicatie en stopt met uitleg als die ontbreekt.
- #148: geïntegreerde ketenregressie van masterrecept tot traceerbaarheid (A02). Eén API-test doorloopt de hele keten via de echte, persoonlijke paden: recept opbouwen, MOC, beoordeling en vrijgave, productieorder, lot en batches met middel en uitvoerder, werkvrijgave, uitvoering met instructie en receptgrenzen, lot uit het work request met reden en goedkeuring, en controleert lot-Control Recipe, lotpaspoort en persoonlijke audit. Nieuwe Chrome-scenario's: een lot uit een work request vormen in het invoerscherm (afwijking van de norm, reden, goedkeuring door de ploegleider) en Bezetting batch met een complexe schaalregel (proefberekening vóór en herleiding na de vrijgave).
- DOC6: eerste concept van de handleidingen voor Process Engineer, Engineering Approver, Maintenance Technician en Production Planner in `docs/manuals/` (D116), met het stappenplan van nieuw product tot vrijgegeven Master Recipe. Nog niet per rol in de praktijk gevalideerd.
- #147: migratie 0186 — nieuwe batches alleen nog via de werkvrijgave (D130/L4). Batches plannen maakt geen nieuwe batches meer en lotvoorstellen kun je niet meer maken of van samenstelling veranderen; de database weigert het, ook via oude API's en oudere schermen (409 met uitleg). Bestaande plannerbatches blijven zichtbaar en kunnen nog verschuiven, naar een andere dag, starten, afronden of vervallen; een open lotvoorstel kun je nog in Stappen plannen zetten, in de lotstap gebruiken of laten vervallen. Stappen plannen, Dagoverzicht, Batchroute en capaciteit per stap blijven. In het Portaal Planning zijn de knoppen Batches plannen, Nieuw lotvoorstel en Batches wijzigen weg; de week verwijst naar Productieorders en werkvrijgave. Testfixtures en testdata maken bestaande dagplanning als database-eigenaar.
- #104/#105: migratie 0185 — route en lotvorming met Control Recipe (D130). Een batch met Control Recipe volgt de stappen van zijn eigen recept in de volgorde van de procedure, ook als de productroute later wijzigt; een facultatieve receptfase mag, maar houdt de volgende stap niet tegen. In de lotstap staat nu "Lots uit een work request": zodra alle job orders voltooid of geannuleerd zijn, vorm je het lot uit alle voltooide batches. Wijkt het aantal af van de norm (1–50 per recept), dan vraagt het scherm een reden; eist het recept goedkeuring, dan vormt de ploegleider het lot met zijn wachtwoord. Het lot krijgt een vaste lot-Control Recipe met samenstelling, norm, werkelijk aantal, reden, goedkeuring en de lotstappen. De oude lotvorming met precies 4 batches geldt alleen nog voor batches zonder Control Recipe. API `GET /lots/work-requests`, `POST /lots/work-requests/:id`.
- #122: migratie 0184 — offline werken met Control Recipe (D129). Met verbinding haalt het invoerscherm per vrijgegeven of gestarte batch een werkpakket op (receptwaarden, instructies en middelen per stap) en bewaart dat op de pc tot afmelden; het stapscherm toont "Offline geldig tot …" (hoogstens 12 uur). Zonder verbinding, ook na herladen, staan de stappen en de klaarstaande batches er nog, krijgt een offline gestarte stap meteen de receptwaarden en instructies (bevestigen kan offline) en weigert de pc een start bij een verlopen pakket of een vastgehouden batch. Bij synchronisatie beslist het tijdstip: een stap die offline startte vóór het vasthouden, vóór een middelblokkade of vóór het einde van de vrijgave wordt gewoon verwerkt; daarna wordt het een zaak ter beoordeling. Intrekking en annulering worden nooit teruggedraaid. Onder Verzenden staat "Mijn zaken ter beoordeling" met de eigen geweigerde acties en hun afhandeling. API `GET /werkvoorraad/werkpakket` en `GET /conflicten/offline-invoer/mijn`.
- #121: migratie 0183 — procedure-uitvoering (D128). Het invoerscherm toont bij een stap van een batch met Control Recipe de instructies uit de geldende revisie (ook de instructies van de operatie daarboven) en het toegewezen middel. Instructies met bevestigingsplicht vink je af met "Gelezen en uitgevoerd"; dat wordt vastgelegd met de tekst zoals getoond, wie, wanneer en op welke pc, en gaat zonder verbinding mee in de wachtrij. Afronden kan pas als alles bevestigd is (een nageleverde stap van papier is uitgezonderd). Bij de start van iedere stap mag het middel van die receptfase niet geblokkeerd zijn. Nieuw scherm Batchuitvoering in Manufacturing Operations: per batch de status (klaar voor start, actief, vastgehouden, voltooid, afgebroken) en de receptfasen; de ploegleider houdt een gestarte batch vast en geeft haar vrij met reden en wachtwoord. Tijdens vasthouden start geen nieuwe stap; een lopende stap mag worden afgerond; los van de kwaliteitsbeoordeling. Na de laatste verplichte receptfase gaat de job order naar voltooid; bij afkeur naar geannuleerd met de reden van Kwaliteit. API `POST /registraties/:id/instructies`, `/control-recipe-changes/execution`, `/control-recipe-changes/execution/jobs/:id`, `/control-recipe-changes/holds`. Oudere invoerschermen zonder bevestiging kunnen een stap met bevestigingsplichtige instructie niet afronden en krijgen een melding (D18).
- #142: migratie 0182 — gecontroleerde receptberekeningen (D127). Complexe schaalregels worden bij de werkvrijgave exact berekend in samenhangende SI-eenheden (nieuwe versiegebonden SI-factor per eenheid), met invoer uit de batchhoeveelheid, constanten, doelwaarden van andere parameters, een eigenschap van het enige toegewezen middel en nieuw: de dichtheid of molmassa van een materiaalversie. Uitkomst half weg van nul op 6 decimalen, getoetst aan de proces- en specificatiegrens, met volledige herleiding per resultaat; nooit herberekend. De receptvrijgave blokkeert alleen nog onvolledige regels (met reden). Schermen: SI-factoren in de Eenhedencatalogus, dichtheid en molmassa bij Materiaalstamgegevens, invoer Materiaaleigenschap bij schaalregels, en bij Bezetting batch een proefberekening vóór de vrijgave en de herleiding erna. API `/units/coherent-factors`, `/units/units/:id/coherent-factor`, `/materials/properties`, `/materials/versions/:id/properties`, `/recipes/versions/:id/scaling/material-inputs`, `/work-planning/jobs/:id/control-recipe/calculations`.
- #150: het stappenscherm van het invoerscherm geeft zonder verbinding en zonder bewaarde stappenlijst een melding met Opnieuw proberen in plaats van een onafgevangen fout (oorzaak van de instabiele hulptest). Tabellen als kaartjes (telefoon) breken lange woorden af, zodat bijvoorbeeld een lange schemanaam bij Beheer → Server niet buiten het scherm valt.
- #149: migratie 0181 — het masterrecept legt per revisie onder MOC vast welke vooraf goedgekeurde uitvoeringskeuzes er per numerieke parameter zijn (volledige doelwaarde, bedieningstolerantie en procesgrens) en welke instructies bij een receptfase de Shift Supervisor na start mag aanpassen; beide in vergelijking, beoordelingsmomentopname en vrijgaveblokkades. De Control Recipe neemt ze bij de vrijgave over. Klasse 1: de uitvoerder met de vereiste kwalificatie kiest in het invoerscherm (knop Uitvoeringskeuze) vóór de start van de stap; direct actief als nieuwe revisie, ook vóór de batchstart (de startbaseline neemt de keuze over). Klasse 2: de Shift Supervisor past in Wijzigingen Control Recipe een aanpasbare instructie aan met reden en wachtwoord; direct actief, geen goedkeuring. Process Engineering: sectie Uitvoeringskeuzes en aanpasbare instructies. API `/recipes/versions/:id/execution-options` en `/control-recipe-changes/options`. Een stapstart wacht op een lopende keuze of wijziging (gedeeld slot op de Control Recipe).
- #120.7: migratie 0180 — bij een batch met Control Recipe gelden voor gekoppelde invoervelden de doelwaarde en grenzen van de Control Recipe-revisie van die stap, niet meer die van het veld of product. Bij iedere meting worden de receptwaarden apart vastgelegd (doel, tolerantie, procesgrens, specificatie, regelgrens); wat de operator invoert blijft de geregistreerde waarde. Buiten procesgrens of specificatie is "buiten grens", buiten de bedieningstolerantie "buiten tolerantie". Het invoerscherm toont de revisie van de Control Recipe en per veld "Recept: doel …, procesgrens …" en markeert al tijdens het typen. Andere velden en batches zonder Control Recipe ongewijzigd; oudere invoerschermen blijven werken. Lokaal 2387/2387 databaseregels, 137/137 API en Chrome-test planning groen.

- D125: #149 (vooraf goedgekeurde uitvoeringskeuzes en wijzigbare instructies in het masterrecept) verplicht vóór de pilot.

- #120.6: migratie 0179 — een gestarte batch kan alleen nog gecontroleerd van recept afwijken. De ploegleider vraagt een wijziging aan (doelwaarde, tolerantie of grens van een parameter, geplande materiaalhoeveelheid of vervangend materiaal) met reden en wachtwoord. Process Engineering en/of Quality keuren goed op precies die aanvraag; niemand keurt zijn eigen aanvraag goed en twee goedkeuringen komen van twee personen. De database bepaalt de klasse en weigert een afwijkende opgave. Pas na volledige goedkeuring en een nieuwe controle ontstaat een nieuwe revisie van de Control Recipe; vrijgave- en startbaseline blijven, al uitgevoerde stappen en metingen veranderen nooit, en de Master Recipe ook niet. Afwijkende metingen blijven gewoon registreerbaar. Klasse 1 en 2 blijven dicht tot het masterrecept die keuzes kan vastleggen (#149). Lokaal 2372/2372 databaseregels en 137/137 API.

- #120.6: nieuw scherm Wijzigingen Control Recipe in Manufacturing Operations (aanvragen, aanpassen, intrekken), Process Engineering en Kwaliteit (goedkeuren of afwijzen met wachtwoord), met oude en nieuwe waarde, eenheid, processtap, revisies en alle besluiten. API `/control-recipe-changes`. Correctie: foutmeldingen van databaseregels over een ongeldige invoerwaarde (code 22023) komen nu als 422 met uitleg terug in plaats van "Interne fout". Chrome-test planning (aanvraag en goedkeuring) en formatentest in 8 formaten lokaal groen.

- #120.5b: migratie 0178 — zelf een ongeplande batch aanmaken kan niet meer, ook niet via oude API's of een offline wachtrij; een batch die al eerder op die manier was aangemaakt, wordt bij opnieuw versturen herkend. Het invoerscherm en de hulp voor operators bieden het niet meer aan; spoedwerk loopt via de werkvrijgave. Geweigerde offline invoer komt in het beoordelingsscherm van de ploegleider. Testfixtures gebruiken bestaande of geplande batches. Lokaal 2284/2284 databaseregels, 136/136 API en Chrome-flowtest groen.

- #120.5b: Manufacturing Operations — nieuw scherm Offline invoer ter beoordeling. De ploegleider ziet per geweigerde handeling de oorspronkelijke invoer, wie, welke pc, de tijden en de reden, en sluit de zaak als afgewezen of afgehandeld, met reden en wachtwoord. Formatentest lokaal groen in 8 formaten.

- #120.5a: migratie 0177 — een handeling uit de offline wachtrij die de server weigert, wordt nu centraal bewaard met de volledige inhoud, wie het invoerde, op welke pc, de batch, het moment op het apparaat, het moment van ontvangst en de reden. Opnieuw versturen maakt geen tweede zaak. Niets wordt automatisch verwerkt of verwijderd; een andere bevoegde persoon (ploegleider) handelt de zaak af met reden en wachtwoord (API `/conflicten/offline-invoer`). Testontwerp: de fase-5-test voor een verlopen vrijgave gebruikt een ruimere tijdmarge. Lokaal 2279/2279 databaseregels en 136/136 API.

- #120.4: migratie 0176 — bij de echte start van een batch controleert de database opnieuw de startvoorwaarden (ook: velddefinitie ongewijzigd sinds vrijgave en geen geblokkeerd toegewezen middel) en legt een onveranderlijke startbaseline van de Control Recipe vast. Elke stapregistratie wordt gekoppeld aan de revisie die op dat moment geldt. Vraagt het recept een kwalificatie voor de stap, dan wordt die bij start en bij afronding door een ander getoetst op het moment van de handeling: zonder geldige, niet verlopen en niet ingetrokken kwalificatie, of als niet vast te stellen is wie het doet, wordt de handeling geweigerd. Een andere gekwalificeerde persoon dan gepland mag, met vastgelegde afwijking. Lokaal 2261/2261 databaseregels, 135/135 API en Chrome-test planning groen.

- #120.3: migratie 0175 — bij iedere werkvrijgave ontstaat in dezelfde transactie de Control Recipe van de batch (code CR- plus batchnummer): receptfasen met processtap, parameters met doelwaarde en grenzen per soort, geplande materiaalhoeveelheden, kwalificatie-eisen met geplande personen, instructies en middelen. Omrekening alleen vast of lineair (op 6 decimalen, halverwege weg van nul), met bronwaarde, geplande en referentiehoeveelheid vastgelegd. Een niet-ondersteunde rekenregel, ontbrekende referentiehoeveelheid of gewijzigde veldkoppeling blokkeert de vrijgave. De vrijgavebaseline is onveranderlijk; opnieuw vrijgeven maakt een nieuwe revisie. Zichtbaar in het batchdetail van de planning. Lokaal 2238/2238 databaseregels, 135/135 API en Chrome-test planning groen.

- #120.2a: migratie 0172 — per receptrevisie koppelen welke receptfase in welke processtap wordt uitgevoerd en welke parameter in welk invoerveld wordt geregistreerd. De database legt de stap- en velddefinitie vast op het moment van koppelen, weigert stappen buiten de productroute, tekstparameters, afwijkende eenheden en velden van een andere stap, en neemt de koppelingen mee in de MOC-vergelijking en de beoordeling. Migratie 0173 corrigeert twee fouten uit 0172: producten zonder eigen route (standaardroute) en het verwijderen van een parameterkoppeling. API voor lezen, koppelen en ontkoppelen; foutmeldingen van databaseregels over ontbrekende verwijzingen komen in gewone taal terug. Lokaal 2191/2191 databaseregels en 135/135 API.

- #120.2b: Process Engineering — nieuwe sectie Koppeling met de uitvoering bij de receptinhoud: receptfase aan processtap en parameter aan invoerveld koppelen of ontkoppelen. Migratie 0174 — een receptrevisie kan pas worden vrijgegeven als elke verplichte receptfase en verplichte parameter gekoppeld is en de vastgelegde stap- en velddefinities nog kloppen; tekst- en ja/nee-parameters zijn nog niet als meetwaarde registreerbaar en blokkeren daardoor als ze verplicht zijn. Lokaal 2199/2199 databaseregels, 135/135 API en Chrome-test Process Engineering groen.

- D124: besluitpunten C1–C7 voor Control Recipes en batchuitvoering geaccepteerd met aanvullende voorwaarden (functionele acceptatiecriteria in `docs/mes/CONTROL-RECIPE-EXECUTION.md` §13); tijdelijke dagplanninguitzondering vastgelegd bij D120 en #147.

- #120.1: ontwerpcontract Control Recipes en productie-uitvoering (`docs/mes/CONTROL-RECIPE-EXECUTION.md`): gap-analyse, entiteiten, statussen, schaling, koppeling met de bestaande uitvoering, omschakeling oude routes, startvoorwaarden, wijzigingen, rechten en testscenario's. Zeven besluitpunten voor de opdrachtgever; nog geen databasewijziging.

- D123 · R-F5-01: migratie 0171 — de werkvrijgave telt door vanaf het hoogste officiële batchnummer en slaat bestaande nummers over. Een met de hand ingetypt hoog nummer (bijvoorbeeld B-2026-9999) blokkeert de vrijgave daardoor niet meer. Lokaal 2153/2153 databaseregels.

- Fase 5 technisch geaccepteerd en gemerged (PR #14, merge `b44f097`, identieke tree `18ab63e`); Windows-praktijkacceptatie gezamenlijk na fase 6, geen release.

- Fase 5 technische afsluiting · #119: de schermtest in Chrome loopt nu door van planning via collectieve hervrijgave (één wachtwoord, nummer behouden, nieuw nummer voor de nieuwe batch) tot de echte start door een operator op het invoerscherm, met daarna geen intrekken meer. Onafhankelijke review A01–A04 vastgelegd; nummeruitgifte (R-F5-01) en kwalificatie bij start (R-F5-02) als verplichte punten in fase 6 (#120), ketenregressie MBR → uitvoering als #148. Geen database- of schermwijziging.

- Fase 5 integrale audit: migratie 0170 — de controle vooraf en het vrijgaveresultaat tonen voor batches buiten je bevoegdheid alleen nog 'geen bevoegdheid'. Databasedocumentatie (schema 0170, 123 tabellen, 275 verbanden) en het conceptuele datamodel met work schedules, lots (work requests), batches (job orders) en werkvrijgave bijgewerkt.

- #119.2: migratie 0169 — het invoerscherm toont een batch uit de werkvrijgave alleen als startbaar zolang hij geldig is vrijgegeven; de operator start met het al toegekende batchnummer. Na intrekken verdwijnt de batch uit Klaar om te starten. Lokaal 2145/2145 databaseregels en 134/134 API.

- #117.5: Planning-portaal — nieuw onderdeel Productieorders en werkvrijgave naast de bestaande dagplanning: orders, lots en batches plannen, middelen en personeel per batch koppelen met waarschuwingen, batches controleren en met één wachtwoord vrijgeven, intrekken en annuleren, en per batch de historie zien. Migratie 0168: menusignaal voor het onderdeel. Lokaal: Chrome-planning en formatentest groen.

- #117.4: migratie 0167 en API `/work-planning` — overzicht van orders, lots en batches (ook nog zonder batchnummer), detail per batch met bezetting, waarschuwingen, historie en vrijgaven, en alle planning- en vrijgavehandelingen. De bestaande `/planning` blijft ongewijzigd. Foutmeldingen van databaseregels komen nu in gewone taal terug (ook bij bestaande eenheidscontroles). Correctie: een wijziging zonder verschil op vrijgegeven werk wordt geweigerd. OpenAPI bijgewerkt. Lokaal 2139/2139 databaseregels en 134/134 API.

- #118.2–118.4: migratie 0166 — per batch middelen en personeel koppelen aan de receptvereisten. Een middel van de verkeerde klasse of buiten het gebied, of een persoon zonder geldige kwalificatie, wordt geweigerd. De planning toont waarschuwingen (onvolledige bezetting, geblokkeerd middel, te kleine of onbekende capaciteit, dubbel gebruik); de werkvrijgave blokkeert daarop. Lokaal 2126/2126 databaseregels.

- D122 en #119.1: migratie 0165 — werkvrijgave. Bij de eerste vrijgave krijgt een batch zijn officiële nummer (zelfde notatie en reeks als nu); het nummer blijft bij intrekken, herplannen en opnieuw vrijgeven en wordt na annuleren nooit hergebruikt. Meerdere batches kunnen met één wachtwoord worden vrijgegeven, met vooraf een controle welke wel en niet, en per batch een eigen registratie. Intrekken en annuleren vragen wachtwoord en reden; gestart werk kan niet worden ingetrokken. De oude planning en het invoerscherm kunnen een vrijgegeven batch niet buiten de werkvrijgave om laten vervallen, verplaatsen of starten. Lokaal 2091/2091 databaseregels, inclusief gelijktijdige vrijgaven.

- D121 en #117.3/#118.1: migratie 0163 — rechten voor werkvrijgave (Shift Supervisor vrijgeven/intrekken, manager intrekken, planner en manager vrijgeven alleen met de aparte rol `work_release_delegate`) en persoonlijk beheer van productieorders en work schedules (scope per product en gebied, statushistorie, audit). Correctie: de commitcontrole op de statushistorie werkt nu ook via de applicatie. Migratie 0164 — work requests (één per toekomstig lot, expliciete lotnorm) en job orders (één per batch op een exacte, op het geplande begin geldende receptvrijgave, in de eenheid van het recept, zonder incompatibele revisies in één lot); vrijgegeven werk is niet meer materieel te wijzigen. Lokaal 2014/2014 databaseregels.

- #117.2: migratie 0162 — intern fundament voor productieorders en work schedules: door de database uitgegeven codes, exacte hoeveelheid met eenheid, statusovergangen met verplichte aaneengesloten historie, geen overlappende gepubliceerde planning per gebied, gepubliceerde planning bevroren en revisies expliciet vervangen. Nog geen app-rechten, API of scherm. 70 nieuwe databaseregels; lokaal 1893/1893.

- D120: bestaande dagplanning blijft in fase 5 naast de nieuwe werkvrijgave; de oude plannerroute mag de werkvrijgave niet omzeilen. Integratie van de dagplanning als vervolgwerkpakket #147.

- #117.1: ontwerpcontract Planning & Dispatching (`docs/mes/PLANNING-DISPATCHING.md`): productieorders, work schedules, work requests en job orders vertaald naar entiteiten, cardinaliteiten, statussen, rechten, transacties en testscenario's, inclusief aansluiting op #118/#119 en de bestaande planning. Vijf besluitpunten voor de opdrachtgever; nog geen databasewijziging.

- Fase 4 technisch geaccepteerd en gemerged (PR #13); D119 stelt uitsluitend Windows-praktijkacceptatie uit tot na fase 6. Fase 5 gestart via concept-PR #14. F4-115-E06 regressietest toegevoegd en gericht groen (baseline 938; 1823/1823 databaseregels), zonder productiecodewijziging.

- Fase 4 afgeleide databasedocumentatie: `docs/DATABASE.md` en de technische SVG's bijgewerkt naar schema 0161 (108 tabellen, 229 verbanden); zes fase 4-tabellen ingedeeld in de fysieke ERD-domeinen; de generatiejob logt de momentopname nu ook als exact archief met SHA-256.

- Fase 4 integrale testreview: Maintenance-schermen en scopemapping nu in de formatentest; het invoerscherm toont geen valse foutmelding meer op stappen zonder middelencontext (regressie uit fase 4); rolmatrix volgens 115.6e1; rollen uit de formatentest lekken niet meer naar volgende tests. Lokaal volledige schermsuite 17/17 in 8 formaten.

- #116.4: storingsnotities herbeoordeeld (D118). Bij het beëindigen van een processtapstilstand vraagt het invoerscherm geen notitie meer; herstelnotities horen bij de middelstilstand. Bestaande notities blijven zichtbaar met wie de stilstand beëindigde, en oudere pc's met een wachtrij kunnen nog een notitie meesturen. Hulp voor operators aangepast; flowtest controleert het venster zonder invoerveld. Lokaal: flow- en hulptest groen. GitHub: flow 924 en Node22 925 op `0d0ce8e` groen.

- #116.5: integratie- en auditreview Maintenance en middelenvereisten vastgelegd in de acceptatiecriteria (dekking per onderdeel, bewijs, resterende risico's).

- #116.3e: migratie 0161 — de database weigert bij catalogusgebonden koppeling een andere eenheid dan de vastgelegde (capaciteit en equipmentschaalbron); voorheen werd een historische 10 kg na koppelen aan een gram-eigenschap stil 10 g (D117). SQL-capaciteitsregressies F4-116-C07 en eenheidsweigering F4-116-C06 toegevoegd, API-regressies (422, teller ongewijzigd) en OpenAPI-documentatietest voor de gekoppelde routes. `api/openapi.json` opnieuw gegenereerd (213 paden, inclusief fase 4). Lokaal op PostgreSQL 16: 1819/1819 SQL, 133/133 API, schema en migraties gelijk, upgrade 0035→161 en 0129→161, beheertools en security 16/16. GitHub op `d6c0987`: baseline 919 (PostgreSQL 18.7, zelfde uitkomsten plus Linux-laptoppakket, OpenAPI gelijk), Chrome 920 en Node22 921 groen; #116.3 technisch afgerond.

- #116.3d.4d: Chrome-regressie voor expliciete koppeling van een historische, ongekoppelde equipmentschaalbron in een afzonderlijk fictief concept: expliciete cataloguskeuze, cataloguseenheid zonder omzetting (andere eenheid geweigerd zonder API-verzoek), behouden bronidentiteit, opslag via de persoonlijke gekoppelde API met persoonlijke audit en blijvende complexe-schalingsblokkade. Hersteld: rechtenblok 0159 in `db/rechten.sql` (`DO $` in plaats van `DO $$`) blokkeerde het laden van de rechten; inloggen vanaf `#/` opende de startpagina niet (vaste regressie toegevoegd); de 116.3d.4c-regressie laadt de receptinhoud nu expliciet en zoekt keuzelijsten op labelbegin. Lokaal ontwikkelbewijs op PostgreSQL 16 (CI gebruikt 18): engineering-schermtest 3× groen, 1803/1803 SQL, 133/133 API. GitHub: Chrome-regressie run 917 op `0ee55e0` groen.

- #116.3e: SQL-gedragstests voor catalogusgebonden schaalbronnen en blijvende complexe-schalingsblokkade toegevoegd; uitvoering volgt.

- #116.3e: SQL-gedragstests voor expliciete middelklassekoppeling, snapshotvorm, vrijgavevalidatie en persoonlijke audit toegevoegd; uitvoering volgt.

- #116.3e: SQL-regressies voor gevalideerde catalogusconstraints en beperkte app-rechten toegevoegd; uitvoering en gedragsbewijs volgen.

- #116.3d.4c: Chrome-regressie voor catalogusgebonden middelenvereisten en formele vrijgave toegevoegd; uitvoering volgt.

- #116.3d.4b: API-regressies voor expliciete equipmentschaalbronnen en behoud van complexe-schalingsblokkade toegevoegd; uitvoering volgt.

- #116.3d.4a: API-regressies voor catalogusgebonden middelenvereisten toegevoegd; uitvoering volgt.

- #116.3d.3: native catalogusselecties voor middelenvereisten en equipmentschaalbronnen in Process Engineering; historische ongekoppelde waarden blijven zichtbaar. Runtimebewijs volgt.

- #116.3d.2: persoonlijke receptcatalogusreferenties (0160), afzonderlijke API voor gekoppelde middelenvereisten en schaalbronnen; bestaande ongekoppelde interfaces blijven beschikbaar. Runtimebewijs en OpenAPI-regeneratie volgen.

- #116.3d.1: persoonlijke catalogusgebonden receptmutaties (0159), server leidt code en eenheid af uit expliciete identiteit; legacy-mutatie van gekoppelde records geweigerd. Runtimebewijs volgt.

- #116.3c: receptvrijgavevalidatie (0158) onderscheidt expliciet gekoppelde definities van onbewezen klasse-/capaciteitsvereisten; geen automatische vrijgave, geen actuele inzetbaarheidsclaim, complexe schaling blijft geblokkeerd. Runtimebewijs volgt.

- #116.3b: interne getypeerde eigenschapsreferenties (0157) voor receptcapaciteit en schaalinvoer, exacte eenheden en broncode, geen automatische omzetting of vrijgave. Runtimebewijs volgt.

- #116.3a: interne expliciete middelklassekoppeling voor receptvereisten (0156), zonder automatische omzetting of vrijgave; historische review- en vergelijkingsvorm bij ontbrekende koppeling behouden. Runtimebewijs volgt.

- #116.1: afzonderlijke persoonlijke statusinzage (0155), scope, historie, per-middel mutatieprojectie, intrekking en negatieve SQL/API/browserregressies. Baseline [895](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46121447232) op `9cb34a3`: 1774/1774 SQL, 133/133 API, security 16/16, autorisatie 11/11, beheertools en Linux-upgrade groen; compatibiliteit [893](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46118038745) op `b6e8aa3` groen. Alleen migratiepad gewijzigd tussen beide heads, zonder inhoudswijziging. Integrale faseacceptatie en Windows-praktijk blijven open.

- #115.2–115.7: expliciete capaciteit en technische geschiktheid, persoonlijke statushistorie, werkstationkoppelingen, afzonderlijke online middelstilstand, beperkte leesprojecties en Maintenance-schermen (0141–0154). Gerichte verificatie #115: baseline [878](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46075597785) op `9f5604f` (1740/1740 SQL, 133/133 API, 1012 beheertoolwaarden, upgrade 0129→0154, beide legacy-racevolgordes en offlineheaders/minutenoverlap); compatibiliteit [874](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46074532971) op `68749ea` (37 D101-controles, Chrome-portalen); volledige operatorflow [883](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46077666629) op `ae1be4c`. Vergelijking bevestigt uitsluitend testbestanden gewijzigd tussen deze heads; geen nieuw runtimebewijs op één gezamenlijke head. Windows-praktijk, integrale faseacceptatie en afzonderlijke merge/release blijven open. Specifieke intrekking tijdens wachten op replay-lock niet afzonderlijk aangetoond; meenemen in integrale beveiligingsverificatie.

- #115.1: getypeerde numerieke middelenkenmerken (0139), persoonlijke scoped creatie en revisies (0140), onveranderlijke historie en regressies. Baseline 823 op b259a7d groen: 1442/1442 SQL, 131/131 API, 966 beheertoolwaarden; concurrentie commit/rollback en upgrade 0129→0140 geslaagd. Leesprojectie/UI en faseacceptatie open.

- #114.7: alle elf technische acceptatiecriteria afgedekt; baseline 816 op a121290 groen (1396/1396 SQL, 131/131 API, expliciete upgrade 0129 naar 0138), browserbewijs 813 op ongewijzigde applicatiebron. #114 technisch afgerond, Windows-praktijk en integrale faseacceptatie open.

- #114.6c-e: Maintenance-middelenbeheer, afzonderlijk security-scopemapping scherm in Beheer, begrensd menusignaal en SQL/API/browserregressies. Technisch geverifieerd op 7cf15a1 via baseline 812 (1396/1396 SQL, 131/131 API) en compatibiliteit 813 (Chrome F4-114 groen); Windows-praktijk en faseacceptatie open.

- #114.6b: persoonlijke middelen- en scope-API via /resources, strikte invoerschema's, bestaande persoonlijke transacties en databasefuncties; typecheck en runtimebewijs open.

- #114.5 technisch afgerond: baseline 803 op e818619 groen (1388/1388); run 801 had één verouderde testverwachting (14 in plaats van 15 rollen), gecorrigeerd zonder schemawijziging. #114.6a: beperkte persoonlijke leesprojecties 0138, runtimeverificatie open.

- #114.5d: persoonlijk scopemappingbeheer 0137 via aparte security-rol, geen automatische grants; aanvullende negatieve en auditregressies.

- #114.5d: expliciete gebieds- en middelscopemapping 0136, afleiding uit databasecontext; run 797 op 5b078c8 groen (1364/1364) voor 0134/0135. Runtimeverificatie 0136 en rolregisterintegratie open.

- #114.5c: persoonlijke klassekoppelingen en assettoewijzingen (0135), permanente audit-UUID naast samengestelde sleutel, uitsluitend eenmalige afsluiting, bestaande overlap- en historiebeveiliging behouden. Runtimeverificatie open.

- #114.5b: persoonlijke creatie en naamcorrectie van hiërarchie, functionele middelen en fysieke assets (0134), wijzigingsteller, rijlock, audit en beperkte functie-ACLs. Run 795 groen op ee7cc9a (1308/1308), inclusief 114.4 race en 114.5a; herstel van SQL-dollartekenfout uit run 793. 0134 runtimeverificatie open.

- #114.5a: afzonderlijke middelenbeheerrol, globale persoonlijke klassemutaties, wijzigingsteller en bestaand persoonlijk auditlog; geen automatische grants. 0132 baseline run 791 groen; concurrentieregressie en 0133 runtimeverificatie volgen gebundeld.

- #114.4: fysieke assets en historische toewijzingen 0132; halfopen tijdsintervallen, GiST-exclusie per asset, eenmalige afsluiting en afgeschermde toegang. 114.3 baseline run 789 groen op aac6447. 0132 runtime, gelijktijdige transacties en ingebouwde PostgreSQL met btree_gist nog te verifiëren; geen automatische mapping.

- #114.3: intern equipmentcatalogusfundament 0131 met functionele middelen, klassen en N:M-koppelingen; permanente identiteiten, beschermde locatie en koppelingen, geen directe apprechten of receptmapping. 114.2 PostgreSQL-baseline run 787 groen op 147b9db. 0131 runtimeverificatie open; DATABASE.md blijft momentopname 0129.

- #114.2: migratie 0130 intern equipment_hierarchy, stabiele identiteit, strikt opeenvolgende niveaus via samengestelde FK, geen directe apprechten of automatische mapping. Schema-equivalentie, PostgreSQL-regressies en upgradebewijs volgen. Afgeleide databasedocumentatie blijft momentopname 0129.

- D115-aanvulling: stel PostgreSQL-documentatievergelijking uit in concept-PRs, behoud snelle broncontroles en alle SQL-/securityregressies; gegenereerde DATABASE.md vermeldt bron-schemaversie. Integrale acceptatie en release behouden werkelijke schema- en diagramverificatie op identieke tree. Gerichte database-baseline behoudt OpenAPI maar genereert geen databaseplaatje; afzonderlijk label schema-generatie levert de versiegebonden momentopname als artifact (geen acceptatiebewijs). Beleidstests en gerichte verificatie volgen; geen functionele wijziging.

- #146 (D115): technisch geaccepteerd op c43c34e, PR #11 gemerged naar a03d72d. Chronologische bewijscontrole op jobtijdstempels, conservatieve weigering bij herstarts/onvolledige API-resultaten, geforceerde schemacontrole en hergebruik volledige schermbundel; mergebewijs vereist beide suites en expliciet checkoutbewijs. 14/14 beleidstests (run 779), integrale Node22/26 (run 780) en diagramrun 29 groen; ready_for_review run 781 en main run 782 hergebruiken bewijs, documentatie run 452 groen. Geen functionele wijziging, geen nieuwe release. Zie ROADMAP en D115 voor meetresultaten en beperkingen.

- #146 (CI-F): nieuwste werkelijk uitgevoerde schemacontrole over de drie workflows bepaalt hergebruik; latere fouten blokkeren ouder groen. Irrelevante labelruns blijven zonder runner; snelle broncontroles blijven behouden. Gezamenlijke verificatie afgerond binnen scope; zie #146-afsluiting.

- #146 (CI-E): handmatige Windows-backfill selecteert uitsluitend ontbrekende ondersteunde officiële pakketten; hercontrole vóór build, geen overschrijven, gedeelde releaseconcurrency. Geen nieuwe publicatie. Verificatie afgerond binnen scope; zie #146-afsluiting.

- #146 (CI-D): optionele gerichte schermbundel formaten/productie/meldingen op één Node26-runner, één installatie/build, per selectie eigen verse fictieve fixture via bestaande testscript; stop bij fout. Integrale suite ongewijzigd. Meting en verificatie afgerond; zie #146-afsluiting.

- #146 (CI-C): documentatiebewijs bij identieke merge-tree; schemabewijs alleen op exacte head/base en werkelijk uitgevoerde geslaagde stap. Integrale schemaacceptatie blijft verplicht; wijziging DATABASE.md activeert ook de schemacontrole. Verificatie afgerond binnen scope; zie #146-afsluiting.

- #146 (CI-A/B/F): PR-status en gerichte testherhaling krijgen conservatieve head/base/modus-bewijscontrole; bewuste herhaling blijft mogelijk, integrale acceptatie en reviewshots altijd uitvoeren; labelconcurrency geïsoleerd. Verificatie afgerond binnen scope; zie #146-afsluiting.

## 0.64.0 (27 nov 2026)

- Gecombineerde releasekandidaat fase 2/3 (deelrealisatie #103, #104, #105, #109–113, #138–141; open roadmapwerk blijft open): Master Data & Recipe Management, versiegebonden eenheden/schaalregels, MOC en vrijgave, uniforme portalstructuur en huisstijl. Functioneel geaccepteerd binnen fictieve PoC-scope op bron 33b7a91; 14 verbeterpunten en beperkingen aanvaard. D116 legt toekomstige gebruikershandleidingen vast. Geen productie- of pilotvrijgave. Publicatie uitsluitend na afzonderlijke toestemming.

- #140.2–3: fase 3 technisch geaccepteerd en gemerged; Windows-acceptatiekandidaat voor fase 2 en 3 gebouwd zonder release. Windows W01–W12 uitgevoerd op dezelfde kandidaat; W10 met fysieke 4K-beperking, overige bewijsnuances en 14 verbeterpunten vastgelegd. Functionele acceptatie op 27 november 2026 vastgelegd in PR #9; publicatie afzonderlijk. Geen runtimewijziging.

- #140.2: gedeelde test-API-afsluiting en databasequiescentie tussen schermscripts; gerichte Sjabloon/Engineering-overgangstest toegevoegd.

- #140.2: expliciete wachting op offline-wachtrijstatus en actuele logboekweergave, extra diagnose en individuele Beheer-regressieselectie; verificatie volgt.

- #140.2: corrigeer verwachte beperkte Kwaliteit-toegang van Manufacturing Manager; formaatregressie wacht op de daadwerkelijke nieuwe scherminhoud met foutdiagnose. Individuele hercontrole volgt.

- D115: risicogestuurde CI/Windows-verdeling, standaard drie versus uitgebreide acht CSS-viewports, optionele reviewshots (functionele barcodeafbeelding en foutdiagnose behouden), versnelde browserklok voor meldingen en Windows-basisprotocol. Integrale acceptatie voorlopig acht viewports; nieuwe testmodi nog te verifiëren.

- D115: individuele Chrome-regressies via expliciete labels met scriptgebonden fictieve fixtures; integrale schermsuite ongewijzigd. Verplichte groene ontwikkelregressies vóór acceptatie; actuele integrale fout blijft open.

- #140.2: aanvullende echte backendregressies voor de 14 fictieve MES-identiteiten, portalsets, werkstationbinding van mes.quality, centrale afmelding vanuit invoer en onafhankelijke route-/API-weigering. Auditbewijs en CI-nulmeting vastgelegd; uitvoering volgt.

- #140.1: Beheer-regressie gebruikt actuele fictieve MES-identiteiten voor systeembeheer en personeelsbeheer, expliciete centrale afmelding en controle op succesvolle HTTP-aanmelding en verwachte persoonlijke startpagina. Historische fixturecontroles en autorisatieverwachtingen behouden. Gerichte Chrome-verificatie volgt; oorzaak eerdere timeout nog niet definitief bewezen.

- D115: CI-optimalisatie met npm-lockbestandcache, annuleren van verouderde documentatieruns en afzonderlijk label `scherm-test` voor bestaande Chrome-regressies met echte fictieve PostgreSQL-backend. Volledige acceptatiesuite en acceptatiebewijs blijven ongewijzigd. Verificatie volgt.

- #140 (140.1): de groepering, het accent en het label van offline-acties gebruiken dezelfde beoordelingsvoorwaarde. Browserregressie dekt de oudere herkomstfout, gewone serverweigering en afgeschermde herkomst. Process Engineering test een compleet fictief recept via persoonlijke API’s, drie onafhankelijke beoordelingen, formele vrijgave en intrekking via de interface, exacte revisie- en rondegegevens, historisch bewijs en alleen-lezen gedrag. Gericht lokaal geslaagd.

- Documentatie-CI voert gewone bron-, link- en versiecontroles zonder browser uit. Volledige diagramgeneratie en Chrome draaien bij het label `acceptatie-test` of bij een gerichte diagramcontrole. De PostgreSQL-controle blijft actief bij wijzigingen aan het schema, de SQL-diagramgenerator of de schemaregressie.

- #139 (139.4c): twaalf geverifieerde SVG’s uit documentatiecontrole 422 opgenomen in de technische Markdown. Mermaid-bronnen blijven uitklapbaar. CI vergelijkt de gepubliceerde bestanden met de hergeneratie.

- #139 (139.4c): de vier procesdiagrammen uit documentatiecontrole 421 visueel beoordeeld op pijlen, teruglussen, labels en uitlijning. Het conceptuele datamodel groepeert de 20 entiteiten met 17 bestaande relaties in gelijkvormige blokken. Zes fysieke domeinweergaven tonen samen alle 203 foreign keys, met gestippelde verwijzingen naar tabellen in andere domeinen. De bestaande fysieke overzichtsweergave blijft beschikbaar. Publicatie in de technische documentatie volgt na beoordeling van de nieuwe uitvoer.

- #139 (139.4c): gedeelde documentatierenderer voor fysieke/conceptuele ERD en vier procesdiagrammen; strikte bronverwerking, vaste witte achtergrond en Graphviz-herhaalbaarheidscontrole.

- #139 (139.4c): roadmapdiagram als reproduceerbare SVG met vaste lichte achtergrond en aparte labels; Gantt-bron behouden voor onderhoud.

- #139 (139.4b): Gantt met alle fasen en expliciete acceptatiepoort, B+-architectuur-, recept- en migratiediagrammen, broncontractcontrole; geen domeinwijziging.

- #139 (139.4a): B+-semantiek in fysieke ERD-generator, conceptueel datamodel en procesketen; neutrale FK-relaties en oranje procespijlen; expliciete tabelclassificatie, geen schemawijziging.

- #139 (139.3i-c): regressies voor werkelijk gerenderde historische trendzones, statistische regelkaartzones en certificaat-PDF; geen achtergrondzones bij ontbrekende historische grensgegevens. Integrale verificatie volgt.

- #139 (139.3i-b): herstel beheerbovenaccent na CI 710; gedeelde schermmatrix uitgebreid naar acht formaten inclusief Full HD en 4K, beperkte displaytest en Windows-praktijkacceptatie aangevuld. Bestaande regressies behouden.

- #139 (139.3i-a): zes D64-formaten in componentregressie, Engineering-routes in bestaande echte formaatregressie; tijdelijke wachtwoordkeuze, mobiele versie en grafieklegenda gecorrigeerd. Integrale verificatie volgt.

- #139 (139.3h): Beheer B+ met definitie- en gebeurteniskaarten, uniforme serverstatus, stapnavigatie en rode omlijnde deactivatieknoppen; bestaande bevestigingen en autorisaties ongewijzigd. Componentregressies toegevoegd.

- #139 (139.3g): Planning B+ en centraal grafiekpalet C; zachte sigma-/trendzones, krachtige contouren, bestaande arcering en statuslogica behouden. Gerichte contrast- en componentregressies uitgebreid.

- #139 (139.3f): kwaliteitskaarten en KPI's B+, open meetacties via centraal linkeraccent, specificatiedefinities blauw, intrekking als gevaaractie; regelkaartberekeningen en certificaatafdruk ongewijzigd. Gerichte regressies toegevoegd.

- #139: herziene D114, alle verticale linkeraccenten 6 px via centrale CSS-token; bestaande kaart-, navigatie-, waarschuwing-, alarm- en wachtrijaccenten gemigreerd. Horizontale accenten blijven 3 px. Broncontrole en browserregressies toegevoegd.

- #139 (139.3e): Manufacturing Operations B+ voor operationele kaarten, KPI-tegels, open werk en knelpunten; bestaande cijfers, grafieklegenda en statuslogica behouden. Tabelhover hersteld. Gerichte regressies toegevoegd.

- #139 (139.3d): goedgekeurde variant B voor openstaande acties: blauwe linkerrand van 3 px via gedeelde token, bovenaccent en alarmmarkeringen behouden; regressie op breedte en radius toegevoegd.

- #139 (139.3d): Production Execution B+ met uitvoeringstegels, meetveldvormgeving, afzonderlijke tolerantie-/grensmarkering en wachtrijstatus. Actieve selectie weer blauw; bestaande bediening en offline logica ongewijzigd. Gerichte Chrome-componentregressie uitgebreid.

- #139 (139.3c): Process Engineering visueel geharmoniseerd: structuurkaarten, revisies, formulieren, procedurehiërarchie, MOC en formele besluiten. Bestaande receptlogica en rechten ongewijzigd; gerichte CI volgt.

- #139 (139.3b): gedeelde MES-identiteit, gebruikerscontext en versie in navigatie; aanraakdoelen van menuvoet en bestaande mobiele bediening behouden. CI volgt.

- #139 (139.3a): gedeelde persoonlijke MES-aanmeldkaart, werkstationcontext en uniforme portaltegels B+; gerichte Chrome-regressie toegevoegd. Authenticatielogica ongewijzigd.

- #138 (138.1e): geïsoleerde Chrome-regressie voor portalsets, oude sessie, geweigerde/verlopen binding, vertraagd antwoord en intrekking; bestaande backend-schermtest uitgebreid. Onleesbare/niet-verwijderbare overdrachtskeuze geweigerd. CI nog open.

- #138 (138.1d): expliciete portalovergang wist oude invoersessie vóór wachtrijstart, eenmalige tabgebonden keuze en controle op verouderde /auth/pc-antwoorden; geen verwijdering van registraties. CI nog open.

- #138 (138.1b/c): één bestemmingsregister voor startpagina en linkernavigatie, inclusief Production Execution en Nainvoeren; bestaande toegangsvoorwaarden en interne router behouden. Gerichte verificatie volgt.

- #139 (139.2b): gedeelde componentbasis en gerichte Chrome-regressie op gebouwde CSS; bestaande meetstatus en kritieke kleurvlakken behouden. CI nog open.

- #139 (139.2a): gedeelde B+ tokens en omlijnde knoppen, basisnavigatie, titels en tabelkoppen; behoud bestaande statuskleuren en operatorafmetingen. Contrastregressie toegevoegd; CI nog open.

- #139 (139.1): goedgekeurde zakelijke variant B+ (D114) vastgelegd in VISUAL-STYLE.md v2; aanvullende contrastwaarden. Implementatie volgt in 139.2; CI nog te verifiëren.

- #139 (139.1): ontwerpbaseline v1 met berekende contrastmatrix, componentcontract en één MES-gebruikersomgeving (D113); geen UI-implementatie, CI nog te verifiëren.

- #145: technische bestands-/architectuurinventarisatie afgerond; roadmapcontrole ook bij gemengde PR's, uitvoering nog te verifiëren.

- #145 (voorbereiding): fase-2-acceptatiebewijs en fase-3-planning vastgelegd, ontwerpstandaard v0 en CI-inrichting voor concept-PR; tijdelijke gestapelde triggers na merge fase 2 teruggedraaid conform D112. Geen functionele UI-wijzigingen of release.

- #112/#113 (113.5d): formele vrijgave en intrekking via bestaande persoonlijke API; 0128 ontsluit historische beoordelingsrondes zonder nieuwe bevoegdheden. API-regressie toegevoegd; nog niet uitgevoerd.

- #111 (deel): 0109 persoonlijke productgebonden lees-/schrijf-/verwijderfuncties voor middelen, personeelskwalificaties, instructies, specificaties, lotnorm en incompatibiliteit. Kwalificatieomschrijving uit vertrouwde catalogus, redenplicht niet instelbaar, gezamenlijke change_no, audit en beperkte ACL. Regressies toegevoegd, nog niet uitgevoerd.

- #111/#141 (deel): 0108 persoonlijke productgebonden lees-/schrijf-/verwijderfuncties voor parameters, grenzen, formule en materiaalvereisten met gezamenlijke change_no; fail-closed receptautorisatie en fase-2-ACL-grants vóór geïnstalleerde interfacecontrole. Regressies toegevoegd, nog niet uitgevoerd; API en overige beheerfuncties volgen.

- #111 (deel): 0107 versiegebonden lotnorm (1–50), verplichte afwijkingsreden, receptafhankelijk goedkeuringsvereiste en expliciete incompatibiliteit tussen MBR-revisies van hetzelfde product. Audit, beperkte ACL en regressies toegevoegd. Geen lotvorming of uitvoering; nog niet getest.

- #111 (deel): 0106 versiegebonden equipment- en kwalificatievereisten, instructies met bevestigingsplicht en links naar exacte specificatiegrenzen; audit, beperkte ACL en regressies toegevoegd. Geen fysieke toewijzing, kwalificatietoekenning of uitvoering; nog niet getest.

- #141 (deel): 0105 relationele schaalregelgrafiek binnen MBR-versie, getypeerde batch-/parameter-/equipment-/constante invoer, expliciete conversieversie, uitvoerkoppeling, cycluspreventie en audit. Geen uitvoerbare formules of runtimewrites; regressies nog niet uitgevoerd.

- #141 (deel): 0104 relationeel eenhedenfundament met SI-dimensies, fysische grootheden, onveranderlijke catalogus en conversieversies (rationale factor en offset), absolute versus verschilwaarde en expliciete materiaal-/parameter-/formulekoppelingen. Geen automatische mapping, runtimewrites of conversie-uitvoering; regressies nog niet uitgevoerd.

- D106: roadmap en ontwerp uitgebreid met #141 eenheden-/schaalregelmodel (fase 2), #142 gecontroleerde CR-berekeningen (fase 6), #143 operationele massabalans (fase 9) en #144 historische analyse (fase 11); acceptatiecriteria en normmapping toegevoegd. Alleen documentatie, geen implementatie.

- #111 (deel): 0103 versiegebonden referentieformule, materiaalvereisten met exacte materiaalversie, input/output, vaste/lineaire hoeveelheden en expliciete parameterschaling (standaard vast). Geen impliciete eenheidsconversie of uitvoering; regressies nog niet uitgevoerd.

- #103/110: hertest 45687274731 op 593d495 volledig geslaagd (782 DB, 121 API); gegenereerd databaseplaatje 0101 en OpenAPI opgenomen. Geen integrale acceptatie.
- #111 (deel): 0102 versiegebonden parameterdefinities en vijf afzonderlijke numerieke voorwaardencategorieën, type-/eenheids-/versiegrenzen en ACL-regressies. Nog niet getest; geen runtimewrites.

- #103/110: gerichte baseline 45686412128 faalde uitsluitend op parenttype-testfixture (edgeguard eerder dan CHECK). Onafhankelijk element zonder edges en behoudsassertie toegevoegd; productiecode en oorspronkelijke CHECK-verwachting ongewijzigd. Hertest open.

- #103/110 (deel): procedure-API voor lezen, aanmaken, wijzigen en verwijderen van elementen/afhankelijkheden met gezamenlijke change_no; API-regressies toegevoegd. Nog niet getest.

- #103/110 (deel): 0101 persoonlijke procedurebewerkingen en afhankelijkheden, gezamenlijke MBR-wijzigingsteller, atomaire wijzigingen en config_log-audit inclusief conceptverwijderingen. Regressies toegevoegd, nog niet uitgevoerd.

- #103/110 (deel): 0100 relationeel procedurefundament met vier niveaus, verplichte/optionele elementen, versiegebonden parent-FK en voorwaartse afhankelijkheden binnen dezelfde groep; regressies toegevoegd, nog niet uitgevoerd. Geen runtimewrites of uitvoering.

- D105: nieuwe fase 3 Portalstructuur, navigatie en UI-harmonisatie ingepland; bestaande fasen 3–11 hernummerd naar 4–12, geen functionele wijziging. Fase 2 ongewijzigd.
- #109–110 (deel): gerichte PostgreSQL-baseline 0099 geslaagd (run 45684478100, d1815d3): 744 DB-controles en 120 API-tests; databaseplaatje en OpenAPI uit dezelfde run opgenomen. Geen integrale acceptatie.

- #110 (deel): 0099 gecontroleerde MBR-conceptheaderwijzigingen met wijzigingsteller en persoonlijke config_log-audit; productgebonden MBR-API en regressies toegevoegd. Nog niet getest.

- #109–110 (deel): 0098 stabiele MBR-identiteiten per product, afzonderlijke conceptversies, persoonlijke productgebonden receptbevoegdheid en regressies. Geen beoordeling/vrijgave of uitvoering; nog niet getest.

- #109 (deel): gerichte PostgreSQL/Node 22-baseline geslaagd op a28cd0e (run 45682177664): 714 DB-controles, 119 API-tests, historische upgrade en laptoppakket; databaseplaatje en OpenAPI uit dezelfde run opgenomen. Geen integrale acceptatie.

- #109 (deel): materiaal-API met persoonlijk gebonden transacties, invoervalidatie, revisieconflict (409) en positieve/negatieve API-regressies; nog niet uitgevoerd.

- #109 (deel): 0097 persoonlijk materiaalbeheer met afgeschermde lees-/creatiefuncties, revisiecontrole en onveranderlijke identiteit/classificatie. Negatieve autorisatieregressies toegevoegd; nog niet uitgevoerd.

- #109 (deel): migratie 0096 introduceert materiaalclassificatie, stabiele identiteit, expliciete bronkoppelingen en onveranderlijke materiaalversies. Geen automatische bronmigratie of runtime-toegang; regressies toegevoegd, nog niet uitgevoerd.

- Start fase 2: releasebaseline geverifieerd en implementatievolgorde, scopegrenzen en testplan vastgelegd. Geen functionele of schemawijziging.

## 0.63.0 (25 nov 2026) · #106 #107 #108 #136
- Fase 1: MES-fundament, persoonlijke autorisatie, functiescheiding, audit en begrensde PoC. Op 25 november 2026 is fase 1 functioneel geaccepteerd binnen de fictieve PoC-scope ([goedkeuring opdrachtgever](https://github.com/Gertjun/Manufacturing-Execution-System/pull/6#issuecomment-7171313853)). Geteste broncommit `582cf3c11308db77684d3062fed2fc1c2743bf80`, base `31c86973bf13848cba44fc38785084953fe65e39`, versie 0.62.1, schema 0095. [integrale CI 45645684067](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45645684067): Node 26 en Node 22 geslaagd; documentatiecontrole 45645661536 geslaagd. [Windows-build 45665375598](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45665375598): artifact MES-fase1-Windows-582cf3c, herkomst en SHA256 bevestigd. W1–W8: 107 controles, 106 rechtstreeks geslaagd en één als verwacht gedrag beoordeeld (werkplek blijft behouden). Zie [acceptatiebewijs PR #6](https://github.com/Gertjun/Manufacturing-Execution-System/pull/6#issuecomment-7171286531). Releasevoorbereiding 0.63.0 verandert de tree; nieuwe volledige CI vereist. Geen productieacceptatie of formele ISA-conformiteitsclaim.
- D103/schema 0095: veertien actuele MES-demoaccounts bij schone fictieve Windows-initialisatie; historische gegevens blijven intact; gewone upgrades voegen geen accounts of grants toe. Mobiel menu en focus blijven behouden bij statusupdates; directe navigatie sluit menu. 
- Releasevoorbereiding: versieconsistentie, actuele documentatie, correcte aankondigingen lege fabriek en hersteldiagnose; hervatten bootstrap via START.bat. Geen nieuwe bedrijfslogica of migratie.

### Historisch ontwikkelbewijs (eerdere tussenstanden, vervangen door eindacceptatie hierboven)
- Integrale testreview afgesloten voor verplichte geautomatiseerde fase-1-scope; volledige acceptatie via acceptatie-test nog vereist, evenals Windows-praktijkbewijs en operationele securitybeoordeling.
- Run [45616999067](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45616999067), job 139214856901, head 2e25ac588a081335ee16e75979e1212bb06a23df, base 31c86973bf13848cba44fc38785084953fe65e39: alle 16 verplichte Chrome/PostgreSQL-schermtestsuites geslaagd (768 getelde OK-controles, nul fouten), Node 26 API-typecheck, beide builds en offline-rechtenregressie geslaagd; documentatiecontrole 45616998994 groen. Uitsluitend fictieve gegevens; applicatie gebruikt beperkte mes_app-verbinding, eigenaar uitsluitend voor testvoorbereiding en DB-asserties. Geen volledige acceptatie of Windows-praktijkbewijs.
- Fase 1 testreview: persoonlijke fictieve fixtures met expliciete grants, gescheiden owner/app-verbinding, actuele scherm-/routeverwachtingen en negatieve autorisatiecontroles; verplichte conflictmotivatie, serverbevestigde kwaliteitsregistratie na synchronisatie en raceconditie ploegoverdracht gecorrigeerd. Volledige testworkflow gebruikt PostgreSQL 18 dump/restore en security-tools-regressie. Tijdelijke schermvalidatieworkflow verwijderd na groen bewijs.
- D84/schema 0094: [run 45577237440](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45577237440), job 139078079937, head 36ecbb9a04f1ae6d5f70dca5d7e04db6a7490455, base 31c86973bf13848cba44fc38785084953fe65e39: databaseplaatje gegenereerd in geïsoleerde PostgreSQL 18 en tests/test_schema_plaatje.sh geslaagd (62 tabellen, 132 verbanden). SHA-256 6f9e535cdf4e7cc82113181b0316d550b41c8c60ca663265bda3a512d7ea518c gecontroleerd bij opname in commit 65c73e04d072944178868c34d4e18ca91082f0f1; tijdelijke workflow verwijderd. Geen schemawijziging of integrale acceptatie.
- D99–D102: begrensde inhoudelijke tussentijdse audit afgesloten op basis van eerdere inventarisaties en gerichte baseline run 499. Integrale testreview, databaseplaatje, volledige acceptatie en praktische validatie blijven open; geen nieuwe softwarewijziging.
- Run [45575488676 (run 499)](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45575488676), job 139072267943, head de213112f706f7bbcbd07b4928c93e36e6d7ba02, base 31c86973bf13848cba44fc38785084953fe65e39: gerichte PostgreSQL-baseline geslaagd; schone installatie, schema-equivalentie 0001–0094, beperkte rechten, historische upgrade 0035–0094 met behoud van tien historische tabellen en zonder automatische legacy-grants, D102 eenmalige initialisatie, 14/14 security, 10/10 autorisatie, 117/117 API, back-up/herstel/rollback en Linux-laptoppakket. Documentatiecontrole 45575458558 geslaagd. Geen volledige Node 26-acceptatie of Windows-praktijkbewijs.
- D102/0094: goedgekeurde eenmalige initialisatie van bestaande persoonlijke identiteiten zonder MES-rechtenhistorie, via eigenaar en drie persoonlijke bevestigingen. Geen automatische legacy-grants; drie exact afgebakende grants, sessiegeneratie verhoogd, onveranderlijk bootstraprecord. Schone bootstrap blijft voorkeur voor fictieve pre-pilot. Gerichte DB- en toolregressies toegevoegd; uitvoeringsbewijs open.
- Operationele securityreview: serverdraaiboek en praktijktests aangepast aan D100/D101, oude noodsleutelverwachtingen gecorrigeerd. D100/D101: upgrade van bestaande identiteitsadministratie zonder MES-grants behoudt historie maar heeft geen geautoriseerd eerste beheerpad: bootstrap vereist lege administratie, securitykanaal vereist bestaande grant. Geen automatische legacy-grants, geen herbootstrap of ad-hoc SQL-toekenning. Expliciet besluit vereist over gecontroleerde initiële toekenning voor bestaande database; fictieve lege PoC kan normale bootstrap gebruiken.
- Run [45572488766](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45572488766), job 139062300483, head 6e332599aafc949b8cca94c401c4d0c21579d69c, base 31c86973bf13848cba44fc38785084953fe65e39: gehele gerichte PostgreSQL-baseline groen, inclusief startinventaris, mislukte herstelcontrole/cleanup, historische upgrade 0035–0093, 12/12 security, 10/10 autorisatie, 117/117 API en Linux-pakket; documentatie 45572480062 groen. Geen volledige acceptatie of Windows-bewijs.
- D100: serverstart toetst volledige migratie-inventaris; herstelcontrole sluit verbindingen en ruimt uitsluitend eigen uniek benoemde tijdelijke database op vóór exit, met foutmelding bij mislukte cleanup. Gerichte regressies voor onbekend schema, ontbrekende tussenmigratie, beschadigde dump, behoud historie en onderhoudslog toegevoegd. Uitvoeringsbewijs open; geen schemawijziging.
- D99/#136: resterende documentatieverwijzingen naar historische browserdemo gecorrigeerd; geen directe demo-afhankelijkheid aangetroffen in package.json van api/invoer/portaal, pakketbouw, acceptatieverificatie of actuele test-/releaseworkflow. Integrale validatie open.
- Run [45567796663](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45567796663), job 139046752938, head 8fd03f7c8c3ff3831b1e2d0a106189d05335d564, base 31c86973bf13848cba44fc38785084953fe65e39: gehele gerichte PostgreSQL-baseline groen, historische upgrade 0035–0093 inclusief tien tabellen, legacy-snapshot, nul automatische grants, ACL en pre-upgradeback-up bevestigd in log; 117/117 API, 12/12 security, 10/10 autorisatie, beheertools en Linux-pakket geslaagd. Geen Windows- of integrale acceptatie.
- D99/#136: demo-specifieke datum- en browsertests uit verplichte CI verwijderd; reguliere PostgreSQL-schermtests, offline en pakket blijven verplicht. Historische demo blijft in repository, los van versiecontrole en releaseversies. Release bouwt al uitsluitend api/invoer/portaal. Resterende afhankelijkhedenreview en integrale validatie open.
- D100/D101: historische upgradeproef vanaf echte main-basis 0035 met historische fictieve generator en vergelijking van alle toenmalige kolommen in tien tabellen, legacy-snapshot, nul automatische grants, ACL en pre-upgradeback-up; opgenomen in gerichte en volledige suite. Uitvoeringsbewijs nog open.
- D100: [PostgreSQL-baseline 45566354900](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45566354900), job 139041993323, head e7813d396e03f3bc64fcd691ad159b416316f7d3, base 31c86973bf13848cba44fc38785084953fe65e39: alle stappen geslaagd, inclusief 117/117 API, schema-equivalentie 0001–0093, beheertools (onbekende schema’s, back-up/herstel, opzettelijke rollback) en Linux-pakket. Documentatiecontrole 45566342443 groen. Geen integrale acceptatie; historische schema-upgrade en Windows blijven open.
- D100/D101: beheertooltest gebruikt een geïsoleerde kopie van de migratietool met opzettelijk falende testmigratie; controle op back-up, foutoorzaak, rollback van DDL, migratiemarkering, historie en onderhoudslog. Vervangt de onjuiste aanname dat herhaling van 0093 faalt. Fictieve herbewerkingsstart gebruikt een expliciet bevoegde uitvoerder. Nieuwe migratie- en herstelgrensregressies bereikt en geslaagd in run 45564465468; volledige beheertooltest nog open.
- D100: herstel van een dump met onbekende schemaversie geweigerd vóór rechtenherinstallatie; verbinding wordt gesloten vóór terugval naar de oorspronkelijke database. Regressie voor terugval en behoud van ACL, schemaversie en waardeaantal toegevoegd; nog niet uitgevoerd.
- D100: migratieprogramma weigert onbekende schemaversies vóór migraties of rechtenherinstallatie; regressie controleert behoud van fictieve historische gegevens, schemaversie en ACL. Uitvoering nog open.
- D101: [Node 22-compatibiliteitsrun 45558147763](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45558147763), job 139015099770, head 6aaa391c1afa9e516d8d512573249feedb1a6d60, base 31c86973bf13848cba44fc38785084953fe65e39: 22/22 gerichte Chrome/IndexedDB-controles geslaagd, API-typecheck en beide applicatiebuilds groen; documentatiecontrole eveneens groen. Fictieve sessies en gesimuleerde serverweigering; geen integrale scherm-/netwerkacceptatie. Volledige Node 26-suite overgeslagen.
- D101: zelfstandige Chrome-regressie offline-rechten.mjs gebruikt echte IndexedDB en productiemodules via Vite, fictieve sessies en gemodelleerde serverweigering; controleert ontbrekende projectie, productscope, veldrechten, geheimen, sessiewisseling, gezamenlijke opslag, rollback en behoud bij weigering. Opgenomen in Node 22 en volledige acceptatie. Nog niet uitgevoerd.
- D101: nieuwe offline acties vereisen de persoonlijke permissionprojectie van hetzelfde token, per handeling en waar nodig product en meetveld. Lokale registratie en wachtrij worden atomair in IndexedDB opgeslagen, inclusief batch aanmaken plus starten; bij weigering geen lokale wijziging. Oude wachtrijacties blijven behouden; servercontrole bij synchronisatie blijft leidend. UI-context is geen serverbewijs. Gerichte regressies en schermvalidatie nog open.
- D100: gerichte PostgreSQL-baseline [45556530186](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45556530186), job 139009809147, head 82598c571650a30d4989bdccd4d82d1bb95b76fa, base 31c86973bf13848cba44fc38785084953fe65e39: 666/666 databaseregels, 12/12 security, 10/10 autorisatie, 117/117 API (805 getelde controles), schone installatie, schema-equivalentie 0001–0093 en Linux-laptoppakket geslaagd. Technische/persoonlijke rechten en public-regressies aantoonbaar geslaagd. Geen integrale faseacceptatie; D101 UI/offline, overige installatiegrenzen, Windows, representatieve upgrade en Node 26 blijven open.
- D100: run 45556043173 op 5c2f957: schema-equivalentie, security, autorisatie, API en Linux-pakket geslaagd; databaseregels stoppen bij intrekking doordat de nieuwe ACL-testlus de bestaande variabelen grant (UUID) en revoke (query) overschrijft. Lusvariabelen hernoemd naar acl_grant_sql en acl_revoke_sql, zonder wijziging van scenario's, verwachtingen of productiecode. Hertest open.
- D100: run 45555577075 op dd9ede8: schoon schema en migratie-equivalentie 0001–0093, security en autorisatiemodule geslaagd; databaseregels, API en Linux-pakket geblokkeerd door enkelvoudige SQL-dollardelimiters in technische rolcontrole in rechten.sql. Delimiters hersteld; schema, migratie 0093 en rechtenbestand statisch gecontroleerd op dit patroon. Geen wijziging van beveiligingslogica of testverwachtingen. Hertest open.
- D100: SQL-delimiters 0093 vóór CI hersteld; persoonlijke leden via expliciete recursieve rolrelaties bepaald (geen impliciete superuserlidmaatschappen). Rechteninstallatie weigert onvertrouwd public-eigendom, CREATE-grants buiten installatie-eigenaren, afwijkend pgcrypto-eigendom/schema en onvertrouwde routine-eigenaren in public. Regressie voor PUBLIC CREATE toegevoegd. Geen automatische intrekking of eigendomsoverdracht. Validatie open; andere schema's/databases en reeds gecompromitteerde vertrouwde eigenaren vallen buiten deze controle.
- D100/0093: persoonlijke securityrollen worden bij binding, iedere securityhandeling en rechteninstallatie getoetst op effectieve tabel-/kolom-/sequence-rechten, extra functierechten of delegatie, eigendom in fabriek en CREATE op database/fabriek/public. Regressies simuleren directe kolom-, functie- en public-CREATE-grants na binding. Afwijkingen worden geweigerd, niet automatisch ingetrokken; directe SQL-toegang bij afwijkende grants vereist IT-herstel. Andere schema's/databases en vertrouwen in public/extension-eigenaars blijven open. Validatie open.
- D100: rechteninstallatie vanaf 0092 weigert technische rollen met beheerattributen, ongewenste transitieve lidmaatschappen of delegatie; securitykanaal moet NOLOGIN zijn. Historische batchgui_app → mes_app blijft toegestaan. Regressies simuleren extra lidmaatschap en LOGIN; geen automatische verwijdering van afwijkende rechten. Nieuwe validatie open.
- D100: gerichte PostgreSQL-baseline [45512808472](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45512808472), job 138864559805, head b06ec8b274326a40a90a54eb65b22c8e6214ca35, base 31c86973bf13848cba44fc38785084953fe65e39: alle stappen geslaagd, inclusief databaseregels, security, autorisatie, API en Linux-pakket; Node 26 overgeslagen. Geen integrale faseacceptatie.
- D100: run 45512256648 op ab91c41: schema-equivalentie, schone installatie, security 12/12, autorisatie 10/10, API 117/117 en Linux-laptoppakket geslaagd. Databasetest stopt bij sequence-catalogusquery: PostgreSQL kan WHERE-predicaten herordenen en has_sequence_privilege op niet-sequence pg_statistic evalueren. CASE begrenst de functieaanroep tot relkind S, zonder wijziging van de getoetste rechten of productiecode. Hertest open.
- D100: rechteninstallatie valideert alle geïnstalleerde SECURITY DEFINER-functies op schema-eigenaarschap, expliciet vertrouwd zoekpad met pg_temp laatst en geen PUBLIC EXECUTE. Afwijkingen worden geweigerd, niet automatisch van eigenaar veranderd. Regressies voor catalogus en opzettelijk onveilig zoekpad toegevoegd. Vertrouwen in public-schema/extension-eigenaren, directe persoonlijke grants en afwijkende installatie-ACLs buiten fabriek blijven afzonderlijke aandachtspunten. Gebundelde validatie open.
- D100: vanaf 0092 ook schema- en routine-ACL reset met CASCADE voor PUBLIC en drie betrokken rollen; bestaande applicatie-allowlist en exact vijf persoonlijk gebonden securitykanaalfuncties hersteld zonder delegatie. Regressies simuleren historische PUBLIC-uitvoering, CREATE, grant-opties en kruisrechten tussen runtime/security. Buiten fabriek, persoonlijke directe grants, rolstructuur en SECURITY DEFINER-eigenaars/paden afzonderlijk beoordelen. Validatie open.
- D100: rechteninstallatie vanaf 0092 trekt vooraf alle tabel- en afzonderlijke kolom-ACLs voor PUBLIC, mes_app, batchgui_app en mes_security_channel in (CASCADE), waarna bestaande expliciete lees-/schrijfinterface opnieuw wordt opgebouwd. Regressies simuleren oude UPDATE/REFERENCES, TRIGGER, sessiehash- en wachtwoordhashleestoegang en grant-opties; normale beperkte toegang blijft getest. Geen gegevenswijziging. Directe functie-/schema-/database-ACLs en afwijkende roltoekenningen blijven aparte auditpunten; validatie open.
- D24/D100: vanaf schema 0092 geen directe sequence-ACL voor runtime, legacy-login, securitykanaal of PUBLIC; identity-inserts en eigenaartrigger blijven leidend. Oude sequence-grants inclusief delegatie worden ingetrokken; tests simuleren historische grants, herhaalde rechteninstallatie en geweigerde nextval/setval/SELECT. Validatie open; overige ACL en definer-audit volgen.
- D24/D100/D101: run 45510881306, job 138857977598, head f8054187f592cb0eee63453e39629820e15adc60, base 31c86973bf13848cba44fc38785084953fe65e39: PostgreSQL 18 schoon, schema-equivalentie 0001–0092, databaseregels 610/610, security 12/12, autorisatie 10/10, API 116/116, Linux-laptoppakket en documentatie geslaagd. Totaal 748 getelde controles. Effectieve rechtenaudit: runtime-start weigert voortaan ook CREATE op database; regressie toegevoegd, nog niet uitgevoerd. Sequence-ACL, historische grant-opties, definer-paden, UI/offline en finale acceptatie open.
- D100/D101: run 45510366427 op 0c1a15f bevestigt schema-equivalentie 0001–0092, security 12/12, autorisatie 10/10, API 116/116 en Linux-laptoppakket. Databaseregressie stopt bij papieren nalevering: eerdere fictieve test_training is verplicht voor execution.record; supervisor heeft die niet. Negatieve kwalificatietest bij nalevering toegevoegd, daarna uitsluitend fictieve supervisor voorzien van kwalificatie en alle vereiste permissions gecontroleerd. Geen productiewijziging; hertest open.
- D100/D101 (0092): run 45509817373 op b017950: schone installatie, 12 securitytests, 10 autorisatietests, 116 API-tests en Linux-laptoppakket geslaagd; schema-equivalentie faalde door search_path maak_herbewerking, databaseregels door drie resterende positieve/procesregressies met oude kwaliteitsidentiteit. Begrensde search_path hersteld via 0092, fixtures omgezet naar expliciet bevoegde MES-identiteit. Negatieve legacy-regressies behouden; hertest open.
- D101 (0091): batchblokkade, kwaliteitsbesluiten en aanmaak/intrekking herbewerkingsopdrachten op actuele MES-permissions en productscope; fixtures en regressies aangepast. Bevestigde applicatiepaden blijven verplicht; validatie open.
- D101 (0090): papieren nalevering ook in onderliggende eigenaarfunctie op actuele MES-permissions per batchproduct; oorspronkelijke papieren operator blijft onderscheiden van de transcribent. Negatieve legacy-regressies toegevoegd; validatie open.
- D101 (0089): meetwaarde- en grondstofcorrecties en conflictbesluiten vereisen actuele MES-permissions met productscope; kwaliteitscorrecties alleen via gecontroleerd conflictpad. Fictieve correctie-identiteit en regressies aangepast; validatie open.
- D101 (0088): keuringsstart en oorspronkelijke kwaliteitsmeting vereisen actuele MES-grants en productscope; geen legacy kwaliteitsrol. Fictieve meetidentiteit omgezet; regressies voorbereid. Correctie-/besluitpaden blijven afzonderlijk open.
- D101 (0087): de laatste legacy-beheerdersrol is geen verplichte accountvoorwaarde meer; gebruikersnaam blijft onveranderlijk, kritieke MES-identiteiten en sessies blijven beschermd. Oude fictieve accounts mogen worden vervangen, historische identiteiten blijven intact. API-rolhelpers verwijderd en serverdiagnose gebruikt system.read. Regressiebewijs open.
- D24/D100: API-start vereist beperkte database-identiteit; laptop scheidt onderhoud en runtime, gebruikt SCRAM en zet oude authenticatie offline om. Regressies voor effectieve rechten, bootstrap, diagnose en back-upherstel toegevoegd; validatie open.
- D100: lot-herbewerking gebruikt vergrendeling in gecontroleerde DB-functie zonder extra app-schrijfgrant; grondstofconflict blokkeert afronding tot gemotiveerd besluit (regressie).
- D100: regressies voor onafhankelijke kwaliteitsblokkade, voorafgaande herbewerkingsopdracht, persoonlijke bevestiging en gemotiveerde conflictkeuze; SQLSTATE 42501 vertaald naar 403.
- D100: API-regressies op bevoegde engineering-/managementidentiteiten, persoonlijke accountstroom en wachtwoordwrapper; schermidentiteit expliciet uitgesloten van persoonlijke routes.
- D100: herstel eerder bedoelde begrensde kolomgrants na algemene REVOKE; expliciete MES-grants voor fictieve API-regressieaccounts.
- D100: effectieve tabeleigenaar correct onderscheiden van gewone app-rol; herstel testhelper en API-teardown.
- D100: afsluitdelimiter van auditfunctie 0080 in basisschema hersteld.
- D100: PostgreSQL 18-installatiefout in niet-uitgebrachte bootstrapmigratie 0054 gecorrigeerd (gereserveerde kolomnaam).
- CI: gerichte PostgreSQL-baseline op verzoek voor concept-PR (D100), zonder volledige acceptatiesuite.
- MES: stabiele auditactor-ID en expliciete herkomststatus (0081); SQL-delimiter van niet-uitgebrachte 0080 gecorrigeerd.
- MES: configuratieaudit gebruikt gevalideerde persoonlijke sessie; onbewezen herkomst expliciet gemarkeerd (0080).
- MES: directe configuratie-auditwrites geblokkeerd; afgeschermde trigger (0079).
- MES: expliciete tijdelijke leesinterface en intrekking oude SELECT-kolomgrants (0078).
- MES: expliciete tabelschrijfrechten voor de tijdelijke applicatie-interface (0077).
- MES: expliciete databasefunctie-interface in plaats van algemene uitvoeringsrechten (0076).
- MES: behoud beveiligde functiezoekpaden bij nieuwe installatie en migratie; oude authenticatie-ingangen beperkt (0075).
- MES: gecontroleerde processtart, afronding en herbewerkingsstart (0074).
- MES: gecontroleerde tijdelijke batchcreatie en batchplanning conform D98 (0073).
- MES: bescherm batch- en lotstatusovergangen (0072, gedeeltelijk).
- MES: gecontroleerde papieren productienalevering met gescheiden identiteiten (0071).
- MES: persoonlijke conflictinvoer en gecontroleerde conflictbesluiten (0070).
- MES: persoonlijke identiteit en bevoegdheden bij meet- en grondstofinvoer (0069).
- MES: persoonlijke identiteitsbinding in invoertransacties en eerste registratieguard (0068).
- MES: persoonlijke sessiebewijzen geïntegreerd in API-authenticatie (0067).
- MES: afgeschermd register voor persoonlijke database-sessiebewijzen (0066, fundament).
- MES: actuele uitvoeringsbevoegdheid bij koppeling van herbewerkingsopdracht (0065).
- MES: bevestigde herbewerkingsopdrachten en beschermde opdrachtgeschiedenis (0064).
- Herstel SQL-functiedelimiter in nog niet uitgegeven migratie 0063 en basisschema.
- MES: bestaande herbewerkingsopdracht verplicht; kwaliteitsblokkade blijft onafhankelijk (0063).
- MES: persoonlijke bevestiging voor tijdelijke kwaliteitsbesluiten en afscherming directe besluitwrites (0062).
- MES: gecontroleerde registratie, intrekking en vervanging van securitybindingen (0061).
- MES: persoonlijke database-identiteitsbinding en afgeschermde autorisatieleesfuncties (0060).
- MES: afzonderlijk beperkt autorisatiekanaal voor persoonlijk bevestigde aanvraag, besluit en intrekking (0059).
- MES: scheid personeelsbeheer van technisch accountbeheer en stop automatische personeelscreatie bij login (0058).
- MES: eigenaar-only diagnose van onafhankelijke herstelmogelijkheden, zonder automatische noodtoegang (0057).
- MES: accountgebonden sessiegeneratie en intrekking oude tokens bij identiteitswijziging (0056).
- MES: eigenaar-only onafhankelijk accountherstel met persoonlijke herbevestiging en auditrecord (0055); sessie-intrekking en aansluiting nog open.
- MES: gecontroleerde lege-databasebootstrap met drie beheeridentiteiten; oude noodsleutel uitgeschakeld (0054), herstel nog open.
- MES: bescherming tegen gewone wachtwoordresets voor bevoegde en legacy-identiteiten; geen roltoekenning bij tijdelijk wachtwoord (0053).
- MES: nieuwe accounts zonder oude rol en afscherming directe legacy-rolwijziging (0052); accountbeheerinterface nog om te schakelen.
- MES: technisch beheer en securitybeheer gescheiden in autorisatiebeslissing en roltoekenning (0051); regressies toegevoegd, uitvoering nog open.
- MES: SQL-functiebegrenzingen in conceptmigratie 0050 en installatieschema gecorrigeerd; databaseacceptatie nog open.
- MES: begrensde wachtwoordwijziging en blokkade gedeelde accounts op databaseniveau (0050).
- MES: eerste correcties tussentijdse D99-audit; actuele persoonlijke sessiecontrole en werkstationbinding gescheiden van wachtwoordauthenticatie.
- MES: batch-, lot- en herbewerkingsbevoegdheden met productscope (0049).
- MES: planning en productengineering gescheiden (0047); operationele rechten voor stilstand en ploegoverdracht (0048).
- MES: voorspelling toekomstige keuringen uit basisfunctionaliteit verwijderd (D96); #88 terug op roadmap fase 10.
- MES: productgebonden registratie- en keuringsleesrechten en aparte bevoegdheid voor kwaliteitsbesluit (0046).
- MES: concrete beheertoegang op basis van actuele databasegrants; technische en engineeringtaken gescheiden (0044).
- MES: rollenregister en expliciete fictieve demo-bootstrap (0043, D95); geen automatische migratie van bestaande bevoegdheden.
- MES: operatoridentiteit leest geen wachtwoordhash meer; bestaande API-rolcontroles toetsen actuele accountstatus (0042).
- MES: gecontroleerde intrekking met auditspoor en onveranderlijke autorisatiebesluiten (0041); eigenaar-only, acceptatie nog open.
- MES: afscherming wachtwoordhashes (0040) en verplichte integrale testreview vóór faseacceptatie.
- MES: bescherming security-accounts tegen directe app-wijzigingen en eigenaar-only besluitgebonden wachtwoordherbevestiging (0039); gecontroleerd herstel en API-integratie nog open.
- MES: eigenaar-only aanvraag- en vierogenbesluit voor roltoekenning (0038); persoonlijke herbevestiging en aansluiting nog open.
- D94: onzekere offline herkomst heeft eigen beoordelingsstatus en geen verwijderknop; persoonlijke sessie vastgezet bij verzending. Database-regressies en stilstandtest aangepast, geweigerde invoer blijft gelogd onder geauthenticeerde identiteit.
- MES D94: eerdere pc-login geeft geen invoerrecht namens een ander; lokale acties met onzekere herkomst worden bewaard voor beoordeling. Persoonlijke testaccounts C en D toegevoegd. Offline acceptatie nog open.
- MES: gedeelde operatorlogins en naamkeuze geblokkeerd in API en invoerscherm; test- en offline-migratie nog in uitvoering (D93).
- MES #107: Excel-import en sjabloon voor gebruikersaccounts verwijderd (D92); persoonlijk accountbeheer en tijdelijke wachtwoorden behouden.
- MES #107–#108 (deel): migratie 0036 voegt rollen, rechten, scopes, kwalificaties en een legacy-rolmomentopname toe; databasebeslissing en directe schrijfbeperkingen. Oude autorisatie nog actief; integratie en tests volgen.
- MES #106: standaard beperkte databasegebruiker `mes_app` in rechten, CI en serverinstellingen; bestaande login tijdelijk compatibel (D91).
- MES #107–#108 (deel): afzonderlijke autorisatiebeslismodule met negatieve unit-tests; nog niet aangesloten op API of database.
- MES: API-titel en eenvoudige startpagina geharmoniseerd; werkafspraken voor concept-PRs verduidelijkt (D90).
- Schermtest: lopende stilstand vergelijken met de database in plaats van vaste PS7; rangorde en percentage op de dashboardtegel controleren.
- CI: gebundelde faseacceptatie, selectieve Node 22 op concept-PRs en beide suites op acceptatieverzoek (D90).
- Schermtest beschikbaarheid: vergelijk laagste stap met actuele tabel in plaats van vaste PS7; overige stilstandcontroles blijven behouden.
- MES: zichtbare applicatienaam, Production Execution en Manufacturing Operations; bestaande routes, opslag en rechten blijven gelijk. Eerste deel van #106, modulestructuur nog open. Repository heet Manufacturing-Execution-System.
- CI: acht expliciete MES-ontwerpdocumenten vallen onder de documentatie-uitzondering; gemengde wijzigingen blijven softwarewijzigingen.
- CI: hergebruik van exact geteste inhoud en releases uitsluitend op aanvraag (D88).

## 0.62.1 — 24 november 2026
- Browserdemo: datumvelden van dezelfde tabel worden tegelijk verschoven bij het opstarten. Capaciteitsperiodes blijven daardoor geldig; de bestaande databaseregels zijn ongewijzigd.
- Gerichte regressietests voor datumverschuiving in beide richtingen, inclusief perioden met een duur van nul of 366 dagen.
- CI: gefaseerde Node 22/26-controles, documentatie-uitzondering en betere schermtestdiagnostiek (D87).

## 0.62.0 — 23 november 2026 · #100
- **Plaatje van de database** in [`docs/DATABASE.md`](docs/DATABASE.md) (#100): een overzicht van alle 43 tabellen en hun verbanden (GitHub tekent het als diagram), een lijst met per tabel de uitleg en waar hij naar verwijst, en per tabel de kolommen.
  - Automatisch gemaakt uit `db/schema.sql` met `tools/schema_plaatje.py`, dus altijd gelijk aan de echte database.
  - Nieuwe test `tests/test_schema_plaatje.sh` (ook op GitHub): faalt als het plaatje niet meer bij `schema.sql` past.
- Geen wijziging in de schermen of de database.

## 0.61.0 — 23 november 2026 · #94
- **Sorteren en filteren in elke tabel** van de portalen (#94).
  - **Sorteren:** klik op een kolomkop. Eerst oplopend (▲), dan aflopend (▼), bij de derde klik weer de gewone volgorde. Getallen, datums en tijdsduren sorteren als getal; lege cellen staan altijd onderaan.
  - **Filteren:** bij tabellen met 6 of meer regels staat naast "Naar Excel" een knop **Filteren**. Die opent per kolom een keuzelijst (bij weinig verschillende waarden) of een zoekveld. De knop zegt hoeveel regels je ziet ("Filteren (12 van 40)"); **Filters wissen** zet alles terug.
  - **Naar Excel** neemt de gesorteerde en gefilterde regels mee: je krijgt wat je ziet.
  - Werkt in alle schermen met de gedeelde tabel; op een telefoon (tabel als kaartjes) kan filteren wel, sorteren niet.

## 0.60.0 — 23 november 2026 · #93 #95 #96
- **Productkeuze in de filterbalk** (#93). Het product kies je niet meer in het menu, maar naast Periode en Groeperen, in een geel vak; met één product gekozen is het geel voller. Het **lotpaspoort** heeft de keuze ook: dan staan alleen de lots van dat product in de lijst, met een kolom Product.
- **Schermbreedte** (#95). Tabellen en grafieken gebruiken de hele breedte van het scherm; tekst blijft smal zodat hij leesbaar is. Een grafiek wordt niet hoger dan het scherm.
- **Stappen en velden: eerst het product kiezen** (#96).
  - Bovenaan staat een productkeuze (geel). Kies je een product, dan zie je alleen de stappen van dat product en per veld zijn grenzen voor dat product, met "eigen" als het eigen grenzen heeft. De knop **Grenzen** past ze aan. De knop "Per product" bij elk veld is weg.
  - Zonder product zie je de grenzen van het veld zelf, en bij het veld welke producten eigen grenzen hebben.
  - Grenzen staan in twee kolommen: **Ondergrens** en **Bovengrens**.
  - Het blok van de gekozen stap heeft een vaste opbouw: de knoppen staan bij elke stap op dezelfde plek, en de tabel past zonder schuiven op een laptop. "Wie meet" staat er alleen bij als Kwaliteit meet; "niet verplicht" en "op het certificaat" staan onder de naam.
- API: `/lots` kan filteren op `product` en geeft het product van elk lot terug (oudere invoerschermen merken niets, D18).

## 0.59.0 — 23 november 2026 · #48 #97 #98 #99
- **Dagoverzicht en Batchroute blijven allebei** (#48, D74). "(proef)" staat niet meer in het menu en de proefmelding is weg.
- **Naar een dag springen:** in Stappen plannen en het Dagoverzicht staat naast Vorige dag, Vandaag en Volgende dag een datumveld met kalender (#97).
- **Ploegoverdracht: welke afwijkingen.** Per dienst staat er niet alleen hoeveel afwijkingen er waren, maar ook welke (#98).
  - In Productieanalyse: tijd, batch of lot, stap en veld, gemeten waarde, grenzen en buiten tolerantie of buiten grens. Bij vijf of minder staat het meteen open.
  - In het invoerscherm (Overdracht): dezelfde lijst, kort.
  - Hoogstens de nieuwste 50 per dienst.
- **Doorlooptijden:** de tabel per week heeft twee kolommen erbij (#99).
  - **Wachten op het lot:** hoe lang batches na hun laatste batchstap wachten tot het lot wordt samengesteld.
  - **Totaal per lot:** van de eerste batch tot het lot gereed is.
  - Onder de tabel staat waarom het totaal niet de som van de andere kolommen is: het zijn medianen, en de wachttijd zat er eerder niet in.
- API: `afwijkingen` in de samenvatting van een dienst; `wacht_op_lot_uren_mediaan` en `totaal_uren_mediaan` in `/analyse/doorlooptijden`.

## 0.58.0 — 23 november 2026 · #91
- **Wandscherm past altijd zonder scrollen** (ook het wandscherm Kwaliteit, D81).
  - Het aantal kolommen volgt de verhouding van het scherm. Bij alle 21 stappen op een tv zijn dat er 6.
  - Alle kaarten zijn even hoog en vullen samen het scherm.
  - Past het niet, dan wordt de tekst eerst iets kleiner (tot 70 %). Daarna staan er minder regels per kaart, met "+ n meer".
  - Er komt nooit een scrollbalk: op een tv kan niemand scrollen. Na het draaien van het scherm of een ander formaat past het zich weer aan.
  - De kop (titel, cijfers, klok) blijft op een tv en een liggend scherm één regel.
- **Afmelden op het wandscherm:** een schermaccount heeft rechtsonder een kleine knop Afmelden. Eerder kwam je er niet meer uit: elk adres van de server ging terug naar het wandscherm.
- Een stap met een stilstand toont niet meer ook "Niets te doen".

## 0.57.0 — 23 november 2026 · #90
- **Capaciteit in kilogram** (Planning → Capaciteit, D80). Per product en stap staat de capaciteit nu in kg, niet meer in batches.
  - Per uur, per dag en per maand staan naast elkaar. Je vult er één in en de andere twee worden berekend: met de productie-uren per dag (de diensten samen, nu 24) en gemiddeld 30,4 dagen per maand.
  - **Gewicht per batch** per product, voor de pilot een vast gewicht. Een lot weegt 4 batches. Daarmee staat erbij hoeveel batches of lots per dag passen ("≈ 5 batches"). Zonder gewicht staat het product op "nog invullen".
  - De planning (Batches plannen, Stappen plannen, de waarschuwing bij te vol) rekent zoals voorheen in batches en lots, nu berekend uit de kilogrammen.
  - Een oude regel in batches blijft gelden. Je ziet hem als "8 batches (oud, vul in in kg)" tot je hem in kg invult.
- Fictieve inrichting: 410 kg per batch (een lot 1640 kg); de capaciteit is omgerekend (PS1 3280 kg per dag voor PRD-A en PRD-C, 1230 kg voor PRD-B; PS9 2460 kg; PS16 3280 kg).
- API: `batchgewicht_kg` bij producten; `PUT /planning/capaciteit/stappen/{stap}` met `kg` en `per` (uur, dag, maand); `GET /planning/capaciteit` geeft `kg_per_dag`, `gewicht`, `uren_per_dag` en `dagen_per_maand`. `max_per_dag` werkt nog voor oudere schermen.

## 0.56.0 — 23 november 2026 · #89
- **Trend per veld bij "Alle producten"** (Portaal Kwaliteit, D79). Eerder trok de grafiek de grenzen van het veld, terwijl elk punt gekleurd was naar de grenzen van zijn eigen product. Zo kon een punt "binnen grenzen" boven de grenslijn staan.
  - Hebben de metingen in de grafiek producten met verschillende grenzen of tolerantie, dan staan er geen grens-, tolerantie- en instellingslijnen meer.
  - Elk punt houdt de kleur van zijn eigen grenzen. Als je erop wijst, staan zijn product en grenzen erbij.
  - Onder de grafiek staat waarom, en dat je bovenin een product kunt kiezen.
- **Met één product** (of als alle producten dezelfde grenzen hebben) volgen de lijnen nu de grenzen waaraan elke meting werkelijk is getoetst, als traplijn door de tijd. Een grens die is gewijzigd, verspringt dus op het moment van de wijziging, net als de tolerantie (D70).
- Een veld met een specificatie per product (keuringen, D73) telt ook als "grenzen per product".
- API: elk punt van `/analyse/trend` heeft zijn `grens_min`, `grens_max`, `tolerantie`, `tolerantie_soort` en `product`.

## 0.55.0 — 23 november 2026 · #88
- **Eigen startscherm voor Kwaliteit** in het invoerscherm (lab-pc), met de titel **Keuringen** (D78). Geen aantallen per processtap meer; wel drie blokken.
  - **Nu te doen:** wat op een meting of besluit van Kwaliteit wacht (Meten), en batches of lots die klaarstaan voor een tussen- of eindkeuring (Keuring starten).
  - **Verwacht:** per dag (vandaag, morgen) welke keuringen (TK, EK) en metingen van Kwaliteit in een processtap eraan komen. Bij elke regel staan de batch of het lot, het product, waar hij nu is ("nu in PS1, nog 2 stappen"), een geschatte tijd ("rond 21:00") en de dag als hij in Stappen plannen staat.
  - **Keuringsstappen:** de tegels TK1, TK2 en EK, met hoeveel er klaarstaan.
- **Schatting:** vanaf de stap waar de batch of het lot nu is, telt het systeem per stap de gewone wachttijd en duur op (mediaan van de laatste 90 dagen; zonder historie 30 en 60 minuten). Kijkt twee dagen vooruit.
- Batches die op Kwaliteit wachten, in beoordeling staan of een open herbewerking hebben, staan niet bij Verwacht; die staan al bij Nu te doen of liggen stil.
- API: `GET /keuringen/verwacht?uren=48`.
- Het stappenoverzicht voor operators en ploegleiders is ongewijzigd.

## 0.54.0 — 23 november 2026 · #87
- **Medewerkers** (Beheer): de schermen Accounts en Operators zijn samen één scherm, met drie blokken (D77).
  - **Operators en ploegleiders:** iedereen die op de vloer invoert, met naam, ploeg en account.
  - **Kwaliteit:** de kwaliteitsmedewerkers, ook met naam, ploeg en account.
  - **Overige accounts:** kantoor, beheer, wandschermen en het oude gedeelde account.
- **Ploeg per medewerker:** elke operator, ploegleider of kwaliteitsmedewerker kan in een ploeg (A1 … E2: letter en divisie, D76). Kies hem bij Medewerker toevoegen of bij Wijzigen. "Geen ploeg" kan ook, bijvoorbeeld voor iemand in dagdienst.
- Per persoon één regel en één set knoppen: Wijzigen (naam en ploeg), Wachtwoord, Rol, Uitzetten.
  - Uitzetten zet het account en de naam samen uit.
  - Een naam zonder account krijgt er een met "Account geven"; de geschiedenis blijft op dezelfde naam.
- Medewerker toevoegen vraagt naam, rol, ploeg, gebruikersnaam en een tijdelijk wachtwoord in één venster. Ook iemand van Kwaliteit kan meteen een eigen naam krijgen.
- **Sjabloon:** de kolom **Ploeg** is erbij (leeg = niets wijzigen). Een onbekende ploeg, of een ploeg bij een rol zonder invoer, is een fout in de controle.
- Oude adressen (`#/beheer/accounts`, `#/beheer/operators`) openen Medewerkers.
- Fictieve indeling: Operator A tot en met E in A1 tot en met E1, Operator F, G en H in A2, B2 en C2.
- API: `ploeg` bij `/beheer/gebruikers` (lezen, aanmaken, wijzigen, sjabloon) en bij `/beheer/operators`; daar ook `rol`.

## 0.53.0 — 23 november 2026 · #86
- **Ploegen A tot en met E in twee divisies, met een rooster** (D76).
  - Nieuw scherm Beheer → **Diensten en ploegen** (was Ploegen). Daarin vier blokken.
  - **Diensten:** ochtend, middag en nacht, met hun tijden (wat eerder "ploegen" heette).
  - **Rooster:** de cyclus dag voor dag. Standaard 2 ochtend, 2 middag, 2 nacht en 4 dagen vrij.
  - **Ploegen:** A1 tot en met E2, elk met de eerste dag van zijn cyclus. Die dag schuif je op om een ploeg eerder of later te laten beginnen. Een ploeg kun je uitzetten of toevoegen.
  - **Komende 14 dagen:** per dag en dienst welke ploegen werken, zodat je meteen ziet of het rooster klopt. Een dienst zonder ploeg krijgt een ⚠.
  - De fictieve indeling: per divisie draait elke dienst precies één ploeg. Divisie 1 en 2 werken tegelijk, dus er zijn altijd twee ploegen aan het werk.
- **Ploegoverdracht:** in het invoerscherm en in Productieanalyse staat bij een dienst welke ploegen hem volgens het rooster draaiden, bijvoorbeeld "ploegen A1 en A2".
- De tijdvakken heten in de schermen nu **diensten** (Ochtenddienst, Middagdienst, Nachtdienst); "ploeg" is voortaan A tot en met E.
- API: `GET /overdracht/rooster`, `PATCH /overdracht/rooster`, `POST /overdracht/rooster/ploegen`, `PATCH /overdracht/rooster/ploegen/{code}`; de samenvatting van een dienst heeft `ploegen`.
- Operators aan een ploeg en divisie toewijzen volgt in #87 (Medewerkers).
- **Oudere invoerschermen:** werken gewoon; ze tonen de ploegen niet.

## 0.52.0 — 23 november 2026 · #85
- **Twee keer ingevuld:** vullen twee mensen hetzelfde veld of dezelfde grondstof van een stap in (op twee pc's tegelijk, of later uit een offline wachtrij), dan weigerde de server de tweede invoer. Nu blijft de eerste staan en wordt de tweede bewaard als conflict (D75).
  - In het invoerscherm staat bij het veld "Twee keer ingevuld": wat er staat en wat er ook is ingevuld, door wie en wanneer. Bovenaan de stap staat welke velden het zijn.
  - Een ploegleider kiest met één knop welke blijft ("… laten staan" of "… nemen"), met een toelichting als hij wil. Kiest hij de tweede, dan is dat een gewone correctie; het origineel blijft bewaard en de reden noemt wie de gekozen waarde invulde.
  - Een veld dat Kwaliteit meet: Kwaliteit kiest (op de lab-pc). De beheerder kan altijd kiezen.
  - Er komt een melding voor wie mag kiezen, met "Bekijken" naar de batch of het lot.
  - Dezelfde waarde nog eens invoeren is geen conflict, en opnieuw versturen uit de wachtrij maakt er geen tweede.
  - Afronden kan gewoon; een conflict los je ook achteraf op.
- **Corrigeren door twee ploegleiders tegelijk:** wie corrigeert op basis van een waarde die een ander intussen al heeft gecorrigeerd, krijgt "Dit is intussen door iemand anders gewijzigd; bekijk de stap opnieuw". Eerder overschreef de tweede correctie de eerste zonder dat iemand het merkte.
- **Keuring:** beslissen twee mensen van Kwaliteit over dezelfde keuring, dan telt (zoals al) het eerste besluit; de tweede ziet nu door wie en wat er besloten is.
- API: `GET /conflicten` en `POST /conflicten/{id}/oplossen`; een stap heeft `conflicten`; een correctie kan `vervangt` meesturen. `api/openapi.json` is weer bij (stond nog op 0.23.0).
- **Oudere invoerschermen:** werken gewoon. Ze tonen het conflict niet, maar het wordt wel bewaard en gemeld.

## Zonder nieuwe versie (na 0.51.1)
- Roadmap: nieuwe fase A4 met Geerts verbeterlijst van 23 november (#85–#91 en #93–#100 vóór de pilot; #92, #101 en #102 in fase F). #48 is besloten: Dagoverzicht en Batchroute blijven allebei. Keuzes in D74. Het volgende vrije nummer is #103.

## 0.51.1 — 23 november 2026
- Invoerscherm: na "Keuring starten" ververst het scherm zodra de start bij de server is, zodat Kwaliteit meteen kan meten en beslissen. Dat gebeurt alleen bij een keuring en alleen zolang er nog niets is ingetypt. In 0.51.0 gebeurde het bij elke nieuwe stap, en verdween wat een operator net typte.
- Schermtest pilotoverzicht wacht nu tot de tabel bij de gekozen periode hoort, in plaats van een vaste wachttijd.

## 0.51.0 — 23 november 2026 · #80
- **Keuringsstappen:** tussenkeuringen (TK1, TK2, …) en de eindkeuring (EK) zijn eigen stappen in de route van een product, bijvoorbeeld PS1 – PS2 – PS3 – TK1 – PS4 – … – EK (D73).
  - Alleen Kwaliteit start een keuring, op de lab-pc. In het invoerscherm staan de keuringen voor Kwaliteit als eigen groep "Keuringen"; operators zien ze niet.
  - Met "Keuring starten" is de stap meteen klaar voor de metingen: daarna vrijgeven, herbewerken of afkeuren, zoals al bij metingen van Kwaliteit (D58). Pas na vrijgeven gaat de batch of het lot verder.
  - Kwaliteitsvelden in een gewone processtap (bijvoorbeeld een temperatuur) blijven gewoon bestaan.
  - Keuringsstappen horen bij een product: de standaardroute heeft ze niet. Bij Planning → Producten → Route wijzigen staan ze onder "Niet in de route", om toe te voegen.
  - Een keuring voer je niet na van papier en heeft geen leeg formulier.
- **Specificaties** (nieuw in het portaal Kwaliteit): per product en keuringsstap waar het product aan moet voldoen, met versies.
  - Nieuwe versie: begint als concept met de grenzen van de geldige versie. Pas de grenzen aan en kies Vaststellen; de vorige versie vervalt.
  - Elke meting in een keuring bewaart de versie waaraan hij getoetst is. Het certificaat toont "Getoetst aan: specificatie … versie …", met de grenzen van die versie.
  - Alleen Kwaliteit en de beheerder beheren specificaties; een vastgestelde versie verandert nooit meer.
- Fictieve inrichting: TK1, TK2 en EK in de route van PRD-C, met een vastgestelde specificatie (versie 1).
- Lijsten met alle stappen (wandscherm, werkvoorraad, dagoverzicht) tonen nu 21 stappen: 18 processtappen en 3 keuringen.
- **Let op:** werk de lab-pc bij voordat er keuringsstappen in een echte route komen. Een ouder invoerscherm kent ze niet. Andere pc's merken er niets van.

## 0.50.0 — 23 november 2026 · #83
- Nieuw: **wandscherm Kwaliteit**, voor een tv in het lab (`#/wandscherm/kwaliteit`, of de link "Kwaliteit" onderin het wandscherm).
  - **Wacht op Kwaliteit:** stappen die op een meting of besluit van Kwaliteit wachten, en batches in beoordeling, oudste eerst. Met hoe lang al, hoeveel er nog te meten is en de reden van de beoordeling. Een gele rand als het langer duurt dan bij 90 % van de keuringen in de laatste 30 dagen.
  - **Afwijkingen vandaag:** metingen buiten tolerantie (▲, oranje) of buiten grens (◆, rood), nieuwste eerst, met batch, veld en waarde.
  - **Kerncijfers van vandaag:** hoeveel er wacht, vrijgegeven / herbewerken / afgekeurd, en welk deel van de metingen binnen de grenzen viel.
- Een tv met een schermaccount onthoudt ook deze keuze. Ververst zich elke 30 seconden, zoals het gewone wandscherm.
- Het invoerscherm merkt er niets van.

## 0.49.0 — 23 november 2026 · #81
- Planning → Capaciteit: **elke stap uit de route van een product staat er vanzelf**, per product in de volgorde van de route (D71).
  - Een stap zonder capaciteit staat op **"Nog invullen"**, met een melding bovenaan en een teller in het menu. Er wordt niets meer geschat.
  - Met **Invullen voor PRD-A** (enzovoort) vul je alle open stappen van een product in één keer in; wat leeg blijft, blijft op "nog invullen".
  - Verandert de route van een product, dan verandert de lijst vanzelf mee.
- De regel "voor alle producten" vervalt. Bestaande regels zijn omgezet naar een regel per product, voor de producten met die stap in hun route.
- Stappen plannen, het Dagoverzicht en Batches plannen tonen "capaciteit nog invullen" bij een product zonder capaciteit, ook als er voor die stap verder niets is ingevuld.
- Niemand hoeft iets te doen; het invoerscherm merkt er niets van.

## 0.48.2 — 23 november 2026 · #82
- **Afmelden landt altijd op de startpagina**, ook in het invoerscherm. Daar logt de volgende persoon in; een operator gaat dan meteen door naar het invoerscherm, Kwaliteit en een ploegleider kiezen zelf.
- Zonder verbinding blijft het invoerscherm na het afmelden staan, met zijn eigen inlog: de startpagina laadt dan niet, en wat nog in de wachtrij staat blijft zichtbaar en gaat later mee.

## 0.48.1 — 23 november 2026
- Grafieken in het portaal Kwaliteit: **grenzen en tolerantie zijn beter te zien** (D70).
  - Trend per veld: de grenzen zijn een **rode doorgetrokken lijn** en de tolerantie twee **oranje gestreepte lijnen**, in plaats van een lichtblauwe schaduw die op wit nauwelijks opviel. De instelling blijft een dunne grijze stippellijn. De legenda toont nu ook de lijnen.
  - De tolerantielijnen volgen de instelling van elke meting: verandert de instelling, dan verspringen ze mee. Eerder gold de laatste instelling voor de hele periode, zodat oudere metingen soms buiten de schaduw vielen terwijl ze goed waren (of andersom).
  - Regelkaart: de specificatiegrenzen zijn ook een rode doorgetrokken lijn (was rood gestippeld en half doorzichtig). De regelgrenzen blijven grijs gestreept; die zeggen of het proces stabiel loopt, niet of het product goed is.
- Oudere invoerschermen merken er niets van.

## 0.48.0 — 23 november 2026
- Planning → Capaciteit gaat nu helemaal **per stap en product** (D69). Elke dag van de week geldt dezelfde capaciteit.
  - Het blok **Per weekdag** (één aantal batches per dag voor de hele fabriek) is weg. Hoeveel batches van een product per dag kunnen starten, volgt uit de capaciteit van de eerste stap van zijn route.
  - **Afwijkende dagen** gelden nu voor alle producten of één product, en voor alle stappen of één stap, als percentage van de gewone capaciteit: 0 % = geen productie, 50 % = de helft. Ook voor meer dagen achter elkaar (van … tot en met). Gelden er op een dag meer afwijkingen, dan telt het laagste percentage.
- Batches plannen: per dag per product hoeveel batches er starten tegen wat de eerste stap aankan (bijvoorbeeld "PRD-A 5 / 8", of "dicht" op een dag zonder productie), met de afwijkingen van die dag. Bovenaan de ruimte per product voor de rest van de week.
- De waarschuwing bij het plannen gaat over het product: "PRD-A heeft op … al 5 van de 8 batches" of "PRD-B wordt op … niet gemaakt (onderhoud lijn 2)". Plannen mag nog steeds.
- Stappen plannen en het Dagoverzicht rekenen de afwijkende dagen mee en melden een stap die dicht is.
- Bestaande afwijkende dagen worden overgenomen voor alle producten en stappen (een dag met 0 batches wordt "geen productie"; anders het deel van de weekdag). De instelling per weekdag vervalt. Niemand hoeft iets te doen; het invoerscherm merkt er niets van.
- Laptoppakket: verse testdata, en bij het opstarten schuiven de datums van één regel tegelijk mee.

## 0.47.2 — 23 november 2026
- Planning: andere namen in het menu, zodat je meteen ziet wat je er doet (D68).
  - "Per week" heet nu **Batches plannen**: nieuwe batches aanmaken, met hun startdag en product.
  - "Per stap" heet nu **Stappen plannen**: per dag en stap vastleggen welke batches of lots aan de beurt zijn.
  - De knoppen en verwijzingen in de andere schermen en de hulp gebruiken dezelfde namen.

## 0.47.1 — 23 november 2026
- Planning → Per week: de dagen staan nu **onder elkaar** (maandag bovenaan, zondag onderaan), niet meer naast elkaar. Op elk schermformaat hetzelfde.

## 0.47.0 — 22 november 2026 · #77
- Nieuw: **pilotoverzicht** (Beheer → Pilotoverzicht; de productiemanager ziet het bij Productieanalyse). Voor de wekelijkse controle en de evaluatie na 8 weken:
  - Kerncijfers: stappen afgerond, hoeveel invoer op tijd op de server was, stappen van papier, geweigerde invoer en opmerkingen.
  - Per dag, per pc, en de dagen waarop een pc iets bijzonders had: hoeveel er is ingevoerd, hoe lang invoer onderweg was (meestal: de pc was offline), hoe vaak later dan de grens, van papier, geweigerd en gemeld.
  - Per veld: hoe vaak een veld van de operator leeg bleef en hoe vaak het is gecorrigeerd.
  - Geweigerde invoer met de reden, de laatste 100.
  - Periode zelf te kiezen; standaard sinds de start van de pilot (of de laatste 7 dagen). Alles naar Excel.
- De beheerder stelt de startdatum van de pilot in en vanaf hoeveel minuten invoer "te laat" is (standaard 15).
- Nieuw vastgelegd: invoer van een pc die de server weigert (wanneer, welke pc, wie, welke stap, de reden). De back-up en het opstarten van de laptop ruimen dat na 90 dagen op, net als de inlogpogingen.
- Oudere invoerschermen merken er niets van.

## 0.46.0 — 22 november 2026 · #31
- Nieuw: **notitie bij het einde van een stilstand.** Bij "Stilstand beëindigen" vraagt het invoerscherm kort wat het was en wat er is gedaan (bijvoorbeeld "band gebroken, nieuwe band gelegd"). De notitie mag leeg blijven, zodat beëindigen snel gaat; ze werkt ook zonder verbinding.
- Productieanalyse → Stilstand: in "Laatste 50 keer stilstand" staan nu ook "Wat er is gedaan" en wie de stilstand beëindigde. Ook in de Excel-export.
- De notitie ligt vast zodra de stilstand is beëindigd (regel in de database), en is hoogstens 500 tekens.
- Oudere invoerschermen blijven werken: zij beëindigen een stilstand zoals voorheen, zonder notitie.
- Hulp voor de operator noemt de notitie.

## Zonder nieuwe versie (na 0.45.1)
- Roadmap bijgewerkt naar 0.47.0 (D67): kopregel, fase A3 (#31 en #77 gebouwd, open: #32 en #66) en de tijdlijn; het volgende vrije nummer is #80.
- Nieuwe test `tests/test_roadmap.sh`, ook op GitHub: de tests worden rood als de roadmap niet bij is met de laatste versie (kopregel, gebouwde punten nog open, volgende vrije nummer, dubbele punt in de tijdlijn). De roadmap wordt voortaan bij elke wijziging bijgewerkt, niet alleen aan het eind van een sessie.
- Roadmap: de tijdlijn "In één oogopslag" was op GitHub niet te zien. Een dubbele punt in de naam "Poort naar de pilot (datum: 70)" brak de grafiek; die is weggehaald.
- Tests rond middernacht: de testdata plant voor de dag in Amsterdam, ook als de tests op een server in UTC draaien (tussen 00:00 en 01:00 klopte "vandaag" anders niet). De API-test van de ploegoverdracht houdt rekening met de nachtploeg van gisteren (00:00–06:00). De regelkaarttest accepteert een Cpk met één decimaal ("1,2").

## 0.45.1 — 21 november 2026
- Opgelost: het wandscherm kon op een liggende tablet net iets breder worden dan het scherm, als een stapnaam en de teller niet naast elkaar pasten. De teller gaat dan naar de volgende regel. Op de tv verandert niets.
- Bij 0.45.0 faalde daardoor de nieuwe schermtest in zes formaten op GitHub. De release van 0.45.0 is later toch gemaakt; neem 0.45.1.

## 0.45.0 — 21 november 2026 · #47
- Afgerond: **alle schermen werken op telefoon en tablet**, staand en liggend (#47, D64; samen met 0.43.0 en 0.44.0).
  - Stappen en velden (Beheer) en Per stap (Planning): op een telefoon staat een keuzelijst met de stappen in plaats van de lange lijst links.
  - Batch- en lotnummers breken nergens meer af bij het streepje, in het invoerscherm en in de portalen.
  - Tablet staand: geen lege donkere strook meer onder het menu op korte pagina's.
- Nieuwe schermtest: alle 44 portaalpagina's en 8 schermen van het invoerscherm in zes formaten (telefoon staand en liggend, tablet staand en liggend, laptop, pc). De test controleert dat niets breder is dan het scherm, dat tabellen op een telefoon kaartjes zijn en dat de navigatie op de goede plek staat. Hij draait ook op GitHub.
- Praktijktests: A6 (telefoon) en A7 (tablet) toegevoegd.

## 0.44.0 — 21 november 2026
- Nieuw: **de portalen werken op een telefoon en een tablet**, staand en liggend (tweede deel van #47, D64).
  - Telefoon: tabellen worden kaartjes. Elke regel is een kaart met de kolomnaam voor elke waarde, zodat je niet opzij hoeft te schuiven. Batchroute en Dagoverzicht blijven een raster dat opzij schuift.
  - Het geopende menu bedekt op een telefoon het hele scherm; de knop "Menu sluiten" staat bovenaan.
  - Titel, uitleg, filters en knoppen staan onder elkaar; de kerncijfers staan twee naast elkaar.
  - Grafieken worden niet kleiner dan leesbaar; op een telefoon schuif je ze opzij.
  - Certificaat en lege formulieren blijven een A4 en schuiven opzij; afdrukken is ongewijzigd.
  - Het wandscherm toont op een telefoon twee stappen naast elkaar (het blijft bedoeld voor de tv).
  - Capaciteit per weekdag: de zeven vakjes lopen door over meerdere regels.
  - Meldingen onderaan het scherm krijgen op een telefoon de volle breedte.
  - Tablet: ruimere zijmarge; Stappen en velden en de startpagina passen nu ook staand.
  - Telefoon liggend: het menu scrolt mee weg.
- Op een pc verandert er niets.

## 0.43.0 — 21 november 2026
- Nieuw: **het invoerscherm werkt op een telefoon en een tablet**, staand en liggend (eerste deel van #47, D64).
  - Telefoon staand: bovenaan alleen de pc, je naam en de verbinding. De knoppen Stappen, Zoeken, Overdracht (en Meldingen voor de ploegleider) staan onderaan, binnen bereik van je duim. Onder "Meer" staan Hulp, Iets melden, Portalen en Afmelden.
  - Opslaan en Stap afronden blijven onderaan in beeld, boven de navigatie, ook als je naar beneden scrolt.
  - Telefoon liggend: de balk bovenaan is compacter en scrolt mee weg, zodat er hoogte overblijft voor de invoer.
  - Tablet: ruimere zijmarge; verder zoals op de pc.
  - Rekening gehouden met de notch en de thuisbalk van een telefoon.
  - Batchnummers in een lotvoorstel breken niet meer af bij het streepje.
- Pc's merken er niets van: op een breed scherm is het invoerscherm hetzelfde als in 0.42.1.

## 0.42.1 — 21 november 2026
- Verbeterd: **alle schermen nagelopen op vormgeving**, zodat ze er overal hetzelfde uitzien.
  - "Naar Excel" staat nu altijd rechts in de kopregel van het blok (of van de pagina), naast de andere knoppen. Geen losse regel meer met alleen die knop.
  - De paginatitel staat op elke pagina op dezelfde hoogte; knoppen en filters staan rechts ernaast op één regel en schuiven niet meer onder de uitleg (Accounts).
  - Knopteksten breken niet meer over twee regels ("Per product"). In een smalle tabel gaan knoppen netjes onder elkaar in plaats van half buiten beeld (Stappen en velden).
  - Korte waarden in tabellen (datum, batchnummer, grenzen) breken niet meer midden in het nummer; lange tekst zoals een reden wel. Tabellen hebben iets minder ruimte tussen de kolommen, zodat Afwijkingen weer in één keer past.
  - Brede tabellen (Batchroute, Stappen en velden) schuiven binnen hun eigen vak opzij; de pagina zelf wordt niet meer breder dan het scherm.
  - De tegels op de startpagina zijn even hoog.
  - Hulp: de titel staat bovenaan, met de rolkeuze en Afdrukken rechts ernaast (portalen en invoerscherm).
  - Wachtwoord wijzigen vanuit het menu is een gewone pagina met de titel op de vaste plek.
  - Invoerscherm, Overdracht: de tekstvakken zijn weer zo breed als het formulier (sinds 0.42.0 waren ze smal).
  - Productie per week heeft een korte uitleg onder de titel, zoals de andere analyses.
  - Logboek: ook wijzigingen aan producten, routes, grenzen per product, grondstoffen, capaciteit, ploegen, stilstandoorzaken en instellingen hebben een leesbare naam (eerst stond er bijvoorbeeld "capaciteit_dag"), en zijn te kiezen in het filter.

## 0.42.0 — 21 november 2026 · #78
- Nieuw: **"Iets melden"** (#78). In het invoerscherm staat de knop in de balk, in de portalen onderaan het menu. Je typt kort wat er misgaat of wat beter kan; je naam, de tijd, de pc en de stap of het scherm gaan vanzelf mee. In het invoerscherm werkt het ook zonder verbinding: de melding gaat via de wachtrij mee zodra er weer verbinding is.
- Nieuw: **Beheer → Opmerkingen**, met een teller in het menu. De beheerder ziet wat er gemeld is, nieuwste eerst, en handelt het af met een notitie (bijvoorbeeld het roadmapnummer). Met "Ook afgehandelde" zie je alles terug. Naar Excel kan.
- De hulp noemt "Iets melden" onderaan elke rol, en de beheerder krijgt uitleg over Opmerkingen.
- Database: migratie 0026 (tabel `terugmelding`, functies `meld_iets` en `handel_terugmelding_af`); geen stilstand nodig, oudere invoerschermen merken er niets van.

## 0.41.0 — 21 november 2026 · #76
- Nieuw: **accounts in één keer aanmaken** (#76). Bij Beheer → Accounts: Sjabloon downloaden, in Excel aanvullen (gebruikersnaam, rol, naam bij de invoer, tijdelijk wachtwoord, actief), Sjabloon inlezen. Je ziet eerst een controle per regel; opslaan kan pas als geen enkele regel een fout heeft. Een naam die al in de namenlijst staat, wordt gekoppeld, zodat de geschiedenis doorloopt. In het gedownloade bestand staan nooit wachtwoorden.
- Nieuw: **tijdelijk wachtwoord**. Een wachtwoord dat de beheerder kiest (in het sjabloon, bij Account toevoegen of bij Wachtwoord instellen) is tijdelijk: bij de eerste inlog kiest de gebruiker eerst een eigen wachtwoord, in het invoerscherm en in de portalen. Tot dan kan dat account niets anders. Niet bij een wandscherm (daar typt niemand). Bij Accounts staat "tijdelijk wachtwoord" achter de naam.
- Nieuw: **zelf je wachtwoord wijzigen**, in het menu van de portalen en via Hulp in het invoerscherm (met verbinding).
- Let op: werk de pc's bij naar deze versie vóórdat je accounts met een tijdelijk wachtwoord uitdeelt. Een ouder invoerscherm vraagt niet om een eigen wachtwoord; de server weigert dan alles van dat account (met de melding "Kies eerst een eigen wachtwoord").
- Logboek: ook het nainvoeren van papier is nu leesbaar ("Van papier, … op …: reden"), en het tijdelijk maken van een wachtwoord.
- Database: migratie 0025 (een kolom bij het account en de functie `wijzig_eigen_wachtwoord`); geen stilstand nodig. Bestaande accounts houden hun wachtwoord.

## 0.40.0 — 21 november 2026 · #75
- Nieuw: **Nainvoeren van papier** (#75), voor de ploegleider en de beheerder, als tegel op de startpagina. Lag de invoer stil (server en pc tegelijk), dan registreert de ploeg op papier. Daarna voer je de stap hier in: de stap, het batchnummer (of het lot), de waarden en grondstoffen, wie het deed, op welke pc, het begin en het einde van het papier, en een reden. Dat kan tot 7 dagen terug. Na het opslaan staat de volgende stap van dezelfde batch al klaar.
- De gewone regels gelden: de volgorde van de route, verplichte velden, grenzen en meldingen. Een stap kan niet beginnen vóór het einde van de vorige stap van die batch.
- Ook het **samenstellen van een lot** (stap 16) kan van papier: nieuw lotnummer, de 4 batches en de tijden van toen.
- Zichtbaar: bij de stap in het invoerscherm ("Nageleverd van papier door …"), bij Zoeken ("van papier"), in het lotpaspoort ("(papier)" achter de naam) en in het logboek.
- Nieuw: **lege formulieren** per stap om af te drukken, voor een terugvalmap bij elke pc: één A4 per stap met dezelfde velden, eenheden en grenzen als het scherm (de metingen van Kwaliteit staan er niet op). In de lot-stap: lotnummer en 4 batches.
- Database: migratie 0024 (drie kolommen bij de stapregistratie, een kolom in het lotpaspoort, functie `lever_stap_na`); geen stilstand nodig, oudere invoerschermen merken er niets van.

## 0.39.0 — 21 november 2026 · #55
- Nieuw: **een gestarte stap overnemen** (#55). Bij Bezig staat wie de stap startte en op welke pc; is dat een ander, dan heet de knop "Afmaken". In de stap staat dan "Je maakt de stap af die … startte". Wat jij invult en het afronden staan op jouw naam: het systeem legt nu ook vast **wie afrondde en op welke pc**. Dat staat bij de stap ("afgerond door … op …") en bij Zoeken.
- Verbeterd: start iemand een stap die al open staat (bijvoorbeeld uit de wachtrij van een pc die offline was), dan zegt de melding wie hem startte, op welke pc en wanneer, en dat je hem bij Bezig afmaakt.
- Verbeterd: in het lotpaspoort staat bij een meting wie de waarde invoerde, ook als dat niet wie de stap startte is.
- Database: migratie 0023 (twee kolommen bij de stapregistratie; geen stilstand nodig). Oudere invoerschermen blijven werken: hun afronden komt op naam van wie inlogde op die pc.

## Zonder nieuwe versie (na 0.38.0)
- Roadmap: nieuwe fase A3 "Vóór de pilot" op Geerts verzoek: #55 (stap overnemen), #75 (nainvoeren na papier), #76 (accounts via Excel), #78 ("Iets melden"), #31 (notitie bij einde storing), #77 (pilotoverzicht), #32 ("in één keer goed") en #66 (tijdig signaleren). #31, #32, #55 en #66 kwamen uit fase F. Nieuw voor Geert: #79 (ondernemingsraad en privacy).

## 0.38.0 — 21 november 2026 · #36
- Nieuw: **Hulp per rol** in het invoerscherm en de portalen. In het invoerscherm staat "Hulp" in de balk (en op het inlogscherm) en toont de hulp voor operators, ploegleiders of Kwaliteit; die werkt ook zonder verbinding. In de portalen staat "Hulp" in het menu en op de startpagina, met een keuze uit alle rollen. Met **Afdrukken** komt de hulp van één rol op één A4, om bij de pc te hangen of bij de training te gebruiken.
- Nieuw: **lijst met praktijktests** (`docs/PRAKTIJKTESTS.md`, #33): per test hoe je hem doet en wanneer hij goed is, van de laptop tot de fabrieksserver. De uitkomsten (wie, wanneer, goed of fout) vul je in op het invulblad "Praktijktests – uitkomsten" op claude.ai.
- Het overzicht van testaccounts in de handleiding van het laptoppakket is bijgewerkt (eigen accounts, productiemanager, Kwaliteit op de lab-pc).
- Fictieve testdata: een lot dat vlak voor het einde van de testperiode uit een herbewerking komt, blijft nu op Kwaliteit wachten. De generator brak daar op sommige tijdstippen af.

## 0.37.1 — 21 november 2026
- Verbeterd: het invoerscherm neemt de inlog van **Kwaliteit** uit de portalen alleen over als Kwaliteit op de startpagina zelf de tegel "Invoerscherm" kiest. Daarvoor opende een pc waarop iemand van Kwaliteit in een portaal werkte het invoerscherm ongevraagd als Kwaliteit. Operators en ploegleiders gaan zoals voorheen.
- 0.37.0 heeft geen GitHub Release gekregen: een schermtest van de browserdemo faalde daarop. Deze versie bevat alles van 0.37.0.

## 0.37.0 — 21 november 2026 · #64 #71
- Nieuw: **metingen van Kwaliteit en keuring**. Per veld staat nu wie meet: de operator (Productie) of Kwaliteit. In te stellen bij Beheer → Stappen en velden ("Wie meet") of met de kolom "Gemeten door" in het Excel-sjabloon. In de fictieve testdata meet Kwaliteit het vochtgehalte S18.3.
- Een stap met velden van Kwaliteit: de operator vult zijn eigen velden in en rondt af. Daarna **wacht de batch of het lot op Kwaliteit** en kan nog niet verder. Het invoerscherm laat dat bij de stap zien ("Wacht op Kwaliteit").
- Kwaliteit werkt in het **invoerscherm op de lab-pc** (ook offline): bovenaan staat "Wacht op Kwaliteit", met per batch of lot wat nog gemeten moet worden. Kwaliteit vult de metingen in en kiest dan **Vrijgeven**, **Herbewerken** (terug naar deze of een eerdere stap, met reden) of **Afkeuren** (batch: keurresultaat NOK; lot: geblokkeerd). Vrijgeven kan pas als alle verplichte metingen er zijn. Pas na de vrijgave gaat de batch of het lot naar de volgende stap; na de laatste lotstap is het lot dan gereed.
- Kwaliteit heeft daarvoor nu ook een naam bij de invoer (D53) en een tegel "Invoerscherm" op de startpagina. Een melding voor Kwaliteit zodra iets op een meting wacht.
- Portaal Kwaliteit → Te beoordelen toont ook wat op een meting van Kwaliteit wacht; de teller in het menu telt dat mee.
- Database: migratie 0022 (wie meet per veld, keuring). Bestaande velden blijven "Productie"; er verandert niets tot de beheerder een veld op Kwaliteit zet. Zet een veld pas op Kwaliteit als de pc's de nieuwe versie hebben (het invoerscherm werkt zichzelf bij na herladen): een ouder invoerscherm laat de operator dat veld nog invullen, en die invoer weigert de server dan.
- API: nieuw `/keuringen` (lijst en besluit); `gemeten_door` bij de velden en de registratie, `keuring` bij de registratie. Bestaande aanroepen blijven werken.

## 0.36.0 — 21 november 2026 · #54
- Nieuw: **wandscherm voor één of enkele stappen**. Onderin het wandscherm staat "Stappen kiezen"; vink een of meer stappen aan en je ziet alleen hun planning en werk, op grotere kaarten met meer regels. De cijfers bovenin gaan dan over die stappen: geplande stappen afgerond, bezig en klaar om te starten.
- Het adres kun je op de tv als bladwijzer zetten, bijvoorbeeld `…/portaal/#/wandscherm/stappen/PS3,PS4`. Een tv met een schermaccount onthoudt de keuze, ook na opnieuw inloggen; `#/wandscherm/alle` zet hem terug naar de hele fabriek.
- Het wandscherm telt geplande stappen nu op dezelfde manier als Planning per stap, dus ook met herbewerkingen (#61).
- API: `GET /wandscherm?stappen=PS3,PS4`. Zonder `stappen` blijft alles gelijk.

## 0.35.0 — 21 november 2026 · #61
- Nieuw: **herbewerking met opdracht**, voor een batch (zolang hij niet in een lot zit) en voor een lot. Kwaliteit of de productiemanager besluit: welke batch of welk lot, terug naar welke stap die al gedaan is, en waarom. Dat kan bij de batch, in het lotpaspoort, en bij Te beoordelen als derde keurresultaat **Herbewerken** (alleen Kwaliteit).
- De batch of het lot staat daarna in het invoerscherm klaar in die stap, met het label "Herbewerking" en de reden. De operator start gewoon de stap; daarna doet de batch of het lot alle volgende stappen opnieuw. Andere stappen kunnen pas weer als de herbewerking gestart is. De planner kan de herbewerking inplannen.
- Operators en ploegleiders starten zelf geen herbewerking meer (de knop in het invoerscherm is weg). Een ouder invoerscherm dat nog zo'n herbewerking in de wachtrij heeft, wordt wel geaccepteerd; die staat dan in de lijst als "zonder opdracht gestart".
- **Herbewerkingen en afkeur** toont de lopende herbewerkingen met hun stand: nog te plannen, gepland (met de dag), bezig, klaar, gestopt (batch afgekeurd) of ingetrokken. Een herbewerking die nog niet gestart is, kun je intrekken (met reden). Wordt een batch afgekeurd, dan vervalt zijn open herbewerking.
- Nieuwe melding bij een nieuwe herbewerking, voor de ploegleider, de planner, Kwaliteit en de productiemanager.
- Nieuwe rol **productiemanager** (D57): ziet Productieanalyse, Kwaliteit en Planning, zet batches in beoordeling en maakt herbewerkingen aan; geen invoerscherm en geen keurresultaat. Demo-account `productiemanager1`.
- Database: migratie 0021 (tabel herbewerking, keurresultaat herbewerken). Er hoeft niemand iets te doen.
- API: nieuw `/herbewerkingen` (lijst met stand, aanmaken, intrekken, mogelijke stappen); bij de werkvoorraad per stap het veld `herbewerking`. Bestaande aanroepen blijven werken, ook `POST /lots/{lotnummer}/herbewerking` van oudere invoerschermen.
- Testdata: de herbewerkingen in de natte week hebben nu een opdracht van Kwaliteit; er staan twee lopende herbewerkingen klaar (een nog te plannen, een gepland).

## 0.34.0 — 21 november 2026 · #58
- Nieuw: naast **Periode** staat **Groeperen**: per dag, per week of per maand. Dat geldt voor de grafiek in het Kwaliteit-overzicht (afwijkingen; klik op een dag of maand voor de lijst eronder), voor Productie per week (beide grafieken en de tabel) en voor de tabel onderaan Doorlooptijden. Standaard blijft per week.
- Nieuw: periode **Afgelopen jaar**.
- Dagen, weken of maanden zonder gegevens staan nu ook in de grafiek en de tabel, met nul. Vroeger vielen ze weg, waardoor een stille week niet opviel.
- Doorlooptijden: "stap 1 tot 15" heet nu "eerste tot laatste batchstap", omdat elk product zijn eigen route heeft (D55).
- Schermtest Ploegoverdracht wacht nu op de kop van vandaag; op GitHub keek hij soms nog naar de vorige dag (de testrun van 0.33.0 faalde daardoor; de software zelf was in orde).
- API: de analyses samenvatting, doorlooptijden en productie kennen de parameter `per` (dag, week of maand). Zonder `per` blijft alles per week, zoals het was (D56).

## 0.33.0 — 21 november 2026 · #60 #62
- Nieuw: in **Productie per week** staat onder "Lots gereed per week" nu ook de grafiek **Batches gestart per week**.
- Nieuw: de **Ploegoverdracht** laat bovenaan zien hoeveel van de planning van die dag klaar is, bijvoorbeeld "28 / 32 geplande stappen afgerond, 2 bezig", met een balk. De planning is per dag, niet per ploeg; daarom staat dit getal één keer boven de ploegen. Een geplande stap die al op een eerdere dag is afgerond, telt ook mee.
- Foutoplossing: het **certificaat** hield nog geen rekening met de route en de grenzen per product (sinds 0.28.0 en 0.29.0). Bij een product dat een stap overslaat (PRD-C slaat PS17 over) stond het kenmerk uit die stap erop zonder meting, waardoor het lot "voldoet niet" kreeg en niet uit te geven was. Nu staan alleen kenmerken uit de route van het product erop, met de grenzen van dat product. Al uitgegeven certificaten blijven zoals ze waren.
- API: nieuw `GET /overdracht/plan?dag=…`. Bestaande aanroepen blijven gelijk.

## Zonder nieuwe versie (na 0.32.0)
- Schermtests: Chrome draait nu in de tijdzone van de fabriek (Europe/Amsterdam), net als de database. Op GitHub draaide Chrome in UTC; tussen middernacht en 01:00 (Nederlandse tijd) was "vandaag" in de browser dan een andere dag dan in de database, en faalden drie controles. De test van de browserdemo blijft in de tijdzone van de machine, want daarin is de demodatabase gebouwd. Aan de schermen zelf verandert niets: in de fabriek staan pc en server in dezelfde tijdzone.

## 0.32.0 — 20 november 2026 · #56 #57 #59
- Nieuw: in het **lotpaspoort** klik je bij een afwijking op het resultaat ("Buiten tolerantie" of "Buiten grens"). Onder de regel klapt de meting open: de waarde met de instelling, de grenzen die toen golden, wie het invoerde op welke pc, alle correcties met reden, en het keurresultaat van de batch (of de herbewerking van het lot). Nog een klik klapt hem weer dicht.
- Nieuw: bij de **regelkaarten** (overzicht en één kaart) staat uitleg op het scherm: wat een meting, specificatiegrens, regelgrens en signaal zijn, en de vier regels.
- Nieuw: in het **Kwaliteit-overzicht** klik je op een staaf van "Afwijkingen per week"; eronder staan dan de afwijkingen van die week, met batch, product, stap, veld en waarde. Werkt ook met het toetsenbord (Tab en Enter).
- API: nieuw `GET /lots/{lotnummer}/meting` met één meting uit het lotpaspoort, de versies, besluiten en herbewerkingen. Bestaande aanroepen blijven gelijk.

## 0.31.0 — 20 november 2026 · #73
- Nieuw: het **Excel-sjabloon** bij Beheer → Stappen en velden heeft een tweede blad **"Grenzen per product"**: per veld en product de onder- en bovengrens en de tolerantie (D55). Bij het inlezen zie je in de controle vooraf wat er nieuw is, wat wijzigt en wat weggaat.
  - Dit blad is de volledige lijst: haal je een regel weg, dan gelden voor dat product weer de grenzen van het veld. Een sjabloon zonder dit blad (van vóór deze versie) laat de grenzen per product zoals ze zijn.
  - Een nieuw veld krijgt pas bij opslaan een code. Grenzen per product voor dat veld lees je daarna in een tweede ronde in.
- Opgelost: bij het inlezen van het sjabloon hadden de labels "Fout" geen kleur.

## 0.30.0 — 20 november 2026 · #53
- Nieuw: **capaciteit per stap en product** (D55). Bij Planning → Capaciteit leg je per stap vast hoeveel batches (of lots) hij per dag aankan, voor alle producten of voor één product. Bijvoorbeeld PS1: 8 per dag, maar 3 van PRD-B.
  - Draaien er producten door elkaar, dan telt elk item voor zijn deel: 6 van PRD-A (max 8) en 1 van PRD-B (max 3) is 108 %.
  - Planning per stap toont hoe vol de stap is, per product, en waarschuwt boven de 100 %. In de stappenlijst staat dan het percentage. De batches die die dag starten volgens de weekplanning tellen mee in de eerste stap.
  - Het Dagoverzicht toont per stap het percentage; de weekplanning toont per dag welke stappen te vol zitten, met een link naar die stap.
  - Plannen boven de capaciteit kan nog steeds; je krijgt alleen een waarschuwing.
- Fictieve capaciteit in de testdata: PS1 8 batches per dag (PRD-B 3), PS9 6 batches, PS16 2 lots.
- Opgelost: getal- en datumvelden in de vensters van de portalen (zoals bij Afwijkende dagen) hadden geen opmaak en waren heel smal.
- Database: migratie 0020 voegt de tabel `capaciteit_stap` en de functies `capaciteit_stap_voor` en `stap_belasting` toe. Er hoeft niemand iets te doen.

## 0.29.0 — 20 november 2026 · #52
- Nieuw: **grenzen en tolerantie per product** (D55). Bij Beheer → Stappen en velden zet je met **Per product** voor één product eigen grenzen en tolerantie van een veld. De tabel toont ze onder de grenzen van het veld, bijvoorbeeld "PRD-C: 400 tot 460 kg". Kies je "Zelfde als het veld", dan vervallen ze weer.
  - Een nieuwe meting krijgt de grenzen van het product van de batch of het lot; eerdere metingen houden de grenzen van toen. Het invoerscherm toont het product bij de batch en kleurt de invoer naar de grenzen van dat product, ook zonder verbinding.
- Nieuw: **productkiezer** in het menu van Kwaliteit en Productieanalyse, bij de schermen die per product kunnen: overzicht, regelkaarten, afwijkingen, trend, herbewerkingen en afkeur, doorlooptijden, productie per week en correcties. "Alle producten" of één product; de keuze wordt op deze computer onthouden. Naast de periode staat welk product je ziet.
  - Trend en regelkaart tonen bij een gekozen product de grenzen van dat product. Met "Alle producten" en een veld met grenzen per product staat er geen Cpk en een uitleg ("kies een product").
  - Afwijkingen tonen het product in een eigen kolom als je alle producten bekijkt.
- Fictieve grenzen per product in de testdata: PRD-B heeft een krappere temperatuur in PS5 (±3 °C) en mag hoogstens 3,5 % vocht bevatten; PRD-C is zwaarder na PS9 (400 tot 460 kg).
- Database: migratie 0019 voegt de tabel `veld_product` en de functie `grenzen_van` toe, en onthoudt bij elke stapregistratie het product (bestaande registraties worden ingevuld). Er hoeft niemand iets te doen; oudere invoerschermen blijven werken (D18).
- Nog niet in het Excel-sjabloon: grenzen per product (#73).

## 0.28.0 — 20 november 2026 · #51
- Nieuw: **elk product heeft zijn eigen route** (D55): welke stappen het doorloopt en in welke volgorde. Stappen kunnen door producten gedeeld worden.
  - Planning → Producten toont per product de route ("Alle stappen" of bijvoorbeeld "15 stappen, zonder PS6, PS14 en PS17, eigen volgorde"). Met **Route wijzigen** haal je stappen weg, voeg je ze toe en zet je ze eerder of later. De lotstap blijft altijd in de route; eerst komen de batchstappen, dan de lotstap, dan de lotstappen.
  - Het invoerscherm, de werkvoorraad, het wandscherm en de planning volgen de route van het product van de batch. Een stap buiten de route kan niet worden gestart. De werkvoorraad toont het product bij elke batch.
  - Een lot bestaat uit 4 batches van hetzelfde product; het invoerscherm zegt het als je batches van verschillende producten kiest. Lotvoorstellen ook.
  - Planning: in de Batchroute zijn stappen buiten de route grijs gearceerd. Plan je toch een batch in zo'n stap, dan zie je "⚠ Deze stap hoort niet bij de route van PRD-C".
  - Productieanalyse: doorlooptijden en productie per week gebruiken de eerste en laatste stap van elk product.
- Fictieve routes in de testdata: PRD-A doet alle stappen, PRD-B slaat PS12 en PS13 over, PRD-C slaat PS6, PS14 en PS17 over en doet PS11 vóór PS10. Een product zonder eigen route doet alle stappen, net als batches zonder product.
- Database: migratie 0018 voegt de tabel `product_stap` en de routefuncties toe, en past de regels voor stappen, lots, werkvoorraad en planning aan. Bestaande producten krijgen geen route en doen dus alle stappen zoals voorheen; er hoeft niemand iets te doen. De API geeft het product en de route erbij; oudere invoerschermen negeren dat (D18).
- Opgelost: op het invoerscherm kon je niet klikken op de tegel van een stap waar iets bezig was. De tegel had dezelfde kenmerknaam als een knop die bezig is, en zulke klikken worden tegengehouden (tegen dubbele invoer). De schermtest controleert dit nu.
- Nog niet in de praktijk getest: echte routes van de pilothal (#2).

## 0.27.0 — 20 november 2026 · #49 #50
- Nieuw: **iedereen logt in met een eigen account** (D53). Wat je invoert, komt vast op jouw naam; naam kiezen is er alleen nog voor het oude gedeelde account "operator". Dat blijft werken tot de beheerder het uitzet, zodat de overstap zonder stilstand kan.
  - Beheer → Accounts: bij een nieuw account voor een operator of ploegleider kies je de naam bij de invoer, of je koppelt een bestaande naam uit de namenlijst. De lijst toont welke naam bij welk account hoort, en waarschuwt zolang het gedeelde account aan staat. Beheer → Operators toont welke namen een eigen account hebben.
  - Een ploegleider die voor het eerst inlogt zonder naam, krijgt automatisch een naam gelijk aan zijn gebruikersnaam.
  - Wissel van persoon op een pc: wat er nog in de wachtrij staat, gaat mee op de naam van wie het invoerde, als die de laatste 7 dagen op die pc heeft ingelogd. Anders weigert de server het met uitleg, en kan een ploegleider het in de wachtrij bekijken.
- Nieuw: **startpagina** (D54). Na het inloggen zie je tegels voor alles waar je account bij mag: Invoerscherm, Kwaliteit, Productieanalyse, Planning, Beheer en Wandscherm. Een operator gaat meteen door naar het invoerscherm. Vanaf de startpagina hoef je op het invoerscherm niet opnieuw in te loggen; op het invoerscherm brengt "Portalen" een ploegleider terug. Afmelden geldt voor beide.
- Het portaal Productie heet nu **Productieanalyse** (naam door Geert te bevestigen, #72).
- Testaccounts in de demo: operator.a en operator.b (eigen inlog), naast het oude gedeelde account operator. Het inlogscherm van een testomgeving toont ze.
- Database: migratie 0017 voegt toe dat een account gedeeld kan zijn en dat een naam bij een account hoort, plus de functies `operator_van_account` en `mag_invoeren_namens`. Bestaande gegevens blijven gelijk; het account "operator" wordt als gedeeld gemarkeerd. Oudere invoerschermen blijven werken: hun wachtrij wordt nog geaccepteerd (D18).
- Nog niet in de praktijk getest: een pc die offline is bij het begin van een dienst (nieuwe inlog kan dan niet), en de startpagina op een echte tablet (#33).

## Zonder nieuwe versie (na 0.26.1)
- Geerts lijst met 21 ideeën na de eerste demo verwerkt in de roadmap: nieuwe fase A2 (#49–#62, #64) en punten in F, G en Te besluiten (#55, #63, #65–#71). Punt 13 (trend per veld) zat in 0.26.1. Besluiten D53 (eigen inlog), D54 (één app met startpagina) en D55 (route per product). De pilotdatum schuift naar schatting twee weken (#70).

## 0.26.1 — 20 november 2026
- Kwaliteit → Trend per veld: de waarde onder de muis klopt weer. De grafiek rekende de muispositie uit ten opzichte van een icoontje in de legenda, waardoor altijd de laatste meting verscheen. In dezelfde uitleg staat nu "instelling" in plaats van "setting" (D51). De schermtest controleert dit nu.

## 0.26.0 — 20 november 2026
- Nieuw: **Planning waarschuwt als de vorige stap niet op tijd is** (D52). Plannen mag nog steeds; je ziet alleen een ⚠ met uitleg, zoals "PS1 is nog niet gepland", "PS1 is pas gepland op ma 23-11" of "PS1 stond op do 19-11 en is nog niet klaar".
  - Bij Toevoegen in Per stap staat wat je kunt plannen in drie groepen: "Staat klaar", "Komt op tijd klaar" en "⚠ Vorige stap niet op tijd". De melding na het toevoegen zegt erbij als er iets met waarschuwing tussen zit.
  - In de lijst per stap staat de waarschuwing bij het item, en in de stappenlijst links een ⚠ bij stappen met zo'n item.
- Nieuw, als **proef** om te vergelijken (#48): **Dagoverzicht** (alle 18 stappen van één dag onder elkaar) en **Batchroute** (per batch die nog niet in een lot zit: per stap ✓ klaar, ▶ bezig of de geplande dag, met ⚠ en een filter "Met waarschuwing"). Klik op een stap of een geplande dag om die te wijzigen.
- Database: migratie 0016 voegt de functie `planning_vorige_stap` toe; er verandert niets aan bestaande gegevens. De API geeft bij geplande items en bij kandidaten een veld `vorige` mee; oudere invoerschermen negeren dat.

## Zonder nieuwe versie (na 0.25.0)
- Roadmap #11: verwijst naar het laptoppakket van de nieuwste versie in plaats van 0.23.0.
- Schermtest portaal: de controle "menu weer dicht na kiezen" wacht nu tot het menu opnieuw getekend is (faalde op GitHub doordat hij te vroeg keek).

## 0.25.0 — 20 november 2026 · #44
- Nieuw: **Ongedaan maken.** Na het uitzetten van een veld, grondstof, operator, ploeg, oorzaak van stilstand of pc staat in de melding een knop "Ongedaan maken" (6 seconden, langer zolang de muis erop staat). Velden en grondstoffen uitzetten vraagt daarom niet meer vooraf om bevestiging. Accounts uitzetten blijft wel vooraf bevestigen, net als alles wat daarna vastligt (D50).
- Nieuw: op een smal scherm of tablet staat het menu van de portalen dicht achter de knop "Menu", met de naam van het scherm waar je bent. De inhoud staat meteen bovenaan; Meldingen blijven altijd zichtbaar.
- De UI/UX-review is hiermee verwerkt (#41–#44). Nog niet in de praktijk getest: het menu en de knoppen op een echte tablet (#33).

## 0.24.1 — 20 november 2026 · #43
- Vaste woorden (D51): "Instelling" in plaats van "Setting" in het invoerscherm, de afwijkingen, het lotpaspoort en Beheer. In de database en de API blijft het `setting`.
- Foutmeldingen staan nu direct onder het veld, met ⚠ en een uitleg hoe je het oplost ("Vul een getal in, bijvoorbeeld 86,5"). Ze verschijnen pas als je de rij verlaat, niet tijdens het typen; de markering binnen of buiten tolerantie blijft wel direct zichtbaar (D50). Onderin staat ook waarom "Stap afronden" nog niet kan.
- Statuskleuren met één betekenis: "In beoordeling" is geel (wacht op Kwaliteit) in plaats van oranje, en "Nu stil" in Productie → Stilstand is rood, zoals in het invoerscherm en op het wandscherm.
- Tabellen: kolommen met alleen getallen (ook met eenheid of duur, zoals "2 u 51") staan rechts uitgelijnd, de kop erboven ook.
- Knoppen in de portalen: alle gewone knoppen hebben dezelfde rand; alleen de hoofdknop is gevuld.
- Stappen zonder werk zijn rustiger (in het invoerscherm en in Productie → Werkvoorraad), zodat stappen met werk opvallen.

## 0.24.0 — 20 november 2026 · #42
- Nieuw: één gedeeld bestand met alle kleuren, afstanden, tekstgroottes en rondingen (`gedeeld/tokens.css`) voor invoerscherm en portalen. Beide apps gebruiken alleen nog die waarden; afstanden liggen op een raster van 4 en 8 px. Kleine verschillen tussen de apps (twee grijzen voor randen) zijn weg.
- Knoppen die iets versturen zijn meteen niet nogmaals te klikken tot het antwoord er is; duurt het langer dan 0,4 s, dan verschijnt een draaiend rondje. Zo kan een dubbele klik geen dubbele invoer meer geven.
- Knoppen in de portalen zijn minstens 44 px hoog; kleine knoppen (zoals "Naar Excel" en de pijltjes in Planning) zijn 36 px om te zien, maar hun klikzone is 44 px. Menu-items in de portalen zijn ook 44 px hoog.
- De tekstgrootte volgt nu de instelling van de browser (bij de standaardinstelling blijft alles even groot). Titels in de portalen zijn iets kleiner (24 px), volgens de vaste tekstschaal.

## 0.23.2 — 20 november 2026 · #41
Eerste versie uit de UI/UX-review van 0.23.1. Alle schermen zijn nagelopen tegen de richtlijnen in het Claude-project; wat eruit volgde staat als #41–#44 in de roadmap, de bewuste afwijkingen in D50 en de vaste woorden in D51. Nieuwe roadmappunten voor later: talenkeuze (#45), donkere modus (#46) en invoer via telefoon of tablet (#47).
- Grafieken beter leesbaar: oranje, grijs en de rand van "Gepland" halen nu minstens 3 : 1 op wit. "Buiten grens" en "Storing" zijn rood met witte strepen, zodat ze ook zonder kleurenzien te onderscheiden zijn van oranje; "Gepland" is een open staaf. Afwijkingen per week toont het totaal boven elke staaf.
- Invoervelden in Planning → Capaciteit en Beheer → Bedrijfsgegevens, en het tekstvak van de ploegoverdracht, hebben dezelfde duidelijke rand als de andere velden. Stille knoppen hebben een donkerdere rand.
- Wandscherm: stappen zonder werk zijn rustig maar weer leesbaar (geen doorzichtigheid meer).
- Beheer → Stappen en velden: de knop "Sjabloon inlezen" staat recht.

## Zonder nieuwe versie (na 0.23.0)
- Handleiding van het laptoppakket noemt nu ook Portaal Planning en het wandscherm. Overbodige notitie `gedeeld/README.md` weggehaald (de README beschrijft de map al).
- Documenten opnieuw ingedeeld naar verleden, heden en toekomst (D48): de stand staat nu bovenaan de README (`NOTES.md` vervalt), de wishlist is opgegaan in de roadmap (`WISHLIST.md` vervalt), en de changelog noemt achter elke versie de nummers van de gebouwde punten. Nieuw roadmappunt #40: releases op GitHub weer laten werken.
- Releases op GitHub (#40): de workflow zet eerst de tag met git en maakt daarna de release, gaat na een mislukte versie door met de volgende en meldt aan het eind welke versies niet lukten. Hij gebruikt de eigen sleutel `RELEASE_TOKEN` als die als secret is ingesteld: de ingebouwde sleutel van GitHub mag geen tag zetten op een versie waarin de workflowbestanden anders zijn dan nu. Met die sleutel zijn de releases 0.21.1 tot en met 0.23.0 alsnog gemaakt.

## 0.23.1 — 20 november 2026
- **Opgelost:** de browserdemo startte niet meer ("File is corrupted"). De demo haalt de database nu in delen van hoogstens 4 MB op, controleert lengte en controlesom en pakt hem zelf uit; ook het pakket van de uitbreiding pgcrypto wordt eerst gecontroleerd. Lukt het toch niet, dan noemt de melding welke stap misging (downloaden, uitbreiding, openen of starten).
- Nieuw op GitHub: bij elke release hangt het laptoppakket voor Windows als bijlage (`batch-gui-laptop-<versie>-windows.zip`, onder "Assets"). De workflow Laptoppakket bouwt het na elke release, en heeft de pakketten van eerdere versies vanaf 0.7.0 alsnog gemaakt, behalve 0.14.0 en 0.15.0 (D49).

## 0.23.0 — 20 november 2026 · #39
- Nieuw: per veld het **aantal decimalen** (0 tot en met 6) in Beheer → Stappen en velden en in het Excel-sjabloon (kolom Decimalen). Het invoerscherm, het lotpaspoort, de afwijkingen, het certificaat en de regelkaart tonen de waarden dan met precies zoveel cijfers achter de komma; gemiddelde en spreiding op de regelkaart met één cijfer meer. Leeg = zoals voorheen. De opgeslagen meetwaarde verandert niet. In de fictieve configuratie hebben temperaturen 1 decimaal, druk en vochtgehalte 2 en het toerental 0.
- Een sjabloon zonder kolom Decimalen (van vóór deze versie) laat de decimalen ongemoeid.
- **Opgelost:** een 0 werd door de server soms als leeg opgeslagen, bijvoorbeeld een setting van 0, een ondergrens van 0 of decimalen 0. Elke 0 blijft nu een 0.
- Beheer → Server: actieve testaccounts met wachtwoord "demo" staan nu als opmerking onder de status en tellen niet meer als waarschuwing; met testdata blijft de status "In orde".
- Technisch: database-update 15 (`0015_decimalen`) wordt bij de start automatisch uitgevoerd.

## 0.22.2 — 20 november 2026 · #38
- Inlogpogingen worden 90 dagen bewaard. Oudere ruimt het onderhoud op: op de server de back-up (elk uur), op de laptop het opstarten. Het onderhoudslogboek in Beheer → Server noemt hoeveel er zijn opgeruimd.
- Technisch: database-update 14 (`0014_opruimen`) met de functie `ruim_inlogpogingen_op()`; alleen het onderhoud kan die aanroepen, de applicatie niet.

## 0.22.1 — 20 november 2026 · #37
- De startpagina (`/`) noemt "Testomgeving met fictieve gegevens" en de testaccounts alleen nog als die accounts er echt zijn. In een lege fabriek of een echte installatie staan alleen de applicaties en het versienummer.
- Beheer → Server waarschuwt als er testaccounts met wachtwoord "demo" actief zijn. Met testdata is dat normaal; in een echte installatie zet je ze uit.
- De startpagina noemt nu ook Planning, het wandscherm en de testaccounts planner1 en scherm1.

## 0.22.0 — 19 november 2026 · #35
- Nieuw in Beheer → Stappen en velden: **Sjabloon downloaden** geeft een Excel-bestand met alle velden van alle stappen (ook uitgezette). Daarin kun je velden aanpassen en nieuwe velden toevoegen (Code leeg laten).
- **Sjabloon inlezen** controleert het bestand eerst: per regel zie je of het een nieuw veld, een wijziging (met oud en nieuw) of ongewijzigd is, en welke regels een fout hebben. Er wordt pas iets opgeslagen als je op "wijzigingen opslaan" klikt, en alleen als geen enkele regel een fout heeft. Alles komt in het logboek.
- Een veld verandert niet van stap of soort via het sjabloon, en velden die niet in het bestand staan blijven zoals ze zijn. Nieuwe velden krijgen de volgende vrije code, zoals altijd.
- Technisch: geen database-update. De controle gebruikt de echte databaseregels in een transactie die wordt teruggedraaid (D46).

## 0.21.1 — 19 november 2026 · #27
- Voor IT: `migreer.mjs` maakt vóór een database-update eerst een back-up (`batchgui_<datum_tijd>_voor-migratie-<nummer>.dump`) als er een back-upmap is ingesteld. Mislukt die back-up, dan verandert er niets.
- Het draaiboek voor de fabrieksserver (`docs/SERVER.md`) is bijgewerkt tot deze versie, met de klok en tijdzone, de inlogbeveiliging en de beveiligingskoppen.
- De schermtests in Chrome (invoerscherm, alle portalen en de browserdemo) draaien nu ook automatisch op GitHub (`tests/test_schermen.sh`). Twee tests wachten nu tot het scherm klaar is in plaats van te snel te tellen.

## 0.21.0 — 19 november 2026 · #28
- Na 5 verkeerde wachtwoorden voor dezelfde gebruikersnaam binnen 15 minuten moet je 1 minuut wachten. Het scherm zegt hoe lang.
- Elke inlogpoging wordt vastgelegd (gebruikersnaam, pc, gelukt of niet; nooit het wachtwoord). Beheer → Server waarschuwt bij 20 of meer mislukte pogingen in 24 uur.
- Hoofdletters in de gebruikersnaam tellen niet meer mee: "Kwaliteit1" is hetzelfde account als "kwaliteit1".
- Nieuwe en opnieuw ingestelde wachtwoorden worden sterker versleuteld. Bestaande wachtwoorden blijven werken.
- De server stuurt beveiligingskoppen mee: pagina's laden alleen scripts en gegevens van de eigen server en kunnen niet in een andere site worden ingebed.
- Technisch: database-update 13 (`0013_inloggen`) wordt bij de start automatisch uitgevoerd (D45).

## 0.20.2 — 19 november 2026 · #29
- Een regelkaart met minder dan 20 metingen staat als "voorlopig": de grenzen en signalen zijn dan een eerste indruk en er staat geen Cpk. In het overzicht staat "nog te weinig metingen" in plaats van een Cpk.
- Lijsten die op hun maximale lengte zitten, zeggen dat nu: afwijkingen (500), trend per veld (5000), grondstoffen terugzoeken (1000), logboek (300) en meldingen (200). Ook in de Excel-export staan dan alleen die regels.
- De trend per veld toont bij heel veel metingen de nieuwste 5000 (eerst waren het de oudste).

## 0.20.1 — 19 november 2026 · #25, #26
- De tijdzone staat vast op die van de fabriek (Europe/Amsterdam). Ploegen, "vandaag" en de weekindeling volgden de tijdzone van de computer waarop de database draait; op een server met UTC schoven de ploegen een of twee uur.
- De nachtploeg rond de wisseling van zomer- en wintertijd klopt. In de nacht van de wintertijd duurt hij 9 uur (05:30 hoorde eerst bij geen enkele ploeg), in de nacht van de zomertijd 7 uur (eerst overlapte hij een uur met de ochtendploeg).
- De periodekeuze in de portalen (bijvoorbeeld "laatste 7 dagen") gaf tussen middernacht en 01:00 of 02:00 een dag te vroeg als begin.
- Technisch: database-update 12 (`0012_tijdzone`) wordt bij de start automatisch uitgevoerd; de opgeslagen tijden veranderen niet (D44).

## 0.20.0 — 19 november 2026 · #23, #24
- Wat offline is ingevoerd, krijgt nu het moment van invoer op de pc in plaats van het moment van versturen. Dat geldt voor het starten en afronden van een stap, meetwaarden en grondstoffen. Doorlooptijden, wachttijden en ploegcijfers kloppen daardoor ook na een periode zonder verbinding.
- Loopt de klok van een pc voor of achter, dan wordt dat gecorrigeerd. Een moment in de toekomst, of van meer dan 7 dagen geleden, wordt de servertijd. Een stap start nooit vóór het afronden van de vorige, en wordt nooit afgerond vóór hij gestart is.
- De wachtrij onthoudt wie iets invoerde. Logt operator A uit terwijl er nog acties wachten en logt B in, dan blijft het werk van A op naam van A. Het wachtrijscherm toont per actie de naam.
- Afmelden met wachtende acties vraagt eerst om bevestiging. De browser wordt gevraagd de wachtrij niet op te ruimen bij weinig schijfruimte.
- Technisch: database-update 11 (`0011_apparaattijd`) wordt bij de start automatisch uitgevoerd. Het moment van aankomst op de server wordt apart bewaard (leeg bij oudere regels). Oudere invoerschermen blijven werken: zonder de nieuwe gegevens geldt de servertijd, zoals voorheen (D18, D43).

## Zonder nieuwe versie (na 0.19.0)
- Werkafspraken: de skillpakketten coding-skills, data en claude-for-manufacturing horen bij het project (D40).
- Documenten opnieuw ingedeeld: elk onderwerp op één plek (D41). README begint met "Waar vind je wat"; open punten en praktijktests staan alleen nog in de wishlist; de notities tonen alleen de stand van nu. De adviezen uit de doorlichting van 19-11-2026 staan als #23–#33 in de wishlist.
- Roadmap toegevoegd (`ROADMAP.md`, D42): fasen A tot en met G met poorten en een globale planning tot na de pilot. Nieuwe wishlistpunten #35 (velden importeren uit Excel) en #36 (training en handleiding).
- Schermtests portaal en grondstoffen bijgewerkt; de browserdemo maakt zijn database opnieuw als schema of testdata nieuwer is.

## 0.19.0 — 19 november 2026 · #20
- Nieuw: boven elke tabel in de portalen staat de knop "Naar Excel". Die maakt direct een Excel-bestand (.xlsx) van de tabel zoals je hem ziet, met de kop van de pagina en de datum in de bestandsnaam.
- Aantallen en meetwaarden worden echte getallen in Excel (ook met een komma als decimaalteken), zodat je er meteen mee kunt rekenen of filteren. De kopregel staat vast en heeft een filter. Knoppen en lege kolommen gaan niet mee.
- Technisch: geen database-update en geen API-wijziging; het bestand wordt in de browser gemaakt en werkt dus ook offline (D39).

## 0.18.0 — 19 november 2026 · #19
- Nieuw: Portaal Kwaliteit → Regelkaarten. Het overzicht laat per veld zien hoeveel metingen en signalen er in de periode zijn, en hoeveel marge er is tot de specificatie (Cpk). Velden met signalen staan bovenaan.
- Per veld een regelkaart met de metingen, het gemiddelde, de regelgrenzen (3 sigma) en de zones van 1 en 2 sigma. Bij een procesparameter tekent de kaart het verschil tussen gemeten en setting; bij andere velden de gemeten waarde, met de specificatie erbij.
- Een signaal (rood ruitje) volgt de vier Western Electric-regels: één punt buiten 3 sigma; 2 van 3 punten buiten 2 sigma; 4 van 5 punten buiten 1 sigma; 8 punten op rij aan dezelfde kant. Een signaal betekent dat het proces verandert, vaak al vóórdat er een afwijking is. Onder de kaart staat een lijst met de signalen.
- Technisch: geen database-update; de berekening zit in de API (`api/src/regelkaart.ts`, met eigen tests).

## 0.17.0 — 19 november 2026 · #18
- Nieuw: certificaat per lot (analysecertificaat voor de klant). In het lotpaspoort staat "Certificaat". Daar zie je per kenmerk de specificatie, het resultaat (bij batchkenmerken van laag tot hoog, met het gemiddelde over de 4 batches) en of het lot voldoet. Ook staan erop: de batches, het product en de grondstofpartijen, en de verklaring van het bedrijf.
- Kwaliteit geeft het certificaat uit met "Uitgeven". Dat kan alleen als het lot gereed is, alle kenmerken gemeten zijn en binnen de specificatie vallen, en geen batch is afgekeurd. Het certificaat krijgt een volgnummer en wordt bewaard zoals het is uitgegeven, zodat een herdruk precies gelijk is. Tot het uitgeven staat er "CONCEPT" op.
- Afdrukken of als pdf bewaren gaat via de browser; er komt alleen het certificaat op papier.
- Nieuw in Portaal Beheer: bij elk veld kies je of het op het certificaat komt. Onder "Bedrijfsgegevens" stel je de bedrijfsnaam, het adres en de verklaring in. De fictieve configuratie zet druk (S3.3), toerental (S7.3), gewicht (S17.2, S18.2) en vochtgehalte (S18.3) op het certificaat.
- Technisch: database-update 10 (`0010_certificaat`).

## 0.16.0 — 19 november 2026 · #17
- Nieuw: capaciteit in de planning. In Portaal Planning → Capaciteit leg je per weekdag vast hoeveel batches de fabriek aankan. Daarnaast kun je afwijkende dagen vastleggen met een reden, zoals een feestdag of onderhoud.
- In de weekplanning staat per dag hoe vol hij is ("4 / 6" met een balk). Een dag met meer batches dan de capaciteit wordt geel met ⚠. Bovenaan zie je hoeveel ruimte er deze week nog is.
- Plannen boven de capaciteit kan nog steeds. Het scherm vraagt dan eerst of je het zeker weet, en meldt het daarna nog eens.
- Fictieve capaciteit: 6 batches per dag. In de testdata heeft een dag over drie dagen een lagere capaciteit (onderhoud) en is die dag te vol gepland.
- Technisch: database-update 9 (`0009_capaciteit`).

## 0.15.1 — 19 november 2026
- Opgelost: het laptoppakket startte sinds 0.14.0 niet bij de eerste start met testdata. Bij het verschuiven van de testdata naar vandaag lag het einde van een stilstand even vóór het begin. Nu schuiven alle tijden van een tabel tegelijk. De browserdemo had hetzelfde probleem.

## 0.15.0 — 19 november 2026 · #5
- Nieuw: etiketten met barcode (Code 128). In Portaal Planning staat bij elke dag "Etiketten" voor de geplande batches. In het lotpaspoort staat "Etiket" voor het lot. In het invoerscherm staat in elke registratie "Etiket printen".
- Twee formaten: een etiketprinter (100 × 50 mm, één etiket per pagina) of een A4-vel met 3 × 7 etiketten (63,5 × 38,1 mm). Afdrukken gaat via de browser, zonder extra software. Het invoerscherm onthoudt per pc welk formaat je gebruikt.
- Nieuw: scannen met een gewone handscanner (die werkt als toetsenbord). In een stap opent een scan de batch als die al bezig is, of start hem als hij klaarstaat. In de lot-stap vinkt een scan de batch aan. Op andere schermen zoekt een scan de batch of het lot op. Ook een partijnummer van een grondstof kun je in het invoerveld scannen.
- Verbeterd: een fout in de schermtest van het invoerscherm (0.14.0) is hersteld.

## 0.14.0 — 19 november 2026 · #16
- Nieuw: stilstand melden. In het invoerscherm staat bij elke stap "Stilstand melden": kies de oorzaak (storing, wachten, gepland of overig) en eventueel een toelichting. Een rode balk laat zien dat de stap stilligt, tot iemand op "Stilstand beëindigen" drukt. Dat werkt ook zonder verbinding.
- Bij een storing krijgt de ploegleider een melding. Op het wandscherm wordt de stap rood met ⛔.
- Nieuw: Portaal Productie → Stilstand. Je ziet wat nu stilligt, de stilstand per stap en per oorzaak, en de beschikbaarheid per stap. Daarnaast de kwaliteit: het deel van de gestarte batches dat niet is afgekeurd. Samen is dat het begin van OEE. Voor de prestatie (snelheid) zijn nog normtijden per stap nodig.
- Nieuw: Portaal Beheer → Oorzaken van stilstand. Een geplande oorzaak (omstellen, schoonmaken, onderhoud) telt niet mee als verlies.
- De testdata bevat fictieve stilstand: dagelijks schoonmaken, wekelijks onderhoud, en storingen (PS7 vaker). In PS7 loopt nu een storing.
- Technisch: database-update 8 (`0008_stilstand`).

## 0.13.0 — 19 november 2026 · #15
- Nieuw: meldingen. De database maakt zelf een melding als iemand iets moet weten:
  - een waarde buiten de grens (ook na een correctie): naar ploegleider en Kwaliteit;
  - een batch in beoordeling: naar ploegleider en Kwaliteit;
  - een keurresultaat: OK naar de ploegleider, NOK naar ploegleider en planner;
  - een lot dat afwijkt van het lotvoorstel: naar de planner.
- In de portalen staat "Meldingen" bovenaan het menu, met het aantal ongelezen. Een nieuwe melding verschijnt ook even onderin beeld. Met "Bekijken" open je de batch of het lot.
- In het invoerscherm ziet de ploegleider de meldingen onder "Meldingen" in de bovenbalk (alleen met verbinding).
- Gelezen is per persoon. Meldingen ouder dan 30 dagen verdwijnen uit de lijst (ze blijven wel bewaard).
- Meldingen gaan niet per mail of Teams: het platform werkt zonder internet (D33).
- Technisch: database-update 7 (`0007_meldingen`).

## 0.12.0 — 19 november 2026 · #14
- Nieuw: ploegoverdracht. In het invoerscherm staat onder "Overdracht" wat deze ploeg tot nu toe heeft gedaan: afgeronde stappen per stap, gestarte batches, lots, afwijkingen en wat nog open staat. Daar schrijf je de bijzonderheden van de ploeg en de aandachtspunten voor de volgende ploeg. Dat werkt ook zonder verbinding.
- Nieuw: bovenaan het stappenoverzicht staat de overdracht van de vorige ploeg, met de aandachtspunten vet. Met "Gelezen" klap je hem op deze pc in.
- Nieuw: Portaal Productie → Ploegoverdracht. Per dag de drie ploegen met hun cijfers, overdrachten en wat open bleef aan het eind.
- Nieuw: Portaal Beheer → Ploegen. Begin- en eindtijd en naam per ploeg. Een nachtploeg hoort bij de dag waarop hij begint.
- Een overdracht is na opslaan niet meer te wijzigen; schrijf een aanvulling.
- Fictieve ploegen: ochtend 06–14, middag 14–22, nacht 22–06. In de testdata schrijft ongeveer driekwart van de ploegen een overdracht.
- Technisch: database-update 6 (`0006_ploegoverdracht`).

## 0.11.0 — 19 november 2026 · #13
- Nieuw: grondstoffen per batch. In een stap voert de operator per grondstof het partijnummer van de leverancier in, en eventueel de hoeveelheid. Een verplichte grondstof moet zijn ingevuld voordat de stap kan worden afgerond. Een ploegleider kan een partijnummer achteraf corrigeren; het origineel blijft bewaard.
- Nieuw: Portaal Kwaliteit → Grondstoffen terugzoeken. Zoek op (een deel van) een partijnummer en zie in welke batches en lots die partij zit. Zonder zoekterm: de laatst gebruikte partijen.
- Nieuw: het lotpaspoort toont welke grondstofpartijen in het lot en zijn batches zitten.
- Nieuw: Portaal Beheer → Grondstoffen. Grondstoffen toevoegen, wijzigen of uitzetten, en per stap kiezen of de grondstof verplicht is of mag.
- De fictieve configuratie heeft drie grondstoffen: GS-A in PS1 en GS-B in PS3 (verplicht), HS-C in PS9 (mag). De testdata wisselt ongeveer elke 4 dagen van partij.
- Let op: een ouder invoerscherm (van vóór 0.11.0) kan geen grondstoffen invoeren. Werk alle pc's bij voordat je een grondstof verplicht maakt in een stap die al in gebruik is.
- Technisch: database-update 5 (`0005_grondstoffen`).

## 0.10.0 — 19 november 2026 · #12
- Nieuw: wandscherm voor een tv in de hal (`/portaal/#/wandscherm`). Per stap zie je wat bezig is (▶ blauw), wat klaarstaat (● wit) en wat gepland is maar nog niet klaar (○ grijs), in de volgorde van de planner. Een gele rand met ⚠ betekent: wacht of loopt langer dan normaal (langer dan 90% van de keren in de laatste 30 dagen). Bovenaan: batches gestart tegenover gepland, lots gereed en batches in beoordeling.
- Het wandscherm ververst elke 30 seconden. Valt de verbinding weg, dan blijft de laatste stand staan met de melding "Geen verbinding sinds …".
- Per hal: `#/wandscherm/Hal 1` toont alleen de stappen van de pc's in die hal.
- Nieuw: rol "Wandscherm" voor een account dat alleen het wandscherm mag zien (testaccount `scherm1`). De tv hoeft zo niet op naam van een persoon ingelogd te zijn. Het blijft 30 dagen ingelogd; zet je het account uit in Portaal Beheer, dan stopt het scherm meteen.
- Iedereen met een persoonlijk account opent het wandscherm via de link onder in het menu.
- Technisch: database-update 4 (`0004_wandscherm`): de nieuwe rol.

## 0.9.0 — 19 november 2026 · #4
- Nieuw: Portaal Planning voor de planner (account `planner1` in de testdata).
  - Per week: batches plannen per dag, met product en opmerking. Het systeem geeft de batchnummers uit (doornummeren per jaar). Volgorde op de dag aanpassen, verschuiven naar een andere dag, of laten vervallen met een reden. Geplande batches die niet op tijd gestart zijn, staan bovenaan.
  - Per stap: per dag en per stap welke batches of lots er gedaan moeten worden, in volgorde, met een opmerking voor de operator. Je ziet meteen wat gedaan, bezig of nog te doen is.
  - Lotvoorstellen: de planner stelt voor welke 4 batches samen een lot worden.
  - Producten: lijst van producten of recepten om bij een batch te kiezen.
- Nieuw in het invoerscherm:
  - Bovenaan elke stap "Gepland voor vandaag", in volgorde. Geplande batches staan ook bovenaan bij "Klaar om te starten".
  - In de eerste stap start de operator een geplande batch met één druk op Start. Een ongeplande batch aanmaken kan nog steeds, als uitzondering; de planner ziet die als "niet gepland".
  - Bij het samenstellen van een lot staan de lotvoorstellen bovenaan; "Dit voorstel kiezen" vinkt de 4 batches aan. Kies je een andere samenstelling, dan vraagt het scherm om een reden.
- Verbeterd: de ploegleider kan de planning bekijken (niet wijzigen).
- Verbeterd: "batches gestart" in de analyses telt vanaf de eerste stap, niet vanaf het plannen.
- Let op: een ouder invoerscherm dat een lot samenstelt dat afwijkt van een lotvoorstel, krijgt de melding dat er een reden nodig is. Werk die pc bij en stel het lot opnieuw samen.
- Technisch: database-update 3 (`0003_planning`): producten, planning per batch, lotvoorstellen en dagplanning per stap. Wordt bij de start automatisch uitgevoerd; bestaande gegevens blijven staan.
- Technisch: de fictieve testdata bevat nu planning (ca. 95% gepland, 5% ongepland, lotvoorstellen met af en toe een afwijking, planning voor de komende werkdagen). De testdata eindigt nu precies op het laatste moment van invoer, zodat het verschuiven naar vandaag klopt.

## 0.8.0 — 19 november 2026
- Nieuw: eerste beheerder. Begin je zonder testaccounts (lege fabriek, of een nieuwe server), dan vraagt het zwarte venster om een gebruikersnaam en wachtwoord voor de eerste beheerder.
- Nieuw: noodsleutel voor een vergeten wachtwoord. `BEHEERDER HERSTELLEN.bat` op de laptop (op de server: `node tools/beheerder.mjs`) geeft een beheerder een nieuw wachtwoord of maakt een nieuwe aan. Dat kan alleen op de computer zelf en komt in het logboek.
- Verbeterd: `LEGE FABRIEK.bat` begint echt leeg, zonder de bekende testaccounts met wachtwoord `demo`. De fictieve testdata houdt die accounts.
- Technisch: de testaccounts staan in een eigen bestand (`db/seed_accounts_demo.sql`), los van de configuratie (`db/seed_config.sql`).

## 0.7.1 — 19 november 2026
- Opgelost: op Windows bleef de eerste start hangen op "Eerste keer: database aanmaken …". De database was wel gestart, maar het startscript bleef wachten op een uitvoerverbinding die de database openhield.

## 0.7.0 — 19 november 2026
- Nieuw: het laptoppakket is een complete proof of concept. Node.js en PostgreSQL zitten erin: uitpakken, `START.bat` dubbelklikken, klaar. Niets installeren, geen beheerdersrechten, geen wachtwoord.
- Nieuw: bij elke start eerst een back-up (laatste 5 blijven bewaard). Terugzetten met `BACKUP TERUGZETTEN.bat`.
- Nieuw: `LEGE FABRIEK.bat` om met alleen de configuratie te beginnen en je eigen stappen en velden in te richten.
- Verbeterd: bij stoppen (Ctrl+C of venster sluiten) wordt de database netjes afgesloten. Na een harde stop pakt de volgende start de draaiende database gewoon op.
- Verbeterd: Beheer → Server geeft op de laptop geen onterechte waarschuwingen meer over uurlijkse back-ups en hersteltests.
- Verbeterd: waarschuwing als het pakket in OneDrive staat.
- Technisch: het pakket heet nu `batch-gui-laptop-<versie>-windows.zip`. De vingerafdrukken van Node.js en de Visual C++-runtime worden bij het bouwen gecontroleerd. GitHub test het pakket (Linux-variant) bij elke push.

## 0.6.0 — 18 november 2026 · #1
- Nieuw: advies voor de fabrieksserver (apart document) en een draaiboek voor IT in `docs/SERVER.md`: installeren op Windows Server of Ubuntu, als service, back-ups, updates en herstel.
- Nieuw: serverpakket `batch-gui-server-<versie>.zip` met de applicatie, de beheertools en voorbeeldbestanden voor de Windows-service en de instellingen.
- Nieuw: back-ups met `tools/backup.mjs`. Bewaart 48 uur elk uur, 30 dagen één per dag en 12 maanden één per maand, en ruimt de rest op.
- Nieuw: hersteltest met `tools/herstel.mjs --controle` en echt herstel met `tools/herstel.mjs <bestand>`. De huidige database blijft daarbij bewaard en komt terug als het herstel mislukt.
- Nieuw: database-updates met versienummer (`tools/migreer.mjs`, `db/migraties/`). Een nieuwe versie van de applicatie start niet op een database die nog niet is bijgewerkt.
- Nieuw: Portaal Beheer → Server met de versie, de laatste back-up en hersteltest, en een waarschuwing als een back-up ouder is dan 2 uur of mislukt.
- Nieuw: https met een certificaat van IT.
- Verbeterd: de applicatie werkt in de database met een eigen gebruiker die gegevens kan invoeren maar niets kan verwijderen of de opbouw kan wijzigen.
- Verbeterd: `/gezondheid` meldt ook of de database bereikbaar is (503 als dat niet zo is).
- Verbeterd: het laptoppakket werkt een bestaande database bij een nieuwe versie zelf bij; je gegevens blijven staan. Aanbevolen: Node.js 26 LTS en PostgreSQL 18.
- Verbeterd: `herstel.mjs` controleert vooraf of `pg_restore` bij de versie van de server past, en legt uit wat te doen als dat niet zo is.
- Technisch: de tests op GitHub draaien op PostgreSQL 18 en Node.js 22 en 26, met de beperkte databasegebruiker, en controleren de database-updates en de beheertools.

## 0.5.1 — 18 november 2026
- Technisch: werkafspraken overgenomen uit de andere projecten: `CLAUDE.md`, `NOTES.md`, `DECISIONS.md` (D1–D20) en `WISHLIST.md`.
- Technisch: bij elke push draaien op GitHub automatisch de databaseregels, de API-tests en de controle en bouw van de schermen.
- Technisch: voor elke nieuwe versie maakt GitHub automatisch een tag en een release met de tekst uit deze changelog.
- Verbeterd: de handleiding in het laptoppakket heet nu `README.md`.

## 0.5.0 — 18 november 2026
- Nieuw: laptoppakket. Met `START.bat` maak je de database aan, laad je 90 dagen fictieve productie (tot vandaag) en start je alles op http://localhost:3000/.
- Nieuw: browserdemo. Het hele platform draait in de browser, zonder server, als privépagina. Invoerscherm en portalen ook naast elkaar.
- Nieuw: startpagina met links naar invoerscherm, portalen en API-documentatie.
- Nieuw: versienummer zichtbaar op de startpagina en in de portalen.
- Opgelost: de server vond de schermen niet op Windows.

## 0.4.0 — 18 november 2026
- Nieuw: Portaal Beheer: stappen en velden, accounts, operators, pc's met hun stappen, logboek van elke wijziging.
- Nieuw: Portaal Productie: werkvoorraad, doorlooptijden, productie per week, correcties.
- Nieuw: Portaal Kwaliteit: overzicht, te beoordelen (OK/NOK), lotpaspoort, afwijkingen, trend per veld, herbewerkingen en afkeur.
- Nieuw: een ploegleider of Kwaliteit zet een batch in beoordeling; alleen Kwaliteit keurt. Bij NOK worden open stappen afgebroken.
- Nieuw: generator voor fictieve testdata met ingebouwde patronen.

## 0.3.0 — november 2026
- Nieuw: lot samenstellen in PS16 (4 batches, geen open stappen), lotstappen PS17–18 en herbewerking van een lot.

## 0.2.0 — november 2026
- Nieuw: invoerscherm dat offline blijft werken, met pc- en naamkeuze, waarschuwing bij afwijkende waarden en correcties door de ploegleider.

## 0.1.0 — november 2026
- Nieuw: datamodel en databaseregels, API met beschrijving van alle functies.
