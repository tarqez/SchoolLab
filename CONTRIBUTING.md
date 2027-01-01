# Contributing to SchoolLab

Thank you for your interest in contributing to **SchoolLab**! Contributions of all kinds—bug reports, feature ideas, documentation improvements, example scripts, and pull requests—are welcome.

## Questions & Ideas

- **Setup help & general questions** (WinRM, `TrustedHosts`, Wake-on-LAN, lab scripts): please start a thread in [GitHub Discussions](https://github.com/tarqez/SchoolLab/discussions).
- **Bugs & feature requests**: please open an issue using the [issue templates](https://github.com/tarqez/SchoolLab/issues/new/choose).

## Development Setup

Requirements:

- Windows 10 or 11
- PowerShell 7.1 or later (`pwsh`)
- Modules from PowerShell Gallery:

```powershell
Install-Module -Name Pester -MinimumVersion 5.0 -Scope CurrentUser -Force -SkipPublisherCheck
Install-Module -Name PSScriptAnalyzer -Scope CurrentUser -Force
Install-Module -Name NtpTime -MinimumVersion 1.1 -Scope CurrentUser -Force
```

## Code Quality & Testing

Before opening a pull request, run both the static analyzer and the unit test suite from the repository root:

```powershell
Invoke-ScriptAnalyzer -Path ./SchoolLab -Recurse -Settings PSGallery -Severity Warning,Error
Invoke-Pester -Path ./tests/SchoolLab.Tests.ps1
```

Both checks are also executed automatically by GitHub Actions on every push and pull request.

## Pull Request Guidelines

1. Fork the repository and create a branch from `main`.
2. Keep changes focused and follow standard PowerShell approved verbs and naming conventions (`*-Lab*`, `SupportsShouldProcess` for state-changing commands, `-PassThru` structured output where applicable).
3. Add or update Pester unit tests in `tests/SchoolLab.Tests.ps1` for any new or changed behavior.
4. Update `README.md` (and `README.it.md` if you are comfortable with Italian; otherwise note it in the PR) when public commands or parameters change.
5. Open a pull request against `main` with a clear description of the change.

## Code of Conduct

Please review and follow our [Code of Conduct](CODE_OF_CONDUCT.md) in all project interactions.
