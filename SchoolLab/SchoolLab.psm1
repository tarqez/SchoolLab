<#
.SYNOPSIS
    SchoolLab, tools to admin a Windows based Lab
#>

# ----------------
# Init Module Vars
# ----------------

# Get this script name without extension
$thisModuleName = [System.IO.Path]::GetFileNameWithoutExtension($MyInvocation.MyCommand.Path)

# Create module directory if not exist
$null = New-Item -Path $env:APPDATA -Name "$thisModuleName" -ItemType Directory -ErrorAction SilentlyContinue

# Set path to $HOME\AppData\Roaming\<module name>\config.json
$configPath = Join-Path -Path $env:APPDATA -ChildPath $thisModuleName 'config.json'

if (Test-Path -Path $configPath -PathType Leaf) {
    # Import config.json
    $config = Get-Content -Path $configPath -Raw | ConvertFrom-Json
    $selectedLab = $config.Labs[$config.SelectedLab]
}
else {
    $config = @{
        SelectedLab = 0
        Labs        = @()
    }
    $selectedLab = $null
}

# -----------------------------------
# Load Private / Public function files
# -----------------------------------

foreach ($folder in 'Private', 'Public') {
    $folderPath = Join-Path -Path $PSScriptRoot -ChildPath $folder
    if (Test-Path -Path $folderPath -PathType Container) {
        foreach ($file in @(Get-ChildItem -Path $folderPath -Filter '*.ps1' -File | Sort-Object -Property Name)) {
            . $file.FullName
        }
    }
}

# -----------------
# Private functions
# -----------------

function Get-LabWinRmError {
    param(
        [System.Management.Automation.ErrorRecord]$ErrorRecord,
        [string[]]$ComputerName,
        [switch]$Probe
    )

    $targetComputer = if ($ComputerName -and $ComputerName.Count -gt 0) { $ComputerName[0] } else { $null }
    $errorId = ($ErrorRecord.FullyQualifiedErrorId -split ',', 2)[0]
    $row = [pscustomobject]@{
        ComputerName = $targetComputer
        Status       = 'Failed'
        Detail       = if ($Probe) { 'WinRM check failed.' } else { 'Remote command failed.' }
        ErrorId      = $ErrorRecord.FullyQualifiedErrorId
    }
    $connectionStatus = if ($targetComputer) { 'No response' } else { 'Failed' }
    $isTransportError = $row.ErrorId -like '*PSSessionStateBroken*'
    $messages = @($ErrorRecord.ErrorDetails.Message)
    $signals = @(
        $errorId
        [string]$ErrorRecord.CategoryInfo.Category
        for ($ex = $ErrorRecord.Exception; $null -ne $ex; $ex = $ex.InnerException) {
            $messages += $ex.Message
            $ex.GetType().Name
            $ex.HResult
            if ($ex -is [System.ComponentModel.Win32Exception]) { $ex.NativeErrorCode }
            if ($ex -is [System.Management.Automation.Remoting.PSRemotingTransportException]) {
                $isTransportError = $true
                $ex.ErrorCode
            }
        }
    )

    # Test-WSMan often wraps the native code in WSManFault XML with localized message text.
    foreach ($message in $messages) {
        if ($message -match '<(?:[\w.-]+:)?WSManFault\b[^>]*?\sCode\s*=\s*["''](?<code>0x[0-9a-f]{1,8}|-?\d{1,10})["'']') {
            $faultCode = [long]$Matches.code -band 0xffffffffL
            $row.ErrorId = '0x{0:X8}' -f $faultCode
            $signals = @($faultCode) + $signals
            break
        }
        if ($message -match 'WS-Management.*OperationTimeout') {
            $signals = @('WinRMOperationTimeout') + $signals
            break
        }
    }

    foreach ($signal in $signals) {
        $code = $signal -as [long]
        if ($null -ne $code) {
            $code = $code -band 0xffffffffL
            # HRESULT_FROM_WIN32 puts the Win32 code in the low 16 bits.
            if (($code -band 0xffff0000L) -eq 0x80070000L) { $code = $code -band 0xffff }
            $signal = '0x{0:X}' -f $code
        }
        $diagnosis = switch -Regex ($signal) {
            '^(AccessDenied|(System\.)?UnauthorizedAccess(Exception)?|PermissionDenied|0x5)$' {
                'Failed', 'Access denied.'
            }
            '^(AuthenticationError|AuthenticationFailed|InvalidAuthentication|LogonFailure|0x51F|0x52E)$' {
                'Failed', 'WinRM authentication failed.'
            }
            '^(ServerNotTrusted|0x803380E4)$' { 'Failed', 'WinRM does not trust the destination.' }
            '^(ComputerNotFound|0x2AF9|0x2EE7|0x803381B9)$' { $connectionStatus, 'Computer name could not be resolved.' }
            '^(WinRMOperationTimeout|0x5B4|0x274C|0x2EE2|0x80338126)$' {
                $connectionStatus, 'WinRM request timed out.'
            }
            '^(TimeoutException|OperationTimeout)$' {
                if ($Probe -or $isTransportError -or $errorId -eq 'WsManError') {
                    $connectionStatus, 'WinRM request timed out.'
                }
            }
            '^(CannotConnect|NetworkPathNotFound|0x35|0x274D|0x2EFD|0x80338012)$' { $connectionStatus, 'WinRM connection failed.' }
            '^(CannotConnectWinRMService|0x80338112)$' { 'Failed', 'WinRM service unavailable.' }
        }
        if ($diagnosis) {
            $row.Status, $row.Detail = $diagnosis
            return $row
        }
    }
    if ($isTransportError) {
        $row.Status = $connectionStatus
        $row.Detail = 'WinRM connection failed.'
    }
    return $row
}

function Write-LabComputerSummary {
    param(
        [string[]]$ComputerName,
        [object[]]$Result,
        [scriptblock]$ReceiveResult = { $Result },
        [switch]$ShowProgress,
        [switch]$PassThru
    )

    $colors = @{ OK = 'DarkGreen'; Unchanged = 'Yellow'; Warning = 'Yellow'; Skipped = 'Yellow'
        Failed = 'DarkRed'; 'No response' = 'DarkRed' 
    }
    $byComputer = [ordered]@{}
    $canonicalNames = @{}
    $replied = @{}
    $emittedCount = @{}
    foreach ($computer in $ComputerName) {
        $byComputer[$computer] = [System.Collections.Generic.List[object]]::new()
        $canonicalNames[$computer] = $computer
        $emittedCount[$computer] = 0
    }
    $progressState = @{ Shown = $false }
    try {
        & $ReceiveResult | ForEach-Object {
            $item = $_
            if ($null -eq $item) { return }
            if ($item -is [System.Management.Automation.ErrorRecord]) {
                # Connection errors can occur before a client has returned any objects.
                $computer = @($item.OriginInfo.PSComputerName, $item.PSComputerName, $item.TargetObject.ComputerName,
                    $item.TargetObject, $item.CategoryInfo.TargetName) |
                Where-Object { $_ -is [string] -and $byComputer.Contains($_) } | Select-Object -First 1
                if (-not $computer -and $ComputerName.Count -eq 1) { $computer = $ComputerName[0] }
                $row = Get-LabWinRmError -ErrorRecord $item -ComputerName $computer
            }
            else {
                $row = $item
                # PSComputerName identifies the requested endpoint, including aliases and FQDNs.
                $computer = if ($row.PSComputerName) { $row.PSComputerName } else { $row.ComputerName }
                if ($computer -and $row.Status -ne 'No response') { $replied[$computer] = $true }
            }
            if (-not $computer -or -not $byComputer.Contains($computer)) {
                $computer = '[WinRM]'
                if (-not $byComputer.Contains($computer)) {
                    $byComputer[$computer] = [System.Collections.Generic.List[object]]::new()
                    $canonicalNames[$computer] = $computer
                    $emittedCount[$computer] = 0
                }
            }
            elseif ($ShowProgress -and -not $PassThru -and $byComputer[$computer].Count -eq 0) {
                $progressState.Shown = $true
                $null = Write-Terminal -Text '=' -ForegroundColor Yellow -ProgressLine
            }

            if ($PassThru) {
                $status = $row.Status
                if ($status -eq 'No response' -and $replied[$computer]) { $status = 'Failed' }
                $rawId = ([string]$row.ErrorId -split ',', 2)[0]
                $errorId = if ($rawId -cmatch '^[A-Za-z0-9_.-]+$') { $rawId } else { $null }
                $emittedCount[$computer] = $emittedCount[$computer] + 1
                [pscustomobject]@{
                    ComputerName = $canonicalNames[$computer]
                    Status       = $status
                    Detail       = $row.Detail
                    ErrorId      = $errorId
                }
            }
            else {
                $byComputer[$computer].Add($row)
            }
        }
    }
    finally {
        if ($progressState.Shown) { $null = Write-Terminal -ProgressLine }
    }

    if ($PassThru) {
        foreach ($computer in $byComputer.Keys) {
            if ($emittedCount[$computer] -eq 0) {
                [pscustomobject]@{
                    ComputerName = $computer
                    Status       = 'No response'
                    Detail       = $null
                    ErrorId      = $null
                }
            }
        }
        return
    }

    foreach ($computer in $byComputer.Keys) {
        if ($byComputer[$computer].Count -eq 0) {
            Write-Terminal -Text $computer, 'No response' -ForegroundColor DarkYellow, $colors['No response']
        }
        foreach ($row in $byComputer[$computer]) {
            $status = $row.Status
            if ($status -eq 'No response' -and $replied[$computer]) { $status = 'Failed' }
            $rawId = ([string]$row.ErrorId -split ',', 2)[0]
            $errorId = if ($rawId -cmatch '^[A-Za-z0-9_.-]+$') { $rawId } else { $null }
            $detail = if ($errorId) { "$($row.Detail) ($errorId)" } else { $row.Detail }
            $statusColor = if ($status -and $colors.ContainsKey($status)) { $colors[$status] } else { 'DarkCyan' }
            Write-Terminal -Text $computer, $status, $detail -ForegroundColor DarkYellow, $statusColor, Gray
        }
    }
}

function Invoke-LabComputerCommand {
    param([string[]]$ComputerName, [scriptblock]$ScriptBlock, [object[]]$ArgumentList = @(), [switch]$ShowProgress, [switch]$PassThru)
    if (-not $ComputerName) { return }

    Write-LabComputerSummary -ComputerName $ComputerName -ShowProgress:$ShowProgress -PassThru:$PassThru -ReceiveResult {
        try {
            Invoke-Command -ComputerName $ComputerName -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList -ErrorAction Continue 2>&1
        }
        catch {
            $_
        }
    }
}

function Wait-LabComputerRestart {
    param(
        [string[]]$ComputerName,
        [int]$TimeoutSeconds = 300,
        [int]$OfflineGraceSeconds = 30,
        [int]$OfflinePollSeconds = 2,
        [int]$PollIntervalSeconds = 5
    )
    if (-not $ComputerName) { return }

    $startTime = [datetime]::UtcNow
    $deadline = $startTime.AddSeconds($TimeoutSeconds)
    $offlineDeadline = $startTime.AddSeconds($OfflineGraceSeconds)
    $seenOffline = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $online = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    # Phase 1: wait for each computer to go offline (or grace window to elapse)
    while ($seenOffline.Count -lt $ComputerName.Count -and [datetime]::UtcNow -lt $offlineDeadline) {
        foreach ($pc in $ComputerName) {
            if ($seenOffline.Contains($pc)) { continue }
            try {
                Test-WSMan -ComputerName $pc -ErrorAction Stop | Out-Null
            }
            catch {
                [void]$seenOffline.Add($pc)
            }
        }
        if ($seenOffline.Count -lt $ComputerName.Count -and [datetime]::UtcNow -lt $offlineDeadline) {
            Start-Sleep -Seconds $OfflinePollSeconds
        }
    }

    # Phase 2: wait for WinRM to respond again on each computer, streaming OK rows immediately
    while ($online.Count -lt $ComputerName.Count) {
        foreach ($pc in $ComputerName) {
            if ($online.Contains($pc)) { continue }
            try {
                Test-WSMan -ComputerName $pc -ErrorAction Stop | Out-Null
                [void]$online.Add($pc)
                [pscustomobject]@{
                    ComputerName = $pc
                    Status       = 'OK'
                    Detail       = 'Restarted and back online.'
                }
            }
            catch {
                Write-Verbose "WinRM not yet reachable on '$pc' during restart poll."
            }
        }
        if ($online.Count -lt $ComputerName.Count) {
            if ([datetime]::UtcNow -ge $deadline) { break }
            Start-Sleep -Seconds $PollIntervalSeconds
        }
    }

    foreach ($pc in $ComputerName) {
        if (-not $online.Contains($pc)) {
            [pscustomobject]@{
                ComputerName = $pc
                Status       = 'No response'
                Detail       = 'Timed out waiting for computer to come back online.'
                ErrorId      = 'OperationTimeout'
            }
        }
    }
}

function Invoke-LabComputerPowerAction {
    param(
        [string[]]$ComputerName,
        [ValidateSet('Stop', 'Restart')]
        [string]$Action,
        [switch]$PassThru
    )
    if (-not $ComputerName) { return }

    Write-LabComputerSummary -ComputerName $ComputerName -PassThru:$PassThru -ReceiveResult {
        $targetSet = @{}
        foreach ($name in $ComputerName) { $targetSet[$name] = $true }
        $failed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $hasUnattributedError = $false

        $results = @(try {
                if ($Action -eq 'Stop') {
                    Stop-Computer -ComputerName $ComputerName -Force -Confirm:$false -ErrorAction Continue 2>&1
                }
                else {
                    Restart-Computer -ComputerName $ComputerName -Force -Confirm:$false -ErrorAction Continue 2>&1
                }
            }
            catch {
                $_
            })

        foreach ($item in $results) {
            if ($item -isnot [System.Management.Automation.ErrorRecord]) { continue }
            $pc = @($item.OriginInfo.PSComputerName, $item.PSComputerName, $item.TargetObject.ComputerName,
                $item.TargetObject, $item.CategoryInfo.TargetName) |
            Where-Object { $_ -is [string] -and $targetSet.ContainsKey($_) } | Select-Object -First 1
            $resolvedByMessage = $false
            if (-not $pc -and $ComputerName.Count -eq 1) {
                $pc = $ComputerName[0]
            }
            elseif (-not $pc -and $item.Exception -and $item.Exception.Message) {
                $matched = @($ComputerName | Where-Object {
                        $item.Exception.Message -match "(?<![A-Za-z0-9_.-])$([regex]::Escape($_))(?![A-Za-z0-9_.-])"
                    })
                if ($matched.Count -eq 1) {
                    $pc = $matched[0]
                    $resolvedByMessage = $true
                }
            }

            if ($pc) {
                [void]$failed.Add($pc)
                if ($resolvedByMessage) {
                    Get-LabWinRmError -ErrorRecord $item -ComputerName $pc
                }
                else {
                    $item
                }
            }
            else {
                $hasUnattributedError = $true
                $item
            }
        }

        if (-not $hasUnattributedError) {
            $succeeded = @($ComputerName | Where-Object { -not $failed.Contains($_) })
            if ($Action -eq 'Stop') {
                foreach ($name in $succeeded) {
                    [pscustomobject]@{
                        ComputerName = $name
                        Status       = 'OK'
                        Detail       = 'Shutdown command sent.'
                    }
                }
            }
            elseif ($succeeded.Count -gt 0) {
                Wait-LabComputerRestart -ComputerName $succeeded
            }
        }
    }
}

function ConvertTo-LabSummaryItem {
    <#
    .SYNOPSIS
        [Private] Normalize Invoke-Command pipeline items into summary rows for Write-LabComputerSummary.
    #>
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline)]
        [object]$InputObject
    )

    process {
        if ($null -eq $InputObject) { return }
        if ($InputObject -is [System.Management.Automation.ErrorRecord]) {
            return $InputObject
        }

        if ($InputObject.PSObject.Properties['Status'] -and
            $InputObject.PSObject.Properties['Detail'] -and
            -not [string]::IsNullOrWhiteSpace([string]$InputObject.Status)) {
            return $InputObject
        }

        if ($InputObject -is [string] -and [string]::IsNullOrWhiteSpace($InputObject)) { return }

        $computer = if ($InputObject.PSObject.Properties['PSComputerName'] -and $InputObject.PSComputerName) {
            $InputObject.PSComputerName
        }
        elseif ($InputObject.PSObject.Properties['ComputerName'] -and $InputObject.ComputerName) {
            $InputObject.ComputerName
        }
        else {
            $null
        }

        $excludedProps = @('PSComputerName', 'RunspaceId', 'PSShowComputerName')
        $displayProps = $null
        if ($InputObject.PSStandardMembers -and $InputObject.PSStandardMembers['DefaultDisplayPropertySet']) {
            $displayProps = @($InputObject.PSStandardMembers['DefaultDisplayPropertySet'].ReferencedPropertyNames |
                Where-Object { $_ -notin $excludedProps })
        }

        if ($InputObject -is [string] -or $InputObject.GetType().IsValueType) {
            $detail = ([string]$InputObject).Trim()
        }
        elseif ($displayProps -and $displayProps.Count -gt 0) {
            $detail = ($displayProps | ForEach-Object { "$($_)=$($InputObject.$_)" }) -join ', '
        }
        elseif (($InputObject.PSObject.TypeNames -contains 'System.Management.Automation.PSCustomObject') -or
            ($InputObject.PSObject.TypeNames -contains 'Deserialized.System.Management.Automation.PSCustomObject')) {
            $detail = ($InputObject.PSObject.Properties |
                Where-Object { $_.Name -notin $excludedProps } |
                ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ', '
        }
        else {
            $detail = ([string]$InputObject).Trim()
        }

        $detail = ($detail -replace '\r?\n', ' ').Trim()

        [pscustomobject]@{
            PSComputerName = $computer
            Status         = 'OK'
            Detail         = $detail
        }
    }
}

function Invoke-LabSessionLogoff {
    # This code runs on the LabComputer for both Disconnect-LabUser and Remove-LabUser.
    param([string]$UserName)
    if (-not (Get-Command quser.exe -ErrorAction SilentlyContinue)) {
        [pscustomobject]@{ Status = 'Warning'; Detail = 'Session lookup unavailable (quser is missing).' }
        return
    }

    $queryArgs = @()
    if ($UserName) { $queryArgs = @($UserName) }
    $PSNativeCommandUseErrorActionPreference = $false
    try {
        $lines = @(quser.exe @queryArgs 2>&1)
        $queryExit = $LASTEXITCODE
    }
    catch {
        [pscustomobject]@{ Status = 'Warning'; Detail = 'Session lookup failed.'; ErrorId = $_.FullyQualifiedErrorId }
        return
    }
    if ($queryExit -ne 0) {
        # quser can use exit 1 for both an empty query and an error.
        if ($queryExit -eq 1 -and $lines.Count -eq 1 -and [string]$lines[0] -match '^No user exists for ') {
            [pscustomobject]@{ Status = 'Unchanged'; Detail = 'No matching user sessions.' }
        }
        else {
            [pscustomobject]@{ Status = 'Warning'; Detail = "Session query returned no usable list (quser exit code $queryExit)." }
        }
        return
    }
    if ($lines.Count -le 1) {
        [pscustomobject]@{ Status = 'Unchanged'; Detail = 'No matching user sessions.' }
        return
    }

    # quser pads its columns. Locate the username boundary without relying on a translated label.
    $header = [regex]::Match([string]$lines[0], '^\s*\S.*?\s{2,}(?=\S)')
    if (-not $header.Success) {
        [pscustomobject]@{ Status = 'Failed'; Detail = 'Unrecognized quser columns. Logoff skipped.' }
        return
    }
    $reported = $false
    foreach ($line in $lines[1..($lines.Count - 1)]) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line.Length -le $header.Length -or
            $line.Substring($header.Length) -notmatch '^\s*(?:\S+\s+)?(?<id>[0-9]+)\s+\S+') {
            [pscustomobject]@{ Status = 'Warning'; Detail = 'Unrecognized session row. Logoff skipped.' }
            $reported = $true
            continue
        }

        $sessionId = $Matches.id
        $name = $line.Substring(0, $header.Length).Trim().TrimStart('>').TrimStart()
        if ($UserName -and $name -ne $UserName) { continue }
        $reported = $true
        try {
            logoff.exe $sessionId *> $null
            if ($LASTEXITCODE -eq 0) {
                [pscustomobject]@{ Status = 'OK'; Detail = "User '$name' logged off (session $sessionId)." }
            }
            else {
                [pscustomobject]@{ Status = 'Failed'; Detail = "Logoff failed for '$name' (session $sessionId, exit code $LASTEXITCODE)." }
            }
        }
        catch {
            [pscustomobject]@{ Status = 'Failed'; Detail = "Logoff failed for '$name' (session $sessionId)."; ErrorId = $_.FullyQualifiedErrorId }
        }
    }
    if (-not $reported) {
        [pscustomobject]@{ Status = 'Unchanged'; Detail = 'No matching user sessions.' }
    }
}

function Update-LabConfig {
    <#
    .SYNOPSIS
        [Private] Read, mutate, and atomically write config.json under a cross-process mutex.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'Private helper; public callers enforce ShouldProcess before invoking Update-LabConfig.'
    )]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [scriptblock]$Update,
        [switch]$CreateIfMissing
    )

    $configDir = Split-Path -Parent $configPath
    if (-not (Test-Path -LiteralPath $configDir -PathType Container)) {
        $null = New-Item -Path $configDir -ItemType Directory -Force -ErrorAction Stop
    }

    $pathBytes = [Text.Encoding]::UTF8.GetBytes($configPath.ToUpperInvariant())
    $key = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($pathBytes))
    $mutex = [Threading.Mutex]::new($false, "Global\SchoolLab.Config.$key")
    $ownsMutex = $false
    try {
        try {
            [void]$mutex.WaitOne()
        }
        catch [Threading.AbandonedMutexException] {
            # WaitOne acquired the mutex after its previous owner exited.
            Write-Verbose 'Acquired abandoned mutex for SchoolLab configuration update.'
        }
        $ownsMutex = $true

        if (Test-Path -LiteralPath $configPath -PathType Leaf) {
            $latest = Get-Content -LiteralPath $configPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if ($null -eq $latest.Labs) {
                $latest | Add-Member -NotePropertyName Labs -NotePropertyValue @() -Force
            }
            else {
                $latest.Labs = @($latest.Labs)
            }
        }
        elseif ($CreateIfMissing) {
            $latest = [pscustomobject]@{
                SelectedLab = 0
                Labs        = @()
            }
        }
        else {
            throw "Configuration file '$configPath' was not found."
        }

        $result = & $Update $latest
        $shouldWrite = $true
        $selectedIndex = $latest.SelectedLab
        if ($result -is [hashtable]) {
            if ($result.ContainsKey('Write')) { $shouldWrite = [bool]$result['Write'] }
            if ($result.ContainsKey('SelectedIndex')) { $selectedIndex = $result['SelectedIndex'] }
        }

        if ($shouldWrite) {
            $tempPath = Join-Path $configDir ([IO.Path]::GetRandomFileName())
            try {
                $latest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $tempPath -Encoding UTF8 -ErrorAction Stop
                [IO.File]::Move($tempPath, $configPath, $true)
            }
            finally {
                [IO.File]::Delete($tempPath)
            }
        }

        $script:config = $latest
        $script:config.SelectedLab = $selectedIndex
        $script:selectedLab = if ($latest.Labs.Count -gt 0 -and $selectedIndex -ge 0 -and $selectedIndex -lt $latest.Labs.Count) {
            $latest.Labs[$selectedIndex]
        }
        else {
            $null
        }
    }
    finally {
        if ($ownsMutex) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Test-LabSelection {
    <#
    .SYNOPSIS
        [Private] Return whether a lab is selected and tell the operator if one is needed.
    #>
    param(
        [switch]$Quiet
    )
    if ($null -ne $script:selectedLab) { return $true }
    if (-not $Quiet) {
        Write-Terminal -Text "Lab not found" -ForegroundColor DarkRed
        Write-Terminal -Text "Run New-Lab to create a lab" -ForegroundColor DarkYellow
    }
    return $false
}

function New-LabMissingResult {
    <#
    .SYNOPSIS
        [Private] Build a structured LabNotFound result object for -PassThru callers.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'Private factory returning an in-memory result object without changing system state.'
    )]
    [CmdletBinding()]
    param(
        [switch]$Lab
    )
    if ($Lab) {
        [pscustomobject]@{
            LabName = $null
            Status  = 'Failed'
            Detail  = 'Lab not found. Run New-Lab to create a lab.'
            ErrorId = 'LabNotFound'
        }
    }
    else {
        [pscustomobject]@{
            ComputerName = $null
            Status       = 'Failed'
            Detail       = 'Lab not found. Run New-Lab to create a lab.'
            ErrorId      = 'LabNotFound'
        }
    }
}

function Get-LabSelection {
    <#
    .SYNOPSIS
        [Private] Return the currently selected lab configuration object, or $null if none is selected.
    #>
    [CmdletBinding()]
    param()

    if ($null -eq $script:selectedLab) { return $null }

    [pscustomobject]@{
        Name          = $script:selectedLab.Name
        ComputerNames = @($script:selectedLab.ComputerNames)
        ComputerMacs  = @($script:selectedLab.ComputerMacs)
    }
}

# ----------------
# Public functions
# ----------------

function Show-Lab {
    <#
    .SYNOPSIS
        List all available labs and highlight which one is the current lab

    .EXAMPLE
        Show-Lab        
    #>
    [CmdletBinding()]
    param(
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult -Lab }
        return
    }

    foreach ($i in 0..($script:config.Labs.Count - 1)) {
        $lab = $script:config.Labs[$i]
        $isSelected = ($i -eq $script:config.SelectedLab)
        if ($PassThru) {
            [pscustomobject]@{
                Name          = $lab.Name
                IsSelected    = $isSelected
                ComputerCount = @($lab.ComputerNames).Count
            }
        }
        elseif ($isSelected) {
            Write-Terminal -Text "$($lab.Name)", "(current lab)" -ForegroundColor DarkCyan, Yellow
        }
        else {
            Write-Terminal -Text "$($lab.Name)" -ForegroundColor DarkCyan
        }
    }
}

function Show-LabComputer {
    <#
    .SYNOPSIS
        List the computers of the selected lab.

    .EXAMPLE
        Show-LabComputer
    #>
    [CmdletBinding()]
    param (
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult -Lab }
        return
    }

    if (-not $PassThru) {
        Write-Terminal -Text "Lab name:", "$($script:selectedLab.Name)" -ForegroundColor DarkYellow, DarkCyan
    }
    for ($i = 0; $i -lt $script:selectedLab.ComputerNames.Count; $i++) {
        $mac = if ([bool]$script:selectedLab.ComputerMacs[$i]) { $script:selectedLab.ComputerMacs[$i] } else { $null }
        if ($PassThru) {
            [pscustomobject]@{
                LabName      = $script:selectedLab.Name
                ComputerName = $script:selectedLab.ComputerNames[$i]
                MacAddress   = $mac
            }
        }
        elseif ($mac) {
            Write-Terminal -Text "$($script:selectedLab.ComputerNames[$i])", $mac -ForegroundColor DarkYellow, DarkGreen
        }
        else {
            Write-Terminal -Text "$($script:selectedLab.ComputerNames[$i])", "MAC address missing" -ForegroundColor DarkYellow, DarkRed
        }
    }
}

function Select-Lab {
    <#
    .SYNOPSIS
        Select the current lab

    .EXAMPLE
        Select-Lab -Name 'Lab 1'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, HelpMessage = "Enter lab name")]
        [string]$Name,
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult -Lab }
        return
    }

    $state = @{ Found = $false }
    Update-LabConfig -Update {
        param($latest)
        $labIndex = -1
        foreach ($i in 0..($latest.Labs.Count - 1)) {
            if ($latest.Labs[$i].Name -eq $Name) {
                $labIndex = $i
                break
            }
        }
        if ($labIndex -eq -1) {
            return @{ Write = $false }
        }
        $latest.SelectedLab = $labIndex
        $state.Found = $true
        @{ Write = $true; SelectedIndex = $labIndex }
    }

    if (-not $state.Found) {
        if ($PassThru) {
            [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Lab does not exist.'; ErrorId = 'LabNotFound' }
        }
        else {
            Write-Terminal "Lab does not exist" -ForegroundColor DarkRed
        }
    }
    else {
        if ($PassThru) {
            [pscustomobject]@{ LabName = $script:selectedLab.Name; Status = 'OK'; Detail = 'Lab selected.'; ErrorId = $null }
        }
        else {
            Write-Terminal "Lab", "$($script:selectedLab.Name)", "selected" -ForegroundColor Yellow, DarkCyan, Yellow
        }
    }
}

function New-Lab {
    <#
    .SYNOPSIS
        Create a new lab

    .EXAMPLE
        New-Lab -Name 'Lab 1' -ComputerName 'PC01','PC02','PC03'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory = $true, HelpMessage = "Enter lab name")]
        [string]$Name,
        [Parameter(Mandatory = $true, HelpMessage = "Enter comma separated computer names")]
        [string[]]$ComputerName,
        [switch]$PassThru
    )

    # Check if lab already exists
    if ([bool]($script:config.Labs | Where-Object { $_.Name -eq $Name })) {
        if ($PassThru) {
            [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Lab already exists.'; ErrorId = 'LabAlreadyExists' }
        }
        else {
            Write-Terminal "Lab already exists" -ForegroundColor DarkRed
        }
    } 
    else {
        # Split up names to an array
        $computerNames = $ComputerName -split ",\s*"

        # Remove empty values
        $computerNames = $computerNames | Where-Object { $_ -ne "" }

        # Force PS treating a single name as an array
        $computerNames = $computerNames -as [System.Array]    
        
        if (-not $PSCmdlet.ShouldProcess($Name, "Create lab with computers: $($computerNames -join ', ')")) { return }

        $state = @{ Exists = $false }
        Update-LabConfig -CreateIfMissing -Update {
            param($latest)
            if ([bool]($latest.Labs | Where-Object { $_.Name -eq $Name })) {
                $state.Exists = $true
                return @{ Write = $false }
            }
            $latest.Labs = @($latest.Labs) + [pscustomobject]@{
                Name          = $Name
                ComputerNames = $computerNames
                ComputerMacs  = @()
            }
            @{ Write = $true }
        }

        if ($state.Exists) {
            if ($PassThru) {
                [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Lab already exists.'; ErrorId = 'LabAlreadyExists' }
            }
            else {
                Write-Terminal "Lab already exists" -ForegroundColor DarkRed
            }
        }
        else {
            if ($PassThru) {
                [pscustomobject]@{ LabName = $Name; Status = 'OK'; Detail = 'Lab created.'; ErrorId = $null }
            }
            else {
                Write-Terminal "Lab", "$Name", "created" -ForegroundColor Yellow, DarkCyan, Yellow
            }
        }
    }
}

function Set-Lab {
    <#
    .SYNOPSIS
        Replace the computer list of an existing lab

    .DESCRIPTION
        Replace the configured ComputerNames for the specified lab and reset its saved
        MAC addresses. Make sure the affected computers are powered on before
        proceeding, otherwise they will need to be turned on manually to run
        Update-LabComputerMac.

    .EXAMPLE
        Set-Lab -Name 'Lab 1' -ComputerName 'PC01','PC02','PC03'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory = $true, HelpMessage = 'Enter lab name')]
        [string]$Name,
        [Parameter(Mandatory = $true, HelpMessage = 'Enter comma separated computer names')]
        [string[]]$ComputerName,
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult -Lab }
        return
    }

    # Find LabIndex for Name
    $labIndex = -1
    foreach ($i in 0..($script:config.Labs.Count - 1)) {
        if ($script:config.Labs[$i].Name -eq $Name) {
            $labIndex = $i
            break
        }
    }

    if ($labIndex -eq -1) {
        if ($PassThru) {
            [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Lab does not exist.'; ErrorId = 'LabNotFound' }
        }
        else {
            Write-Terminal 'Lab does not exist' -ForegroundColor DarkRed
        }
        return
    }

    # Split up names, trim whitespace, drop empty values, deduplicate case-insensitively
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $computerNames = @(
        foreach ($entry in ($ComputerName -split ',\s*')) {
            $trimmed = $entry.Trim()
            if ($trimmed -ne '' -and $seen.Add($trimmed)) {
                $trimmed
            }
        }
    )

    if ($computerNames.Count -eq 0) {
        if ($PassThru) {
            [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'At least one computer name is required.'; ErrorId = 'InvalidComputerName' }
        }
        else {
            Write-Terminal 'At least one computer name is required' -ForegroundColor DarkRed
        }
        return
    }

    $hasSavedMacs = @($script:config.Labs[$labIndex].ComputerMacs | Where-Object { [bool]$_ }).Count -gt 0
    $computerList = $computerNames -join ', '
    $shouldProcessAction = if ($hasSavedMacs) {
        "Update lab computers ($computerList), all saved MAC addresses will be lost"
    }
    else {
        "Update lab computers: $computerList"
    }

    if (-not $PSCmdlet.ShouldProcess($Name, $shouldProcessAction)) { return }

    if ($hasSavedMacs -and -not $PSBoundParameters.ContainsKey('Confirm') -and $ConfirmPreference -ne 'None') {
        $caption = "Update lab '$Name'"
        $query = 'All saved MAC addresses will be lost. Power on the affected computers before proceeding, otherwise you will need to turn them on manually to run Update-LabComputerMac.'
        if (-not $PSCmdlet.ShouldContinue($query, $caption)) { return }
    }

    $state = @{ NotFound = $false; IsCurrentLab = $false }
    Update-LabConfig -Update {
        param($latest)
        $idx = -1
        foreach ($i in 0..($latest.Labs.Count - 1)) {
            if ($latest.Labs[$i].Name -eq $Name) {
                $idx = $i
                break
            }
        }
        if ($idx -eq -1) {
            $state.NotFound = $true
            return @{ Write = $false }
        }
        $latest.Labs[$idx].ComputerNames = $computerNames
        $latest.Labs[$idx].ComputerMacs  = @()
        $state.IsCurrentLab = ($idx -eq $latest.SelectedLab)
        @{ Write = $true }
    }

    if ($state.NotFound) {
        if ($PassThru) {
            [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Lab does not exist.'; ErrorId = 'LabNotFound' }
        }
        else {
            Write-Terminal 'Lab does not exist' -ForegroundColor DarkRed
        }
        return
    }

    $macNote = if ($hasSavedMacs) { 'Saved MAC addresses were cleared.' } else { 'No MAC addresses are saved yet.' }
    if ($PassThru) {
        $nextHint = if ($state.IsCurrentLab) { 'Run Update-LabComputerMac to discover them.' } else { "Run Select-Lab -Name '$Name' and Update-LabComputerMac to discover them." }
        [pscustomobject]@{ LabName = $Name; Status = 'OK'; Detail = "Lab updated. $macNote $nextHint"; ErrorId = $null }
    }
    else {
        Write-Terminal 'Lab', "$Name", 'updated' -ForegroundColor Yellow, DarkCyan, Yellow
        if ($state.IsCurrentLab) {
            Write-Terminal "$macNote Run Update-LabComputerMac to discover them." -ForegroundColor Yellow
        }
        else {
            Write-Terminal "$macNote Run Select-Lab -Name '$Name' and Update-LabComputerMac to discover them." -ForegroundColor Yellow
        }
    }
}

function Remove-Lab {
    <#
    .SYNOPSIS
        Remove a lab

    .EXAMPLE
        Remove-Lab -Name 'Lab 2'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory = $true, HelpMessage = "Enter lab name")]
        [string]$Name,
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult -Lab }
        return
    }

    # Current lab check
    if ($script:config.Labs[$script:config.SelectedLab].Name -eq $Name) {
        if ($PassThru) {
            [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Current lab cannot be removed.'; ErrorId = 'CurrentLabCannotBeRemoved' }
        }
        else {
            Write-Terminal "Current lab cannot be removed" -ForegroundColor DarkRed
        }
    }
    # Lab existence check
    elseif (-not [bool]($script:config.Labs | Where-Object { $_.Name -eq $Name })) {
        if ($PassThru) {
            [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Lab does not exist.'; ErrorId = 'LabNotFound' }
        }
        else {
            Write-Terminal "Lab does not exist" -ForegroundColor DarkRed
        }
    }
    else {
        if (-not $PSCmdlet.ShouldProcess($Name, 'Remove lab from configuration')) { return }

        $state = @{ Status = 'Removed' }
        Update-LabConfig -Update {
            param($latest)
            $idx = -1
            foreach ($i in 0..($latest.Labs.Count - 1)) {
                if ($latest.Labs[$i].Name -eq $Name) {
                    $idx = $i
                    break
                }
            }
            if ($idx -eq -1) {
                $state.Status = 'NotFound'
                return @{ Write = $false }
            }
            if ($latest.Labs[$latest.SelectedLab].Name -eq $Name) {
                $state.Status = 'IsCurrent'
                return @{ Write = $false }
            }
            $latest.Labs = @($latest.Labs | Where-Object { $_.Name -ne $Name })
            if ($latest.SelectedLab -gt $idx) {
                $latest.SelectedLab -= 1
            }
            @{ Write = $true }
        }

        switch ($state.Status) {
            'IsCurrent' {
                if ($PassThru) {
                    [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Current lab cannot be removed.'; ErrorId = 'CurrentLabCannotBeRemoved' }
                }
                else {
                    Write-Terminal "Current lab cannot be removed" -ForegroundColor DarkRed
                }
            }
            'NotFound' {
                if ($PassThru) {
                    [pscustomobject]@{ LabName = $Name; Status = 'Failed'; Detail = 'Lab does not exist.'; ErrorId = 'LabNotFound' }
                }
                else {
                    Write-Terminal "Lab does not exist" -ForegroundColor DarkRed
                }
            }
            'Removed' {
                if ($PassThru) {
                    [pscustomobject]@{ LabName = $Name; Status = 'OK'; Detail = 'Lab removed.'; ErrorId = $null }
                }
                else {
                    Write-Terminal "$Name", "removed" -ForegroundColor DarkCyan, DarkGreen
                }
            }
        }
    }
}

function Update-LabComputerMac {
    <#
    .SYNOPSIS
        Update the stored Ethernet adapter MAC address for each LabComputer

    .DESCRIPTION
        Refresh the stored MAC for each LabComputer with one active Ethernet adapter.
        If discovery fails or is ambiguous, keep that LabComputer's previous address.

    .EXAMPLE
        Update-LabComputerMac

    .NOTES
        MAC addresses are required for the Start-LabComputer cmdlet to use
        Wake-on-LAN (WoL).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    $lab = $script:selectedLab
    if (-not $PSCmdlet.ShouldProcess($lab.Name, 'Discover and save Ethernet MAC addresses')) { return }
    $discovered = @{}
    $discoverMacs = {
        foreach ($computerName in $lab.ComputerNames) {
            $errorId = $null
            try {
                $adapters = @(Get-NetAdapter -Physical -CimSession $computerName -ErrorAction Stop |
                    Where-Object {
                        $_.Status -eq 'Up' -and ($_.PhysicalMediaType -like '*802.3*' -or $_.Name -like '*Ethernet*')
                    })

                if ($adapters.Count -eq 0) {
                    $reason = 'No active Ethernet adapter.'
                }
                elseif ($adapters.Count -gt 1) {
                    $reason = 'Multiple active Ethernet adapters.'
                }
                elseif ($adapters[0].MacAddress -notmatch '^(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}$') {
                    $reason = 'The Ethernet adapter returned no usable MAC address.'
                }
                else {
                    $mac = $adapters[0].MacAddress
                    $discovered[$computerName] = $mac
                    [pscustomobject]@{ ComputerName = $computerName; Status = 'OK'; Detail = $mac }
                    continue
                }
            }
            catch {
                $reason = 'Ethernet query failed.'
                $errorId = $_.FullyQualifiedErrorId
            }
            [pscustomobject]@{ ComputerName = $computerName; Status = 'Warning'; Detail = "$reason Keeping any saved MAC."; ErrorId = $errorId }
        }
    }
    if ($PassThru) {
        $summaryRows = @(Write-LabComputerSummary -ComputerName $lab.ComputerNames -PassThru -ReceiveResult $discoverMacs)
    }
    else {
        Write-LabComputerSummary -ComputerName $lab.ComputerNames -ShowProgress -ReceiveResult $discoverMacs
    }

    # Serialize only the merge and write. Another session may have discovered other PCs.
    $state = @{ HasMissingMac = $false }
    Update-LabConfig -Update {
        param($latest)
        $storedLab = $latest.Labs | Where-Object { $_.Name -eq $lab.Name } | Select-Object -First 1
        if ($null -eq $storedLab) { throw "Lab '$($lab.Name)' is no longer in the configuration." }

        $names = [string[]]$storedLab.ComputerNames
        $previous = @($storedLab.ComputerMacs)
        $macs = [object[]]::new($names.Count)
        $changed = $storedLab.ComputerMacs -isnot [array] -or $previous.Count -ne $names.Count
        for ($i = 0; $i -lt $names.Count; $i++) {
            if ($i -lt $previous.Count) { $macs[$i] = $previous[$i] }
            $mac = $discovered[$names[$i]]
            if ($mac -and $mac -ne $macs[$i]) {
                $macs[$i] = $mac
                $changed = $true
            }
        }
        $state.HasMissingMac = ($macs -contains $null)
        if ($changed) {
            $storedLab.ComputerMacs = $macs
        }
        # Keep this session on the lab it scanned, even if another session selected a different lab.
        @{
            Write         = $changed
            SelectedIndex = [array]::IndexOf([array]$latest.Labs, $storedLab)
        }
    }
    if ($PassThru) {
        $summaryRows
    }
    elseif ($state.HasMissingMac) {
        Write-Terminal 'Run Update-LabComputerMac again after resolving the missing addresses.' -ForegroundColor DarkYellow
    }
}

function Test-LabComputerWinRm {
    <#
    .SYNOPSIS
        Tests for each LabComputer if the WinRM service is running.

    .DESCRIPTION
        Send a WS-Management identification request to each LabComputer and report the result.

    .EXAMPLE
        Test-LabComputerWinRm
    #>
    [CmdletBinding()]
    param (
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    Write-LabComputerSummary -ComputerName $selectedLab.ComputerNames -ShowProgress -PassThru:$PassThru -ReceiveResult {
        foreach ($computer in $selectedLab.ComputerNames) {
            try {
                Test-WSMan -ComputerName $computer -ErrorAction Stop | Out-Null
                [pscustomobject]@{ ComputerName = $computer; Status = 'OK'; Detail = 'WinRM responded.' }
            }
            catch {
                Get-LabWinRmError -ErrorRecord $_ -ComputerName $computer -Probe
            }
        }
    }
}

function Sync-LabComputerDate {
    <#
    .SYNOPSIS
        Sync AdminComputer date with NTP time and then sync each LabComputer date

    .EXAMPLE
        Sync-LabComputerDate

    .NOTES
        The NtpTime module is required on AdminComputer (https://www.powershellgallery.com/packages/NtpTime/1.1);
        Set-Date requires admin privilege to run;
    #>
    [CmdletBinding()]
    param (
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }

    # check if NtpTime module is installed
    if ($null -eq (Get-Module -ListAvailable -Name NtpTime)) {
        if ($PassThru) {
            $row = [pscustomobject]@{
                ComputerName = 'AdminComputer'
                Status       = 'Failed'
                Detail       = 'NtpTime module is missing. Install it with: Install-Module -Name NtpTime'
                ErrorId      = 'ModuleNotFound'
            }
            Write-LabComputerSummary -ComputerName $row.ComputerName -PassThru -Result $row
        }
        else {
            Write-Terminal -Text "`nNtpTime Module missing. Install the module with:" -ForegroundColor Yellow
            Write-Terminal -Text "    Install-Module -Name NtpTime`n"
        }
        return
    }

    try {
        # get datetime from default NTP server
        $currentDate = (Get-NtpTime -MaxOffset 60000 -ErrorAction Stop).NtpTime

        try {
            Set-Date -Date $currentDate -ErrorAction Stop | Out-Null
        }
        catch {
            $errEx = $_.Exception
            $innerEx = $errEx.InnerException
            $isPrivilegeError = ($errEx -is [System.ComponentModel.Win32Exception] -and $errEx.NativeErrorCode -in 5, 1314) -or
            ($innerEx -is [System.ComponentModel.Win32Exception] -and $innerEx.NativeErrorCode -in 5, 1314) -or
            ($errEx -is [UnauthorizedAccessException]) -or
            ($_.CategoryInfo.Category -eq 'PermissionDenied')
            if (-not $isPrivilegeError) { throw }

            $pwshPath = (Get-Process -Id $PID).Path
            $command = "Set-Date -Date ([datetime]::FromBinary($($currentDate.ToBinary()))) -ErrorAction Stop | Out-Null"
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
            $proc = Start-Process -FilePath $pwshPath -Verb RunAs -Wait -PassThru -WindowStyle Hidden `
                -ArgumentList '-NoProfile', '-NonInteractive', '-EncodedCommand', $encoded -ErrorAction Stop
            if ($null -eq $proc -or $proc.ExitCode -ne 0) {
                throw [System.InvalidOperationException]::new("Elevated clock update exited with code $($proc.ExitCode).")
            }
        }
        if ($PassThru) {
            $row = [pscustomobject]@{
                ComputerName = 'AdminComputer'
                Status       = 'OK'
                Detail       = "Clock synchronized with NTP ($currentDate)."
            }
            Write-LabComputerSummary -ComputerName $row.ComputerName -PassThru -Result $row
        }
        else {
            Write-Terminal -Text 'AdminComputer', 'OK', "Clock synchronized with NTP ($currentDate)." -ForegroundColor DarkYellow, DarkGreen, Gray
        }
    }
    catch {
        $errEx = $_.Exception
        $innerEx = $errEx.InnerException
        $isUacCanceled = ($errEx -is [System.ComponentModel.Win32Exception] -and $errEx.NativeErrorCode -eq 1223) -or
        ($innerEx -is [System.ComponentModel.Win32Exception] -and $innerEx.NativeErrorCode -eq 1223)
        $detail = if ($isUacCanceled) {
            'Clock synchronization canceled (UAC prompt declined).'
        }
        else {
            'Clock synchronization failed.'
        }
        $row = [pscustomobject]@{ ComputerName = 'AdminComputer'; Status = 'Failed'; Detail = $detail; ErrorId = $_.FullyQualifiedErrorId }
        Write-LabComputerSummary -ComputerName $row.ComputerName -Result $row -PassThru:$PassThru
        return
    }
    Invoke-LabComputerCommand -ComputerName $selectedLab.ComputerNames -ArgumentList $currentDate -ShowProgress -PassThru:$PassThru -ScriptBlock {
        param($Date)
        Set-Date -Date $Date -ErrorAction Stop | Out-Null
        [pscustomobject]@{ Status = 'OK'; Detail = 'Clock synchronized.' }
    }
}

function Start-LabComputer {
    <#
    .SYNOPSIS
        Turn on each LabComputer if WoL setting is present and enabled in BIOS/UEFI

    .EXAMPLE
        Start-LabComputer

    .NOTES
        https://www.pdq.com/blog/wake-on-lan-wol-magic-packet-powershell/
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    if (-not $PassThru) {
        Write-Terminal -Text "Remember, Start-LabComputer works only if the LabComputers support WoL (Wake-on-LAN)." -ForegroundColor DarkYellow
    }

    # Send Magic Packet over LAN
    $computerNames = [string[]]$selectedLab.ComputerNames
    $macs = @($selectedLab.ComputerMacs)
    $rows = @(for ($i = 0; $i -lt $computerNames.Count; $i++) {
            $computerName = $computerNames[$i]
            $mac = $macs[$i]
            if (-not $mac) {
                [pscustomobject]@{ ComputerName = $computerName; Status = 'Warning'; Detail = 'MAC address missing. Run Update-LabComputerMac.' }
                continue
            }
            if (-not $PSCmdlet.ShouldProcess($computerName, "Send Wake-on-LAN packet to $mac")) { continue }
            try {
                $macByteArray = $mac -split "[:-]" | ForEach-Object { [byte] "0x$_" }
                [byte[]] $magicPacket = (, 0xFF * 6) + ($macByteArray * 16)
                $udpClient = New-Object System.Net.Sockets.UdpClient
                try {
                    $udpClient.Connect(([System.Net.IPAddress]::Broadcast), 7)
                    $udpClient.Send($magicPacket, $magicPacket.Length) | Out-Null
                }
                finally { $udpClient.Close() }
                [pscustomobject]@{ ComputerName = $computerName; Status = 'OK'; Detail = 'Wake-on-LAN packet sent.' }
            }
            catch {
                [pscustomobject]@{ ComputerName = $computerName; Status = 'Failed'; Detail = 'Wake-on-LAN send failed.'; ErrorId = $_.FullyQualifiedErrorId }
            }
        })
    if ($rows.Count -eq 0) { return }
    Write-LabComputerSummary -ComputerName $rows.ComputerName -Result $rows -PassThru:$PassThru
}

function Stop-LabComputer {
    <#
    .SYNOPSIS
        Force an immediate shut down of each LabComputer

    .EXAMPLE
        Stop-LabComputer
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    $targetComputers = @($selectedLab.ComputerNames | Where-Object { $PSCmdlet.ShouldProcess($_, 'Shut down computer') })
    if ($targetComputers.Count -eq 0) { return }

    Invoke-LabComputerPowerAction -ComputerName $targetComputers -Action Stop -PassThru:$PassThru
}

function Restart-LabComputer {
    <#
    .SYNOPSIS
        Force an immediate restart of each LabComputer and wait for them to come back online

    .EXAMPLE
        Restart-LabComputer
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    $targetComputers = @($selectedLab.ComputerNames | Where-Object { $PSCmdlet.ShouldProcess($_, 'Restart computer') })
    if ($targetComputers.Count -eq 0) { return }

    Invoke-LabComputerPowerAction -ComputerName $targetComputers -Action Restart -PassThru:$PassThru
}

function Disconnect-LabUser {
    <#
    .SYNOPSIS
        Disconnect any connected user from each LabComputer

    .EXAMPLE
        Disconnect-LabUser

    .NOTES
        Requires quser.exe and logoff.exe on the LabComputer.
    #>
    [CmdletBinding()]
    param(
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    Invoke-LabComputerCommand -ComputerName $selectedLab.ComputerNames -ScriptBlock ${function:Invoke-LabSessionLogoff} -ShowProgress -PassThru:$PassThru
}

function New-LabUser {
    <#
    .SYNOPSIS
        Create a Standard Lab user with a blank never-expiring password

    .EXAMPLE
        New-LabUser -Name 'Student'

    .NOTES
        I just want to clarify the usage of the New-LocalUser cmdlet's switch parameters
        -NoPassword and -UserMayNotChangePassword. According to Microsoft, the -NoPassword
        parameter indicates that the user account doesn't have a password. However, in my
        tests, the user was prompted to provide a password when signing in for the first time.
        This indicates that -NoPassword is different from a blank password. Consequently, using
        -NoPassword along with -UserMayNotChangePassword results in a deadlock.

        Windows Groups' description: https://ss64.com/nt/syntax-security_groups.html
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory = $true, HelpMessage = "Enter username for Lab User")]
        [string]$Name,
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    $targetComputers = @($selectedLab.ComputerNames | Where-Object { $PSCmdlet.ShouldProcess($_, "Create local user '$Name'") })
    if ($targetComputers.Count -eq 0) { return }

    Invoke-LabComputerCommand -ComputerName $targetComputers -ArgumentList $Name -ShowProgress -PassThru:$PassThru -ScriptBlock {
        param($Name)
        try {
            $options = @{
                Name                     = $Name
                Password                 = [securestring]::new()
                PasswordNeverExpires     = $true
                UserMayNotChangePassword = $true
                AccountNeverExpires      = $true
            }
            New-LocalUser @options -ErrorAction Stop | Out-Null
        }
        catch {
            if (($_.FullyQualifiedErrorId -split ',', 2)[0] -eq 'UserExists') {
                [pscustomobject]@{ Status = 'Unchanged'; Detail = "User '$Name' already exists." }
            }
            else {
                [pscustomobject]@{ Status = 'Failed'; Detail = "Could not create user '$Name'."; ErrorId = $_.FullyQualifiedErrorId }
            }
            return
        }

        try {
            Add-LocalGroupMember -Group 'Users' -Member $Name -ErrorAction Stop | Out-Null
        }
        catch {
            if (($_.FullyQualifiedErrorId -split ',', 2)[0] -ne 'MemberExists') {
                [pscustomobject]@{ Status = 'Failed'; Detail = "User '$Name' was created, but adding it to Users failed."; ErrorId = $_.FullyQualifiedErrorId }
                return
            }
        }
        [pscustomobject]@{ Status = 'OK'; Detail = "User '$Name' created." }
    }
}

function Remove-LabUser {
    <#
    .SYNOPSIS
        Remove specified Lab User, also remove registry entry and user profile folder if they exist

    .DESCRIPTION
        This cmdlet log out the lab user if he is logged in and completely remove it

    .EXAMPLE
        Remove-LabUser -Name 'Student'

    .NOTES
        Inspiration: https://adamtheautomator.com/powershell-delete-user-profile/
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory = $true, HelpMessage = "Enter username for Lab User")]
        [string]$Name,
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    $targetComputers = @($selectedLab.ComputerNames | Where-Object { $PSCmdlet.ShouldProcess($_, "Remove local user '$Name' and its profile") })
    if ($targetComputers.Count -eq 0) { return }

    $logoffDefinition = (${function:Invoke-LabSessionLogoff}).ToString()
    Invoke-LabComputerCommand -ComputerName $targetComputers -ArgumentList $Name, $logoffDefinition -ShowProgress -PassThru:$PassThru -ScriptBlock {
        param($Name, $LogoffDefinition)
        ${function:Invoke-LabSessionLogoff} = $LogoffDefinition
        $sessionResults = @(Invoke-LabSessionLogoff -UserName $Name)
        $logoffPrefix = if ($sessionResults.Status -contains 'OK') { 'Session logged off. ' } else { '' }

        try {
            $localUser = Get-LocalUser -Name $Name -ErrorAction Stop
            Remove-LocalUser -SID $localUser.SID.Value -ErrorAction Stop | Out-Null
        }
        catch {
            if (($_.FullyQualifiedErrorId -split ',', 2)[0] -eq 'UserNotFound') {
                [pscustomobject]@{ Status = 'Unchanged'; Detail = "${logoffPrefix}User '$Name' does not exist." }
            }
            else {
                [pscustomobject]@{ Status = 'Failed'; Detail = "${logoffPrefix}Could not remove user '$Name'."; ErrorId = $_.FullyQualifiedErrorId }
            }
            return
        }

        try {
            Get-CimInstance -Class Win32_UserProfile -ErrorAction Stop |
            Where-Object { $_.SID -eq $localUser.SID.Value } | Remove-CimInstance -ErrorAction Stop
            [pscustomobject]@{ Status = 'OK'; Detail = "${logoffPrefix}User '$Name' removed." }
        }
        catch {
            [pscustomobject]@{ Status = 'Failed'; Detail = "${logoffPrefix}User '$Name' was removed, but profile cleanup failed."; ErrorId = $_.FullyQualifiedErrorId }
        }
    }
}

function Set-LabUser {
    <#
    .SYNOPSIS
        Set password and account type for the LabUser specified

    .EXAMPLE
        Set-LabUser -Name 'Student' -AccountType StandardUser
        Set-LabUser -Name 'Student' -ResetPassword
        Set-LabUser -Name 'Student' -ResetPassword -AccountType Administrator

    .NOTES
        LabUser Administrators can't change the password like standard users

        Windows Groups description: https://ss64.com/nt/syntax-security_groups.html
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory = $true, HelpMessage = "Enter the username for Lab User")]
        [string]$Name,
        [switch]$ResetPassword,
        [ValidateSet('StandardUser', 'Administrator')]
        [string]$AccountType,
        [switch]$PassThru
    )

    if (-not (Test-LabSelection -Quiet:$PassThru)) {
        if ($PassThru) { New-LabMissingResult }
        return
    }
    $changes = @(
        if ($ResetPassword) { 'change password' }
        if ($AccountType) { "set account type to $AccountType" }
    )
    if ($changes.Count -eq 0) { return }

    $action = "Update local user '$Name' ($($changes -join ', '))"
    $targetComputers = @($selectedLab.ComputerNames | Where-Object { $PSCmdlet.ShouldProcess($_, $action) })
    if ($targetComputers.Count -eq 0) { return }

    $password = $null
    if ($ResetPassword) {
        $password = Read-Host -Prompt 'Enter the new password' -AsSecureString
    }
    Invoke-LabComputerCommand -ComputerName $targetComputers -ArgumentList $Name, $password, $AccountType -ShowProgress -PassThru:$PassThru -ScriptBlock {
        param($Name, [securestring]$Password, $AccountType)
        if ($null -ne $Password) {
            try {
                Set-LocalUser -Name $Name -Password $Password -PasswordNeverExpires $true -UserMayChangePassword $false -ErrorAction Stop | Out-Null
                [pscustomobject]@{ Status = 'OK'; Detail = "Password changed for '$Name'." }
            }
            catch {
                [pscustomobject]@{ Status = 'Failed'; Detail = "Password change failed for '$Name'."; ErrorId = $_.FullyQualifiedErrorId }
                if ($AccountType) {
                    [pscustomobject]@{ Status = 'Skipped'; Detail = "Role change to $AccountType for '$Name' skipped after password failure." }
                }
                return
            }
        }
        if (-not $AccountType) { return }

        try {
            if ($AccountType -eq 'Administrator') {
                Add-LocalGroupMember -Group 'Administrators' -Member $Name -ErrorAction Stop | Out-Null
            }
            else {
                Remove-LocalGroupMember -Group 'Administrators' -Member $Name -ErrorAction Stop | Out-Null
            }
            [pscustomobject]@{ Status = 'OK'; Detail = "Account type set to $AccountType for '$Name'." }
        }
        catch {
            $id = ($_.FullyQualifiedErrorId -split ',', 2)[0]
            if ($AccountType -eq 'Administrator' -and $id -eq 'MemberExists') {
                [pscustomobject]@{ Status = 'Unchanged'; Detail = "User '$Name' is already an administrator." }
            }
            elseif ($AccountType -eq 'StandardUser' -and $id -eq 'MemberNotFound') {
                [pscustomobject]@{ Status = 'Unchanged'; Detail = "User '$Name' is not a member of Administrators." }
            }
            else {
                [pscustomobject]@{ Status = 'Failed'; Detail = "Account type change to $AccountType failed for '$Name'."; ErrorId = $id }
            }
        }
    }
}

function Initialize-LabShell {
    <#
    .SYNOPSIS
        Configure the current PowerShell host with the SchoolLab prompt and dynamic SchoolLab window title.

    .EXAMPLE
        Initialize-LabShell
    #>
    [CmdletBinding()]
    param()

    Show-Lab

    $promptBody = @'
$mod = Get-Module -Name 'SchoolLab' | Select-Object -First 1
$lab = if ($mod) {
    & $mod { if (Get-Command -Name 'Get-LabSelection' -ErrorAction SilentlyContinue) { Get-LabSelection } }
}
if ($lab) {
    $computerCount = @($lab.ComputerNames).Count
    $label = "$computerCount PC"
    $labelColor = "`e[33m"
    $title = "SchoolLab - $($lab.Name)"
}
else {
    $label = 'no lab selected'
    $labelColor = "`e[91m"
    $title = 'SchoolLab'
}
try {
    $Host.UI.RawUI.WindowTitle = $title
}
catch {}
$location = $ExecutionContext.SessionState.Path.CurrentLocation
"${labelColor}[${label}]`e[0m PS ${location}> "
'@

    Set-Item -Path 'Function:\global:prompt' -Value ([scriptblock]::Create($promptBody))
}

function Invoke-LabCommand {
    <#
    .SYNOPSIS
        Run a ScriptBlock or local .ps1 script on every LabComputer in the selected lab.

    .EXAMPLE
        Invoke-LabCommand { hostname }

    .EXAMPLE
        lab { Get-Service wuauserv }

    .EXAMPLE
        lab -FilePath .\script.ps1 -ArgumentList 'value1'

    .EXAMPLE
        lab { hostname } -Summary
    #>
    [CmdletBinding(DefaultParameterSetName = 'ScriptBlock', SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, Position = 0, ParameterSetName = 'ScriptBlock')]
        [scriptblock]$ScriptBlock,

        [Parameter(Mandatory, ParameterSetName = 'FilePath')]
        [string]$FilePath,

        [object[]]$ArgumentList,

        [string[]]$ComputerName,

        [switch]$Summary,

        [switch]$PassThru
    )

    if (-not $ComputerName) {
        if (-not (Test-LabSelection -Quiet:($Summary -and $PassThru))) {
            if ($Summary -and $PassThru) { New-LabMissingResult }
            return
        }
        $ComputerName = @($script:selectedLab.ComputerNames)
    }

    $action = if ($PSCmdlet.ParameterSetName -eq 'FilePath') {
        "Run script '$FilePath'"
    }
    else {
        'Run remote script block'
    }

    $targetComputers = @($ComputerName | Where-Object { $PSCmdlet.ShouldProcess($_, $action) })
    if ($targetComputers.Count -eq 0) { return }

    $invokeParams = @{
        ComputerName = $targetComputers
    }
    if ($PSBoundParameters.ContainsKey('ArgumentList')) {
        $invokeParams['ArgumentList'] = $ArgumentList
    }
    if ($PSCmdlet.ParameterSetName -eq 'FilePath') {
        $invokeParams['FilePath'] = $FilePath
    }
    else {
        $invokeParams['ScriptBlock'] = $ScriptBlock
    }

    if ($Summary) {
        Write-LabComputerSummary -ComputerName $targetComputers -ShowProgress -PassThru:$PassThru -ReceiveResult {
            try {
                Invoke-Command @invokeParams -ErrorAction Continue 2>&1 | ConvertTo-LabSummaryItem
            }
            catch {
                $_
            }
        }
    }
    else {
        Invoke-Command @invokeParams
    }
}

Set-Alias -Name 'lab' -Value 'Invoke-LabCommand'