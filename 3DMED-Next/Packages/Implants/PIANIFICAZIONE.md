# Pianificazione implantare: uso e limiti

Tutto passa dal `CaseStore`: ogni funzione qui sotto è una sola modifica, quindi un solo passo di
Annulla, e invalida MUA, barre e dime che poggiano sugli impianti toccati. Se un argomento non è
valido, nulla viene modificato. L'UUID dell'impianto non cambia mai.

## Posizione (`ImplantPlanning`)

| Funzione | Effetto |
|---|---|
| `setAxis(_:direction:keeping:)`, `aimApex(_:at:)` | Orienta l'asse con la rotazione più breve; resta fermo il centro della piattaforma o dell'apice |
| `advance(_:byMM:)` | Profondità lungo l'asse: positivo verso l'apice |
| `translate(_:by:)` | Spostamento in LPS, anche di un gruppo |
| `setRoll`, `rollDegrees` | Rotazione assoluta attorno all'asse, rispetto a una direzione data |
| `inclination`, `axis(for:jaw:in:)` | Inclinazione letta in due sezioni perpendicolari |
| `align(_:to:keeping:)` | Assi paralleli a un impianto di riferimento, senza capovolgerne nessuno |
| `pairs(in:among:)` | Divergenza fra gli assi e distanze fra piattaforme e fra apici |
| `add`, `duplicate`, `remove` | Uno o più impianti in un passo |
| `replaceArticle` | Cambia articolo e tiene posizione, asse e rotazione. Un cambio di connessione va confermato |

`ImplantReferenceFrame` porta le direzioni dell'arcata; `.patient` le sostituisce se non è tracciata.

## Distanze (`ImplantClearance`)

`ImplantClearanceEngine.report(for:in:catalog:)` misura fuori dal MainActor e si annulla con il task.
Confronta l'impianto con gli altri impianti, i nervi, i denti e l'osso presenti nel caso, comprese le
strutture segmentate. Dà la distanza minima fra le superfici triangolate e i due punti che la
realizzano (`implantPointLPS`, `targetPointLPS`), oppure il motivo per cui non è determinabile:

- struttura assente dal caso, mesh assente o non valida, superficie aperta;
- canale solo tracciato: la distanza è dalla **linea**, non dalla parete del canale;
- involucro dell'impianto diverso dalle quote attuali del catalogo.

`overlaps` vale anche quando un solido è tutto dentro l'altro e le superfici non si toccano.

## Limiti

- **Geometria nominale.** L'impianto è un tronco di cono fra i diametri A e B del catalogo. Filetto,
  collo e profilo reale dell'apice non ci sono: nessuna quota pubblicata, nessuna misura.
- **Sfaccettatura.** L'involucro ha 64 lati inscritti nel cerchio: la distanza può risultare più grande
  del vero fino a `facetingBoundMM` del rapporto (più quello dell'altro impianto).
- **Strutture segmentate.** L'errore di segmentazione, della CBCT e della registrazione non è stimato.
- **Osso.** Il rapporto dice se l'impianto è dentro, fuori o attraversa la superficie. Non quantifica
  l'esposizione e non misura la profondità dalla cresta.
- **Divergenza.** È fra gli assi degli impianti, prima dei MUA.
- **Nessuna soglia clinica.** Le distanze sono geometriche; non sono margini di sicurezza.
- Gli articoli senza quote esterne pubblicate non si possono posare.
