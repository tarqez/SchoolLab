# SchoolLab Roadmap

Planned improvements and refactoring tasks for the `SchoolLab` PowerShell module.

## High Priority

_No items scheduled yet._

## Medium Priority

_No items scheduled yet._

## Low Priority

### Non-Interactive Password Support for `Set-LabUser`

- [ ] Add a non-interactive way to pass passwords to `Set-LabUser -ResetPassword` (currently prompts via `Read-Host -AsSecureString`, which cannot run under `pwsh.exe -NonInteractive`).

### Per-Computer Targeting (`-ComputerName`) on Computer Management

Currently only `Invoke-LabCommand` accepts `-ComputerName`; all other Computer Management commands run against the entire selected lab.

- [ ] Add optional `-ComputerName` parameter across `Start-LabComputer`, `Stop-LabComputer`, `Restart-LabComputer`, `Test-LabComputerWinRm`, `Sync-LabComputerDate`, `Update-LabComputerMac`, and `*-LabUser` commands to allow targeting a subset of PCs.

### Classic Module Layout & PSGallery Build Pipeline

Gradually move from a single monolithic `SchoolLab.psm1` file to the classic PowerShell module layout (`Private/` and `Public/`), while keeping published releases fast to import.

- [x] Extract `Write-Terminal` to `SchoolLab/Private/Write-Terminal.ps1` and add the generic `Private/` + `Public/` loader to `SchoolLab/SchoolLab.psm1`.
- [ ] Extract all remaining private functions from `SchoolLab.psm1` into one `.ps1` file per function under `SchoolLab/Private/`.
- [ ] Extract all public functions from `SchoolLab.psm1` into one `.ps1` file per function under `SchoolLab/Public/`.
- [ ] Add a build script that concatenates `Private/` and `Public/` files into a single `SchoolLab.psm1` when packaging releases for PowerShell Gallery (keeping source modular while preserving fast `Import-Module` startup).

### Hyper-V Virtual Lab & End-to-End Test Harness

Generalize and publish the local Hyper-V virtual lab scripts (currently kept local-only under `tools/HyperV-Lab/`) so contributors can spin up an isolated multi-VM Windows lab and run end-to-end tests against `SchoolLab`.

- [ ] Generalize storage paths, Windows ISO locale/edition assumptions, and configuration parameters in `LabConfig.psd1`.
- [ ] Document the setup and end-to-end test workflow in English before tracking `tools/HyperV-Lab/` in the public repository.
