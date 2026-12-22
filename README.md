# SchoolLab PowerShell Module

SchoolLab lets a **LabAdmin** manage Windows 10 and 11 computers on the same LAN from one **AdminComputer**. A **LabComputer** is a computer in the selected lab. A **LabUser** is a local account, such as `Student`, that the administrator manages across those PCs.

## Prepare the lab

On each LabComputer, set the lab network profile to **Private** and enable PowerShell remoting from an elevated Windows PowerShell session. Use computer names that the AdminComputer can resolve.

```powershell
Enable-PSRemoting
```

For the workgroup setup used in this project, create a local administrator account on each PC with the same username and password. Sign in on the AdminComputer with that account. Add the LabComputer names to the AdminComputer's trusted hosts from an elevated Windows PowerShell session, using your lab's names in the command below.

```powershell
Set-Item WSMan:\localhost\Client\TrustedHosts -Value 'PC01,PC02,PC03' -Concatenate
```

The optional setup script uses WinGet to install PowerShell 7, sets network profiles to Private and enables remoting when it finds a single private connection. Run it on each PC from the repository root in an elevated Windows PowerShell session. [GettingLabReady.ps1](GettingLabReady.ps1)

```powershell
.\GettingLabReady.ps1
```

## Load the module on the AdminComputer

Open **PowerShell 7.1 or later**. Administrator privileges on the AdminComputer are only required for the initial setup (`GettingLabReady.ps1` / `TrustedHosts`); `Sync-LabComputerDate` automatically prompts for elevation if needed to update the AdminComputer's local clock. To use the version in this repository, run these commands from its root directory. The module manifest requires `NtpTime` 1.1 or later.

```powershell
Install-Module -Name NtpTime -MinimumVersion 1.1 -Scope CurrentUser
Import-Module .\SchoolLab\SchoolLab.psd1
Get-Command -Module SchoolLab
```

To install the release published on PowerShell Gallery, use `Install-Module -Name SchoolLab -Scope CurrentUser`. [SchoolLab on PowerShell Gallery](https://www.powershellgallery.com/packages/SchoolLab)

## Create and select a lab

```powershell
New-Lab -Name 'Language Lab' -ComputerName 'PC01','PC02','PC03'
Select-Lab -Name 'Language Lab'
Show-LabComputer
Test-LabComputerWinRm
```

`New-Lab` selects the first lab automatically. Use `Select-Lab` to switch between labs. The AdminComputer stores the inventory, MAC addresses and selection for the current Windows user in `%APPDATA%\SchoolLab\config.json`.

## Available commands

| Command | What it does |
| --- | --- |
| `New-Lab` | Creates a named lab with an ordered list of computer names. |
| `Show-Lab` | Lists the labs and marks the selected one. |
| `Select-Lab` | Selects a lab by name. |
| `Show-LabComputer` | Lists the selected lab's computers and saved MAC addresses. |
| `Remove-Lab` | Removes a lab from the inventory. Select another lab first if the one to remove is active. |
| `Test-LabComputerWinRm` | Checks whether each LabComputer answers a WinRM identification request. |
| `Update-LabComputerMac` | Saves the MAC address when it finds one active Ethernet adapter. Keeps the previous address if discovery fails or is ambiguous. |
| `Start-LabComputer` | Sends a Wake-on-LAN packet for each PC with a saved MAC address. Enable wired Wake-on-LAN on the LabComputers and run `Update-LabComputerMac` while they are online. |
| `Stop-LabComputer` | Forces an immediate shutdown on each LabComputer (`Stop-Computer -Force`). |
| `Restart-LabComputer` | Forces an immediate restart on each LabComputer and waits for them to come back online (`Restart-Computer -Force -Wait`). |
| `Sync-LabComputerDate` | Sets the AdminComputer clock from NTP (prompting for elevation if needed), then sends that time to the LabComputers. |
| `Disconnect-LabUser` | Logs off the user sessions found on each LabComputer. |
| `New-LabUser` | Creates a local standard account with a blank, non-expiring password. |
| `Set-LabUser` | Changes a LabUser's password, account type (`StandardUser` or `Administrator`), or both. |
| `Remove-LabUser` | Logs off the named user's sessions, removes the local account, then removes its Windows profile if present. |
| `Initialize-LabShell` | Displays labs with `Show-Lab` and configures the `SchoolLab` dynamic prompt and tab title. |
| `Invoke-LabCommand` | Runs a script block or local `.ps1` script across the selected lab's PCs (alias `lab`). Use `-Summary` for ordered per-PC output. |

To preview an account change, use `-WhatIf`. When you run the change, the AdminComputer prompts once for the new password.

```powershell
Set-LabUser -Name Student -ResetPassword -AccountType StandardUser -WhatIf
```

## Read the results

In an interactive terminal that supports in-place updates, the AdminComputer shows one yellow `=` per LabComputer on the same line. `Sync-LabComputerDate`, `Disconnect-LabUser`, `New-LabUser`, `Remove-LabUser` and `Set-LabUser` add the marker when the first result for a PC arrives. `Test-LabComputerWinRm` and `Update-LabComputerMac` add it as each LabComputer check finishes, including timeouts and failures. The line clears before the ordered summary appears.

The AdminComputer groups replies in the order shown by `Show-LabComputer`. Each line gives the computer name, status and detail. When a command has multiple steps, such as changing a password and a role, each step can have its own result.

```text
PC01 OK WinRM responded.
PC02 Failed Access denied. (0x80070005)
PC03 No response WinRM connection failed. (0x80338012)
```

`No response` means the AdminComputer received no result from that LabComputer. When Windows supplies a cause, the summary includes it and, when available, the diagnostic code. `Wake-on-LAN packet sent.` describes the action that `Start-LabComputer` could confirm.

`Remove-LabUser` reports one removal result per LabComputer. If it logs off a session, the same line mentions the logoff before the account result.

`Stop-LabComputer` and `Restart-LabComputer` run `Stop-Computer -Force` and `Restart-Computer -Force -Wait` directly, leaving PowerShell's native output and errors untouched instead of printing the summary table.

## Windows Terminal profile (SchoolLab)

You can add a dedicated **SchoolLab** profile in Windows Terminal (`Ctrl+,` -> **Open JSON file**) that imports the installed module and starts `Initialize-LabShell`:

```json
{
    "name": "SchoolLab",
    "commandline": "pwsh.exe -NoLogo -NoExit -NoProfile -Command \"Import-Module SchoolLab; Initialize-LabShell\"",
    "startingDirectory": "%USERPROFILE%",
    "elevate": false
}
```

The tab title (`SchoolLab - <Lab> (<N> PC)`) and prompt (`[<Lab> (<N> PC)] PS <path>> `) update automatically whenever you switch labs with `Select-Lab`. Use `Invoke-LabCommand` (alias `lab`) to run ad-hoc commands or local `.ps1` scripts across the selected lab:

```powershell
lab { hostname }
lab -FilePath .\script.ps1
lab { hostname } -Summary
```

When developing locally from the repository, reload the local module manually in the same tab:

```powershell
Remove-Module SchoolLab
Import-Module .\SchoolLab\SchoolLab.psd1
```

## Usage note

I developed and actively use this module to manage computer labs at the school where I work as an IT assistant.
