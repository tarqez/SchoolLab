<p align="center">
  <img src="assets/icon256.png" alt="Icona di SchoolLab" width="96" />
</p>

<h1 align="center">SchoolLab</h1>

<p align="center">
  <strong>Gestisci laboratori Windows 10 e 11 in rete locale (LAN) da un singolo terminale PowerShell — senza Active Directory e senza agent sui client.</strong>
</p>

<p align="center">
  <a href="https://www.powershellgallery.com/packages/SchoolLab"><img src="https://img.shields.io/powershellgallery/v/SchoolLab?label=PSGallery&logo=powershell" alt="Versione su PowerShell Gallery" /></a>
  <a href="https://github.com/tarqez/SchoolLab/actions/workflows/ci.yml"><img src="https://github.com/tarqez/SchoolLab/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <img src="https://img.shields.io/badge/PowerShell-7.1%2B-5391FE?logo=powershell&logoColor=white" alt="PowerShell 7.1+" />
  <img src="https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-0078D6?logo=windows&logoColor=white" alt="Windows 10 | 11" />
  <a href="LICENSE"><img src="https://img.shields.io/github/license/tarqez/SchoolLab" alt="Licenza MIT" /></a>
</p>

<p align="center">
  <a href="README.md">English</a> &nbsp;|&nbsp; Italiano
</p>

<p align="center">
  <img src="assets/demo.gif" alt="Demo da terminale di SchoolLab" width="820" />
</p>

## Perché SchoolLab?

- **Nessun Active Directory richiesto**: Progettato specificamente per laboratori Windows 10 e 11 in workgroup—ideale per scuole, aule formazione, biblioteche e piccoli uffici.
- **Senza agent sui client**: Sfrutta esclusivamente funzionalità native di Windows (PowerShell Remoting / WinRM e Wake-on-LAN cablato)—nessun servizio di terze parti da distribuire o aggiornare.
- **Pronto per l'automazione (`-PassThru`)**: Tutti i comandi di gestione laboratori, computer e account supportano output strutturato `[pscustomobject]` in pipeline (pronto per filtri, `Export-Csv` o `ConvertTo-Json`) oltre a `-WhatIf` e `-Confirm`.
- **Testato ogni giorno sul campo**: Sviluppato e utilizzato quotidianamente da un assistente tecnico IT per gestire i laboratori informatici di una scuola reale.

## Funzionalità principali

- **Gestione laboratori**: Crea, aggiorna, seleziona e rimuovi più laboratori con nome.
- **Gestione computer**: Accendi un intero laboratorio tramite Wake-on-LAN (WoL) cablato, spegni o riavvia tutti i PC, verifica la raggiungibilità di ciascun computer, sincronizza gli orologi con un server NTP online ed esegui comandi PowerShell ad-hoc o script `.ps1` su tutti i PC del laboratorio.
- **Gestione account condivisi**: Crea account locali condivisi (come `Student`) su tutti i PC del laboratorio, reimposta password o ruolo (`StandardUser` / `Administrator`), disconnetti le sessioni attive e rimuovi account e relativi profili Windows in modo pulito.

## Installazione

Accedi con l'account amministratore locale sulla **postazione admin** e installa [SchoolLab](https://www.powershellgallery.com/packages/SchoolLab) usando **PowerShell 7.1 o successivo**:

```powershell
Install-Module -Name SchoolLab -Scope CurrentUser
Get-Command -Module SchoolLab   # elenca tutti i comandi di SchoolLab
```

La dipendenza richiesta [NtpTime](https://www.powershellgallery.com/packages/NtpTime) (1.1+) viene installata automaticamente.

> Prima di collegarti per la prima volta ai PC del laboratorio, segui i prerequisiti una tantum in [Configurazione del laboratorio](#configurazione-del-laboratorio).

## Avvio rapido

Dopo aver preparato i PC del laboratorio (vedi [Configurazione del laboratorio](#configurazione-del-laboratorio)), avvia una sessione dedicata di SchoolLab sulla postazione admin:

```powershell
Initialize-LabShell
```

Crea il tuo primo laboratorio:

```powershell
New-Lab -Name 'Lab 1' -ComputerName 'PC01','PC02','PC03'
```

Accendi manualmente `PC01`, `PC02` e `PC03`, quindi verifica che siano raggiungibili e raccogli i loro indirizzi MAC Ethernet (necessari in seguito per accendere l'intero laboratorio con `Start-LabComputer`):

```powershell
Test-LabComputerWinRm   # verifica che ogni PC sia raggiungibile
Update-LabComputerMac   # raccoglie gli indirizzi MAC Ethernet
Show-LabComputer        # mostra i PC del laboratorio e i MAC salvati
```

Il primo laboratorio creato viene selezionato automaticamente. Se crei altri laboratori, passa da uno all'altro con:

```powershell
Select-Lab -Name 'Lab 2'
```

## Configurazione del laboratorio

1. **Crea un account amministratore locale** (es. `LabAdmin`) con lo stesso nome utente e la stessa password sulla postazione admin e su ogni PC del laboratorio. SchoolLab usa questo account per connettersi ai computer del laboratorio: scegli una password robusta.
2. **Usa nomi computer chiari** per i PC del laboratorio (ad esempio `PC01`, `PC02`, `PC03`), così da aggiungerli facilmente al laboratorio e leggere chiaramente i risultati nel terminale.
3. **Prepara la postazione admin e ogni PC del laboratorio**: installa PowerShell 7.1 o successivo, imposta il profilo di rete su **Privato** (Impostazioni -> Rete e Internet), apri PowerShell 7 come amministratore e abilita PowerShell Remoting:

   ```powershell
   Enable-PSRemoting
   ```

4. **Configura la postazione admin**: accedi con l'account amministratore locale, apri PowerShell 7 come amministratore e aggiungi i nomi dei PC del laboratorio a `TrustedHosts`:

   ```powershell
   Set-Item WSMan:\localhost\Client\TrustedHosts -Value 'PC01,PC02,PC03' -Concatenate
   ```

## Comandi

#### Gestione laboratori

| Comando | Descrizione |
| --- | --- |
| `New-Lab` | Crea un laboratorio con nome e un elenco ordinato di nomi computer. |
| `Set-Lab` | Sostituisce l'elenco dei computer di un laboratorio esistente (rimuovendo spazi superflui e duplicati) e azzera gli indirizzi MAC salvati. |
| `Show-Lab` | Elenca i laboratori configurati evidenziando quello attivo. |
| `Select-Lab` | Seleziona un laboratorio per nome. |
| `Remove-Lab` | Rimuove un laboratorio dall'inventario. Se è quello attivo, selezionane prima un altro. |
| `Show-LabComputer` | Elenca i computer del laboratorio attivo e i relativi indirizzi MAC salvati. |

#### Gestione computer

| Comando | Descrizione |
| --- | --- |
| `Start-LabComputer` | Invia un pacchetto Wake-on-LAN a ogni computer con un indirizzo MAC salvato. Richiede Wake-on-LAN cablato abilitato nel BIOS/UEFI di ogni PC e MAC raccolti con `Update-LabComputerMac`. |
| `Stop-LabComputer` | Forza lo spegnimento immediato su ogni PC del laboratorio. |
| `Restart-LabComputer` | Forza il riavvio immediato su ogni PC del laboratorio e attende che torni online. |
| `Test-LabComputerWinRm` | Verifica che ogni PC del laboratorio sia raggiungibile e pronto per essere gestito (via WinRM). |
| `Sync-LabComputerDate` | Sincronizza l'orologio della postazione admin con l'ora online (richiedendo elevazione se necessario), poi propaga l'orario ai PC del laboratorio. |

#### Gestione account condivisi

| Comando | Descrizione |
| --- | --- |
| `New-LabUser` | Crea un account locale standard condiviso con password vuota senza scadenza. Se necessario, imposta una password in seguito con `Set-LabUser`. |
| `Set-LabUser` | Reimposta la password di un account locale condiviso, ne cambia il tipo (`StandardUser` o `Administrator`), oppure entrambe le cose. |
| `Remove-LabUser` | Disconnette eventuali sessioni dell'account locale condiviso indicato, rimuove l'account e ne elimina il profilo Windows se presente. |
| `Disconnect-LabUser` | Disconnette tutti gli utenti collegati su ogni PC del laboratorio. |

## Approfondimenti

#### Inizializzazione della shell del laboratorio (`Initialize-LabShell`)

`Initialize-LabShell` prepara la sessione PowerShell corrente per lavorare con SchoolLab:

- Elenca i laboratori configurati (`Show-Lab`).
- Imposta un prompt dinamico (`[<N> PC] PS <percorso>> ` in giallo quando un laboratorio è attivo, oppure `[no lab selected]` in rosso) e aggiorna il titolo della finestra o scheda del terminale (`SchoolLab - <Lab>`).
- Aggiorna automaticamente entrambi ogni volta che crei o cambi laboratorio con `New-Lab` o `Select-Lab`.

Questo vale solo per la sessione PowerShell corrente—esegui `Initialize-LabShell` in ogni nuova sessione oppure automatizzalo con il [Profilo Windows Terminal](#profilo-windows-terminal-opzionale) qui sotto.

#### Esecuzione di comandi ad-hoc (`Invoke-LabCommand`)

Usa `Invoke-LabCommand` (o il suo alias breve `lab`) per eseguire qualsiasi blocco di script PowerShell o uno script `.ps1` salvato sulla postazione admin su tutti i computer del laboratorio attivo:

```powershell
lab { hostname }             # esegue un comando su ogni PC del laboratorio attivo
lab -FilePath .\script.ps1   # esegue uno script salvato sulla postazione admin
lab { hostname } -Summary    # mostra l'output ordinato per singolo computer
```

Usa `-Summary` per ottenere un output ordinato per computer, `-ArgumentList` per passare argomenti a uno script o `-ComputerName` per selezionare computer specifici.

#### Output strutturato (`-PassThru`)

Tutti i comandi di gestione laboratori, computer e account condivisi—oltre a `Invoke-LabCommand -Summary`—supportano `-PassThru` per scripting e automazione. Quando è abilitato, l'output formattato sul terminale viene soppresso e vengono emessi nella pipeline PowerShell oggetti strutturati `[pscustomobject]` (pronti per filtri, `Export-Csv` o `ConvertTo-Json`):

- **Elenco laboratori**: `Show-Lab -PassThru` emette `Name`, `IsSelected`, `ComputerCount`; `Show-LabComputer -PassThru` emette `LabName`, `ComputerName`, `MacAddress`.
- **Modifiche ai laboratori**: `New-Lab`, `Set-Lab`, `Select-Lab` e `Remove-Lab` emettono `LabName`, `Status`, `Detail` ed `ErrorId`.
- **Operazioni su computer e account**: emettono `ComputerName`, `Status`, `Detail` ed `ErrorId` man mano che ogni PC risponde (in ordine di arrivo, seguiti dalle voci `No response` per i computer che non rispondono; `Update-LabComputerMac -PassThru` emette i risultati solo dopo il salvataggio di `config.json`).
- **Laboratorio mancante**: se nessun laboratorio è selezionato, `-PassThru` emette un oggetto strutturato `Failed` con `ErrorId = 'LabNotFound'` invece di scrivere sul terminale.

```powershell
Test-LabComputerWinRm -PassThru | Where-Object Status -ne 'OK'
Show-Lab -PassThru | ConvertTo-Json -Compress
```

Quando esegui `Set-Lab` in modo non interattivo su un laboratorio che ha già indirizzi MAC salvati, passa `-Confirm:$false`.

#### Wake-on-LAN e rilevamento indirizzi MAC (`Update-LabComputerMac`)

`Start-LabComputer` accende i computer del laboratorio tramite Wake-on-LAN (WoL). I PC devono essere collegati via cavo Ethernet sulla stessa rete locale della postazione admin. Per configurarlo:

1. Abilita **Wake-on-LAN** cablato nelle impostazioni BIOS/UEFI di ogni PC del laboratorio.
2. Nelle proprietà della scheda di rete di ogni PC (Gestione dispositivi -> scheda -> **Risparmio energia**), abilita **Consenti al dispositivo di riattivare il computer**. Anche **Avvio rapido** di Windows può impedire il Wake-on-LAN dopo uno spegnimento completo; disabilitalo se i computer non si accendono.
3. Con i PC del laboratorio accesi, esegui `Update-LabComputerMac` per rilevare e salvare i loro indirizzi MAC Ethernet:

   ```powershell
   Update-LabComputerMac
   ```

`Update-LabComputerMac` salva l'indirizzo MAC quando trova una singola scheda Ethernet attiva. Se un computer è spento o il rilevamento è ambiguo, l'indirizzo MAC salvato in precedenza viene mantenuto intatto.

#### Salvataggio della configurazione

L'inventario dei laboratori, gli indirizzi MAC salvati e il laboratorio attivo sono archiviati per utente Windows sulla postazione admin in:

```text
%APPDATA%\SchoolLab\config.json
```

Gli aggiornamenti a `config.json` sono serializzati e scritti in modo atomico anche tra sessioni PowerShell concorrenti.

#### Sicurezza e modello di rete

- **Solo LAN fidata**: SchoolLab è pensato per reti locali (LAN) private o isolate in workgroup (come i laboratori scolastici) prive di Active Directory.
- **`TrustedHosts` esplicito**: Aggiungi a `TrustedHosts` solo i nomi specifici dei PC del laboratorio (evitando wildcard come `*`) e usa una password robusta per l'account amministratore locale condiviso.
- **Senza agent**: Sui PC del laboratorio non viene installato alcun servizio in background o agent di terze parti—SchoolLab usa esclusivamente Windows Remoting (WinRM) e Wake-on-LAN cablato.
- **Nessuna credenziale salvata**: `%APPDATA%\SchoolLab\config.json` memorizza solo nomi dei laboratori, nomi dei PC e indirizzi MAC Ethernet—mai le password.

## Profilo Windows Terminal (Opzionale)

L'uso di **Windows Terminal** è opzionale, ma consigliato ove disponibile. Puoi aggiungere un profilo dedicato **SchoolLab** (`Ctrl+,` -> **Apri file JSON**, quindi incollalo nella sezione `profiles` -> `list`) per importare automaticamente il modulo ed eseguire `Initialize-LabShell` ogni volta che apri una nuova scheda:

```json
{
    "name": "SchoolLab",
    "commandline": "pwsh.exe -NoLogo -NoExit -NoProfile -Command \"Import-Module SchoolLab; Initialize-LabShell\"",
    "startingDirectory": "%USERPROFILE%",
    "elevate": false
}
```

## Licenza

Questo progetto è distribuito con [licenza MIT](LICENSE).
