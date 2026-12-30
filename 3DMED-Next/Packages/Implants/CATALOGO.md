# Catalogo implantare v1

Fonte dati unica per il pacchetto canonico Implants: Sources/Implants/Resources/catalog.json.
Caricato offline tramite Bundle.module, senza dipendenze esterne e senza modificare Core o lo schema Case.
La precedente directory 3DMEDNext/Implants è un prototipo isolato e non è il pacchetto usato dall'app.

## Copertura
- Alpha-Bio Tec. MultiNeO standard CS: 14 REF (3.75, 4.2, 5.0 mm).
- MultiNeO standard CHC: 10 REF (3.2, 3.5 mm).
- Neodent Helix GM: 38 combinazioni dimensionali, 76 REF distinti Acqua/NeoPoros.
- Totale 100 REF. I codici interni sono prefissati ABT-/NEO-; reference è il codice commerciale.
- Nessun MUA, nessuna linea NiNA o IH, nessuna combinazione non tabulata.
- Il file `impianti_mua.json` (cataloghi ufficiali) è ora in `3DMED-Next/Dati/`. Dal confronto: REF 1948, quota B corretta da 3.55 a 3.5 (Product Catalog R20/07.2026, p. 28). Le altre voci condivise coincidono per diametro, lunghezza e quote.

## Provenienza e limiti
Alpha-Bio Tec., MultiNeO Implant System, pp. 14–15: https://www.medina-bio.com/files/2021_Prod_Catalogues/MultiNeO_Implant-system-brochure.pdf.
Controllo incrociato CS: https://www.medina-bio.com/wp-content/uploads/2023/10/MultiNeo-Ordering-Information.pdf#page=2.
Neodent, brochure GM italiana p. 8: https://www.straumann.com/content/dam/media-center/neodent/it/documents/brochure/product-information/1020_neodent_gm_brochure_it_it_pr.pdf#page=8.
Controllo disponibilità: https://www.straumann.com/content/dam/media-center/neodent/en/documents/manual/10135_neodent_gm_manual_en_xx_lr_surgical.pdf#page=10; e-shop https://shop.straumann.com/neodent/di/en_di/Implant-Lines/Grand-Morse/GM-Implants/Neodent-GM-Helix-Acqua-Implant/p/base_neo_gmhelixacquaimplant.
Ogni quota numerica ha la propria fonte, pagina e REF. Quote A–H Alpha-Bio mantenute con le lettere originali. A è la quota esterna coronale e B quella esterna apicale nello schema; B non va presentata come diametro della punta geometrica. D è quota della connessione, non spalla esterna. Il disegno CHC è stato verificato visivamente, il CS attraverso le tabelle testuali (screenshot CS non disponibile).
Sono disponibili quote per un involucro conico nominale approssimato per i 24 Alpha-Bio, non una riproduzione CAD. Il manuale Neodent fornisce intervalli generici, non tutte le quote specifiche per REF: campi null, nessun valore dedotto. nominalEnvelopeEntry rifiuta tali record; matching li restituisce per consultazione del catalogo. Non autorizza l'uso clinico.

## API e test
ImplantCatalog.bundled(), entry(sku:), matching(...), alternatives(to:), nominalEnvelopeEntry(sku:).
La connessione è parte obbligatoria di matching e alternatives: CS e CHC non sono intercambiabili.
Non salva impianti, non mantiene una sessione alternativa: le modifiche cliniche future devono passare da CaseStore. Nessun cambiamento ai moduli Prosthetics o Scene3D.
Test in Tests/FoundationTests/ImplantCatalogTests.swift del workspace principale: swift test --filter ImplantCatalogTests.
Il commit verifica struttura e conteggi del JSON lato generazione; compilazione e suite Swift da eseguire sul checkout.
