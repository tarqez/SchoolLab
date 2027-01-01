<p align="center">
  <img src="assets/icon256.png" alt="SchoolLab icon" width="96" />
</p>

<h1 align="center">SchoolLab</h1>

<p align="center">
  <strong>Manage Windows 10 &amp; 11 computer labs over LAN from a single PowerShell terminal — no Active Directory, no client agents.</strong>
</p>

<p align="center">
  <a href="https://www.powershellgallery.com/packages/SchoolLab"><img src="https://img.shields.io/powershellgallery/v/SchoolLab?label=PSGallery&logo=powershell" alt="PowerShell Gallery Version" /></a>
  <a href="https://github.com/tarqez/SchoolLab/actions/workflows/ci.yml"><img src="https://github.com/tarqez/SchoolLab/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <img src="https://img.shields.io/badge/PowerShell-7.1%2B-5391FE?logo=powershell&logoColor=white" alt="PowerShell 7.1+" />
  <img src="https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-0078D6?logo=windows&logoColor=white" alt="Windows 10 | 11" />
  <a href="LICENSE"><img src="https://img.shields.io/github/license/tarqez/SchoolLab" alt="MIT License" /></a>
</p>

<p align="center">
  English &nbsp;|&nbsp; <a href="README.it.md">Italiano</a>
</p>

<p align="center">
  <img src="assets/demo.gif" alt="SchoolLab terminal demo" width="820" />
</p>

## Why SchoolLab?

- **No Active Directory required**: Built specifically for workgroup Windows 10 and 11 computer labs—ideal for schools, training rooms, libraries, and small offices.
- **Agentless by design**: Uses built-in Windows capabilities only (PowerShell Remoting / WinRM and wired Wake-on-LAN)—no third-party client agents to deploy or maintain.
- **Automation-ready (`-PassThru`)**: Every lab, computer, and account command supports structured `[pscustomobject]` pipeline output (ready for filtering, `Export-Csv`, or `ConvertTo-Json`) alongside `-WhatIf` and `-Confirm`.
- **Battle-tested in production**: Developed and actively used every day to manage computer labs at a real school by an IT assistant.

## Key Features

- **Lab Management**: Create, update, switch between, and remove multiple named labs.
- **Computer Management**: Power on an entire lab via wired Wake-on-LAN (WoL), shut down or restart all computers, check that each computer is reachable, sync clocks with online time, and run ad-hoc PowerShell commands or `.ps1` scripts across all lab computers.
- **Shared Account Management**: Create shared local accounts (such as `Student`) across all lab computers, reset their passwords or roles (`StandardUser` / `Administrator`), log off active sessions, and cleanly remove them along with their Windows profiles.

## Installation

Sign in with the local administrator account on the **admin workstation** and install [SchoolLab](https://www.powershellgallery.com/packages/SchoolLab) using **PowerShell 7.1 or later**:

```powershell
Install-Module -Name SchoolLab -Scope CurrentUser
Get-Command -Module SchoolLab   # lists all SchoolLab commands
```

The required [NtpTime](https://www.powershellgallery.com/packages/NtpTime) (1.1+) dependency is installed automatically.

> Before connecting to your lab computers for the first time, follow the one-time checklist in [Lab Setup](#lab-setup).

## Quick Start

Once your lab computers are prepared (see [Lab Setup](#lab-setup)), start a dedicated SchoolLab session on the admin workstation:

```powershell
Initialize-LabShell
```

Create your first lab:

```powershell
New-Lab -Name 'Lab 1' -ComputerName 'PC01','PC02','PC03'
```

Power on `PC01`, `PC02`, and `PC03` manually, then verify they are reachable and collect their Ethernet MAC addresses (required later to power on the entire lab with `Start-LabComputer`):

```powershell
Test-LabComputerWinRm   # checks that each PC is reachable
Update-LabComputerMac   # collects Ethernet MAC addresses
Show-LabComputer        # shows the lab's PCs and saved MACs
```

The first lab you create is selected automatically. If you create more labs, switch between them:

```powershell
Select-Lab -Name 'Lab 2'
```

## Lab Setup

1. **Create a local administrator account** (e.g., `LabAdmin`) with the same username and password on the admin workstation and on every lab computer. SchoolLab uses this account to connect to the lab computers, so choose a strong password.
2. **Use clear computer names** for the lab computers (for example, `PC01`, `PC02`, `PC03`) so the admin can easily add them to a lab and read results in the terminal.
3. **Prepare the admin workstation and each lab computer**: install PowerShell 7.1 or later, set the network profile to **Private** (Settings -> Network & Internet), open PowerShell 7 as administrator, and enable PowerShell Remoting:

   ```powershell
   Enable-PSRemoting
   ```

4. **Configure the admin workstation**: sign in with the local administrator account, open PowerShell 7 as administrator, and add your lab computer names to `TrustedHosts`:

   ```powershell
   Set-Item WSMan:\localhost\Client\TrustedHosts -Value 'PC01,PC02,PC03' -Concatenate
   ```

## Commands

#### Lab Management

| Command | Description |
| --- | --- |
| `New-Lab` | Creates a named lab with an ordered list of computer names. |
| `Set-Lab` | Replaces the computer list of an existing lab (trimming whitespace and deduplicating names) and clears its saved MAC addresses. |
| `Show-Lab` | Lists configured labs and marks the active one. |
| `Select-Lab` | Selects a lab by name. |
| `Remove-Lab` | Removes a lab from the inventory. Select another lab first if the one to remove is active. |
| `Show-LabComputer` | Lists the active lab's computers and saved MAC addresses. |

#### Computer Management

| Command | Description |
| --- | --- |
| `Start-LabComputer` | Sends a Wake-on-LAN packet to each computer with a saved MAC address. Requires wired Wake-on-LAN enabled in each lab computer's BIOS/UEFI and MAC addresses collected with `Update-LabComputerMac`. |
| `Stop-LabComputer` | Forces an immediate shutdown on each lab computer. |
| `Restart-LabComputer` | Forces an immediate restart on each lab computer and waits for it to come back online. |
| `Test-LabComputerWinRm` | Checks that each lab computer is reachable and ready to be managed (via WinRM). |
| `Sync-LabComputerDate` | Syncs the admin workstation clock with online time (prompting for elevation automatically if needed), then pushes that time to the lab computers. |

#### Shared Account Management

| Command | Description |
| --- | --- |
| `New-LabUser` | Creates a shared local standard account with a blank, non-expiring password. Set a password later with `Set-LabUser` if needed. |
| `Set-LabUser` | Resets a shared local account's password, changes its account type (`StandardUser` or `Administrator`), or both. |
| `Remove-LabUser` | Logs off any sessions of the specified shared local account, removes the account, and deletes its Windows profile if present. |
| `Disconnect-LabUser` | Logs off all signed-in users on each lab computer. |

## More Details

#### Initializing the Lab Shell (`Initialize-LabShell`)

`Initialize-LabShell` prepares the current PowerShell session for working with SchoolLab:

- Lists your configured labs (`Show-Lab`).
- Sets a dynamic prompt (`[<N> PC] PS <path>> ` in yellow when a lab is active, or `[no lab selected]` in red) and updates the terminal window or tab title (`SchoolLab - <Lab>`).
- Updates both automatically whenever you create or switch labs with `New-Lab` or `Select-Lab`.

This applies to the current PowerShell session only—run `Initialize-LabShell` in each new session, or automate it with the [Windows Terminal Profile](#windows-terminal-profile-optional) below.

#### Running Ad-Hoc Commands (`Invoke-LabCommand`)

Use `Invoke-LabCommand` (or its short alias `lab`) to run any PowerShell script block or a `.ps1` script stored on the admin workstation across every computer in the active lab:

```powershell
lab { hostname }             # runs a command on every PC in the active lab
lab -FilePath .\script.ps1   # runs a script stored on the admin workstation
lab { hostname } -Summary    # shows ordered per-computer output
```

Use `-Summary` for ordered per-computer output, `-ArgumentList` to pass arguments to a script, or `-ComputerName` to target specific computers.

#### Structured Output (`-PassThru`)

All lab, computer, and shared account commands—plus `Invoke-LabCommand -Summary`—support `-PassThru` for scripting and automation. When enabled, formatted terminal output is suppressed and structured `[pscustomobject]` results are emitted to the PowerShell pipeline (ready for filtering, `Export-Csv`, or `ConvertTo-Json`):

- **Lab listing**: `Show-Lab -PassThru` emits `Name`, `IsSelected`, `ComputerCount`; `Show-LabComputer -PassThru` emits `LabName`, `ComputerName`, `MacAddress`.
- **Lab mutations**: `New-Lab`, `Set-Lab`, `Select-Lab`, and `Remove-Lab` emit `LabName`, `Status`, `Detail`, and `ErrorId`.
- **Computer and account operations**: emit `ComputerName`, `Status`, `Detail`, and `ErrorId` as each computer responds (streaming in arrival order, followed by `No response` entries for silent computers; `Update-LabComputerMac -PassThru` emits results only after saving `config.json`).
- **Missing lab**: when no lab is selected, `-PassThru` emits a structured `Failed` object with `ErrorId = 'LabNotFound'` instead of writing to the terminal.

```powershell
Test-LabComputerWinRm -PassThru | Where-Object Status -ne 'OK'
Show-Lab -PassThru | ConvertTo-Json -Compress
```

When running `Set-Lab` non-interactively on a lab that already has saved MAC addresses, pass `-Confirm:$false`.

#### Wake-on-LAN & MAC Address Discovery (`Update-LabComputerMac`)

`Start-LabComputer` powers on lab computers using Wake-on-LAN (WoL). The computers must be connected via wired Ethernet on the same local network as the admin workstation. To set it up:

1. Enable wired **Wake-on-LAN** in each lab computer's BIOS/UEFI settings.
2. In each lab computer's network adapter settings (Device Manager -> adapter -> **Power Management**), enable **Allow this device to wake the computer**. Windows **Fast Startup** may also prevent Wake-on-LAN after a full shutdown; disable it if computers don't wake up.
3. While the lab computers are powered on, run `Update-LabComputerMac` to discover and save their Ethernet MAC addresses:

   ```powershell
   Update-LabComputerMac
   ```

`Update-LabComputerMac` saves the MAC address whenever it finds a single active Ethernet adapter. If a computer is offline or discovery is ambiguous, its previously saved MAC address is kept intact.

#### Configuration Storage

The lab inventory, saved MAC addresses, and active lab selection are stored per Windows user on the admin workstation in:

```text
%APPDATA%\SchoolLab\config.json
```

Updates to `config.json` are serialized and written atomically across concurrent PowerShell sessions.

#### Security & Network Model

- **Trusted LAN only**: SchoolLab is designed for isolated/private workgroup LANs (such as school labs) where Active Directory is not available.
- **Explicit `TrustedHosts`**: Only add the specific computer names of your lab to `TrustedHosts` (avoid wildcards like `*`) and use a strong password for the shared local admin account.
- **Agentless**: No background service or third-party agent is installed on lab computers—SchoolLab relies solely on built-in Windows Remoting (WinRM) and wired Wake-on-LAN.
- **No stored credentials**: `%APPDATA%\SchoolLab\config.json` stores only lab names, computer names, and Ethernet MAC addresses—never passwords.

## Windows Terminal Profile (Optional)

Using **Windows Terminal** is optional, though recommended where available. You can add a dedicated **SchoolLab** profile (`Ctrl+,` -> **Open JSON file**, then paste it into the `profiles` -> `list` section) to automatically import the module and run `Initialize-LabShell` whenever you open a new tab:

```json
{
    "name": "SchoolLab",
    "commandline": "pwsh.exe -NoLogo -NoExit -NoProfile -Command \"Import-Module SchoolLab; Initialize-LabShell\"",
    "startingDirectory": "%USERPROFILE%",
    "elevate": false
}
```

## License

This project is licensed under the [MIT License](LICENSE).
