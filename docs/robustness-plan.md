# Lorx: piano di consolidamento

Riferimento: `docs/robustness-review.md` (i numeri tra parentesi sono i punti della revisione).
Stato del piano: voci 1, 3, 4 e 5 completate il 2026-12-23, le altre in attesa di approvazione. Ogni voce è rilasciabile da sola.

## Decisioni tecniche

- **Elixir 1.20.5 con OTP 27.3.4.21.** Per la build Docker esiste l'immagine `hexpm/elixir:1.20.5-erlang-27.3.4.21-debian-bookworm-20261218-slim`. La combinazione configurata nel commit `de98855` (1.20.5, OTP 27.0, `bookworm-20260610-slim`) non è presente su Docker Hub: è una causa probabile, non confermata, del ritorno alla 1.19.5.
- **LiveView 1.1.36, non 1.2.** Contiene le correzioni per gli avvisi di Elixir 1.20 e resta nella serie già in uso.
- **Orari in ora italiana.** Nessuna migrazione dei dati; il container userà `Europe/Rome`.
- **Dispositivi disattivati, non eliminati.** Programmi e storico restano.
- **Nessuna nuova libreria.** Credo e Dialyxir sono fuori dal piano.

## Voci

### 1. Toolchain e controlli automatici (11, 12): `done`

- **Obiettivo:** una sola versione di Elixir ovunque, test verdi che non contattano dispositivi reali, deploy solo dopo la CI.
- **File:** `.tool-versions`, `mix.exs`, `mix.lock`, `Dockerfile`, `.github/workflows/*.yml`, `config/*.exs`, `lib/lorx/application.ex`, `test/**`, i tre template non formattati, `README.md`.
- **Verifica:** format, `compile --warnings-as-errors` e `mix test` passano in locale e in CI; durante i test non parte alcuna richiesta HTTP; l'immagine Docker si compila; il deploy esegue le migrazioni.
- **Esito (2026-12-23):** 48 test su 48, format e compilazione strict puliti, in locale e in un container `elixir:1.20.5-otp-27` con gli stessi passi della CI. L'immagine di produzione si compila, applica le 9 migrazioni e risponde 200 sulle pagine principali. I workflow su GitHub e il deploy reale non sono stati eseguiti.
- **Soluzione adottata:** nei test un adapter Tesla in memoria sostituisce la rete, quindi non è servito modificare `application.ex`.
- **Correzione collegata:** `enabled` ora vale `true` anche nello schema, come nel database.
- **Correzione dopo il primo run su GitHub (51315023431):** eliminando un dispositivo appena creato, il processo andava in crash ripetuto. Ora termina normalmente, e fermare un processo già terminato non è un errore. Anticipa una parte della voce 7.
- **Emerso:** `mix hex.audit` segnala vulnerabilità note in `tesla`, `mint`, `ecto`, `db_connection`, `postgrex`, `swoosh` e `decimal`. Da trattare in una voce separata.

### 2. Segreti e accesso (4): `todo`

- **Obiettivo:** nessun segreto versionato e accesso protetto.
- **File:** `.env`, `.env.example`, `.gitignore`, `docker-compose-prod.yml`, `deploy.yml`, `config/prod.exs`, `config/runtime.exs`, `lib/lorx_web/router.ex`.
- **Verifica:** l'app non si avvia senza i segreti; le pagine e `/api/current` rispondono 401 senza credenziali; la dashboard si connette dall'host configurato.
- **A tuo carico:** creare i secret su GitHub e cambiare la password del database.

### 3. Fuso orario e fasce notturne (3): `done`

- **Obiettivo:** programmi attivi nell'ora e nel giorno corretti, con una sola funzione pura per controllo e UI.
- **File:** `Dockerfile`, `docker-compose-prod.yml`, `lib/lorx/management/schedule.ex`, `lib/lorx/management.ex`, `lib/lorx/shelly/device_state.ex`, `lib/lorx_web/controllers/schedule_html.ex`, test.
- **Verifica:** test su fascia diurna, notturna, passaggio domenica-lunedì, estremi e sovrapposizioni; nel container `NaiveDateTime.local_now/0` restituisce l'ora italiana.
- **Soluzione adottata:** `Schedule.active_at?/2` e `Schedule.find_active/2`, funzioni pure che ricevono l'ora locale. Una fascia notturna appartiene al giorno in cui inizia. Con fasce sovrapposte vince quella creata per prima.
- **Esito (2026-12-23):** 57 test su 57, format e compilazione strict puliti; nell'immagine di produzione, con il `TZ` del compose, l'ora locale è quella italiana. Rilascio in produzione non eseguito.
- **Effetto al rilascio:** i programmi si attiveranno 1 ora prima di adesso (2 in estate).

### 4. Errori espliciti e supervisione (1, 2, 6, 7, 16): `done`

- **Obiettivo:** un dispositivo o misuratore guasto non influisce sugli altri.
- **File:** `lib/lorx/shelly/*`, `lib/lorx/power_meter/*`, `lib/lorx/collector/collector.ex`, `lib/lorx/application.ex`, dashboard e API, test.
- **Verifica:** con `tC: null`, JSON non valido, HTTP 500, connessione rifiutata e timeout, gli altri dispositivi restano attivi; terminando il `DynamicSupervisor` i dispositivi vengono ricaricati; la dashboard si apre con un dispositivo irraggiungibile; le letture mancate non finiscono nello storico.

- **Soluzione adottata:**
  - `Lorx.JsonClient` restituisce `{:ok, map} | {:error, reason}`, con timeout di 2 secondi per la connessione e per ogni attesa di dati. Usa Mint in modalità passiva, così i messaggi TCP tardivi non arrivano ai GenServer.
  - `Lorx.DevicesSupervisor` (`:rest_for_one`) ricarica i dispositivi se il loro supervisore riparte; `Lorx.MetersSupervisor` isola i misuratori.
  - L'ultimo stato è salvato nel `Registry`: dashboard e API non attendono i processi. Non è servita una tabella ETS dedicata.
  - L'energia (`wh`) conta solo il tempo coperto da letture valide.
- **Anticipato dalla voce 6:** la dashboard riceve gli aggiornamenti anche in modalità manuale; `updated?` è stato rimosso.
- **Esito (2026-12-23):** 78 test su 78. Release di prova con 7 dispositivi simulati, di cui 6 guasti, e misuratore irraggiungibile: nessun riavvio, storico solo per il dispositivo sano, dispositivi ricaricati dopo la terminazione del supervisore. Hardware reale e aspetto nel browser non verificati.
- **Limite:** un database non disponibile a lungo può ancora far riavviare l'applicazione.
- **Decisione (2026-12-23):** in AUTO, se il sensore non è leggibile, il relè resta com'è, anche se è acceso. Nessuno spegnimento automatico.

### 5. Filtro dello storico (5): `done`

- **Obiettivo:** il filtro restituisce solo il dispositivo scelto.
- **File:** `lib/lorx/management.ex`, `temperature_history_controller.ex`, test.
- **Verifica:** test di regressione con più dispositivi; un ID non valido non causa un errore 500.

- **Soluzione adottata:** un'unica `Management.list_history/3` con opzioni `:device_id` e `:max_points`; rimosse le varianti ambigue e due funzioni inutilizzate. Il menu ha la voce "Tutti i dispositivi", usata anche per gli ID non validi. `max_points` è ora un limite effettivo: prima si poteva arrivare quasi al doppio.
- **Per la voce 7:** il menu elenca solo i dispositivi attivi, quindi lo storico di uno disattivato non sarà selezionabile. Da decidere in quella voce.

### 6. Modalità persistente (9; il punto 8 è già risolto): `todo`

- **Obiettivo:** ON/OFF sopravvive ai riavvii.
- **File:** nuova migrazione, `lib/lorx/management/device.ex`, `lib/lorx/management.ex`, `lib/lorx/shelly/*`, `device_component.ex`, test.
- **Verifica:** migrazione su database vuoto ed esistente; OFF mantenuto dopo il riavvio del processo.

### 7. Ciclo di vita dei dispositivi (10): `todo`

- **Obiettivo:** "Elimina" disattiva il dispositivo e ferma il processo; il riavvio da `/admin` riavvia davvero.
- **File:** `lib/lorx/management.ex`, `lib/lorx/shelly/device_supervisor.ex`, controller e template dei dispositivi e admin, test.
- **Verifica:** un dispositivo con programmi e storico si disattiva senza errori e non riparte; la modifica funziona anche a processo fermo.
- **Attenzione:** disattivare non spegne il relè. Proposta: inviare prima lo spegnimento e segnalare all'utente se fallisce.

### 8. Logica pura e pulizia (13, 17, 18, idiomi): `todo`

- **Obiettivo:** estrarre `decide/3`, passare la configurazione come opzioni, rimuovere il codice inutilizzato, includere gli asset in locale.
- **Verifica:** i test delle voci precedenti restano verdi; la UI funziona senza Internet.

## Fuori dal piano per ora

Spegnimento automatico del relè (14), da verificare sui modelli in uso, e crescita dello storico (15).
