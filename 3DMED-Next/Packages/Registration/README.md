# Registration

Registrazione rigida di scansioni (intraorali, volto) nel riferimento del paziente. Prototipo, nessuna validazione clinica. Dipende solo da Core; millimetri, destinazione DICOM LPS.

## Flusso

1. `ScanImporter` legge STL, OBJ e PLY triangolati. L'unità va dichiarata, non viene dedotta.
2. `RegistrationDraft` raccoglie scansione, riferimento, coppie di reperi, regione ed esclusioni. Se il caso cambia, `sync(with:)` toglie solo ciò che poggiava su geometrie cambiate.
3. `RegistrationPreview.prepare` calcola: `LandmarkRegistration` (soluzione chiusa di Horn), poi `SurfaceRegistration.refine` (ICP robusta). Sincrono e annullabile, da eseguire fuori dal MainActor.
4. `confirm(in:)` scrive posa e record in una transazione di `CaseStore`. Rifiuta proposte superate o inaffidabili.

Riferimenti: `.volume` (bordi della TAC cercati lungo le normali della scansione, senza segmentazione), `.surface` (dente o segmento), `.scan` (altra scansione già registrata).

## Cosa dice il risultato

- Residui: media, RMS, mediana, 90°, 95° percentile, massimo; per tutta la regione e per la sola parte sovrapposta. `bands(of:edgesMM:)` divide la scansione in classi di residuo da colorare.
- `overlap`: quota della regione che ha un corrispondente.
- `uncertaintyMM`: quanto la scansione potrebbe scivolare lungo il movimento meno vincolato prima che il residuo lo riveli. Vale nella regione usata e cresce allontanandosi.
- `issues`. Bloccano la conferma quelle con `isBlocking`; le altre avvisano.

## Quando fallisce, e come

| Situazione | Esito |
|---|---|
| Reperi quasi allineati | rifiutati |
| Reperi speculari | rifiutati, mai «adattati» con una riflessione |
| Superficie piana, cilindrica o sferica | sottovincolata, non confermabile |
| Sovrapposizione sotto il 30% | non confermabile |
| Altra posa ugualmente buona | segnalata come ambigua |
| Volume senza bordi leggibili | rifiutato |

## Misure su dati sintetici

Build release su Linux, un'esecuzione, arcata sintetica: non sono prestazioni attese su esami reali.

- 25.700 vertici contro 48.000 triangoli: circa 0,5 s; errore di posa 0,033 mm con rumore di 0,08 mm sul riferimento.
- Partenze sbagliate fino a circa 5,7 mm / 6° rientrano.
- Volume voxel da 0,4 mm, griglia obliqua: errore massimo sotto 0,15 mm (`RegistrationFlowTests`).

## Limiti

- Una deformazione coerente (arcata intraorale piegata a un'estremità) viene assorbita inclinando la posa: nel caso di prova 1,6 mm di errore all'estremità con mediana di 0,065 mm. Si vede nel 95° percentile e nel contorno sulle sezioni, non nel RMS.
- Un solo dente o una regione piccola lasciano molta incertezza lontano da lì.
- Il residuo è a senso unico, dalla scansione al riferimento.
- Sulla TAC servono reperi entro la distanza di aggancio e contrasto visibile. Metallo e artefatti vanno esclusi a mano.
- Volto: nessun trattamento delle parti molli. Va agganciato su denti visibili in entrambe le scansioni.
- 2 mm di aggancio, 30% di copertura e 0,02 di vincolo sono parametri numerici, non soglie cliniche.

Test: `swift test --package-path 3DMED-Next/Packages/Registration`.
