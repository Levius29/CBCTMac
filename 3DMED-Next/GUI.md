# Schermata di lavoro di 3DMED Next

Codice in `Sources/ThreeDMedNext/UI/`. Nero e lime: lime = attivo o selezionato, arancio = riferimenti, viola = nervo, niente azzurro.

## Come si usa

| Gesto | Effetto |
|---|---|
| Clic o trascinamento (Cursore) | muove il cursore in tutte le viste |
| Rotella / due dita | scorre le sezioni (lungo l'arcata nelle viste dell'arcata) |
| ⌘ + rotella o pizzico | zoom |
| Tasto destro trascinato | contrasto |
| Opzione o tasto centrale | sposta l'immagine |
| Doppio clic o freccette | ingrandisce il riquadro |

Fasi: **Esame** (assiale, coronale, sagittale, 3D) · **Denti** (panoramica, assiale con arcata, 3D, cinque sezioni) · **Impianti** (assiale, vestibolo-linguale, mesio-distale, panoramica, 3D) · **MUA, Barra, Dima** (3D grande e pannello).

## Regole

- Ogni dato clinico passa da `CaseStore`: arcata, nervi e impianti si annullano con ⌘Z.
- L'arcata salva i punti posati; la curva morbida si ricalcola.
- Il nervo ha un diametro indicativo di 2,8 mm, uguale per tutti.
- Le misure restano a schermo: nel caso non esiste ancora un tipo per salvarle.
- I voxel non si salvano (in carico a chi cura la persistenza dei volumi).

## Collaudo su Mac, da fare

1. `swift build` e `swift test` in `3DMED-Next/`, poi avvio dell'app.
2. Apri TAC da cartella, da un file solo e da DICOMDIR; una serie compressa; una serie con una fetta mancante deve essere rifiutata.
3. Lati: la destra del paziente sta a sinistra dello schermo in assiale, coronale e panoramica.
4. Una misura su un oggetto di dimensione nota, in ognuna delle tre sezioni.
5. Arcata, panoramica e sezioni: la linea bianca sull'assiale corrisponde alla sezione centrale.
6. Nervo: tracciato, correzione di un punto, annulla.
7. Impianto: inserimento, spostamento, inclinazione dall'apice, annulla; il contorno coincide con il 3D.
8. Fasi MUA, Barra, Dima: i pannelli funzionano come prima.

## Non fatto

- Contorni delle scansioni registrate sulle sezioni (arrivano con la registrazione, PR 17, da portare nei nuovi riquadri).
- `ExamView.swift` non è più usato: resta per non creare conflitti finché PR 17 non è unita.
