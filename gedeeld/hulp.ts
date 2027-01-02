// Hulp per rol (ROADMAP #36, D59): één bron voor de hulp in het invoerscherm en de portalen, en voor de
// afdrukbare A4 per rol. Korte zinnen, de woorden van de schermen (D51). Schrijf hier alleen wat de schermen
// echt doen; verandert een scherm, pas dan ook deze tekst aan (de schermtest controleert de knoppen die hier staan niet).
import type { Rol } from "./types";
import { h } from "./ui";

/** De bladen per soort werk (D209): de oude rollen, en onderhoud, recepten en autorisatie, die geen eigen oude rol hebben. */
export type HelpKey = Rol | "onderhoud" | "engineer" | "autorisatie";

export interface HulpDeel { kop: string; punten: string[] }
export interface Hulp { titel: string; voor: string; delen: HulpDeel[] }

const inloggen: HulpDeel = {
  kop: "Inloggen",
  punten: [
    "Log in met je eigen gebruikersnaam en wachtwoord. Na 5 verkeerde wachtwoorden wacht je 1 minuut. Vergeten? De beheerder geeft je een tijdelijk wachtwoord; daarna kies je zelf een nieuw.",
    "Inloggen kan alleen met verbinding. Het invoerscherm werkt daarna ook zonder verbinding.",
  ],
};

const zonderVerbinding: HulpDeel = {
  kop: "Zonder verbinding",
  punten: [
    "Werk gewoon door. Linksboven staat \"Geen verbinding\" en hoeveel acties wachten. Ze gaan later mee, met het tijdstip van invoer en jouw naam.",
    "Wis de browsergegevens niet en gebruik geen privévenster: dan gaat wat wacht verloren.",
    "Zoeken, correcties en inloggen vragen wel verbinding.",
    "Staat er \"geweigerd\"? Klik erop en laat het de ploegleider zien. Is je start geweigerd, druk dan met verbinding in de stap op Opnieuw starten.",
    "Lotstap klaar, maar het middel was nog niet gekozen? Kies bij Middelen het middel dat je hebt gebruikt en druk op Werk klaar melden. Met verbinding controleert de server het; daarna rond je de stap af. Klopt het niet, dan beslist de ploegleider.",
  ],
};

const RECIPE_EQUIPMENT_HINT = "Bij \"Recept: …\" vul je ook de gebruikte hoeveelheid in. Bij Middelen: kies het middel en druk op Kiezen (alleen met verbinding). Houdt oude invoer dat tegen, vraag dan de ploegleider.";

const stapDoen: HulpDeel = {
  kop: "Een stap doen",
  punten: [
    "Kies bij Stappen jouw stap: links wat bezig is (ook van een collega: Overnemen), rechts wat klaar is om te starten.",
    "Druk bij de batch op Start. Vul de waarden en de partijnummers van de grondstoffen in. Tijdens het typen zie je of een waarde buiten tolerantie (oranje) of buiten grens (rood) valt.",
    RECIPE_EQUIPMENT_HINT,
    "Druk op Opslaan, en als alles is ingevuld op Stap afronden. Een opgeslagen waarde wijzigt alleen de ploegleider (correctie).",
    "\"Herbewerking\": de batch doet deze stap opnieuw; start hem zoals altijd.",
    "\"Wacht op Kwaliteit\": Kwaliteit meet nog iets; de batch gaat pas verder na de vrijgave.",
    "Geen Start maar Blokkade melden? Druk erop, zeg kort wat er mis is en waarschuw de ploegleider.",
  ],
};

const eersteEnLot: HulpDeel = {
  kop: "Stap 1 en het lot",
  punten: [
    "In stap 1 start je een uitgegeven of geplande batch. Zelf een batch aanmaken kan niet meer; ook spoedwerk loopt via de ploegleider (werkuitgifte).",
    "In de lotstap worden batches van één product één lot; welke en hoeveel staat bij het lot (afwijken vraagt een reden). Nog geen lot? De planner of ploegleider deelt in. Niet ongedaan te maken. \"2e van 2\": het lot doet die stap voor de tweede keer.",
  ],
};

const scannenEnMeer: HulpDeel = {
  kop: "Scannen, etiket, stilstand, overdracht",
  punten: [
    "Handscanner: scan in een stap, buiten een invoerveld. Een batch die bezig is, opent; die klaarstaat, start.",
    "Etiket: open de batch en druk op Etiket.",
    "Stilstand: druk in de stap op Stilstand melden en kies de stap of een middel (alleen met verbinding) en de oorzaak. Tot je de stilstand beëindigt, start er niets. Schrijf bij een middel op wat er is hersteld.",
    "Begin van de dienst: lees de overdracht van de vorige ploeg bovenaan Stappen en druk op Gelezen. Eind van de dienst: Overdracht, vul bijzonderheden en aandachtspunten in, Overdracht opslaan. Daarna Afmelden.",
  ],
};

const HULP: Partial<Record<HelpKey, Hulp>> = {
  operator: {
    titel: "Hulp voor operators",
    voor: "Het invoerscherm op de vloer.",
    delen: [inloggen, stapDoen, eersteEnLot, scannenEnMeer, zonderVerbinding],
  },
  ploegleider: {
    titel: "Hulp voor ploegleiders",
    voor: "Het invoerscherm, zoals een operator, en de portalen Manufacturing Operations en Planning.",
    delen: [
      inloggen,
      {
        kop: "Wat alleen de ploegleider doet",
        punten: [
          "Corrigeren: open de stap, druk bij de waarde of het partijnummer op Corrigeer, geef de nieuwe waarde en een reden (alleen met verbinding).",
          "In beoordeling zetten: Zoeken, batchnummer, In beoordeling zetten, met reden; Kwaliteit beslist.",
          "Meldingen (buiten grens, storing) staan in de balk bovenaan.",
          "Wachtrij: klik linksboven op de verbinding voor wat wacht of geweigerd is; Nu versturen probeert opnieuw.",
          "Portalen: op de startpagina staat onder Te doen wat op jou wacht. Blokkade door het recept: Blokkade melden, Doorgaan op papier; na herstel Nainvoeren.",
        ],
      },
      // Blokkade melden staat voor de ploegleider al bij zijn eigen taken; receptmaat en Middelen staan op het
      // operatorblad (anders past dit blad niet meer op één A4).
      { kop: stapDoen.kop, punten: stapDoen.punten.filter((p) => p !== RECIPE_EQUIPMENT_HINT).slice(0, -1) }, eersteEnLot, scannenEnMeer,
      // Zonder de laatste twee punten: die staan voor de ploegleider al bij Wachtrij en Corrigeren.
      { kop: zonderVerbinding.kop, punten: zonderVerbinding.punten.slice(0, 2) },
    ],
  },
  kwaliteit: {
    titel: "Hulp voor Kwaliteit",
    voor: "Portaal Kwaliteit, en het invoerscherm op de lab-pc.",
    delen: [
      inloggen,
      {
        kop: "Te beoordelen",
        punten: [
          "Batches die de ploegleider of het systeem in beoordeling zette: kies Vrijgeven, Afkeuren (met reden) of Herbewerken.",
          "Daaronder: batches en lots die op een meting of keuring wachten. Het getal in het menu telt elke batch en elk lot één keer.",
        ],
      },
      {
        kop: "Meten op de lab-pc",
        punten: [
          "Kies op de startpagina de tegel Production Execution, of log in het invoerscherm zelf in. Alleen via die tegel neemt het invoerscherm je inlog uit de portalen over.",
          "Het invoerscherm opent op Keuringen: bij Nu te doen wat op een meting wacht (Meten) en wat klaarstaat voor een keuring (Keuring starten); bij Verwacht per dag wat eraan komt, met een geschatte tijd. Na het meten kies je:",
          "Vrijgeven: kan pas als alle verplichte metingen er zijn; daarna gaat de batch of het lot verder.",
          "Afkeuren: met een reden; een batch wordt afgevoerd, een lot wordt geblokkeerd. Moet hij een stap opnieuw doen? Maak dan eerst een herbewerking in het portaal Kwaliteit en geef daarna de keuring vrij; hij gaat dan eerst terug naar die stap.",
          "Keuringen (TK, EK) kun je ook via de tegels onderaan starten; meet en beslis daarna zoals hierboven.",
          "Tikfout melden kan tot het besluit; iemand anders keurt de juiste waarde goed. Alleen meten kan zonder verbinding.",
        ],
      },
      {
        kop: "Wachttijd en specificaties",
        punten: [
          "Wachttijd keuringen: per product en keuring na hoeveel tijd een meting te laat is (anders 1 uur). Wie besluit, wijzigt dit. Specificaties kun je alleen bekijken.",
        ],
      },
      {
        kop: "Herbewerkingen",
        punten: [
          "Een herbewerking maak je bij de batch, in het lotpaspoort of bij Te beoordelen. Een batch kan alleen terug zolang hij nog niet in een lot zit.",
          "Bij Herbewerkingen en afkeur zie je de stand (nog te plannen, gepland, bezig) en kun je een herbewerking intrekken.",
        ],
      },
      {
        kop: "Lotpaspoort en certificaat",
        punten: [
          "Lotpaspoort: vul het lotnummer in. Bovenaan staat waar het lot uit bestaat; daaronder de afwijkingen (Details toont de meting en correcties) en de keuring.",
          "Certificaat: vanuit het lotpaspoort het concept bekijken of een eerder certificaat afdrukken. Uitgeven kan nog niet.",
        ],
      },
      {
        kop: "Analyses",
        punten: [
          "Kies boven de grafiek of tabel een product (rechtsboven), of alle producten. Die keuze blijft op deze computer staan, ook in het lotpaspoort.",
          "Productregelkaarten (onder 20 metingen voorlopig; de procesregelkaarten staan in Process Engineering), Afwijkingen en Grondstoffen terugzoeken. Klik bij een afwijking op de meting: de regelkaart opent op dat product, met een cirkel om die meting. Elke tabel kan Naar Excel.",
        ],
      },
    ],
  },
  productiemanager: {
    titel: "Hulp voor de productiemanager",
    voor: "De portalen Manufacturing Operations, Kwaliteit, Planning en Beheer.",
    delen: [
      inloggen,
      {
        kop: "Herbewerking en beoordeling",
        punten: [
          "Een herbewerking maak je bij de batch, in het lotpaspoort of bij Te beoordelen (portaal Kwaliteit). Een batch kan alleen terug zolang hij nog niet in een lot zit.",
          "Bij Herbewerkingen en afkeur zie je de stand en kun je een herbewerking intrekken.",
          "Een batch in beoordeling zetten kan op de pagina van de batch. Het besluit (vrijgeven of afkeuren) neemt Kwaliteit.",
        ],
      },
      {
        kop: "Manufacturing Operations",
        punten: [
          "Werkvoorraad: per stap wat bezig is en klaarstaat. Doorlooptijden en Productie per week, per dag, week of maand te groeperen.",
          "Ploegoverdracht: per dag hoeveel van de planning klaar is. Stilstand: per stap en oorzaak, met de beschikbaarheid.",
          "Elke tabel kan Naar Excel. Planning kun je bekijken; plannen doet de planner.",
        ],
      },
      {
        kop: "Personeel, ploegen en stilstand (Beheer)",
        punten: [
          "Personeel: wie er werkt en in welke ploeg. Een account maakt de beheerder; de koppeling tussen persoon en account en de rechten regelt de autorisatiebeheerder.",
          "Diensten en ploegen: de tijden van de diensten en het rooster. Rechts zie je welke ploeg de komende dagen welke dienst draait.",
          "Oorzaken van stilstand: de keuzelijst voor de operator. Geplande stilstand telt niet mee als verlies.",
        ],
      },
    ],
  },
  planner: {
    titel: "Hulp voor de planner",
    voor: "Portaal Planning.",
    delen: [
      inloggen,
      {
        kop: "Plannen",
        punten: [
          "Nieuwe batches: via Productieorders en werkuitgifte; daar krijgt een batch zijn nummer. Weekplanning toont de week in één rij; klik op een dag voor zijn batches. Rechts staat hoe vol de dag is en waarom.",
          "Batches verplaatsen: vink ze aan en kies Naar een andere dag. Klik op een batchnummer voor Wijzigen, Eerder, Later of Laten vervallen (met een reden).",
          "Stappen plannen: per dag en stap Toevoegen. Een ⚠ betekent dat de vorige stap niet op tijd is, niet bij de route hoort of de stap te vol zit. Plannen mag dan toch.",
          "Productieorders: links de orders, rechts de gekozen order. Minder gebruikte handelingen staan achter Meer. Vink gepland werk aan en kies Gekozen batches controleren; je ziet per batch wat er nog ontbreekt.",
          "Lots: bij Productieorders en werkuitgifte plan je een batch in een lot of zonder lot. Met Lot kiezen of Ander lot deel je later in, tot de operator het lot vormt.",
        ],
      },
      {
        kop: "Instellen",
        punten: [
          "Producten: per product de route (welke stappen, welke volgorde) en de vorm van de lotnummers.",
          "Capaciteit: per product elke stap van de route, in kg per uur, dag of maand (vul er één in; leeg = nog invullen), en het gewicht per batch. Daaruit volgt hoeveel batches of lots per dag passen; de eerste stap bepaalt hoeveel batches van een product per dag starten. Afwijkende dagen voor een product en/of stap, als percentage (0 % = geen productie). Het systeem waarschuwt bij te vol, maar blokkeert niet.",
          "Etiketten: per dag printen, voor de etiketprinter (100 × 50 mm) of een A4-vel (3 × 7).",
        ],
      },
    ],
  },
  beheerder: {
    titel: "Hulp voor de beheerder",
    voor: "Portaal Beheer: accounts, pc's en de server.",
    delen: [
      inloggen,
      {
        kop: "Accounts",
        punten: [
          "Account aanmaken: een gebruikersnaam en een tijdelijk wachtwoord van minstens 8 tekens. Geef het wachtwoord persoonlijk door; bij de eerste keer inloggen kiest de collega een eigen wachtwoord.",
          "Een nieuw account mag nog niets. De autorisatiebeheerder geeft rechten en koppelt het account aan een persoon.",
          "Gaat iemand weg? Zet het account uit. Niets wordt verwijderd, zodat zichtbaar blijft wie wat heeft gedaan.",
          "Wachtwoord van de beheerder vergeten: op de laptop BEHEERDER HERSTELLEN.bat, op de server tools\\beheerder.mjs.",
        ],
      },
      {
        kop: "Pc's",
        punten: [
          "Per pc kies je welke stappen er te zien zijn. Kies je niets, dan toont de pc alle stappen. Onder Meer wijzig je de locatie of zet je de pc uit.",
        ],
      },
      {
        kop: "Server",
        punten: [
          "Bovenaan staat of er iets moet gebeuren, daaronder wanneer de laatste back-up is gemaakt.",
          "Is de laatste back-up mislukt of te oud? Waarschuw IT. Op een laptop start je het programma opnieuw; dan komt er vanzelf een nieuwe.",
          "Testaccounts met wachtwoord demo zijn alleen voor fictieve gegevens. Zet ze uit voordat er echte gegevens in komen.",
        ],
      },
      {
        kop: "Logboek en startblokkades",
        punten: [
          "Logboek: wie welke instelling heeft gewijzigd, wanneer, en wat er eerst stond.",
          "Startblokkades: waarom een stap op de vloer niet kon starten. Komt iets vaak voor, dan moet meestal een recept of instelling worden hersteld.",
        ],
      },
    ],
  },
  onderhoud: {
    titel: "Hulp voor onderhoud",
    voor: "Portaal Maintenance.",
    delen: [
      inloggen,
      {
        kop: "Middelen en status",
        punten: [
          "De lijst toont elk middel met zijn technische status. Wat aandacht vraagt, staat bovenaan. Klik op een middel voor zijn gegevens en geschiedenis.",
          "Status wijzigen: kies Beschikbaar of Geblokkeerd en geef een reden. Op een geblokkeerd middel start geen nieuw werk; een stap die al loopt, mag worden afgerond.",
          "Een nieuw middel begint als Onbekend en telt niet als beschikbaar. Controleer het en leg de status vast.",
          "Twijfel over de veiligheid? Blokkeer het middel. De status vervangt nooit een veiligheidscontrole.",
        ],
      },
      {
        kop: "Stilstand van middelen",
        punten: [
          "Hier staat wat er nu stilstaat, sinds wanneer en waarom. Melden en beëindigen doet de operator op het invoerscherm, en die schrijft op wat er is hersteld.",
          "Kan een operator een middel niet kiezen bij Stilstand melden? Koppel de pc dan aan dat middel bij Pc's bij middelen.",
        ],
      },
      {
        kop: "Middelen beheren",
        punten: [
          "Links kies je Middelen, Locaties, Klassen of Machines. Een middel is een vaste plek (Menger 3); een machine is het apparaat dat er nu staat.",
          "Nieuw middel: eerst toevoegen, dan onder Meer een klasse koppelen, een capaciteit vastleggen en de technische status vastleggen. Pas daarna kan de planning het gebruiken.",
          "Machine vervangen: onder Meer de oude machine loskoppelen en de nieuwe koppelen. De geschiedenis blijft bewaard.",
        ],
      },
      {
        kop: "Eigenschappen en capaciteit",
        punten: [
          "Eigenschap toevoegen: kies het middel, de eigenschap en de waarde. Zeg erbij of dit de capaciteit is; alleen die waarde telt mee bij het plannen.",
          "Middelen zonder capaciteit staan bovenaan.",
        ],
      },
    ],
  },
  engineer: {
    titel: "Hulp voor recepten",
    voor: "Portaal Process Engineering, en Stappen en velden in Beheer.",
    delen: [
      inloggen,
      {
        kop: "Een recept maken of wijzigen",
        punten: [
          "Overzicht toont de recepten waar nog iets mee moet gebeuren, en wat. Master Recipes toont ze allemaal.",
          "Een vrijgegeven recept verandert nooit. Maak een nieuwe revisie en pas die aan.",
          "Op de pagina van een revisie kies je links een onderdeel. Is alles ingevuld, dan dien je het recept in met je wachtwoord.",
          "Afgewezen? Bovenaan staat door wie en waarom. Pas het aan en dien het opnieuw in.",
        ],
      },
      {
        kop: "Beoordelen en vrijgeven",
        punten: [
          "Receptbeoordelingen toont wat op jou wacht. Je ziet eerst wat er is veranderd ten opzichte van de vorige revisie.",
          "Je kunt je eigen werk niet goedkeuren. Na alle goedkeuringen volgt de vrijgave, met een moment waarop het recept ingaat.",
          "Wijzigingen Control Recipe: een verzoek van de vloer om het recept van één lopende batch aan te passen.",
        ],
      },
      {
        kop: "Materialen, eenheden en meetvelden",
        punten: [
          "Materialen en Eenheden zijn de lijsten waaruit je in een recept kiest.",
          "Beheer, Stappen en velden: welke waarden een operator invult. Veel tegelijk wijzigen kan met Excel: Sjabloon downloaden, aanpassen, Sjabloon inlezen. Je ziet eerst een controle; pas daarna wordt er iets opgeslagen.",
          "Beheer, Grondstoffen: van welke grondstoffen de operator het partijnummer invult, en in welke stap.",
          "Procesregelkaarten: gedraagt een meting zich anders dan gewoon? Klik op een meting voor de batch.",
        ],
      },
    ],
  },
  autorisatie: {
    titel: "Hulp voor autorisatiebeheer",
    voor: "Rechten geven en intrekken.",
    delen: [
      inloggen,
      {
        kop: "Rechten",
        punten: [
          "Rechten geef je niet in de portalen, maar in een apart, afgeschermd programma dat IT voor je klaarzet. Vraag IT om toegang als je dat nog niet hebt.",
          "De ene autorisatiebeheerder vraagt een recht aan, de andere keurt het goed. Je kunt je eigen aanvraag niet goedkeuren.",
          "Intrekken mag je alleen; dat werkt meteen.",
        ],
      },
      {
        kop: "Rechten per gebied en middel",
        punten: [
          "In Beheer kun je, als je dat recht hebt, vastleggen bij welk gebied of middel een code uit een recht hoort. Zo geldt een recht bijvoorbeeld alleen voor Productiehal 1.",
          "Zo'n koppeling geeft zelf geen recht en is niet te wijzigen of te verwijderen. Controleer de code daarom goed.",
        ],
      },
    ],
  },
  analist: {
    titel: "Hulp voor de analist",
    voor: "De portalen, alleen lezen.",
    delen: [
      inloggen,
      {
        kop: "Analyses",
        punten: [
          "Je ziet de portalen Kwaliteit en Manufacturing Operations, maar kunt niets wijzigen.",
          "Kies boven de tabel het product en de periode. Elke tabel kan Naar Excel.",
        ],
      },
    ],
  },
};

/** Rollen met hulp, in de volgorde van de keuzelijst. */
export const HULP_ROLLEN = (Object.keys(HULP) as HelpKey[]);

export function hulpVoor(rol: HelpKey | null | undefined): Hulp {
  return HULP[rol ?? "operator"] ?? HULP.operator!;
}

/** De hulp als blok; afdrukken geeft één A4 (gedeeld/hulp.css). */
/** Met keuze: knoppen of een rolkeuze rechts naast de titel, zoals de kop van andere schermen (niet afgedrukt). */
export function hulpBlad(rol: HelpKey | null | undefined, versie: string, keuze?: Node): HTMLElement {
  const hp = hulpVoor(rol);
  return h("article", { class: "hulp" },
    h("div", { class: "hulp-kop" }, h("h1", {}, hp.titel), keuze ?? null),
    h("p", { class: "hulp-voor" }, hp.voor),
    h("div", { class: "hulp-delen" }, hp.delen.map((d) => h("section", { class: "hulp-deel" }, h("h2", {}, d.kop), h("ul", {}, d.punten.map((p) => h("li", {}, p)))))),
    h("p", { class: "hulp-voet" }, `MES, versie ${versie}. Klopt er iets niet in deze hulp? Vertel het de ploegleider of de beheerder.`));
}
