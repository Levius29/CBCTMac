# 3DMED Next — Contratto Core v1

Stato: fondazione, prototipo non destinato all'uso clinico. Schema JSON: `1`.
Questo file è normativo per tutti i pacchetti. Qualunque modifica incompatibile richiede una segnalazione esplicita, aggiornamento del contratto, test di regressione e strategia di migrazione JSON prima di essere integrata.

## 1. Moduli

- `Core`: tipi, geometria, validazione, persistenza e transazioni; nessuna dipendenza applicativa.
- `Imaging`: sola sede per indici voxel, decodifica DICOM, campionamento e future ricostruzioni.
- `Scene3D`: visualizzazione Metal, senza autorità sui dati clinici.
- `Implants`: pianificazione impianti.
- `Prosthetics`: MUA e barre.
- `Segmentation`: segmentazione denti, ossa e nervi.
- `Registration`: registrazione rigida tra scan e volume.
- `Guide`: progettazione dime.
- `ThreeDMedNext`: orchestrazione SwiftUI e unico workspace attivo.

Ognuno dei sette pacchetti funzionali dipende solo da `Core`. L'app dipende da tutti. Nessuna dipendenza remota. Qualunque eccezione deve essere dichiarata qui; attualmente nessuna.

## 2. Coordinate e geometria

Sistema paziente DICOM LPS, millimetri, `Double`: +X sinistra, +Y posteriore, +Z superiore. Destra/sinistra sono sempre del paziente, mai dell'osservatore. Nessun indice voxel, dimensione del reticolo o texture coordinate è un dato clinico pubblico fuori da Imaging. Gli indici delle facce di una mesh non sono indici voxel.

`LPSPoint` è una terna Double. Nei campi di geometria locale (vertici, punti delle curve) rappresenta una posizione in mm nel frame dell'oggetto; dopo trasformazione è una posizione LPS assoluta. `RigidTransform` mappa da frame locale a LPS: pLPS = R(q) pLocal + t. Quaternione unitario (qx,qy,qz,qw), niente scala, shear o riflessione. La trasformazione di Volume è identità: il riferimento è LPS, non la griglia del volume. Eventuali conversioni Float per GPU si fanno in Scene3D, senza modificare Core.

`Object3D` contiene UUID stabile, `Mesh?` e `RigidTransform`. `Mesh` ha vertici in mm e triangoli indicizzati. Validazione: valori finiti, quaternione unitario entro 1e-9, indici validi, nessun indice ripetuto nella faccia. Non è una validazione di manifold, topologia o idoneità clinica. Tutti gli oggetti spaziali conformano a `SpatialObject`, incluse curve e volume. UUID globalmente univoci nel caso, mantenuti nel salvataggio, modifica e undo. Per aggiornare un oggetto, mantenere il suo ID; un ID nuovo significa un nuovo oggetto.

## 3. Tipi pubblici

| Tipo | Campi essenziali oltre a Object3D |
|---|---|
| `Case` | UUID, schemaVersion, name, volume opzionale, collezioni di tutti gli altri tipi |
| `Volume` | name, localAsset opzionale |
| `ArchCurve` | points |
| `Nerve` | points |
| `Tooth` | fdi |
| `Implant` | diameterMM, lengthMM (>0) |
| `MUA` | implantID, state |
| `Bar` | muaIDs, state |
| `Scan` | name, localAsset opzionale |
| `SegmentedStructure` | label: tooth, bone, nerve |
| `Guide` | implantIDs, state |

Case è la radice e non è un oggetto spaziale. I riferimenti sono UUID, non indici di array. `localAsset` è un nome di file relativo alla cartella degli asset del caso (politica di gestione asset da implementare); non è URL, path assoluto o path traversal. I dati voxel non sono serializzati come indici in Core. `CaseJSON` salva JSON UTF-8 atomico, valida in ingresso e uscita e rifiuta versioni sconosciute. Non esiste ancora migrazione verso altre versioni. Il salvataggio include stato delle dipendenze, non la cronologia undo/redo né gli asset esterni.

## 4. Dipendenze e stato

`BuildState.current` = aggiornato rispetto alle dipendenze, non validato clinicamente; `needsRebuild` = da rifare. Le nuove entità derivate nascono da rifare salvo fixture/test o ricostruzione esplicita. Grafo diretto:

```
Implant ──→ MUA ──→ Bar
    └─────────────→ Guide
```

Modifica/eliminazione/aggiunta dell'impianto invalida i MUA e le dime riferite; una modifica/eliminazione del MUA invalida le barre riferite. La propagazione è transitiva anche se un oggetto intermedio era già da rifare. Il cambio di volume invalida tutti i MUA, barre e dime (politica conservativa). Una barra/dima aggiornata richiede almeno una dipendenza esistente e valida; una barra aggiornata richiede MUA aggiornati. Sono ammessi riferimenti mancanti solo in oggetti da rifare per conservare la storia dopo eliminazione. Non rimuovere automaticamente le geometrie stale; devono essere distinguibili nella UI e non esportabili. Ricostruire in ordine con transazioni distinte (prima MUA, poi barra). Non è ancora presente un algoritmo di ricostruzione: il passaggio a current dovrà essere effettuato solo dopo ricostruzione reale nel modulo proprietario.

## 5. Transazioni e export

`CaseStore` è l'unico punto di mutazione della sessione: `edit` riceve una copia, applica il cambiamento, invalida i discendenti, valida e committa atomicamente. Un edit non valido o senza cambiamenti non crea storia. Undo e redo ripristinano l'intero snapshot incluso lo stato delle dipendenze; un nuovo edit invalida il redo. La cronologia è in memoria per il caso aperto, non persistita. Una operazione logica (es. drag: commit al rilascio) deve corrispondere a una transazione; nessun sottosistema mantiene undo separato.

I tipi valore sono pubblici per decodifica, costruzione di fixture e preparazione delle transazioni; **non modificarli in una seconda sessione parallela**, né esportare copie non provenienti dallo store. I JSON sono file di progetto, non documenti firmati a prova di manomissione. `CaseStore.exportMesh` è l'unica API pubblica di esportazione mesh: valida lo snapshot, blocca gli ID inesistenti, oggetti da rifare e mesh assenti/vuote, restituisce vertici LPS. Nessun export STL/OBJ o fabbricazione presente in questa fase. La validità geometrica minima non autorizza utilizzo clinico.

## 6. Interfaccia e privacy

| Scheda | Proprietà funzionale esclusiva |
|---|---|
| Esame | Volume, import, MPR, arcata, nervo, registrazione scan |
| Denti | Denti e segmentazione (dente, osso, nervo) |
| Impianti | Pianificazione impianti |
| MUA | Abutment multi-unit |
| Barra | Protesi su MUA |
| Dima | Guide chirurgiche |

La gestione globale dei casi e undo/redo sono nei menu, non duplicati nelle schede. L'unico viewport condiviso è Scene3D. Le funzioni elencate ma non realizzate non devono apparire come operative.

Solo locale: nessun server, endpoint, API remota, telemetria, upload, download di dati clinici o account. Il bundle prodotto dallo script usa App Sandbox, senza entitlement di rete, con accesso ai file scelti dall'utente. Non scegliere cartelle cloud sincronizzate, share di rete o backup remoti per i casi: la sandbox non impedisce la sincronizzazione effettuata da macOS o da altri programmi. Nessun dato clinico va aggiunto a repository, log di sviluppo o test. I test usano dati sintetici. Il prototipo non dispone di cifratura applicativa o gestione completa degli asset.

## 7. Implementazione Imaging v0.2 (addendum compatibile)

Nessun cambiamento ai tipi Core né allo schema JSON 1. `VolumeGrid` espone soltanto campionamento LPS, centro, angoli fisici, passo minimo in mm e intervallo di intensità; indici e dimensioni del reticolo restano privati. `Plane` definisce un frame ortonormale e una finestra in mm; le dimensioni in pixel di `ReconstructedImage` si riferiscono esclusivamente all'immagine ricostruita, non alla griglia DICOM.

- Convenzione radiologica: assiale e coronale con +X verso destra dello schermo (sinistra paziente); assiale +Y verso il basso, coronale e sagittale −Z verso il basso; sagittale +Y verso destra (posteriore). Oblique e trasversali hanno marcatori anatomici calcolati dagli assi LPS. Una sagittale pura mostra A/P e S/I, non un falso R/L. L'origine LPS non rappresenta necessariamente il piano mediano anatomico.
- DICOM Part 10 classico a frame singolo, Explicit/Implicit VR Little Endian nativo, monocromatico 8/16 bit. Orientamento da IOP, origine da IPP, `PixelSpacing[1]` sulle colonne e `[0]` sulle righe, ordine per proiezione sulla normale, rescale per sezione (non presupporre HU). Le serie miste, non ortonormali, incomplete rilevabili o geometricamente incompatibili sono rifiutate; non si inventano sezioni. La spaziatura dedotta dalle posizioni non rileva tutte le omissioni regolari o ai bordi. Compressione, Enhanced multi-frame, Big Endian e file senza preambolo non supportati in questa fase.
- `PreparedArch` trasforma i punti locali in LPS, li ordina per estremi a X crescente (direzione relativa destra→sinistra), rifiuta estremi lateralmente indistinguibili e segmenti verticali; polyline con lunghezze cumulative precomputate, ricerca binaria e cache di un campione per colonna del panorex. Le normali sono coerenti al verso canonico: il verso vestibolare è garantito solo per una curva d'arcata convenzionale, non per una polilinea arbitraria. Non si presume una spline anatomica.
- Distanze euclidee tra punti LPS in mm; misure anatomiche su piani piatti. Panorex curvo/slab MIP non identifica una profondità univoca: nessuna misura anatomica diretta su panorex. I campioni esterni al volume sono assenti, non intensità zero. La ricostruzione di riferimento è CPU trilineare; ottimizzazione Metal futura.
- DICOM importato in memoria durante la sessione; la persistenza locale dei voxel/asset e la riapertura di immagini salvate non sono ancora implementate. Nessun dato clinico nei test o nel repository. L'app non è validata clinicamente.

## 8. Implants: addendum compatibile schema 1

Implant acquisisce il campo opzionale catalogSKU, assente nei casi precedenti; la decodifica Codable lo lascia nil. Nessuna migrazione distruttiva. Il modulo Implants risolve la chiave nel catalogo locale; nessun tentativo di dedurre la connessione da diametro o lunghezza. Mesh nominale locale con piattaforma all'origine, +Z verso apice, +X riferimento azimutale. Il quaternione conserva la rotazione assiale. Il cambio articolo rigenera solo mesh e dimensioni, conserva UUID e posa, e passa per CaseStore. Le quote non documentate impediscono la generazione della mesh. Tutte le distanze sono fra superfici nominali triangolate, non garanzie cliniche. Filetto non incluso nella mesh di misura. La geometria locale non è CAD del produttore.

## 9. Consolidamento FaceScan: addendum compatibile schema 1

FaceScan è l'ottavo pacchetto funzionale sperimentale; dipende solo da Core. Il manifest radice lo collega all'app. I campi opzionali Scan.kind, Scan.referenceScanID e Case.faceAlignment mantengono leggibili i casi schema 1 precedenti. FaceAlignment registra revisione, UUID di volume/scansioni e residui non negativi in mm. CaseStore invalida la registrazione facciale se cambiano volume o scansioni di riferimento; export delle scansioni tipizzate subordinato alla registrazione e, per la proposta dentale, al riferimento e alla posa IOS. Una registrazione confermata non costituisce validazione clinica. Nessun nuovo store indipendente.

Scene3D possiede i tipi renderer per materiali, UV e trasparenza; l'app deve adattare i payload FaceScan senza creare dipendenze laterali fra pacchetti. La scheda Esame e il caricamento degli asset sono ora collegati nel codice dell'app; il collaudo nativo di sandbox, UI e Metal resta da eseguire.

Il worker Python di Segmentation resta un prototipo opzionale non incluso nel bundle: l'adozione del runtime esterno richiede approvazione separata e verifica offline/sandbox. Nessuna modifica alla politica locale o al gate clinico.

## 9.1. Integrazione facciale nell'app (dettagli operativi)

- `FaceScan` è l'ottavo pacchetto funzionale: dipende esclusivamente da Core. L'app dipende anche da FaceScan. Scene3D mantiene la proprietà di Metal e dei materiali di visualizzazione; non dipende da FaceScan. Registrazione e import dei reperi facciali sono coordinati nella scheda Esame; l'ICP qui è specifico per il flusso facciale e non sostituisce la futura registrazione generale.
- `Scan.kind` e `Scan.referenceScanID` sono opzionali (assenza = scan legacy); ruoli: facial, intraoral, dentalProposal. `Case.faceAlignment` è opzionale: revisione, UUID di volume/IOS/volto e residui RMS dei reperi. La decodifica di un caso precedente schema 1 lascia questi campi nil. Un vecchio eseguibile può ignorare i nuovi campi: non riaprire o risalvare casi facciali con versioni precedenti.
- Una conferma aggiorna le pose facciale e IOS, l'allineamento e la posa delle proposte dentali riferite alla IOS nella stessa transazione CaseStore. Una variazione di volume o scan riferito invalida la registrazione; undo/redo la ripristina con il caso. Nella vista combinata si omettono gli strati tipizzati non registrati; rimangono ispezionabili separatamente. L'export Core blocca le scansioni tipizzate non registrate e proposte senza riferimento/posa coerenti. La conferma non è validazione clinica.
- Il volto usa OBJ triangolato con UV, MTL e map_Kd, risorse relative locali. Le unità della mesh sono dichiarate in mm per unità sorgente; conversione in mm all'importazione, mai scala nella trasformazione rigida. IOS e wax-up importati in STL/OBJ. La proposta dentale è una geometria esterna già espressa nel frame locale della IOS (non generata automaticamente, non si inferisce una risposta dei tessuti molli). Nella scheda Esame si selezionano reperi corrispondenti su strati isolati; ICP opzionale sui campioni selezionati, non segmentazione automatica della TAC. Residui e limiti configurabili, conferma esplicita.
- Asset facciale locale `.faceasset` versione 1: UUID scan, mesh locale, UV per angolo, materiali e immagini originali. Il riferimento Core è un singolo nome file relativo. Per il salvataggio dei casi facciali, l'app salva JSON e asset nella cartella locale autorizzata; riapertura richiede la cartella degli asset. Ogni asset è scritto atomicamente e non sovrascritto; un errore può lasciare asset non referenziati, senza pubblicare un nuovo JSON incompleto. Nessun upload e nessun dato clinico nei test. I voxel CBCT restano in memoria; riaprendo il JSON si vedono i metadati e le geometrie salvate, ma occorre ricaricare la TAC e ripetere la registrazione per verificarla sul volume.
- Scene3D accetta materiale diffuso e coordinate UV per angolo come dati di presentazione (non dati voxel). La composizione interseca il volume e un numero limitato di frammenti di superficie in ordine di profondità (massimo otto per pixel; superfici oltre il limite possono mancare, in particolare su mesh sovrapposte complesse). Opacità indipendenti per CBCT, volto, IOS e proposta; materiali di uno stesso oggetto condividono il suo UUID di selezione. Nessuna seconda viewport.
- Collaudo richiesto prima dell'integrazione nel ramo principale: test Core/FaceScan su dati sintetici, build macOS e test Metal di occlusione/texture/trasparenza; verificare il flusso Esame con un caso sintetico. Nessuna dichiarazione di idoneità clinica.

## 10. Trasporto NIfTI per segmentazione offline (addendum compatibile)

Imaging mantiene la proprietà esclusiva della griglia e scrive un NIfTI-1 .nii.gz locale Float32 (valori originali rescalati, non HU presunti), sform RAS in mm ottenuto da LPS e centri voxel, senza identificativi DICOM. Nessun indice/affine restituito all'app; solo URL del job. Gzip a blocchi non compressi con CRC, scrittura in file 0600 temporaneo e pubblicazione senza sovrascrittura; il chiamante deve usare cartella privata locale non sincronizzata e gestire cancellazione e cleanup. Precisione dell'affine Float32 verificata ai vertici del dominio; errore oltre 0,001 mm per coordinata bloccato. Non è un export clinico e non attiva runtime AI, server o rete. Il worker, i pesi e la sandbox restano soggetti ad approvazione e verifica separate.

## Lettore DICOM ripreso dalla 3DMED corretta

`Packages/Imaging` contiene un secondo target interno, `DICOMCore` (solo Foundation), copiato dalla 3DMED con le correzioni del 29/12/2026. Serve `DICOMImporter.scan/load`: cartella, file singolo, DICOMDIR, serie compresse (JPEG Lossless, JPEG 2000, RLE). Gli indici voxel restano dentro Imaging. Regole di Next invariate: immagini illeggibili, fette mancanti, spaziatura irregolare o pila inclinata bloccano l'importazione. Con scale di densità diverse nella stessa serie i valori sono riportati a una scala comune (errore entro mezzo passo di scala). `VolumeGrid` conserva i campioni importati come Int16 con scala.

## 11. Registrazione multimodale (addendum compatibile schema 1)

`Case.measures` è opzionale: distanze (due punti) e angoli (tre) in LPS, salvati col caso.

`Case.scanRegistrations` è opzionale (assente nei casi precedenti, che restano leggibili). Ogni `ScanRegistration` descrive una registrazione rigida confermata: UUID di revisione, scansione, volume, riferimento usato (`volume`, `surface` = dente o segmento, `scan` = altra scansione registrata), residui in mm, copertura, incertezza stimata, stato. La posa resta una sola, in `Scan.geometry.transform`: il record non la duplica. Un vecchio eseguibile può ignorare e perdere il campo: non risalvare con versioni precedenti.

- `Case.isRegistered(scanID:)` è l'unica risposta alla domanda «questa scansione è nel riferimento del paziente?». Vale per il record corrente, per `faceAlignment` del flusso facciale e per la proposta dentale con la stessa posa della sua IOS registrata. Vista combinata, contorni sulle sezioni, dima ed export la usano; nessun modulo tiene una conferma propria.
- Al massimo un record per scansione, nessun ciclo tra scansioni, riferimento esistente e registrato. Riferimenti mancanti ammessi solo nei record da rifare.
- `CaseStore` porta a `needsRebuild` la registrazione quando cambiano volume, scansione o geometria del riferimento, e in cascata le scansioni agganciate a quella. Il record sparisce con la sua scansione. Un record da rifare non torna corrente per assegnazione: serve una nuova registrazione, oppure l'annullamento. Se una IOS già presente si sposta, sparisce o viene registrata di nuovo, le dime vanno da rifare.
- La conferma è una sola transazione: posa, record e proposte dentali nel frame della scansione. Una proposta calcolata su dati nel frattempo cambiati, o giudicata inaffidabile, non è confermabile.
- La mesh originale non viene mai modificata; niente scala né riflessione. Corrispondenze che tornano solo specchiando la scansione sono rifiutate.
- Registration dipende solo da Core: legge la TAC attraverso il protocollo `VolumeSampling`, in LPS mm; l'app fornisce l'adattatore da `VolumeGrid`. Nessun indice voxel fuori da Imaging.
- `Volume` è confrontato per intero: qualunque modifica al volume del caso, `localAsset` incluso, rende da rifare tutte le registrazioni. La futura persistenza dei voxel deve conservare lo stesso `Volume` alla riapertura.

I residui descrivono il calcolo, non l'accuratezza clinica.
