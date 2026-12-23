# Lorx: revisione di solidità, manutenibilità e idiomi Elixir

Data: 2026-12-23. Commit analizzato: `013052a`. Nessun file sorgente è stato modificato.

## Verdetto

La struttura di base è adatta al problema: un processo per dispositivo, `Registry` + `DynamicSupervisor`, PubSub tra polling, UI e storico, contesti Ecto. Non serve riscriverla.

La gestione dei guasti invece non è adeguata a un sistema che comanda un riscaldamento. Un singolo sensore difettoso può fermare il controllo di tutte le stanze, e un misuratore di potenza irraggiungibile può chiudere l'applicazione. Gli idiomi Elixir sono rispettati solo in parte: lo scostamento più importante è l'uso di `{:ok, :error}` per rappresentare un errore, da cui derivano diversi altri problemi.

## Metodo e limiti

Legenda delle evidenze:

- **Riprodotto**: eseguito su una copia del progetto, con Elixir 1.20.2, HTTP e database simulati.
- **Dal codice**: dedotto leggendo i sorgenti, non eseguito.

Non verificato: `mix test` (PostgreSQL non era raggiungibile), l'applicazione completa in esecuzione, l'hardware reale, la configurazione effettiva della macchina di produzione.

---

## Critici

### 1. Un sensore difettoso ferma il controllo di tutti i dispositivi (riprodotto): RISOLTO, voce 4 del piano

**Dove:** `lib/lorx/shelly/device_client.ex:7`, `lib/lorx/shelly/device_state.ex:97-112`, `lib/lorx/application.ex:33`

**Problema:** se un sensore risponde `"tC": null`, il calcolo `nil + 0.5` fa terminare il processo. Il processo riparte, rilegge lo stesso valore e termina ancora. Superati 3 riavvii in 5 secondi termina anche `Lorx.DeviceSupervisor`. Il supervisore principale lo riavvia, ma vuoto, perché `spawn_children/0` viene chiamata solo in `Application.start/2`.

**Impatto:** nella prova, con due dispositivi, dopo 1,5 secondi i figli attivi erano 0. L'applicazione sembra funzionare, ma nessuna stanza è più controllata e i relè restano nell'ultimo stato. Lo stesso accade con JSON non valido, perché `Jason.decode!` solleva un'eccezione.

**Rimedio:** servono entrambe le parti.

1. Trattare i guasti previsti (rete, HTTP, payload) come valori, vedi punto 6.
2. Legare il caricamento dei dispositivi al loro supervisore con `:rest_for_one`:

```elixir
defmodule Lorx.Devices.Supervisor do
  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    children = [
      {Registry, keys: :unique, name: Lorx.Device.Registry},
      Lorx.DeviceSupervisor,
      Supervisor.child_spec({Task, &Lorx.DeviceSupervisor.spawn_children/0},
        restart: :transient
      )
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end
end
```

Con `:rest_for_one`, se il `DynamicSupervisor` cade, il supervisore riavvia anche i figli successivi, quindi il `Task` ricarica i dispositivi. Il meccanismo è stato provato in isolamento: 2 figli prima del crash, 2 dopo.

### 2. Il misuratore di potenza può chiudere l'intera applicazione (riprodotto): RISOLTO, voce 4 del piano

**Dove:** `lib/lorx/power_meter/api_client.ex:4-17`, `lib/lorx/power_meter/server.ex:33-36`

**Problema:** `Tesla.get!` e `Jason.decode!` sollevano un'eccezione a ogni errore, e al riavvio il polling riparte senza attesa. Se l'errore è immediato, per esempio connessione rifiutata, i riavvii superano la soglia del supervisore principale.

**Impatto:** in un albero ridotto con lo stesso server, il supervisore principale era terminato entro 1 secondo. In una release questo chiude la VM; Docker la riavvia e il ciclo ricomincia. Se invece l'errore è un timeout lento, il server riparte all'infinito e perde i campioni accumulati. Una funzione accessoria compromette quindi quella principale.

**Rimedio:** restituire `{:ok, reading} | {:error, reason}`, mantenere il server attivo in caso di errore e mettere i misuratori sotto un supervisore separato. `Lorx.ExternalMeter.Server` segue già in buona parte questo schema.

### 3. Gli orari dei programmi usano fuso e giorno sbagliati (dal codice): RISOLTO, voce 3 del piano

**Dove:** `lib/lorx/shelly/device_state.ex:128-144`, `lib/lorx_web/controllers/schedule_html.ex:17-42`, `Dockerfile`, `docker-compose-prod.yml`

Sono tre problemi collegati:

- **Fuso orario:** né `Dockerfile` né `docker-compose-prod.yml` impostano un fuso, quindi `NaiveDateTime.local_now/0` nel container restituisce UTC. Rispetto all'Italia i programmi sono in ritardo di 1 ora d'inverno e 2 d'estate (gli orari salvati sono in ora italiana).
- **Giorno:** l'ora è locale, ma il giorno viene da `Date.utc_today/0`. Correggendo solo il fuso, tra mezzanotte e l'1 (o le 2) verrebbe usato il giorno precedente.
- **Fasce notturne:** una fascia 22:00–06:00 del lunedì si attiva lunedì alle 02:00 e non martedì alle 02:00, perché viene controllato solo il giorno corrente.

**Rimedio:** una sola funzione pura, con l'ora passata come argomento, usata sia dal controllo sia dalla UI. Provata sui quattro casi della fascia 22:00–06:00:

```elixir
def active_at?(%{start_time: from, end_time: to, days: days}, %NaiveDateTime{} = now) do
  time = NaiveDateTime.to_time(now)
  today = now |> NaiveDateTime.to_date() |> Date.day_of_week()
  yesterday = if today == 1, do: 7, else: today - 1
  enabled? = fn day -> Enum.at(days, day - 1) end

  if Time.before?(from, to) do
    enabled?.(today) and not Time.before?(time, from) and Time.before?(time, to)
  else
    (enabled?.(today) and not Time.before?(time, from)) or
      (enabled?.(yesterday) and Time.before?(time, to))
  end
end
```

Per il fuso, la soluzione più semplice è installare il pacchetto Debian `tzdata` nell'immagine e impostare `TZ=Europe/Rome`. Gli orari già salvati non vanno modificati.

Inoltre `Management.list_schedules/1` non ordina i risultati: se due fasce si sovrappongono, quella scelta non è garantita. Serve un ordinamento esplicito oppure un controllo di sovrapposizione.

### 4. Segreti nel repository e nessuna autenticazione (dal codice)

**Dove:** `docker-compose-prod.yml:9-10`, `.env`, `lib/lorx_web/router.ex:21-37`, `config/prod.exs:11`

**Problema:** `SECRET_KEY_BASE` e le credenziali del database di produzione sono versionati. La stessa chiave è presente in entrambi i file. L'applicazione è pubblicata sulla porta 80 senza login e `check_origin` è disattivato.

**Impatto:** chi legge il repository può firmare sessioni valide. Chi raggiunge la porta può accendere o spegnere il riscaldamento, modificare i dispositivi e usare `/admin`.

**Rimedio:** rigenerare la chiave e la password, spostarle nei secret dell'ambiente `prod` di GitHub, togliere `.env` dal versionamento e aggiungere un `.env.example`. Rimuovere i file dall'ultimo commit non basta, perché i valori restano nella cronologia. Per l'accesso, su una rete domestica `Plug.BasicAuth` dietro HTTPS o una VPN possono bastare. Impostare poi `check_origin` sugli host reali.

---

## Alti

### 5. Il filtro per dispositivo dello storico non filtra (riprodotto): RISOLTO, voce 5 del piano

**Dove:** `lib/lorx/management.ex:135` e `:160`, chiamata da `temperature_history_controller.ex:9`

**Problema:** `get_history_sampled/3` accetta come terzo argomento sia `max_points` sia `device_id`, entrambi interi. Vince sempre la prima clausola, quindi il dispositivo 3 viene letto come "massimo 3 punti".

**Impatto:** con 100 righe di 4 dispositivi e filtro sul dispositivo 3, sono tornate 4 righe, una per ciascun dispositivo. La query non conteneva alcun filtro su `device_id`.

**Rimedio:** una sola funzione con opzioni nominate, che elimina anche le varianti duplicate:

```elixir
def list_history(from, to, opts \\ []) do
  device_id = Keyword.get(opts, :device_id)
  max_points = Keyword.get_lazy(opts, :max_points, &default_max_points/0)
  # ...
end
```

Regola generale: le clausole di una funzione con la stessa arità devono distinguere forme diverse dello stesso argomento, non argomenti con significati diversi.

### 6. Gli errori sono rappresentati come successi (riprodotto): RISOLTO, voce 4 del piano

**Dove:** `lib/lorx/shelly/device_client.ex`, `lib/lorx/shelly/device_state.ex:24-58`

**Problema:** il client restituisce `{:ok, :error}`. I rami `else` dei `with` in `load/1` e nelle modalità manuali non vengono quindi mai eseguiti per un errore di rete. Inoltre lo stato HTTP non viene controllato.

**Impatto osservato:**

- con una risposta HTTP 500, `switch_on/1` restituisce `{:ok, :heating}`: la UI mostra acceso un relè che non ha eseguito il comando;
- in modalità `:on`, o all'avvio, un dispositivo irraggiungibile imposta `temp: :error`. Ecto non può salvarlo in un campo `:float`, quindi `Repo.insert!` farebbe terminare `Lorx.Collector.Monitor`;
- in modalità `:auto` viene mantenuta e ritrasmessa l'ultima temperatura. Lo storico la salva con un nuovo timestamp, quindi un sensore spento appare come una temperatura costante.

**Rimedio:** convenzione `{:ok, value} | {:error, reason}` e validazione al confine:

```elixir
def get_temp(ip) do
  with {:ok, %{"tC" => temp}} when is_number(temp) <-
         get_json(ip, "/rpc/Temperature.GetStatus?id=100") do
    {:ok, temp * 1.0}
  else
    {:ok, _payload} -> {:error, :invalid_payload}
    {:error, reason} -> {:error, reason}
  end
end
```

`get_json/2` accetta solo lo stato 200 e usa `Jason.decode/1`. Aggiungere allo stato `last_seen_at` e `last_error`, mostrare "non raggiungibile" nella UI e non salvare nello storico le letture mancate.

### 7. L'I/O di rete blocca i processi e la dashboard (dal codice): RISOLTO, voce 4 del piano

**Dove:** `lib/lorx/shelly/device.ex:33-36` e `:60`, `live_dashboard.ex:12-16`, `api/current_controller.ex:7-9`

**Problema:** le chiamate HTTP avvengono dentro il GenServer. Tesla attende 2 secondi per messaggio, ma non passa quel limite alla connessione Mint, il cui valore predefinito è 30 secondi. Nel frattempo `get_status/1` resta in coda e scade dopo 5 secondi.

**Impatto:** un solo dispositivo spento può impedire l'apertura della dashboard e far fallire `/api/current`. La dashboard interroga i dispositivi uno alla volta, quindi le attese si sommano.

**Rimedio:** impostare un timeout di connessione breve (1–2 secondi) in un unico client Tesla. Poi pubblicare l'ultimo stato in una tabella ETS letta dalla UI, oppure eseguire il polling con `Task.Supervisor.async_nolink`. Suggerisco ETS: è più semplice e le letture non dipendono dai dispositivi.

### 8. In modalità manuale la dashboard non si aggiorna (riprodotto): RISOLTO, voce 4 del piano

**Dove:** `lib/lorx/shelly/device_state.ex:40-78`, `device.ex:48`

**Problema:** i rami `:on` e `:off` non ricalcolano `updated?`. Nella prova la temperatura è passata da 20,0 a 23,4 e `updated?` è rimasto `nil`. Se il valore precedente era `true`, avviene l'opposto: ogni ciclo viene trasmesso.

**Rimedio:** togliere `updated?` dallo stato e confrontare gli snapshot in `Lorx.Device`:

```elixir
if snapshot(new_state) != snapshot(state), do: broadcast_status(new_state)
```

### 9. La modalità manuale si perde a ogni riavvio (dal codice)

**Dove:** `lib/lorx/shelly/device_state.ex:8` e `:21`

**Problema:** `load/1` imposta sempre `:auto`. Succede dopo un deploy, un crash o la semplice modifica del nome di un dispositivo.

**Impatto:** una stanza impostata su OFF può ricominciare a scaldare senza che nessuno lo abbia chiesto. È già annotato nel README, ma i punti 1 e 2 lo rendono più frequente.

**Rimedio:** colonna `mode` su `devices` con `Ecto.Enum`, salvata prima di applicare il comando.

### 10. Database e processi possono divergere (dal codice, `noproc` riprodotto)

**Dove:** `lib/lorx/management.ex:17-49`, `device_supervisor.ex:20-27`, `admin_controller.ex:8-15`

- `Lorx.Device.stop/1` su un processo non attivo termina con `:noproc`. La modifica è già salvata, ma l'utente riceve un errore 500.
- `delete_device/1` solleva `Ecto.ConstraintError` se esistono programmi o storico, perché le chiavi esterne usano `on_delete: :nothing`. In pratica un dispositivo usato non si può eliminare.
- "Riavvia tutti i device" chiama solo `start_child/1`: i processi attivi rispondono `{:error, {:already_started, _}}`, non vengono riavviati e il messaggio dichiara comunque successo.
- I risultati di `start_child/1` e `restart_child/1` vengono ignorati.

**Rimedio:** usare `DynamicSupervisor.terminate_child/2` dopo una ricerca nel `Registry`, trattando "non trovato" come successo. Per l'eliminazione, disattivare con `enabled: false`, che conserva lo storico (deciso). Nei changeset aggiungere `foreign_key_constraint/2`.

### 11. Non esiste un controllo di qualità efficace (parzialmente riprodotto): RISOLTO, voce 1 del piano

- `.tool-versions` indica Elixir 1.20.2, `mix.exs` richiede `~> 1.19.5`: con la toolchain del progetto **ogni comando `mix` fallisce**. Anche CI e Dockerfile usano 1.19.5.
- La CI esegue solo `mix compile`. Il deploy parte da ogni push su `release` senza attendere la CI, diversamente da quanto scritto nel README.
- `page_controller_test.exs:6` cerca il testo della pagina iniziale di Phoenix, ma `/` ora è la dashboard. I test di creazione e modifica dei programmi non inviano i giorni, richiesti da `parse_days/1`. `external-meter-plan.md` conferma che `mix test` fallisce.
- Tre template non sono formattati: `admin_html/index`, `device_html/device_form`, `schedule_html/schedule_form`.
- Con Elixir 1.20.2, `--warnings-as-errors` fallisce per 14 avvisi. Sono tutti dello stesso tipo e nascono dal codice generato da LiveView 1.1.12, non dalla logica dell'app. Il changelog di LiveView indica correzioni dalla 1.1.21 alla 1.1.27; l'aggiornamento non è ancora stato provato.
- Né l'avvio del container né il deploy eseguono le migrazioni. Se manca `external_temperature_history`, la query in `ExternalMeter.Server.init/1` impedisce l'avvio.

**Rimedio:** scegliere una sola versione di Elixir, correggere i test, poi eseguire in CI format, compile e test e far dipendere il deploy dal loro esito. Aggiungere `/app/bin/migrate` come passo esplicito del deploy.

---

## Medi

### 12. I test usano processi, indirizzi e moduli reali: RISOLTO per la rete, resta `Mock` globale

`config/test.exs` non sostituisce gli indirizzi definiti in `config/config.exs:19-20`, e l'app avvia sempre i misuratori. `mix test` può quindi contattare i dispositivi di casa. Se il consumo supera la soglia, può anche azionare il relè di allarme. Conviene rendere l'avvio dei processi configurabile e disattivarlo nei test.

`Mock` sostituisce moduli globali e impedisce i test concorrenti sicuri. Un behaviour `Lorx.Shelly.Client`, con implementazione scelta dalla configurazione, isola un confine esterno reale senza aggiungere dipendenze. In alternativa c'è `Tesla.Mock`, già incluso.

### 13. `DeviceState` non è logica pura

README e `AGENTS.md` lo descrivono come logica pura, ma legge database, rete e orologio. Separare la decisione rende banali i test di isteresi e modalità:

```elixir
@spec decide(mode, reading, target :: float) :: :switch_on | :switch_off | :keep
def decide(:on, %{status: :idle}, _target), do: :switch_on
def decide(:off, %{status: :heating}, _target), do: :switch_off

def decide(:auto, %{status: :idle, temp: temp}, target) when temp + @threshold < target,
  do: :switch_on

def decide(:auto, %{status: :heating, temp: temp}, target) when temp - @threshold > target,
  do: :switch_off

def decide(_mode, _reading, _target), do: :keep
```

`Lorx.Device` legge, chiama `decide/3`, esegue il comando e pubblica il risultato.

### 14. Manca una protezione se Lorx si ferma con il riscaldamento acceso

Se l'app o la rete cadono, il relè resta acceso. I dispositivi Shelly Gen2 accettano `toggle_after` in `Switch.Set`: rinnovando il comando a ogni ciclo, il relè si spegne da solo se Lorx smette di rispondere. Va verificato sui modelli in uso.

### 15. Lo storico non è pronto a crescere

`temperature_history` non ha indici oltre alla chiave primaria. Il campionamento carica tutte le righe in memoria e poi ne scarta la maggior parte. Aggiungere un indice su `(device_id, timestamp)`, aggregare in SQL per intervalli e definire una durata di conservazione. Aggiungere anche `null: false` alle colonne obbligatorie e la validazione di `ip`, oggi una stringa libera inserita nell'URL.

### 16. Calcoli del misuratore di potenza: RISOLTO, voce 4 del piano

**Dove:** `lib/lorx/power_meter/server.ex:43-64` e `:91-100`

- Se `act_power` manca, `nil > 5500` è `true`: in Elixir gli atomi sono sempre maggiori dei numeri. Dopo quattro letture consecutive non valide scatta l'allarme. Serve una guardia `is_number/1`.
- La lettura che chiude l'intervallo di 15 minuti non entra nella media.
- `wh: w * 0.25` presume un intervallo esatto, che dopo ritardi non lo è.

### 17. Configurazione

- `config/runtime.exs:28` usa un IP predefinito se `EXTERNAL_TEMP_IP` manca. Il README dice invece che senza variabile il polling è disattivato.
- `Application.get_env(:lorx, :device)[:chiave]` è ripetuto ovunque e restituisce `nil` se la chiave manca. Meglio leggere la configurazione in `Application.start/2` con `fetch_env!` e passarla ai processi come opzioni, cosa che semplifica anche i test.

### 18. La UI dipende da CDN esterni

`root.html.heex:11-19` carica DaisyUI e il compilatore Tailwind per browser, e la pagina storico carica Chart.js. Senza Internet la dashboard locale perde lo stile e il grafico. Tailwind viene già compilato nella build: conviene includere anche DaisyUI e Chart.js tra gli asset locali.

---

## Bassi: idiomi e pulizia

| Dove | Osservazione | Rimedio |
| --- | --- | --- |
| `device_client.ex:1` | `DeviceClient` è senza namespace | `Lorx.Shelly.Client` |
| `atom.ex:1` | `Ecto.Atom` occupa il namespace di Ecto e usa `String.to_atom/1` | `Ecto.Enum, values: [:idle, :heating, :error]` |
| Vari GenServer | Manca `@impl true` quasi ovunque | Aggiungerlo: il compilatore segnala callback errate |
| `device_component.ex:23` | `IO.inspect` nel rendering | Rimuoverlo |
| `live_dashboard.ex:6-8` | Sottoscrizioni anche nel rendering statico | `if connected?(socket)` |
| `power_consumption_component.ex:42` | `handle_info/2` in un LiveComponent non viene mai chiamata | Rimuoverla |
| `application.ex:20` | L'endpoint parte prima di Registry e dispositivi | Metterlo per ultimo |
| `device.ex:2` e misuratori | `restart: :transient` su processi permanenti | Valore predefinito `:permanent` |
| `device.ex:38` e `:63` | Evento `NotifyTemp` costruito due volte | Una funzione privata |
| `router.ex:2-5` | Alias inutili, uno verso un modulo inesistente | Rimuoverli |
| `schedule_html.ex:79` | "Thursady" | "Thursday" |
| `temperature_history_controller.ex:65` | `String.to_integer/1` su input utente causa un 500 | `Integer.parse/1` |
| `device_state.ex:90` | Modalità `:away` non attivabile da `set_mode/2` | Completarla o rimuoverla |
| `PageController`, `Mailer`, Swoosh | Codice generato non usato | Rimuoverlo |
| Moduli `Lorx.*` | Quasi nessun `@moduledoc` o `@spec` | Aggiungerli alle API pubbliche |
| README §4 | Indica il topic `dashboard`, il codice usa `status_updated` | Allineare |

Credo e Dialyxir sarebbero utili, ma dopo aver reso verde la CI. Sono dipendenze nuove e richiedono la tua approvazione.

---

## Ordine consigliato

1. **Ripristinare i controlli:** versione di Elixir, test isolati dai dispositivi reali, CI (11, 12). Senza questo passo le modifiche successive non sono verificabili.
2. **Sicurezza:** rotazione dei segreti e accesso (4). Può procedere in parallelo.
3. **Contenere i guasti:** contratto degli errori, supervisione, timeout (1, 2, 6, 7).
4. **Correggere il comportamento:** orari, filtro storico, aggiornamenti, modalità persistente (3, 5, 8, 9, 10).
5. **Separare la logica pura** (13), quando i test proteggono il comportamento.
6. **Resto:** punti medi e bassi.

## Decisioni prese (2026-12-23)

1. **Fuso orario:** gli orari salvati sono in ora italiana. Il ritardo descritto al punto 3 è quindi reale con la configurazione attuale del container. Non serve migrare i dati.
2. **Versione di Elixir:** 1.20.x. Il changelog di LiveView riporta correzioni per gli avvisi di Elixir 1.20 nelle versioni 1.1.21, 1.1.26 e 1.1.27; il progetto usa la 1.1.12.
3. **Eliminazione dei dispositivi:** disattivazione con `enabled: false`, conservando programmi e storico.

Il lavoro è pianificato in `docs/robustness-plan.md`.
