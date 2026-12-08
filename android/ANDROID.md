# Qui-Distributori per Android e Android Auto

È la versione Android dell'app iOS/CarPlay in `ios/`, fatta allo stesso modo:

- **Sul telefono** si vede la web app pubblicata (`MainActivity`), così l'interfaccia resta una sola.
  La WebView di Android non ha la lettura vocale del browser: `LetturaVocale.kt` la ricrea con la
  sintesi vocale del telefono, così la voce *Lettura vocale* compare e funziona come nel browser.
- **In auto** (`app/…/auto/`) si usano i modelli di schermata di Google per la categoria
  **Carburante** (*Fuel*):
  1. **Mappa** (`PlaceListMapTemplate`): i distributori più economici vicini, numerati e colorati
     (verde, giallo, rosso) come nella web app, con l'elenco accanto. Il prezzo sta nell'elenco,
     perché Android Auto accetta solo 2 o 3 caratteri dentro i segnaposto.
  2. **Elenco** (`ListTemplate`): tutti, ordinati per prezzo.
  3. **Carburante** (`ListTemplate`): carburante, self/servito, raggio.
  4. **Dettagli** (`PaneTemplate`): prezzi, distanza, indirizzo e **Naviga**, che apre il
     navigatore dell'auto (Google Maps, Waze…).
- **Dati**: le stesse tessere JSON che `aggiorna_prezzi.py` pubblica su GitHub Pages.
- `core/` è la logica pura (Kotlin), cioè la traduzione di `core.js`, con i test.
  È uguale a `ios/QuiDistributori/Core/Logica.swift`: se cambi una regola, cambiala in tutti e tre.

Il workflow **App Android (Android Auto)** compila l'app su un computer di GitHub e ne prova
la logica. Non serve un Mac né Android Studio.

## Provarla subito (senza Google Play)

Serve un telefono Android.

Il modo più semplice: dal telefono apri
https://github.com/quivicino/Distributori/releases/download/qui-car-android/QuiCar.apk
(è sempre l'ultima versione di main; non serve un account GitHub) e passa al punto 3.

1. Oppure apri l'ultima esecuzione verde di *App Android (Android Auto)* in
   https://github.com/quivicino/Distributori/actions/workflows/android.yml
2. In fondo, alla voce **Artifacts**, scarica `qui-distributori-prova-apk`. È uno zip con dentro `QuiCar.apk`.
3. Copia l'APK sul telefono e aprilo. Android chiede di consentire l'installazione da questa fonte.
4. Abilita le app di prova in Android Auto:
   - Impostazioni del telefono › App › Android Auto › *Impostazioni aggiuntive nell'app*
     (oppure apri Android Auto).
   - Tocca 10 volte **Versione** per attivare le *Impostazioni sviluppatore*.
   - Nel menu ⋮ › *Impostazioni sviluppatore*, attiva **Origini sconosciute**.
5. Collega il telefono all'auto: Qui-Distributori compare tra le app.

Dall'8 dicembre 2026 l'APK è firmato con la chiave di caricamento del Play Store (impronta SHA-256
`9F:AE:F3:80:CA:DE:0E:15:EE:F2:87:E2:32:9B:2E:80:89:6B:10:C3:52:34:46:BF:E2:40:31:87:A0:91:B3:D0`),
la stessa registrata nella verifica dello sviluppatore Android: le versioni nuove si installano sopra
le vecchie. Chi ha ancora una versione precedente (firmata con la chiave di debug) deve
disinstallarla una volta prima di installare la nuova.

Senza auto si può provare sul PC con il **Desktop Head Unit** di Google, che fa parte di
Android Studio (*SDK Manager › SDK Tools › Android Auto Desktop Head Unit Emulator*).

## Google Play (test interno)

Android Auto può non mostrare le app installate dal file APK, anche con *Origini sconosciute*
attiva. Con il **test interno** del Play Store l'app si installa dal Play Store solo sui telefoni
dei tester scelti, senza pubblicarla per tutti.

- Firma: chiave di caricamento (*upload key*) nei secret del repository
  `QUICAR_UPLOAD_KEYSTORE_BASE64` (file .jks in base64) e `QUICAR_UPLOAD_KEYSTORE_PASSWORD`
  (password del file e della chiave, alias `upload`). Google firma poi l'app con la sua chiave
  (*Firma dell'app di Google Play*); se la chiave di caricamento si perde, si chiede a Google di
  sostituirla da Play Console.
- Il workflow **App Android (Android Auto)** produce `QuiCar.aab`: nella pagina dell'esecuzione
  (*Artifacts › qui-car-play-store-aab*) e, da main, con il link fisso
  https://github.com/quivicino/Distributori/releases/download/qui-car-android/QuiCar.aab
- Ogni esecuzione ha un numero di versione (versionCode) più alto: Play Console accetta solo
  numeri nuovi.
- In Play Console: *Test › Test interno › Crea nuova release*, carica `QuiCar.aab`, aggiungi i
  tester (indirizzi Gmail) e manda loro il link di invito. Prima disinstallare l'APK di prova:
  ha una firma diversa.
- Per tutti (produzione) Google controlla le app per l'auto prima di approvarle (regole di
  qualità per Android Auto).

## File

- `settings.gradle.kts`, `build.gradle.kts`, `gradle.properties`, `gradlew*`, `gradle/`: progetto Gradle
- `core/`: dati, lettura dei JSON e logica, con i test in `core/src/test`
- `app/src/main/AndroidManifest.xml`: categoria Android Auto *Fuel*, permessi di posizione e internet
- `app/src/main/kotlin/…/MainActivity.kt`: web app sul telefono
- `app/src/main/kotlin/…/auto/`: schermate per l'auto
- `app/src/main/kotlin/…/ArchivioPrezzi.kt`, `Posizione.kt`, `Preferenze.kt`: dati, GPS, scelte
