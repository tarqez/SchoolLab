# SchoolLab Roadmap

Planned improvements and refactoring tasks for the `SchoolLab` PowerShell module.

## High Priority

_No items scheduled yet._

## Medium Priority

_No items scheduled yet._

## Low Priority

### Windows UI: User Management

Add graphical user management (`New-LabUser`, `Remove-LabUser`, `Set-LabUser`, `Disconnect-LabUser`) to the Windows UI.

- [ ] Add a non-interactive way to pass passwords to `Set-LabUser -ResetPassword` (currently prompts via `Read-Host -AsSecureString`, which cannot run under `pwsh.exe -NonInteractive`).
- [ ] Wire User Management actions into the Windows UI.

### Per-Computer Targeting (`-ComputerName`) on Computer Management

Currently only `Invoke-LabCommand` accepts `-ComputerName`; all other Computer Management commands run against the entire selected lab.

- [ ] Add optional `-ComputerName` parameter across `Start-LabComputer`, `Stop-LabComputer`, `Restart-LabComputer`, `Test-LabComputerWinRm`, `Sync-LabComputerDate`, `Update-LabComputerMac`, and `*-LabUser` commands to allow targeting a subset of PCs from CLI and UI.

### Classic Module Layout & PSGallery Build Pipeline

Gradually move from a single monolithic `SchoolLab.psm1` file to the classic PowerShell module layout (`Private/` and `Public/`), while keeping published releases fast to import.

- [x] Extract `Write-Terminal` to `SchoolLab/Private/Write-Terminal.ps1` and add the generic `Private/` + `Public/` loader to `SchoolLab/SchoolLab.psm1`.
- [ ] Extract all remaining private functions from `SchoolLab.psm1` into one `.ps1` file per function under `SchoolLab/Private/`.
- [ ] Extract all public functions from `SchoolLab.psm1` into one `.ps1` file per function under `SchoolLab/Public/`.
- [ ] Add a build script that concatenates `Private/` and `Public/` files into a single `SchoolLab.psm1` when packaging releases for PowerShell Gallery (keeping source modular while preserving fast `Import-Module` startup).
