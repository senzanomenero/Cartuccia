# Cartuccia — Design system (vincolante)

Riferimento di qualità: **Pulizia** (`Sources/Cartuccia/Cleanup/CleanupPage.swift`, `CleanupStyle.swift`).
Ogni nuova vista si misura con lei. Se una scelta qui non basta, si copia la Pulizia, non si inventa.
Riferimento estetico dell'utente: CleanMyMac. Principio: **tutto in un solo blocco**, pagine dentro la finestra,
niente fogli o finestre sopra se non indispensabili.

## 1. Superfici (dal fondo verso l'alto)

| Livello | Dove | Token | Valori |
|---|---|---|---|
| 0 · Sfondo finestra | pagine Thor/Cartuccia, sempre scure | `ThorBackdrop` | `#3B3473 → #17132E` + luce `#9A90E0` 50% in alto a sinistra, ombra `#5C5294` in basso a destra |
| 0 · Foglio cartelle chiaro | Esplora file, pagine dentro le cartelle | `LogoWhiteBackdrop` | `#E3E1DA → #C4C0B5`, luce `#F5F4EF`, ombra `#A9A498` |
| 0 · Foglio cartelle scuro | idem con macOS scuro | `LogoDarkBackdrop` | `#34322E → #1E1D1B`, luce `#57544D`, ombra nera 35% |
| 1 · Blocco | cartelle, pannello destro, moduli | `glassBlock()` | bianco 5%, bordo bianco 9%, raggio 18 |
| 2 · Pillola/card | sezioni degli strumenti | come `SectionCard` | sfumatura colore-sezione 12% → bianco 5%, bordo bianco 10% (20% al passaggio), raggio 22 |
| 3 · Elementi interni | chip, campi, barre | `Capsule`, `SheetFieldBox`, `thorField()` | `primary` 6–8%, bordo `primary` 14% |

- Divisori interni: `ThinLine` (`primary` 7%). Mai `Divider()` grigio pieno dentro una card.
- Raggi: **22** card/pillole, **18** blocchi, **14** riquadri interni (pozzetti immagine), **7** campi, `Capsule` per chip e pulsanti.
  Sempre `style: .continuous`.
- Carattere: `.rounded` ovunque (titoli `.bold`/`.semibold`, numeri `.monospacedDigit()`).

### Chiaro / scuro
- Sulle pagine Thor/Cartuccia: testi bianchi (`.white`, secondari `.white.opacity(0.55)`).
- Sul foglio delle cartelle (chiaro o scuro, segue macOS): solo `.primary` / `.secondary`. Le tinte di bordo e
  titolo usano il **tono scuro** della sfumatura sul foglio chiaro e il **tono chiaro** sul foglio scuro
  (sul beige i toni chiari spariscono).
- Opacità delle tinte di sfondo: sul foglio chiaro +0,04 / -0,04 rispetto allo scuro, mai oltre 0,45.

## 2. Palette

- **Indaco dell'app** (`Color.cartuccia`): `#5C5294` chiaro / `#8A80D8` scuro. Riservato ad azioni principali,
  selezione, accento. Pulsante principale = capsula `#8A80D8 → cartuccia → #3B3473` (`ConfirmButton`).
- **Crema della C**: `#F5F4EF → #D3D0C6` (`SavesLogo.cream`) per i loghi degli strumenti (`CreamGlyph`).
- **Tasti del Thor** (stati e colori secondari, `ThorHome`): verde `#009640`, blu `#005B9A`, giallo `#F3C704`,
  rosso `#E4001B`; lavanda `#8A80D8` (stato medio), menta `#5FD38E` (tutto a posto).
- **Sfumature delle icone** (`ToolStyle.section`): sempre coppia cima chiara → fondo saturo, presa da qui:
  verde `5FD38E→009640` · blu `5AA8E6→005B9A` · cielo `9EDCFF→2B6FE0` · giallo `FFE45C→F3C704` ·
  ambra `FFD99A→C9781E` · rosso `FF6B78→E4001B` · viola `D3C4FF→7552E8` · rosa `FFB3D1→E0457B` ·
  acqua `7FE3D4→0E8C86`.
- **Applica patch**: i 4 tasti veri del Thor Rainbow (`ThorABXY`): ROM base = giallo `F6D02A→DCB300`,
  Patch = rosso `EA2236→C80018`, LED del vano al lavoro = blu `1A6EAB` (pulsa), cartuccia pronta = verde
  `14A251` (LED fisso, bagliore morbido, spunte di stato).
  - **Tessere squircle** (`FreeIcon`) sopra il vano: spente = neutre in contrasto inverso col tema (grafite
    `55535C→323137` sul chiaro, avorio `E4E1D9→BFBBB1` sullo scuro) con bordo tratteggiato; accese = giallo/rosso
    pieni con spring secca e × discreta. Niente bagliori né ombre sulle tessere. È la tessera intera a cadere nella fessura.
  - **Vano = scocca antracite OPACA anche col tema chiaro** (`BayShell`: `3B3A41→1E1D22` scuro, `4B4950→2B2A2F`
    chiaro, più morbida e calda): mai una scocca chiara o traslucida. 3 livelli: parete posteriore con gola e invito
    semicircolare, oggetti e bagliore in mezzo, labbro anteriore (LED, tampografia) davanti.
  - **Tampografia «CARTUCCIA»** sul labbro: lettera per lettera nei 4 colori del Thor Rainbow (rosso, giallo,
    verde, blu `3A8FD0`), `.rounded .heavy` 11 pt, opacità 0,8. Unico punto in cui i 4 colori stanno insieme.
  - **Coriandoli geometrici** (`ConfettiBurst`) all'espulsione: quadratini, rombi, crocette nei 4 colori, dalla
    fessura verso l'alto ad arco, una passata sola di 0,8 s, niente resta dopo.
  - **Fascia di stato unica in alto** (`BannerLine`): invito, verifica della patch, errori o cartuccia pronta sempre
    nella stessa posizione centrata; sparisce durante il lavoro. Niente altri riquadri di stato nella pagina.
  - Etichetta vuota della cartuccia = adesivo bianco con l'icona indaco. Tutta la pagina accetta i file
    trascinati. Azione principale resta la capsula indaco dell'app.
- Niente arancione come colore di ruolo (scelta dell'utente), niente grigi «di sistema» come riempimento di card.

## 3. Card interattive (costruzione «Pulizia»)

- Tutta la card è cliccabile (`contentShape` sulla forma), non solo il testo.
- **Icona** libera, senza riquadro: `ToolIcon` (simbolo pieno sfumato, filo di luce in alto, ombra del colore
  di fondo). Misure: grande `min(110, h·0.30)`, larga `min(84, h·0.55)`, piccola `min(52, h·0.34)`.
- **Passaggio del mouse**: icona `rotationEffect(-6°)` + `scaleEffect(1.08)`; card `scaleEffect(1.015)`, bordo
  da 10% a 20%, ombra colorata `bottom.opacity(0.35)` raggio 16 y 6; freccetta `›` da 35% a 90% e +3 pt.
  Tutto con `.spring(response: 0.3, dampingFraction: 0.7)`.
- **Spenta** (vuota / non disponibile): icona `dimmed` (saturazione 0, opacità 0,35). Nella Pulizia la card
  intera si spegne e non risponde; negli slot da riempire la pillola resta **leggermente tinta** del suo colore
  (10% → 4%) con bordo tratteggiato: invita a riempirla.
- **Accesa**: icona a colori pieni con un piccolo rimbalzo all'arrivo, pillola nel suo colore netto
  (≈38% → 16% scuro, 32% → 14% chiaro), bordo pieno nel tono del colore, ombra colorata.
- Rilascio di file sopra: bordo pieno, tinta al 30%, `scale 1.02`.
- Numeri grandi `.rounded .bold` con `contentTransition(.numericText())`; testi secondari su una riga sola solo
  se lo spazio è garantito, altrimenti `fixedSize(horizontal: false, vertical: true)`.

## 4. Animazioni

- Entrata nelle pagine: `ThorHome.Appear` (opacità + 10 pt, `.smooth(0.32)`, 35 ms tra un blocco e l'altro).
  Solo entrando nella pagina, non al cambio di scheda. Cambio di pagina dalla barra laterale: senza animazione.
- Micro-interazioni: `.spring(response: 0.3, dampingFraction: 0.7)`.
- Trasformazioni di layout (card che si fondono, si aprono a pagina intera): `.spring(response: 0.55…0.6,
  dampingFraction: 0.82…0.86)`; ritorno uguale all'andata.
- Cambi di stato di colore/testo: `.smooth(duration: 0.2…0.25)`.
- Luci che scorrono: una passata sola (`easeInOut 0.7`) al passaggio del mouse o a un evento; mai in loop veloce.
  Attese: anelli/archi che respirano o girano lenti (≥ 1,2 s per giro).
- Durata minima visibile di un'animazione legata a un lavoro istantaneo: 0,75 s (non deve lampeggiare).
- Geometria SEMPRE da `GeometryReader` o frame fissi: nessuna animazione deve cambiare l'altezza della pagina,
  spostare i blocchi vicini o far comparire barre di scorrimento.
- Rispettare «Riduci movimento» dove l'animazione è decorativa (dissolvenza al posto del movimento).

## 5. Anti-pattern vietati

- Box grigi piatti (`Color.primary.opacity(0.05)` + bordo grigio) come card principali.
- `ProgressView` lineari o spinner di sistema come unico segno di lavoro: si disegna l'attesa nel linguaggio
  della pagina (anelli a mezzaluna, minigiochi, icone che si fondono).
- `.borderedProminent` grigio/blu di sistema per l'azione principale: si usa la capsula indaco (`ConfirmButton`).
- Testi troncati con «…» in titoli, avvisi o note: se non ci sta, si va a capo o si riduce il carattere
  (`minimumScaleFactor`), mai tagliare un messaggio.
- Elementi ridondanti: stessa informazione in due posti, pulsanti decorativi («+» tra due card), etichette
  che ripetono il titolo.
- Barre di scorrimento visibili (`.scrollIndicators(.never)`, `ThorScroll` con freccetta).
- Opacità sovrapposte che fanno colori «fangosi» (due card semitrasparenti una sull'altra).
- Arancione come colore di ruolo, loghi/marchi ufficiali dentro il progetto.
- Animazioni a scatti: niente `repeatForever` lineari veloci, niente salti di layout, niente transizioni
  `scale` sotto 0,95.

## 6. Gioca sul Mac (layout definitivo)

- Pagina con due schede a capsula: **Gioca** | **Impostazioni**; a destra della fila la capsula dell'audio
  **Mac | Thor** (come la lingua nella pagina Cartuccia). Sempre scura (`ThorBackdrop`), niente scorrimento.
- **Hero** (`PlayStage`, scheda Gioca, ~60% della larghezza): tutta la card è il pulsante «Avvia lo schermo».
  Superficie indaco elettrico → viola vivo → notte con filo di luce in alto; al centro `PlayKey` = squircle giallo
  Thor con spessore 3D che si solleva al passaggio e affonda al clic (nessun puntino accanto). In alto a sinistra
  `layoutChip` (disposizione in uso, clic = Impostazioni), in basso titolo e scorciatoie ⌘F · ⌘S · ⌘Q.
  Sfondo: `FloatingPadGlyphs`, 17 simboli dei controller a bassa opacità con urti elastici tra loro e coi bordi,
  respinti dal puntatore entro 120 pt e poi di nuovo alla deriva; ogni 7 s cambiano famiglia (ABXY → △○×□ →
  dischi Xbox). «Riduci movimento» = fermi. A destra «Ultimi giochi» in griglia da 3 (`RecentGameTile`).
- **Tre disposizioni** (`ScreenMirror.Layout`, tessere in Impostazioni → Disposizione, valori vecchi → Libera):
  - **Grande**: solo lo schermo superiore, a schermo intero;
  - **Piccolo**: solo lo schermo inferiore, a schermo intero;
  - **Libera**: due finestre SENZA barra del titolo, spostabili ovunque: ⌥ + trascinamento, maniglia compatta
    che compare fermando il puntatore in alto al centro (fascia sensibile solo lì), cornice di trascinamento di
    10 pt su lati e sotto; posti ricordati. Menu «Schermo» nella barra della finestra del Thor: «Allinea come il
    Thor» / «Affianca orizzontalmente», schermo intero per monitor, Cambia schermo ⌘S.
  Capsula verde **Display Autosync** nell'intestazione della Disposizione: i giochi a uno schermo vanno da soli sul
  Grande, quelli a due usano Libera; scegliere Grande o Piccolo la spegne.
- Impostazioni: Disposizione + Mouse | Qualità (risoluzione, fluidità, «Conchiglia chiusa: continua sul Mac»
  SPENTA di base, con l'avviso sul calore).

## 7. Catalogo emulatori («App e aggiornamenti» → Emulatori)

- Tre sezioni dall'alto: **Installati sul Thor** (richiudibile, aperta di base) · **Altri installati** (fuori
  catalogo) · **Catalogo disponibile** (richiudibile).
- Righe degli installati (`AppRow`): badge di canale distinti — **Stabile · N** giallo Thor pieno, **Beta · N**
  lavanda con bordo tratteggiato (mai il generico «Aggiorna» per una Beta). Pillola **Beta** per emulatore:
  accesa = sfumatura lavanda `A59CF0→6F64C8`, bordo luminoso `D3CCFF` e bagliore; spenta = solo contorno
  tratteggiato al 16% e testo al 38%. «Da un'altra fonte» rosso tenue senza pulsanti distruttivi.
- Catalogo: in cima le **pillole dei filtri** (`CatalogFilterBar`: «Tutte» + Nintendo, PlayStation, Sega, Arcade,
  Altre console, Multi-sistema, PC, Avventure, con il numero; accesa = indaco dell'app), sotto **la stessa griglia
  delle sezioni installate** (2 colonne nelle finestre larghe; niente intestazioni per console). Scheda
  (`CatalogCard`) ORIZZONTALE come `AppRow` (raggio 14, margini 12/9), ma arretrata: fondo bianco 2,5% (4,5% al
  passaggio), bordo CONTINUO più tenue degli installati (bianco 5% contro 8%; 10% al passaggio), niente tratteggio.
  A sinistra l'icona vera alla stessa misura degli installati (38 pt, `EmulatorIconView`) quasi grigia
  (`saturation 0.08`, opacità 0,75) che prende colore al passaggio; al centro riga 1 = nome + console discreta
  (bianco 40%) + micro-badge «Doppio schermo» solo dove è vero, riga 2 = descrizione fattuale di 4–6 parole su una
  riga; a destra l'azione compatta (`CatalogActionPill`), con gerarchia distinta:
  - **Installa** (installazione diretta di Cartuccia: APK ufficiale, conferma con nome, versione e dominio) =
    pillola *tinted* a riposo (lavanda `B4ADDC` al 14%, bordo lavanda 35%, testo bianco 90%), che al passaggio sul
    pulsante o sulla scheda si riempie dell'indaco dell'app (`Color.cartuccia` 85%);
  - **Play Store** (rimando esterno: apre la pagina sul Thor) = pillola neutra (bianco 6%, bordo 10%, testo 65%,
    icona del collegamento esterno), un po' più chiara solo al passaggio sul pulsante.
  Mai schede senza azione (`Entry.installable`).
- Icone: `Resources/EmulatorIcons/<pacchetto>.png` 128×128, generate dalle fonti ufficiali (`--icone-emulatori`),
  ignorate da git e copiate da build.sh; senza file, l'iniziale su un riquadro bianco 10%.

## 8. Avvio di un gioco e scelta dell'emulatore

- **Un solo dialogo** «Giocare a «…»?» (`GameLauncher.confirmAndPlay`) per il doppio clic nella griglia e per il `▶`
  del pannello del gioco. Il pannello resta com'è: nessun menu o controllo attorno al `▶`.
- Con **2+ emulatori adatti installati** sul Thor il dialogo mostra il selettore compatto **Avvia con:**
  (`LaunchDialogAccessory`): prima **Automatico · <emulatore effettivo>**, poi gli emulatori installati nell'ordine
  della scelta automatica. Con un solo emulatore niente selettore: resta la frase «Si avvia sul Thor con …».
- **Automatico** = l'emulatore di Cocoon per quel gioco (o l'ultimo usato nella sua cartella); senza Cocoon, gli
  standalone installati con priorità a quelli per i due schermi su DS/3DS, in coda i multi-sistema (RetroArch,
  Lemuroid). RetroArch compare una volta sola, con il core già scelto da ES-DE o da Cocoon (nessun selettore di core).
- Sotto il selettore la casella **Non mostrare più per questo gioco** e una riga piccola in grigio secondario che
  ricorda il tasto destro. «Gioca» salva la scelta SOLO per quel gioco (`LaunchPrefsStore`,
  `avvio-giochi.json`, chiave `console|percorso nella cartella della console`): i giochi nuovi chiedono sempre.
- Emulatore salvato poi disinstallato → si torna ad Automatico e il dialogo ricompare (anche con la casella spuntata),
  con la riga «L'emulatore scelto per questo gioco non è più sul Thor».
- **Tasto destro sul gioco**: sottomenu **Avvia con ›** (2+ emulatori; spunta sulla scelta attiva, un clic avvia
  subito e la ricorda) e **Mostra conferma all'avvio** se la conferma era stata tolta.
- «Ultimi giochi» di Gioca sul Mac: un clic, nessun dialogo, stessa scelta (preferenza del gioco → Automatico).
- Rinomina, rinomina pulita, spostamenti e ⌘Z portano con sé le scelte del gioco.
- Emulatori e registro di Cocoon si leggono in sottofondo appena la libreria è pronta (e di nuovo dopo ogni
  installazione o disinstallazione da App e aggiornamenti): «Avvia con ›» c'è già al primo tasto destro.
- Emulatori fuori da ES-DE con un avvio PROVATO da Cartuccia (`ESDELaunch.Catalog.cartucciaExtras`): PokeDaisy per
  NDS, GBA, GB e GBC (`LibraryActivity`, VIEW + `file://` + tipo `application/octet-stream`).

## 9. Testi

- Interfaccia in italiano (chiavi) con traduzione inglese: `L("…")`, poi `Scripts/strings.sh` e
  `Resources/Localization/en.json`. Pulsanti con sola icona: `.iconHelp(...)`.
- Frasi brevi, per un non tecnico; i dettagli lunghi nel suggerimento (`.help`).
