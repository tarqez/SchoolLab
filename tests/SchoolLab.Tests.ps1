Describe 'SchoolLab' {
    BeforeAll {
        $originalAppData = $env:APPDATA
        $env:APPDATA = $TestDrive
        $manifest = Join-Path $PSScriptRoot '../SchoolLab/SchoolLab.psd1'
        $configDirectory = New-Item -Path $TestDrive -Name SchoolLab -ItemType Directory
        $configFile = Join-Path $configDirectory.FullName 'config.json'

        function Write-TestLab ($names, $macs) {
            $lab = @{ Name = 'Test lab'; ComputerNames = $names; ComputerMacs = $macs }
            @{ SelectedLab = 0; Labs = @($lab) } |
                ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $configFile
        }
    }

    AfterAll {
        Remove-Module SchoolLab -ErrorAction SilentlyContinue
        $env:APPDATA = $originalAppData
    }

    Context 'Lab selection' {
        BeforeEach {
            if (Test-Path $configFile) { Remove-Item -LiteralPath $configFile }
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab {}
            Mock Invoke-Command -ModuleName SchoolLab { throw 'Unexpected remote command' }
            Mock Stop-Computer -ModuleName SchoolLab { throw 'Unexpected shutdown' }
            Mock Restart-Computer -ModuleName SchoolLab { throw 'Unexpected restart' }
            Mock Read-Host -ModuleName SchoolLab { throw 'Unexpected password prompt' }
            Mock Set-Date -ModuleName SchoolLab { throw 'Unexpected clock change' }
            Mock Get-NtpTime -ModuleName SchoolLab { throw 'Unexpected time query' }
        }

        It '<Command> returns to its calling loop when no lab is selected' -ForEach @(
            @{ Command = 'Show-Lab'; Options = @{} }
            @{ Command = 'Show-LabComputer'; Options = @{} }
            @{ Command = 'Select-Lab'; Options = @{ Name = 'Empty' } }
            @{ Command = 'Set-Lab'; Options = @{ Name = 'Empty'; ComputerName = 'PC01' } }
            @{ Command = 'Remove-Lab'; Options = @{ Name = 'Empty' } }
            @{ Command = 'Update-LabComputerMac'; Options = @{} }
            @{ Command = 'Test-LabComputerWinRm'; Options = @{} }
            @{ Command = 'Sync-LabComputerDate'; Options = @{} }
            @{ Command = 'Start-LabComputer'; Options = @{} }
            @{ Command = 'Stop-LabComputer'; Options = @{} }
            @{ Command = 'Restart-LabComputer'; Options = @{} }
            @{ Command = 'Disconnect-LabUser'; Options = @{} }
            @{ Command = 'New-LabUser'; Options = @{ Name = 'Student' } }
            @{ Command = 'Remove-LabUser'; Options = @{ Name = 'Student' } }
            @{ Command = 'Set-LabUser'; Options = @{ Name = 'Student'; ResetPassword = $true } }
            @{ Command = 'Invoke-LabCommand'; Options = @{ ScriptBlock = { hostname } } }
        ) {
            $completed = foreach ($iteration in 1, 2) {
                & $Command @Options
                $iteration
            }
            $completed | Should -BeExactly @(1, 2)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 2 -ParameterFilter { $Text[0] -eq 'Lab not found' }
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 2 -ParameterFilter { $Text[0] -eq 'Run New-Lab to create a lab' }
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Stop-Computer -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Restart-Computer -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Read-Host -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Get-NtpTime -ModuleName SchoolLab -Exactly -Times 0
            (Test-Path $configFile) | Should -BeFalse
        }

        It 'can create the first lab after a guarded command and keep using the same session' {
            Show-Lab
            New-Lab -Name 'First lab' -ComputerName PC01
            Show-LabComputer
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter { $Text[0] -eq 'PC01' }
            (& (Get-Module SchoolLab) { Test-LabSelection }) | Should -BeTrue
        }

        It 'New-Lab -WhatIf does not modify config.json or select a lab' {
            New-Lab -Name 'DryRunLab' -ComputerName 'PC99' -WhatIf
            (Test-Path -LiteralPath $configFile) | Should -BeFalse
            (& (Get-Module SchoolLab) { Get-LabSelection }) | Should -BeNullOrEmpty
        }

        It 'Remove-Lab -WhatIf leaves the target lab in config.json' {
            New-Lab -Name 'First lab' -ComputerName 'PC01'
            New-Lab -Name 'Second lab' -ComputerName 'PC02'
            $before = Get-Content -LiteralPath $configFile -Raw

            Remove-Lab -Name 'Second lab' -WhatIf

            (Get-Content -LiteralPath $configFile -Raw) | Should -BeExactly $before
            $saved = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            ($saved.Labs.Name -contains 'Second lab') | Should -BeTrue
        }

        It 'exports Set-Lab from the module' {
            (Get-Module SchoolLab).ExportedFunctions.Keys | Should -Contain 'Set-Lab'
        }

        It 'Set-Lab -WhatIf leaves config.json unchanged without prompting' {
            Write-TestLab @('PC01', 'PC02') @('02-00-00-00-00-01', '02-00-00-00-00-02')
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab {}
            $before = Get-Content -LiteralPath $configFile -Raw

            Set-Lab -Name 'Test lab' -ComputerName 'PC03', 'PC04' -WhatIf

            (Get-Content -LiteralPath $configFile -Raw) | Should -BeExactly $before
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
        }

        It 'Set-Lab reports an error and does not modify config.json when the lab does not exist' {
            Write-TestLab @('PC01') @('02-00-00-00-00-01')
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab {}
            $before = Get-Content -LiteralPath $configFile -Raw

            Set-Lab -Name 'Missing lab' -ComputerName 'PC02'

            (Get-Content -LiteralPath $configFile -Raw) | Should -BeExactly $before
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                $Text[0] -eq 'Lab does not exist'
            }
        }

        It 'Set-Lab rejects an empty or separator-only computer list without modifying config.json' {
            Write-TestLab @('PC01') @('02-00-00-00-00-01')
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab {}
            $before = Get-Content -LiteralPath $configFile -Raw

            Set-Lab -Name 'Test lab' -ComputerName ' , ', '   '

            (Get-Content -LiteralPath $configFile -Raw) | Should -BeExactly $before
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                $Text[0] -eq 'At least one computer name is required'
            }
        }

        It 'Set-Lab trims, deduplicates case-insensitively, clears MACs with -Confirm:$false, and updates session state for the current lab' {
            Write-TestLab @('PC01', 'PC02') @('02-00-00-00-00-01', '02-00-00-00-00-02')
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab {}

            Set-Lab -Name 'Test lab' -ComputerName ' PC02, pc02 , PC01 ', 'PC02' -Confirm:$false

            $saved = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            $saved.Labs[0].ComputerNames | Should -BeExactly @('PC02', 'PC01')
            @($saved.Labs[0].ComputerMacs).Count | Should -Be 0

            Show-LabComputer
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                $Text[0] -eq 'PC02' -and $Text[1] -eq 'MAC address missing'
            }
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                $Text[0] -eq 'PC01' -and $Text[1] -eq 'MAC address missing'
            }
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($Text -join ' ') -like 'Saved MAC addresses were cleared. Run Update-LabComputerMac*'
            }
        }

        It 'Set-Lab updates a lab with no saved MAC addresses without prompting for confirmation' {
            Write-TestLab @('PC01') @()
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab {}

            Set-Lab -Name 'Test lab' -ComputerName 'PC02'

            $saved = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            $saved.Labs[0].ComputerNames | Should -BeExactly @('PC02')
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($Text -join ' ') -like 'No MAC addresses are saved yet. Run Update-LabComputerMac*'
            }
        }

        It 'Set-Lab updates a non-current lab without changing SelectedLab and works on in-memory hashtables from New-Lab' {
            New-Lab -Name 'First lab' -ComputerName 'PC01'
            New-Lab -Name 'Second lab' -ComputerName 'PC02'

            Set-Lab -Name 'Second lab' -ComputerName 'PC10, PC11'

            $saved = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            $saved.SelectedLab | Should -Be 0
            $saved.Labs[0].ComputerNames | Should -BeExactly @('PC01')
            $saved.Labs[1].ComputerNames | Should -BeExactly @('PC10', 'PC11')
            @($saved.Labs[1].ComputerMacs).Count | Should -Be 0
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($Text -join ' ') -like "*Select-Lab -Name 'Second lab'*"
            }
        }

        It 'keeps config.json and session state unchanged when atomic write fails in <Command>' -ForEach @(
            @{ Command = 'New-Lab';    Options = @{ Name = 'Third lab'; ComputerName = 'PC09' } }
            @{ Command = 'Select-Lab'; Options = @{ Name = 'Second lab' } }
            @{ Command = 'Set-Lab';    Options = @{ Name = 'Second lab'; ComputerName = 'PC09' } }
            @{ Command = 'Remove-Lab'; Options = @{ Name = 'Second lab' } }
        ) {
            New-Lab -Name 'First lab' -ComputerName 'PC01'
            New-Lab -Name 'Second lab' -ComputerName 'PC02'
            $before = Get-Content -LiteralPath $configFile -Raw
            Mock Set-Content -ModuleName SchoolLab { throw 'Simulated atomic write failure' }

            { & $Command @Options } | Should -Throw '*Simulated atomic write failure*'

            (Get-Content -LiteralPath $configFile -Raw) | Should -BeExactly $before
            (& (Get-Module SchoolLab) { $script:selectedLab.Name }) | Should -Be 'First lab'
            (& (Get-Module SchoolLab) { $script:config.Labs.Count }) | Should -Be 2
        }
    }

    Context 'PC and account operations' {
        BeforeEach {
            Write-TestLab @('PC01', 'PC02') @('02-00-00-00-00-01', '02-00-00-00-00-02')
            Import-Module $manifest -Force
            Mock Invoke-Command -ModuleName SchoolLab {}
            Mock Stop-Computer -ModuleName SchoolLab {}
            Mock Restart-Computer -ModuleName SchoolLab {}
            Mock New-Object -ModuleName SchoolLab -ParameterFilter { $TypeName -eq 'System.Net.Sockets.UdpClient' } {
                throw 'Unexpected UDP client'
            }
            Mock Read-Host -ModuleName SchoolLab { [securestring]::new() }
        }

        It '<Command> -WhatIf skips remote execution, UDP and password prompts' -ForEach @(
            @{ Command = 'Start-LabComputer';    Options = @{} }
            @{ Command = 'Stop-LabComputer';     Options = @{} }
            @{ Command = 'Restart-LabComputer';  Options = @{} }
            @{ Command = 'New-LabUser';    Options = @{ Name = 'Alunno' } }
            @{ Command = 'Remove-LabUser'; Options = @{ Name = 'Alunno' } }
            @{ Command = 'Set-LabUser';    Options = @{ Name = 'Alunno'; ResetPassword = $true; AccountType = 'Administrator' } }
            @{ Command = 'Invoke-LabCommand'; Options = @{ ScriptBlock = { hostname } } }
        ) {
            & $Command @Options -WhatIf
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Stop-Computer -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Restart-Computer -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke New-Object -ModuleName SchoolLab -Exactly -Times 0 -ParameterFilter {
                $TypeName -eq 'System.Net.Sockets.UdpClient'
            }
            Should -Invoke Read-Host -ModuleName SchoolLab -Exactly -Times 0
        }

        It 'prompts once for a combined account update and dispatches both PCs together' {
            Set-LabUser -Name Alunno -ResetPassword -AccountType StandardUser -Confirm:$false
            Should -Invoke Read-Host -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter { $AsSecureString }
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($ComputerName -join ',') -eq 'PC01,PC02'
            }
        }

        It 'accepts an account type change on its own' {
            Set-LabUser -Name Alunno -AccountType Administrator -Confirm:$false
            Should -Invoke Read-Host -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 1
        }

        It 'stops selected lab PCs with Stop-Computer -Force and prints unified summary rows' {
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
            Mock Stop-Computer -ModuleName SchoolLab {}
            $result = @(Stop-LabComputer)
            $result | Should -BeExactly @(
                'PC01 | OK | Shutdown command sent.'
                'PC02 | OK | Shutdown command sent.'
            )
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Stop-Computer -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($ComputerName -join ',') -eq 'PC01,PC02' -and $Force -and ($Confirm -eq $false)
            }
        }

        It 'restarts selected lab PCs with Restart-Computer -Force, waits via WinRM polling, and prints unified summary rows' {
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
            Mock Restart-Computer -ModuleName SchoolLab {}
            Mock Wait-LabComputerRestart -ModuleName SchoolLab {
                foreach ($pc in $ComputerName) {
                    [pscustomobject]@{
                        ComputerName = $pc
                        Status       = 'OK'
                        Detail       = 'Restarted and back online.'
                    }
                }
            }
            $result = @(Restart-LabComputer)
            $result | Should -BeExactly @(
                'PC01 | OK | Restarted and back online.'
                'PC02 | OK | Restarted and back online.'
            )
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 0
            Should -Invoke Restart-Computer -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($ComputerName -join ',') -eq 'PC01,PC02' -and $Force -and (-not $Wait) -and ($Confirm -eq $false)
            }
            Should -Invoke Wait-LabComputerRestart -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($ComputerName -join ',') -eq 'PC01,PC02'
            }
        }

        It 'attributes per-PC errors in <Command> and marks remaining PCs OK' -ForEach @(
            @{ Command = 'Stop-LabComputer';    TargetCmdlet = 'Stop-Computer';    OkDetail = 'Shutdown command sent.' }
            @{ Command = 'Restart-LabComputer'; TargetCmdlet = 'Restart-Computer'; OkDetail = 'Restarted and back online.' }
        ) {
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
            Mock $TargetCmdlet -ModuleName SchoolLab {
                Write-Error -Message 'Access denied' -ErrorId AccessDenied -Category PermissionDenied -TargetObject 'PC02' -ErrorAction Continue
            }
            Mock Wait-LabComputerRestart -ModuleName SchoolLab {
                foreach ($pc in $ComputerName) {
                    [pscustomobject]@{
                        ComputerName = $pc
                        Status       = 'OK'
                        Detail       = 'Restarted and back online.'
                    }
                }
            }
            @(& $Command) | Should -BeExactly @(
                "PC01 | OK | $OkDetail"
                'PC02 | Failed | Access denied. (AccessDenied)'
            )
            if ($Command -eq 'Restart-LabComputer') {
                Should -Invoke Wait-LabComputerRestart -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                    ($ComputerName -join ',') -eq 'PC01'
                }
            }
        }

        It 'Wait-LabComputerRestart reports OK after offline-to-online transition and No response on timeout' {
            InModuleScope SchoolLab {
                $script:probes = @{ PC01 = 0; PC02 = 0 }
                Mock Start-Sleep {}
                Mock Test-WSMan {
                    $script:probes[$ComputerName]++
                    if ($ComputerName -eq 'PC02') {
                        throw 'WinRM unreachable'
                    }
                    if ($script:probes[$ComputerName] -eq 1) {
                        throw 'Going down'
                    }
                    [pscustomobject]@{ wsmid = 'ok' }
                }

                $rows = @(Wait-LabComputerRestart -ComputerName 'PC01', 'PC02' -TimeoutSeconds 1 -OfflineGraceSeconds 1 -OfflinePollSeconds 0 -PollIntervalSeconds 0)
                $rows.Count | Should -Be 2
                $rows[0].ComputerName | Should -Be 'PC01'
                $rows[0].Status | Should -Be 'OK'
                $rows[0].Detail | Should -Be 'Restarted and back online.'
                $rows[1].ComputerName | Should -Be 'PC02'
                $rows[1].Status | Should -Be 'No response'
                $rows[1].Detail | Should -Be 'Timed out waiting for computer to come back online.'
                $rows[1].ErrorId | Should -Be 'OperationTimeout'
            }
        }

        It 'classifies RestartcomputerFailed WS-Management OperationTimeout message as WinRM request timed out' {
            InModuleScope SchoolLab {
                $record = [System.Management.Automation.ErrorRecord]::new(
                    [InvalidOperationException]::new('Failed to restart the computer PC01 with the following error message: The WS-Management service cannot complete the operation within the time specified in OperationTimeout..'),
                    'RestartcomputerFailed', 'InvalidOperation', $null)
                $row = Get-LabWinRmError -ErrorRecord $record -ComputerName 'PC01'
                $row.ComputerName | Should -Be 'PC01'
                $row.Status | Should -Be 'No response'
                $row.Detail | Should -Be 'WinRM request timed out.'
            }
        }

        It 'attributes power action error by message when TargetObject is absent or unmatched' {
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
            Mock Stop-Computer -ModuleName SchoolLab {
                $record = [System.Management.Automation.ErrorRecord]::new(
                    [InvalidOperationException]::new('Cannot connect to computer PC02 over WinRM.'),
                    'CannotConnect', 'ConnectionError', $null)
                Write-Error -ErrorRecord $record -ErrorAction Continue
            }
            @(Stop-LabComputer) | Should -BeExactly @(
                'PC01 | OK | Shutdown command sent.'
                'PC02 | No response | WinRM connection failed. (CannotConnect)'
            )
        }

        It 'does not emit false OK rows when a power action throws an unattributed batch error' {
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
            Mock Restart-Computer -ModuleName SchoolLab {
                throw 'Unexpected batch transport failure'
            }
            @(Restart-LabComputer) | Should -BeExactly @(
                'PC01 | No response'
                'PC02 | No response'
                '[WinRM] | Failed | Remote command failed.'
            )
        }

        It 'elevates Set-Date via RunAs when AdminComputer clock update lacks privileges and continues to LabComputers' {
            $expectedDate = [datetime]'2025-01-01T12:00:00'
            Mock Get-NtpTime -ModuleName SchoolLab { [pscustomobject]@{ NtpTime = $expectedDate } }
            Mock Write-Terminal -ModuleName SchoolLab {}
            Mock Set-Date -ModuleName SchoolLab { throw [System.ComponentModel.Win32Exception]::new(1314) }
            Mock Start-Process -ModuleName SchoolLab { [pscustomobject]@{ ExitCode = 0 } }

            Sync-LabComputerDate

            Should -Invoke Start-Process -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                $Verb -eq 'RunAs' -and $Wait -and $PassThru -and $WindowStyle -eq 'Hidden' -and
                $ArgumentList.Count -eq 4 -and $ArgumentList[2] -eq '-EncodedCommand' -and
                ([Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($ArgumentList[3])) -like "*FromBinary($($expectedDate.ToBinary()))*")
            }
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($ComputerName -join ',') -eq 'PC01,PC02'
            }
        }

        It 'reports UAC cancellation and skips LabComputers when elevated clock update is declined' {
            Mock Get-NtpTime -ModuleName SchoolLab { [pscustomobject]@{ NtpTime = [datetime]'2025-01-01T12:00:00' } }
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
            Mock Set-Date -ModuleName SchoolLab { throw [System.ComponentModel.Win32Exception]::new(1314) }
            Mock Start-Process -ModuleName SchoolLab { throw [System.ComponentModel.Win32Exception]::new(1223) }

            $output = @(Sync-LabComputerDate)

            $output.Count | Should -Be 1
            $output[0] | Should -BeLike 'AdminComputer | Failed | Clock synchronization canceled (UAC prompt declined).*'
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 0
        }
    }

    Context 'AdminComputer reporting' {
        BeforeEach {
            Write-TestLab @('PC03', 'desk.lab.test', 'PC02') @('02-00-00-00-00-03', $null, 'invalid')
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
        }

        It '<Command> groups interleaved replies by configured name and includes silent PCs' -ForEach @(
            @{ Command = 'Disconnect-LabUser'; Options = @{} }
            @{ Command = 'Sync-LabComputerDate'; Options = @{} }
            @{ Command = 'New-LabUser';    Options = @{ Name = 'Student' } }
            @{ Command = 'Remove-LabUser'; Options = @{ Name = 'Student' } }
            @{ Command = 'Set-LabUser';    Options = @{ Name = 'Student'; AccountType = 'StandardUser' } }
        ) {
            Mock Get-NtpTime -ModuleName SchoolLab { [pscustomobject]@{ NtpTime = [datetime]'2025-01-01' } }
            Mock Set-Date -ModuleName SchoolLab {}
            Mock Invoke-Command -ModuleName SchoolLab {
                [pscustomobject]@{ PSComputerName = 'DESK.LAB.TEST'; ComputerName = 'DESK01'; Status = 'OK'; Detail = 'First task.' }
                [pscustomobject]@{ PSComputerName = 'PC03'; Status = 'OK'; Detail = 'Done.' }
                [pscustomobject]@{ PSComputerName = 'DESK.LAB.TEST'; Status = 'Failed'; Detail = 'Second task.' }
            }
            $rows = @(& $Command @Options)
            if ($Command -eq 'Sync-LabComputerDate') {
                $rows[0] | Should -BeLike 'AdminComputer | OK | *'
                $rows = $rows[1..($rows.Count - 1)]
            }
            $rows | Should -BeExactly @(
                'PC03 | OK | Done.'
                'desk.lab.test | OK | First task.'
                'desk.lab.test | Failed | Second task.'
                'PC02 | No response'
            )
            Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                ($ComputerName -join ',') -eq 'PC03,desk.lab.test,PC02'
            }
        }

        It 'associates remoting errors with the right target and retains earlier replies' {
            Mock Invoke-Command -ModuleName SchoolLab {
                [pscustomobject]@{ PSComputerName = 'PC02'; Status = 'OK'; Detail = 'First task.' }
                Write-Error -Message 'Localized access error' -ErrorId AccessDenied -Category PermissionDenied -TargetObject 'PC03' -ErrorAction Continue
                Write-Error -Message 'Localized connection error' -ErrorId PSSessionStateBroken -TargetObject 'desk.lab.test' -ErrorAction Continue
                Write-Error -Message 'Connection lost after reply' -ErrorId PSSessionStateBroken -TargetObject 'PC02' -ErrorAction Continue
            }
            @(Disconnect-LabUser) | Should -BeExactly @(
                'PC03 | Failed | Access denied. (AccessDenied)'
                'desk.lab.test | No response | WinRM connection failed. (PSSessionStateBroken)'
                'PC02 | OK | First task.'
                'PC02 | Failed | WinRM connection failed. (PSSessionStateBroken)'
            )
        }

        It 'preserves replies when the batch terminates without identifying a target' {
            Mock Invoke-Command -ModuleName SchoolLab {
                [pscustomobject]@{ PSComputerName = 'desk.lab.test'; Status = 'OK'; Detail = 'Done.' }
                throw 'Unattributed transport error'
            }
            @(Disconnect-LabUser) | Should -BeExactly @(
                'PC03 | No response'
                'desk.lab.test | OK | Done.'
                'PC02 | No response'
                '[WinRM] | Failed | Remote command failed.'
            )
        }

        It 'prints WinRM probe outcomes in configuration order' {
            InModuleScope SchoolLab {
                function script:Test-WSMan {
                    [CmdletBinding()] param($ComputerName)
                    if ($ComputerName -eq 'desk.lab.test') { throw 'Simulated probe error' }
                    [pscustomobject]@{ ProtocolVersion = 'test' }
                }
            }
            @(Test-LabComputerWinRm) | Should -BeExactly @(
                'PC03 | OK | WinRM responded.'
                'desk.lab.test | Failed | WinRM check failed.'
                'PC02 | OK | WinRM responded.'
            )
        }

        It 'gives probes and remote commands the same diagnosis for localized WSMan faults' {
            InModuleScope SchoolLab {
                function script:Get-TestFault ($ComputerName) {
                    $code = switch ($ComputerName) {
                        'PC03'          { '2147942405' } # HRESULT_FROM_WIN32(ERROR_ACCESS_DENIED)
                        'desk.lab.test' { '-2144108526' } # WSMan cannot connect
                        'PC02'          { '0x80072EE2' } # WinHTTP timeout
                    }
                    $fault = "<f:WSManFault xmlns:f='http://schemas.microsoft.com/wbem/wsman/1/wsmanfault' Code='$code'><f:Message>Dettaglio locale</f:Message></f:WSManFault>"
                    [System.Management.Automation.ErrorRecord]::new(
                        [InvalidOperationException]::new($fault), 'WsManError', 'InvalidOperation', $ComputerName)
                }
                function script:Test-WSMan {
                    [CmdletBinding()] param($ComputerName)
                    $PSCmdlet.WriteError((Get-TestFault $ComputerName))
                }
                function script:Invoke-Command {
                    [CmdletBinding()] param($ComputerName, $ScriptBlock, $ArgumentList)
                    foreach ($pc in $ComputerName) { $PSCmdlet.WriteError((Get-TestFault $pc)) }
                }
            }
            $expected = @(
                'PC03 | Failed | Access denied. (0x80070005)'
                'desk.lab.test | No response | WinRM connection failed. (0x80338012)'
                'PC02 | No response | WinRM request timed out. (0x80072EE2)'
            )
            @(Test-LabComputerWinRm) | Should -BeExactly $expected
            @(Disconnect-LabUser) | Should -BeExactly $expected
        }

        It 'uses remoting identifiers, nested exceptions and unknown Windows fault codes' {
            Mock Invoke-Command -ModuleName SchoolLab {
                Write-Error -Message 'Localized logon error' -ErrorId 'LogonFailure,PSSessionStateBroken' -TargetObject 'PC02' -ErrorAction Continue
                $record = [System.Management.Automation.ErrorRecord]::new(
                    [InvalidOperationException]::new('Outer message', [ComponentModel.Win32Exception]::new(12007)),
                    'WsManError', 'InvalidOperation', 'desk.lab.test')
                Write-Error -ErrorRecord $record -ErrorAction Continue
                $unknown = [System.Management.Automation.ErrorRecord]::new([InvalidOperationException]::new('Outer message'),
                    'WsManError', 'InvalidOperation', 'PC03')
                $unknown.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('<WSManFault Code="0x8033FFFF">Unknown localized detail</WSManFault>')
                Write-Error -ErrorRecord $unknown -ErrorAction Continue
            }
            @(Disconnect-LabUser) | Should -BeExactly @(
                'PC03 | Failed | Remote command failed. (0x8033FFFF)'
                'desk.lab.test | No response | Computer name could not be resolved. (WsManError)'
                'PC02 | Failed | WinRM authentication failed. (LogonFailure)'
            )
        }

        It 'keeps an application timeout distinct from a WinRM failure' {
            Mock Invoke-Command -ModuleName SchoolLab {
                $record = [System.Management.Automation.ErrorRecord]::new(
                    [TimeoutException]::new('Application did not finish'), 'ApplicationTimeout', 'OperationTimeout', 'PC03')
                Write-Error -ErrorRecord $record -ErrorAction Continue
            }
            @(Disconnect-LabUser) | Should -BeExactly @(
                'PC03 | Failed | Remote command failed. (ApplicationTimeout)'
                'desk.lab.test | No response'
                'PC02 | No response'
            )
        }

        It 'reports the Wake-on-LAN send, a missing MAC and a failed send in order' {
            Mock New-Object -ModuleName SchoolLab -ParameterFilter { $TypeName -eq 'System.Net.Sockets.UdpClient' } {
                $client = [pscustomobject]@{}
                $client | Add-Member ScriptMethod Connect {}
                $client | Add-Member ScriptMethod Send { $args[1] }
                $client | Add-Member ScriptMethod Close {}
                $client
            }
            $rows = @(Start-LabComputer)
            $rows.Count | Should -Be 4
            $rows[1] | Should -BeExactly 'PC03 | OK | Wake-on-LAN packet sent.'
            $rows[2] | Should -BeExactly 'desk.lab.test | Warning | MAC address missing. Run Update-LabComputerMac.'
            $rows[3] | Should -BeLike 'PC02 | Failed | Wake-on-LAN send failed.*'
            Should -Invoke New-Object -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter { $TypeName -eq 'System.Net.Sockets.UdpClient' }
        }
    }

    Context 'LabComputer progress markers' {
        BeforeEach {
            Write-TestLab @('PC03', 'desk.lab.test', 'PC02') @()
            Import-Module $manifest -Force
            $events = [System.Collections.Generic.List[string]]::new()
            Mock Write-Terminal -ModuleName SchoolLab {
                if ($ProgressLine -and -not $Text) { $events.Add('Clear'); return }
                if ($ProgressLine) { $events.Add("Marker $Text [$ForegroundColor]"); return }
                $events.Add("Summary $($Text -join ' | ')")
            }
        }

        It '<Command> adds one marker per responding PC and keeps every result in the summary' -ForEach @(
            @{ Command = 'Sync-LabComputerDate';  Options = @{} }
            @{ Command = 'Disconnect-LabUser'; Options = @{} }
            @{ Command = 'New-LabUser';     Options = @{ Name = 'Student' } }
            @{ Command = 'Remove-LabUser';  Options = @{ Name = 'Student' } }
            @{ Command = 'Set-LabUser';     Options = @{ Name = 'Student'; AccountType = 'StandardUser' } }
        ) {
            Mock Get-NtpTime -ModuleName SchoolLab { [pscustomobject]@{ NtpTime = [datetime]'2025-01-01' } }
            Mock Set-Date -ModuleName SchoolLab {}
            Mock Invoke-Command -ModuleName SchoolLab {
                [pscustomobject]@{ PSComputerName = 'DESK.LAB.TEST'; ComputerName = 'DESK01'; Status = 'OK'; Detail = 'First task.' }
                $events.Add('Waiting for next reply')
                [pscustomobject]@{ PSComputerName = 'PC02'; Status = 'Warning'; Detail = 'Check session.' }
                [pscustomobject]@{ PSComputerName = 'desk.lab.test'; Status = 'Failed'; Detail = 'Second task.' }
            }
            & $Command @Options
            if ($Command -eq 'Sync-LabComputerDate') {
                $events[0] | Should -BeLike 'Summary AdminComputer | OK | *'
                $events.RemoveAt(0)
            }
            $events.ToArray() | Should -BeExactly @(
                'Marker = [Yellow]'
                'Waiting for next reply'
                'Marker = [Yellow]'
                'Clear'
                'Summary PC03 | No response'
                'Summary desk.lab.test | OK | First task.'
                'Summary desk.lab.test | Failed | Second task.'
                'Summary PC02 | Warning | Check session.'
            )
        }

        It 'adds a marker after each probe, including a timeout, before starting the next PC' {
            InModuleScope SchoolLab {
                function script:Test-WSMan { [CmdletBinding()] param($ComputerName) }
            }
            Mock Test-WSMan -ModuleName SchoolLab {
                $events.Add("Probe $ComputerName")
                switch ($ComputerName) {
                    'desk.lab.test' { Write-Error -Message 'Timed out' -ErrorId WinRMOperationTimeout -ErrorAction Stop }
                    'PC02'          { Write-Error -Message 'Denied' -ErrorId AccessDenied -ErrorAction Stop }
                }
            }
            Test-LabComputerWinRm
            $events.ToArray() | Should -BeExactly @(
                'Probe PC03'
                'Marker = [Yellow]'
                'Probe desk.lab.test'
                'Marker = [Yellow]'
                'Probe PC02'
                'Marker = [Yellow]'
                'Clear'
                'Summary PC03 | OK | WinRM responded.'
                'Summary desk.lab.test | No response | WinRM request timed out. (WinRMOperationTimeout)'
                'Summary PC02 | Failed | Access denied. (AccessDenied)'
            )
        }

        It 'adds a marker after each MAC query before starting the next PC' {
            InModuleScope SchoolLab {
                function script:Get-NetAdapter { [CmdletBinding()] param([string]$CimSession, [switch]$Physical) }
            }
            Mock Get-NetAdapter -ModuleName SchoolLab {
                $events.Add("Query $CimSession")
                if ($CimSession -eq 'desk.lab.test') { throw 'PC unavailable' }
                [pscustomobject]@{ Status = 'Up'; Name = 'Ethernet'; MacAddress = '02-00-00-00-00-01' }
            }
            Update-LabComputerMac
            $events.ToArray() | Should -BeExactly @(
                'Query PC03'
                'Marker = [Yellow]'
                'Query desk.lab.test'
                'Marker = [Yellow]'
                'Query PC02'
                'Marker = [Yellow]'
                'Clear'
                'Summary PC03 | OK | 02-00-00-00-00-01'
                'Summary desk.lab.test | Warning | Ethernet query failed. Keeping any saved MAC.'
                'Summary PC02 | OK | 02-00-00-00-00-01'
                'Summary Run Update-LabComputerMac again after resolving the missing addresses.'
            )
        }

        It 'adds one marker for repeated errors from one PC and none for an unassigned error' {
            Mock Invoke-Command -ModuleName SchoolLab {
                Write-Error -Message 'Denied' -ErrorId AccessDenied -Category PermissionDenied -TargetObject 'PC02' -ErrorAction Continue
                Write-Error -Message 'Denied again' -ErrorId AccessDenied -Category PermissionDenied -TargetObject 'pc02' -ErrorAction Continue
                throw 'Unattributed batch error'
            }
            Disconnect-LabUser
            $events.ToArray() | Should -BeExactly @(
                'Marker = [Yellow]'
                'Clear'
                'Summary PC03 | No response'
                'Summary desk.lab.test | No response'
                'Summary PC02 | Failed | Access denied. (AccessDenied)'
                'Summary PC02 | Failed | Access denied. (AccessDenied)'
                'Summary [WinRM] | Failed | Remote command failed.'
            )
        }

        It 'prints just the summary when no PC returns a result' {
            Mock Invoke-Command -ModuleName SchoolLab {}
            Disconnect-LabUser
            $events.ToArray() | Should -BeExactly @(
                'Summary PC03 | No response'
                'Summary desk.lab.test | No response'
                'Summary PC02 | No response'
            )
        }

        It 'clears the markers if result collection terminates early' {
            {
                InModuleScope SchoolLab {
                    Write-LabComputerSummary -ComputerName PC03 -ShowProgress -ReceiveResult {
                        [pscustomobject]@{ ComputerName = 'PC03'; Status = 'OK'; Detail = 'First task.' }
                        throw 'Interrupted test collection'
                    }
                }
            } | Should -Throw '*Interrupted test collection*'
            $events.ToArray() | Should -BeExactly @('Marker = [Yellow]', 'Clear')
        }
    }

    Context 'Client results' {
        BeforeAll {
            function Invoke-TestClient ($ClientBlock, $ClientArguments) {
                # Recreate the remote block in the scope containing the simulated Windows commands.
                & ([scriptblock]::Create($ClientBlock.ToString())) @ClientArguments |
                    Add-Member -NotePropertyName PSComputerName -NotePropertyValue 'PC01' -PassThru
            }
        }
        BeforeEach {
            Write-TestLab @('PC01') @()
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
            Mock Read-Host -ModuleName SchoolLab { [securestring]::new() }
        }

        It 'reports a successful password change even if updating the role fails' {
            Mock Invoke-Command -ModuleName SchoolLab {
                $job = Start-Job -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList -InitializationScript {
                    function global:Set-LocalUser {
                        param($Name, [securestring]$Password, $PasswordNeverExpires, $UserMayChangePassword)
                        if ($null -eq $Password -or $Name -ne 'Student') { throw 'Wrong arguments' }
                    }
                    function global:Add-LocalGroupMember { throw 'Group operation failed' }
                }
                try {
                    $job | Wait-Job | Out-Null
                    Receive-Job $job -ErrorAction Stop -Keep |
                        Add-Member -NotePropertyName PSComputerName -NotePropertyValue 'PC01' -Force -PassThru
                    if ($job.ChildJobs[0].Information.Count) { throw 'Unexpected client console output' }
                }
                finally { Remove-Job $job -Force }
            }
            @(Set-LabUser Student -ResetPassword -AccountType Administrator) | Should -BeExactly @(
                "PC01 | OK | Password changed for 'Student'."
                "PC01 | Failed | Account type change to Administrator failed for 'Student'."
            )
        }

        It 'skips the role change after a password failure' {
            Mock Invoke-Command -ModuleName SchoolLab {
                function Set-LocalUser { throw 'Password operation failed' }
                function Remove-LocalGroupMember { throw 'Unexpected role change' }
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(Set-LabUser Student -ResetPassword -AccountType StandardUser) | Should -BeExactly @(
                "PC01 | Failed | Password change failed for 'Student'."
                "PC01 | Skipped | Role change to StandardUser for 'Student' skipped after password failure."
            )
        }

        It 'reports an existing administrator without trying to change the password' {
            Mock Invoke-Command -ModuleName SchoolLab {
                function Set-LocalUser { throw 'Unexpected password change' }
                function Add-LocalGroupMember { Write-Error -Message 'Already in group' -ErrorId MemberExists -ErrorAction Stop }
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(Set-LabUser Student -AccountType Administrator) | Should -BeExactly "PC01 | Unchanged | User 'Student' is already an administrator."
            Should -Invoke Read-Host -ModuleName SchoolLab -Exactly -Times 0
        }

        It 'reports when the account was created but adding it to Users failed' {
            Mock Invoke-Command -ModuleName SchoolLab {
                function New-LocalUser {}
                function Add-LocalGroupMember { throw 'Group operation failed' }
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(New-LabUser Student) | Should -BeExactly "PC01 | Failed | User 'Student' was created, but adding it to Users failed."
        }

        It 'treats an existing account as unchanged' {
            Mock Invoke-Command -ModuleName SchoolLab {
                function New-LocalUser { Write-Error -Message 'Account exists' -ErrorId UserExists -ErrorAction Stop }
                function Add-LocalGroupMember { throw 'Unexpected group change' }
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(New-LabUser Student) | Should -BeExactly "PC01 | Unchanged | User 'Student' already exists."
        }

        It 'confirms account creation when membership in Users is already in place' {
            Mock Invoke-Command -ModuleName SchoolLab {
                function New-LocalUser {}
                function Add-LocalGroupMember { Write-Error -Message 'Already in group' -ErrorId MemberExists -ErrorAction Stop }
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(New-LabUser Student) | Should -BeExactly "PC01 | OK | User 'Student' created."
        }

        It 'reports one removal result when <Case>' -ForEach @(
            @{ Case = 'two sessions close'; ClosedIds = @('2', '12'); CleanupFails = $false
               Expected = "OK | Session logged off. User 'Student' removed." }
            @{ Case = 'one session closes and profile cleanup fails'; ClosedIds = @('12'); CleanupFails = $true
               Expected = "Failed | Session logged off. User 'Student' was removed, but profile cleanup failed. (ProfileInUse)" }
            @{ Case = 'neither session closes'; ClosedIds = @(); CleanupFails = $false
               Expected = "OK | User 'Student' removed." }
        ) {
            $attemptedLogoffs = [System.Collections.Generic.List[string]]::new()
            Mock Invoke-Command -ModuleName SchoolLab {
                function quser.exe {
                    Set-Variable LASTEXITCODE 0 -Scope 1
                    ' USERNAME              SESSIONNAME        ID  STATE'
                    '>Student               console             2  Active'
                    ' Student                                  12  Disc'
                    ' Another user                             19  Disc'
                }
                function logoff.exe {
                    $attemptedLogoffs.Add($args[0])
                    $exitCode = if ($ClosedIds -contains $args[0]) { 0 } else { 5 }
                    Set-Variable LASTEXITCODE $exitCode -Scope 1
                }
                function Get-LocalUser { [pscustomobject]@{ SID = @{ Value = 'test-sid' } } }
                function Remove-LocalUser {}
                function Get-CimInstance { [pscustomobject]@{ SID = 'test-sid' } }
                function Remove-CimInstance {
                    process {
                        if ($CleanupFails) { Write-Error -Message 'Profile in use' -ErrorId ProfileInUse -ErrorAction Stop }
                    }
                }
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(Remove-LabUser Student) | Should -BeExactly @("PC01 | $Expected")
            $attemptedLogoffs.ToArray() | Should -BeExactly @('2', '12')
        }

        It 'omits the session query warning when the account is <Case>' -ForEach @(
            @{ Case = 'removed'; LookupError = ''; Expected = "OK | User 'OpenDays' removed." }
            @{ Case = 'absent'; LookupError = 'UserNotFound'; Expected = "Unchanged | User 'OpenDays' does not exist." }
            @{ Case = 'inaccessible'; LookupError = 'AccessDenied'; Expected = "Failed | Could not remove user 'OpenDays'. (AccessDenied)" }
        ) {
            Mock Invoke-Command -ModuleName SchoolLab {
                function quser.exe {
                    Set-Variable LASTEXITCODE 1 -Scope 1
                    'Localized session query message'
                }
                function Get-LocalUser {
                    if ($LookupError) { Write-Error -Message 'Account lookup failed' -ErrorId $LookupError -ErrorAction Stop }
                    [pscustomobject]@{ SID = @{ Value = 'test-sid' } }
                }
                function Remove-LocalUser {}
                function Get-CimInstance {}
                function Remove-CimInstance {}
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(Remove-LabUser OpenDays) | Should -BeExactly @("PC01 | $Expected")
        }

        It 'handles disconnected sessions, spaced usernames and native logoff failures' {
            Mock Invoke-Command -ModuleName SchoolLab {
                function quser.exe {
                    Set-Variable LASTEXITCODE 0 -Scope 1
                    ' NOME UTENTE           NOME SESSIONE      ID  STATO'
                    '>First user            console             2  Attivo'
                    ' Second user                              12  Disc'
                }
                function logoff.exe {
                    $exitCode = if ($args[0] -eq '2') { 0 } elseif ($args[0] -eq '12') { 5 } else { 1 }
                    Set-Variable LASTEXITCODE $exitCode -Scope 1
                }
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(Disconnect-LabUser) | Should -BeExactly @(
                "PC01 | OK | User 'First user' logged off (session 2)."
                "PC01 | Failed | Logoff failed for 'Second user' (session 12, exit code 5)."
            )
        }

        It 'reports the absence of sessions as a client reply' {
            Mock Invoke-Command -ModuleName SchoolLab {
                function quser.exe {
                    Set-Variable LASTEXITCODE 1 -Scope 1
                    'No User exists for *'
                }
                function logoff.exe { throw 'Unexpected logoff' }
                Invoke-TestClient $ScriptBlock $ArgumentList
            }
            @(Disconnect-LabUser) | Should -BeExactly 'PC01 | Unchanged | No matching user sessions.'
        }
    }

    Context 'MAC discovery' {
        BeforeEach {
            $names = @('Offline', 'NoEthernet', 'Ambiguous', 'Invalid', 'Replaced', 'Unknown', 'New')
            $saved = @(1..5 | ForEach-Object { '02-00-00-00-00-{0:D2}' -f $_ })
            Write-TestLab $names $saved
            Import-Module $manifest -Force
            InModuleScope SchoolLab {
                # Use the same string endpoint on every test host, without loading the Windows CIM cmdlet.
                function script:Get-NetAdapter {
                    [CmdletBinding()]
                    param([string]$CimSession, [switch]$Physical)
                    throw 'Adapter queries must be mocked in this test'
                }
            }
        }

        It 'merges valid discoveries by PC and persists one slot for every name' {
            Mock Get-NetAdapter -ModuleName SchoolLab {
                $adapter = [pscustomobject]@{ Status = 'Up'; Name = 'Ethernet'; MacAddress = '02-00-00-00-00-99' }
                switch ($CimSession) {
                    'Offline'    { throw 'PC unavailable' }
                    'NoEthernet' { $adapter.Status = 'Down'; $adapter }
                    'Ambiguous'  { $adapter; $adapter }
                    'Invalid'    { $adapter.MacAddress = $null; $adapter }
                    'Replaced'   { $adapter }
                    'Unknown'    { throw 'Unexpected CIM error' }
                    'New'        { $adapter.MacAddress = '02-00-00-00-00-07'; $adapter }
                }
            }
            Update-LabComputerMac
            $actual = (Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json).Labs[0].ComputerMacs
            $actual.Count | Should -Be $names.Count
            ($actual[0..3] -join ',') | Should -Be ($saved[0..3] -join ',')
            $actual[4] | Should -Be '02-00-00-00-00-99'
            ($null -eq $actual[5]) | Should -BeTrue
            $actual[6] | Should -Be '02-00-00-00-00-07'

            Mock Get-NetAdapter -ModuleName SchoolLab { throw 'All PCs offline' }
            $before = Get-Content -LiteralPath $configFile -Raw
            Update-LabComputerMac
            (Get-Content -LiteralPath $configFile -Raw) | Should -BeExactly $before
        }

        It 'stores one MAC as an array and preserves other labs' {
            New-Lab -Name Single -ComputerName PC01
            Select-Lab -Name Single
            Mock Get-NetAdapter -ModuleName SchoolLab {
                [pscustomobject]@{ Status = 'Up'; Name = 'Ethernet'; MacAddress = '02-00-00-00-00-01' }
            }
            Update-LabComputerMac
            $config = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            ($config.Labs[1].ComputerMacs -is [array]) | Should -BeTrue
            $config.Labs[1].ComputerMacs.Count | Should -Be 1
            $config.Labs[1].ComputerMacs[0] | Should -Be '02-00-00-00-00-01'
            ($config.Labs[0].ComputerMacs -join ',') | Should -Be ($saved -join ',')
        }

        It 'shows MAC discoveries and warnings in the inventory order' {
            Mock Write-Terminal -ModuleName SchoolLab { $Text -join ' | ' }
            Mock Get-NetAdapter -ModuleName SchoolLab {
                if ($CimSession -eq 'Replaced') {
                    [pscustomobject]@{ Status = 'Up'; Name = 'Ethernet'; MacAddress = '02-00-00-00-00-99' }
                }
            }
            $rows = @(Update-LabComputerMac)
            ($rows[0..6] | ForEach-Object { ($_ -split ' \| ')[0] }) | Should -BeExactly $names
            $rows[0] | Should -BeExactly 'Offline | Warning | No active Ethernet adapter. Keeping any saved MAC.'
            $rows[4] | Should -BeExactly 'Replaced | OK | 02-00-00-00-00-99'
        }

        It 'merges by name into the latest saved inventory without changing another session''s selection' {
            $other = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            $other.Labs[0].ComputerNames = @('New', 'Replaced')
            $other.Labs[0].ComputerMacs = @('02-00-00-00-00-07', $null)
            $other.Labs += @{ Name = 'Other lab'; ComputerNames = @('OtherPC'); ComputerMacs = @() }
            $other.SelectedLab = 1
            $other | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $configFile
            Mock Get-NetAdapter -ModuleName SchoolLab {
                if ($CimSession -ne 'Replaced') { throw 'PC unavailable' }
                [pscustomobject]@{ Status = 'Up'; Name = 'Ethernet'; MacAddress = '02-00-00-00-00-99' }
            }
            Update-LabComputerMac
            $config = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            ($config.Labs[0].ComputerMacs -join ',') | Should -Be '02-00-00-00-00-07,02-00-00-00-00-99'
            $config.SelectedLab | Should -Be 1
            (& (Get-Module SchoolLab) { $script:selectedLab.Name }) | Should -Be 'Test lab'
            (& (Get-Module SchoolLab) { $script:config.SelectedLab }) | Should -Be 0
        }

        It 'retains both the file and the in-memory MACs if saving fails' {
            $before = Get-Content -LiteralPath $configFile -Raw
            Mock Get-NetAdapter -ModuleName SchoolLab {
                [pscustomobject]@{ Status = 'Up'; Name = 'Ethernet'; MacAddress = '02-00-00-00-00-99' }
            }
            Mock Set-Content -ModuleName SchoolLab { throw 'Simulated write failure' }
            { Update-LabComputerMac } | Should -Throw '*Simulated write failure*'
            (Get-Content -LiteralPath $configFile -Raw) | Should -BeExactly $before
            $current = & (Get-Module SchoolLab) { $script:selectedLab.ComputerMacs }
            ($current -join ',') | Should -Be ($saved -join ',')
        }

        It 'Update-LabComputerMac -WhatIf skips adapter queries and leaves config.json unchanged' {
            $before = Get-Content -LiteralPath $configFile -Raw
            Mock Get-NetAdapter -ModuleName SchoolLab { throw 'Unexpected adapter query' }

            Update-LabComputerMac -WhatIf

            Should -Invoke Get-NetAdapter -ModuleName SchoolLab -Exactly -Times 0
            (Get-Content -LiteralPath $configFile -Raw) | Should -BeExactly $before
        }
    }

    Context 'Selected lab, shell bootstrap and Invoke-LabCommand' {
        Context 'Get-LabSelection' {
            BeforeEach {
                if (Test-Path $configFile) { Remove-Item -LiteralPath $configFile }
                Import-Module $manifest -Force
                Mock Write-Terminal -ModuleName SchoolLab {}
            }

            It 'is private and not exported from the module' {
                $exported = (Get-Module SchoolLab).ExportedFunctions.Keys
                $exported | Should -Not -Contain 'Get-LabSelection'
            }

            It 'returns $null silently when no lab is selected' {
                (& (Get-Module SchoolLab) { Get-LabSelection }) | Should -BeNullOrEmpty
                Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            }

            It 'returns a defensive copy of the active lab and reflects Select-Lab changes' {
                Write-TestLab @('PC01', 'PC02') @('02-00-00-00-00-01', '02-00-00-00-00-02')
                Import-Module $manifest -Force
                Mock Write-Terminal -ModuleName SchoolLab {}

                $first = & (Get-Module SchoolLab) { Get-LabSelection }
                $first.Name | Should -Be 'Test lab'
                ($first.ComputerNames -join ',') | Should -Be 'PC01,PC02'
                ($first.ComputerMacs -join ',') | Should -Be '02-00-00-00-00-01,02-00-00-00-00-02'

                $first.ComputerNames[0] = 'TAMPERED'
                (& (Get-Module SchoolLab) { Get-LabSelection }).ComputerNames[0] | Should -Be 'PC01'

                New-Lab -Name 'Second lab' -ComputerName 'PC10'
                Select-Lab -Name 'Second lab'
                $second = & (Get-Module SchoolLab) { Get-LabSelection }
                $second.Name | Should -Be 'Second lab'
                ($second.ComputerNames -join ',') | Should -Be 'PC10'
            }
        }

        Context 'Initialize-LabShell' {
            BeforeEach {
                $script:savedPrompt = if (Test-Path Function:\prompt) {
                    (Get-Item Function:\prompt).ScriptBlock
                }
                else {
                    $null
                }
                try { $script:savedTitle = $Host.UI.RawUI.WindowTitle } catch { $script:savedTitle = $null }
                if (Test-Path $configFile) { Remove-Item -LiteralPath $configFile }
            }

            AfterEach {
                if ($null -ne $script:savedPrompt) {
                    Set-Item -Path Function:\global:prompt -Value $script:savedPrompt
                }
                if ($null -ne $script:savedTitle) {
                    try { $Host.UI.RawUI.WindowTitle = $script:savedTitle } catch {}
                }
            }

            It 'calls Show-Lab and installs a prompt that updates dynamically with the selected lab' {
                Write-TestLab @('PC01', 'PC02') @()
                Import-Module $manifest -Force
                Mock Show-Lab -ModuleName SchoolLab {}
                Mock Write-Terminal -ModuleName SchoolLab {}

                Initialize-LabShell
                Should -Invoke Show-Lab -ModuleName SchoolLab -Exactly -Times 1

                $rendered = & (Get-Item Function:\prompt).ScriptBlock
                $rendered | Should -Match '\[2 PC\]'
                $rendered | Should -Match 'PS '
                try {
                    if ($Host.UI.RawUI.WindowTitle) {
                        $Host.UI.RawUI.WindowTitle | Should -Be 'SchoolLab - Test lab'
                    }
                }
                catch {}

                New-Lab -Name 'Lab Beta' -ComputerName 'PC03', 'PC04', 'PC05'
                Select-Lab -Name 'Lab Beta'
                $rendered2 = & (Get-Item Function:\prompt).ScriptBlock
                $rendered2 | Should -Match '\[3 PC\]'
                try {
                    if ($Host.UI.RawUI.WindowTitle) {
                        $Host.UI.RawUI.WindowTitle | Should -Be 'SchoolLab - Lab Beta'
                    }
                }
                catch {}
            }

            It 'shows [no lab selected] and SchoolLab title when no lab is selected' {
                Import-Module $manifest -Force
                Mock Show-Lab -ModuleName SchoolLab {}

                Initialize-LabShell
                $rendered = & (Get-Item Function:\prompt).ScriptBlock
                $rendered | Should -Match '\[no lab selected\]'
                try {
                    if ($Host.UI.RawUI.WindowTitle) {
                        $Host.UI.RawUI.WindowTitle | Should -Be 'SchoolLab'
                    }
                }
                catch {}
            }
        }

        Context 'Invoke-LabCommand and lab alias' {
            BeforeEach {
                Write-TestLab @('PC01', 'PC02', 'PC03') @()
                Import-Module $manifest -Force
                Mock Write-Terminal -ModuleName SchoolLab {}
            }

            It 'exports the lab alias pointing to Invoke-LabCommand' {
                $alias = Get-Alias -Name 'lab' -ErrorAction Stop
                $alias.ResolvedCommandName | Should -Be 'Invoke-LabCommand'
            }

            It 'passes ScriptBlock, FilePath and ArgumentList directly to Invoke-Command and returns native output' {
                Mock Invoke-Command -ModuleName SchoolLab {
                    if ($FilePath) {
                        [pscustomobject]@{ PSComputerName = 'PC01'; File = $FilePath; Args = ($ArgumentList -join ',') }
                    }
                    else {
                        $ComputerName | ForEach-Object { [pscustomobject]@{ PSComputerName = $_; Result = 'native' } }
                    }
                }

                $native = @(lab { hostname })
                ($native.PSComputerName -join ',') | Should -Be 'PC01,PC02,PC03'
                ($native.Result | Select-Object -Unique) | Should -Be 'native'
                Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                    ($ComputerName -join ',') -eq 'PC01,PC02,PC03' -and $ScriptBlock.ToString().Trim() -eq 'hostname'
                }

                $scriptOut = lab -FilePath '.\dummy.ps1' -ArgumentList 'a', 'b'
                $scriptOut.File | Should -Be '.\dummy.ps1'
                $scriptOut.Args | Should -Be 'a,b'
            }

            It 'allows explicit -ComputerName to override the selected lab even when no lab is selected' {
                if (Test-Path $configFile) { Remove-Item -LiteralPath $configFile }
                Import-Module $manifest -Force
                Mock Invoke-Command -ModuleName SchoolLab {
                    $ComputerName | ForEach-Object { "ok:$_" }
                }

                @(Invoke-LabCommand { hostname } -ComputerName 'PC09', 'PC10') | Should -BeExactly @('ok:PC09', 'ok:PC10')
                Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                    ($ComputerName -join ',') -eq 'PC09,PC10'
                }
            }

            It 'formats ordered summary rows, progress markers, custom statuses and WinRM errors with -Summary' {
                $events = [System.Collections.Generic.List[string]]::new()
                Mock Write-Terminal -ModuleName SchoolLab {
                    if ($ProgressLine) {
                        if ($Text) { $events.Add("Marker $($Text -join ' ') [$($ForegroundColor -join ',')]") }
                        else { $events.Add('Clear') }
                        return
                    }
                    $events.Add("Summary $($Text -join ' | ') [$($ForegroundColor -join ',')]")
                }

                Mock Invoke-Command -ModuleName SchoolLab {
                    [pscustomobject]@{ PSComputerName = 'PC03'; Status = 'Updated'; Detail = '7zip 26.06' }
                    'pc01-host' | Add-Member -NotePropertyName PSComputerName -NotePropertyValue 'PC01' -PassThru
                    [pscustomobject]@{ PSComputerName = 'PC01'; App = 'Winget'; Version = '1.30' }
                    Write-Error -Message 'Denied' -ErrorId AccessDenied -Category PermissionDenied -TargetObject 'PC02' -ErrorAction Continue
                }

                lab { hostname } -Summary

                $events.ToArray() | Should -BeExactly @(
                    'Marker = [Yellow]'
                    'Marker = [Yellow]'
                    'Marker = [Yellow]'
                    'Clear'
                    'Summary PC01 | OK | pc01-host [DarkYellow,DarkGreen,Gray]'
                    'Summary PC01 | OK | App=Winget, Version=1.30 [DarkYellow,DarkGreen,Gray]'
                    'Summary PC02 | Failed | Access denied. (AccessDenied) [DarkYellow,DarkRed,Gray]'
                    'Summary PC03 | Updated | 7zip 26.06 [DarkYellow,DarkCyan,Gray]'
                )
            }

            It 'reports No response in configured order when some PCs do not answer under -Summary' {
                $events = [System.Collections.Generic.List[string]]::new()
                Mock Write-Terminal -ModuleName SchoolLab {
                    if ($ProgressLine) { return }
                    $events.Add($Text -join ' | ')
                }
                Mock Invoke-Command -ModuleName SchoolLab {
                    'pc02-ok' | Add-Member -NotePropertyName PSComputerName -NotePropertyValue 'PC02' -PassThru
                }

                lab { hostname } -Summary

                $events.ToArray() | Should -BeExactly @(
                    'PC01 | No response'
                    'PC02 | OK | pc02-ok'
                    'PC03 | No response'
                )
            }

            It 'skips Invoke-Command and summary output with -Summary -WhatIf' {
                Mock Invoke-Command -ModuleName SchoolLab { throw 'Unexpected remote command' }
                lab { hostname } -Summary -WhatIf
                Should -Invoke Invoke-Command -ModuleName SchoolLab -Exactly -Times 0
                Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            }
        }
    }

    Context 'Structured output (-PassThru)' {
        BeforeEach {
            Write-TestLab @('PC03', 'desk.lab.test', 'PC02') @('02-00-00-00-00-03', $null, 'invalid')
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab { throw "Unexpected Write-Terminal call: $($Text -join ' | ')" }
        }

        It 'streams structured objects in arrival order with clean Detail, normalized ErrorId, trailing No response, and JSON round-trip' {
            Mock Invoke-Command -ModuleName SchoolLab {
                [pscustomobject]@{ PSComputerName = 'DESK.LAB.TEST'; Status = 'OK'; Detail = 'First task.' }
                Write-Error -Message 'Connection lost after reply' -ErrorId 'PSSessionStateBroken,Microsoft.PowerShell.Commands.InvokeCommandCommand' -TargetObject 'DESK.LAB.TEST' -ErrorAction Continue
                Write-Error -Message 'Localized access error' -ErrorId 'AccessDenied,SomeCommand' -Category PermissionDenied -TargetObject 'PC03' -ErrorAction Continue
            }

            $rows = @(Disconnect-LabUser -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 4

            foreach ($row in $rows) {
                $row | Should -BeOfType [pscustomobject]
                ($row.PSObject.Properties.Name -join ',') | Should -Be 'ComputerName,Status,Detail,ErrorId'
            }

            $rows[0].ComputerName | Should -Be 'desk.lab.test'
            $rows[0].Status | Should -Be 'OK'
            $rows[0].Detail | Should -Be 'First task.'
            $rows[0].ErrorId | Should -BeNullOrEmpty

            $rows[1].ComputerName | Should -Be 'desk.lab.test'
            $rows[1].Status | Should -Be 'Failed'
            $rows[1].Detail | Should -Be 'WinRM connection failed.'
            $rows[1].ErrorId | Should -Be 'PSSessionStateBroken'

            $rows[2].ComputerName | Should -Be 'PC03'
            $rows[2].Status | Should -Be 'Failed'
            $rows[2].Detail | Should -Be 'Access denied.'
            $rows[2].ErrorId | Should -Be 'AccessDenied'

            $rows[3].ComputerName | Should -Be 'PC02'
            $rows[3].Status | Should -Be 'No response'
            $rows[3].Detail | Should -BeNullOrEmpty
            $rows[3].ErrorId | Should -BeNullOrEmpty

            $parsed = @($rows | ForEach-Object { $_ | ConvertTo-Json -Compress | ConvertFrom-Json })
            $parsed.Count | Should -Be 4
            $parsed[0].ComputerName | Should -Be 'desk.lab.test'
            $parsed[2].ErrorId | Should -Be 'AccessDenied'
            $parsed[3].Status | Should -Be 'No response'
        }

        It 'Write-LabComputerSummary -PassThru emits each item before ReceiveResult completes' {
            $events = [System.Collections.Generic.List[string]]::new()
            InModuleScope SchoolLab -Parameters @{ Events = $events } {
                param($Events)
                Write-LabComputerSummary -ComputerName 'PC01', 'PC02' -PassThru -ReceiveResult {
                    $Events.Add('Produce PC02')
                    [pscustomobject]@{ ComputerName = 'PC02'; Status = 'OK'; Detail = 'Ready.' }
                    $Events.Add('Produce PC01')
                    [pscustomobject]@{ ComputerName = 'PC01'; Status = 'OK'; Detail = 'Ready.' }
                } | ForEach-Object {
                    $Events.Add("Emit $($_.ComputerName)")
                }
            }
            $events.ToArray() | Should -BeExactly @(
                'Produce PC02'
                'Emit PC02'
                'Produce PC01'
                'Emit PC01'
            )
        }

        It 'Wait-LabComputerRestart streams each PC as soon as WinRM comes back online' {
            $events = [System.Collections.Generic.List[string]]::new()
            InModuleScope SchoolLab -Parameters @{ Events = $events } {
                param($Events)
                $script:attempts = @{ PC01 = 0; PC02 = 0 }
                Mock Start-Sleep {}
                Mock Test-WSMan {
                    $script:attempts[$ComputerName]++
                    $Events.Add("Probe $ComputerName #$($script:attempts[$ComputerName])")
                    if ($ComputerName -eq 'PC01' -and $script:attempts['PC01'] -le 1) {
                        throw 'Going down'
                    }
                    if ($ComputerName -eq 'PC02' -and $script:attempts['PC02'] -le 2) {
                        throw 'Still rebooting'
                    }
                    [pscustomobject]@{ wsmid = 'ok' }
                }
                Wait-LabComputerRestart -ComputerName 'PC01', 'PC02' -TimeoutSeconds 5 -OfflineGraceSeconds 0 -OfflinePollSeconds 0 -PollIntervalSeconds 0 |
                    ForEach-Object { $Events.Add("Emit $($_.ComputerName):$($_.Status)") }
            }
            $firstEmit = $events.IndexOf('Emit PC01:OK')
            $secondProbe = $events.IndexOf('Probe PC02 #2')
            $firstEmit | Should -BeGreaterThan -1
            $secondProbe | Should -BeGreaterThan -1
            $firstEmit | Should -BeLessThan $secondProbe
            $events | Should -Contain 'Emit PC02:OK'
        }

        It 'Test-LabComputerWinRm -PassThru emits structured probe results without Write-Terminal' {
            InModuleScope SchoolLab {
                function script:Test-WSMan {
                    [CmdletBinding()] param($ComputerName)
                    if ($ComputerName -eq 'desk.lab.test') {
                        Write-Error -Message 'Timed out' -ErrorId WinRMOperationTimeout -ErrorAction Stop
                    }
                    [pscustomobject]@{ ProtocolVersion = 'test' }
                }
            }

            $rows = @(Test-LabComputerWinRm -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 3
            $rows[0].ComputerName | Should -Be 'PC03'
            $rows[0].Status | Should -Be 'OK'
            $rows[1].ComputerName | Should -Be 'desk.lab.test'
            $rows[1].Status | Should -Be 'No response'
            $rows[1].ErrorId | Should -Be 'WinRMOperationTimeout'
            $rows[2].ComputerName | Should -Be 'PC02'
            $rows[2].Status | Should -Be 'OK'
        }

        It 'Start-LabComputer -PassThru suppresses WoL reminder and returns ordered OK, Warning, and Failed rows' {
            Mock New-Object -ModuleName SchoolLab -ParameterFilter { $TypeName -eq 'System.Net.Sockets.UdpClient' } {
                $client = [pscustomobject]@{}
                $client | Add-Member ScriptMethod Connect {}
                $client | Add-Member ScriptMethod Send { $args[1] }
                $client | Add-Member ScriptMethod Close {}
                $client
            }

            $rows = @(Start-LabComputer -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 3
            $rows[0].ComputerName | Should -Be 'PC03'
            $rows[0].Status | Should -Be 'OK'
            $rows[0].Detail | Should -Be 'Wake-on-LAN packet sent.'
            $rows[1].ComputerName | Should -Be 'desk.lab.test'
            $rows[1].Status | Should -Be 'Warning'
            $rows[1].Detail | Should -Be 'MAC address missing. Run Update-LabComputerMac.'
            $rows[2].ComputerName | Should -Be 'PC02'
            $rows[2].Status | Should -Be 'Failed'
            $rows[2].Detail | Should -Be 'Wake-on-LAN send failed.'
        }

        It '<Command> -PassThru emits structured OK and error rows without Write-Terminal' -ForEach @(
            @{ Command = 'Stop-LabComputer';    TargetCmdlet = 'Stop-Computer';    OkDetail = 'Shutdown command sent.' }
            @{ Command = 'Restart-LabComputer'; TargetCmdlet = 'Restart-Computer'; OkDetail = 'Restarted and back online.' }
        ) {
            Mock $TargetCmdlet -ModuleName SchoolLab {
                Write-Error -Message 'Denied' -ErrorId AccessDenied -Category PermissionDenied -TargetObject 'PC02' -ErrorAction Continue
            }
            Mock Wait-LabComputerRestart -ModuleName SchoolLab {
                foreach ($pc in $ComputerName) {
                    [pscustomobject]@{
                        ComputerName = $pc
                        Status       = 'OK'
                        Detail       = 'Restarted and back online.'
                    }
                }
            }

            $rows = @(& $Command -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 3
            $rows[0].ComputerName | Should -Be 'PC02'
            $rows[0].Status | Should -Be 'Failed'
            $rows[0].Detail | Should -Be 'Access denied.'
            $rows[0].ErrorId | Should -Be 'AccessDenied'
            $rows[1].ComputerName | Should -Be 'PC03'
            $rows[1].Status | Should -Be 'OK'
            $rows[1].Detail | Should -Be $OkDetail
            $rows[2].ComputerName | Should -Be 'desk.lab.test'
            $rows[2].Status | Should -Be 'OK'
            $rows[2].Detail | Should -Be $OkDetail
            if ($Command -eq 'Restart-LabComputer') {
                Should -Invoke Wait-LabComputerRestart -ModuleName SchoolLab -Exactly -Times 1 -ParameterFilter {
                    ($ComputerName -join ',') -eq 'PC03,desk.lab.test'
                }
            }
        }

        It 'Update-LabComputerMac -PassThru emits rows after saving and suppresses missing-MAC hint' {
            InModuleScope SchoolLab {
                function script:Get-NetAdapter {
                    [CmdletBinding()] param([string]$CimSession, [switch]$Physical)
                    if ($CimSession -eq 'PC03') {
                        [pscustomobject]@{ Status = 'Up'; Name = 'Ethernet'; MacAddress = '02-00-00-00-00-99' }
                    }
                    else {
                        throw 'PC unavailable'
                    }
                }
            }

            $rows = @(Update-LabComputerMac -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 3
            $rows[0].ComputerName | Should -Be 'PC03'
            $rows[0].Status | Should -Be 'OK'
            $rows[0].Detail | Should -Be '02-00-00-00-00-99'
            $rows[1].ComputerName | Should -Be 'desk.lab.test'
            $rows[1].Status | Should -Be 'Warning'
            $rows[2].ComputerName | Should -Be 'PC02'
            $rows[2].Status | Should -Be 'Warning'
            (Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json).Labs[0].ComputerMacs[0] | Should -Be '02-00-00-00-00-99'
        }

        It 'Update-LabComputerMac -PassThru emits nothing when saving config.json fails' {
            InModuleScope SchoolLab {
                function script:Get-NetAdapter {
                    [CmdletBinding()] param([string]$CimSession, [switch]$Physical)
                    [pscustomobject]@{ Status = 'Up'; Name = 'Ethernet'; MacAddress = '02-00-00-00-00-88' }
                }
            }
            Mock Set-Content -ModuleName SchoolLab { throw 'Simulated write failure' }

            $emitted = @()
            { $emitted = @(Update-LabComputerMac -PassThru) } | Should -Throw '*Simulated write failure*'
            $emitted.Count | Should -Be 0
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
        }

        It 'Sync-LabComputerDate -PassThru emits AdminComputer and LabComputer rows without Write-Terminal' {
            Mock Get-Module -ModuleName SchoolLab -ParameterFilter { $ListAvailable -and $Name -eq 'NtpTime' } {
                [pscustomobject]@{ Name = 'NtpTime' }
            }
            Mock Get-NtpTime -ModuleName SchoolLab { [pscustomobject]@{ NtpTime = [datetime]'2025-01-01T12:00:00' } }
            Mock Set-Date -ModuleName SchoolLab {}
            Mock Invoke-Command -ModuleName SchoolLab {
                [pscustomobject]@{ PSComputerName = 'PC03'; Status = 'OK'; Detail = 'Clock synchronized.' }
            }

            $rows = @(Sync-LabComputerDate -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 4
            $rows[0].ComputerName | Should -Be 'AdminComputer'
            $rows[0].Status | Should -Be 'OK'
            $rows[0].Detail | Should -BeLike 'Clock synchronized with NTP (*).'
            $rows[1].ComputerName | Should -Be 'PC03'
            $rows[1].Status | Should -Be 'OK'
            $rows[2].ComputerName | Should -Be 'desk.lab.test'
            $rows[2].Status | Should -Be 'No response'
            $rows[3].ComputerName | Should -Be 'PC02'
            $rows[3].Status | Should -Be 'No response'
        }

        It 'Sync-LabComputerDate -PassThru emits AdminComputer Failed row on UAC decline' {
            Mock Get-Module -ModuleName SchoolLab -ParameterFilter { $ListAvailable -and $Name -eq 'NtpTime' } {
                [pscustomobject]@{ Name = 'NtpTime' }
            }
            Mock Get-NtpTime -ModuleName SchoolLab { [pscustomobject]@{ NtpTime = [datetime]'2025-01-01T12:00:00' } }
            Mock Set-Date -ModuleName SchoolLab { throw [System.ComponentModel.Win32Exception]::new(1314) }
            Mock Start-Process -ModuleName SchoolLab { throw [System.ComponentModel.Win32Exception]::new(1223) }

            $rows = @(Sync-LabComputerDate -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 1
            $rows[0].ComputerName | Should -Be 'AdminComputer'
            $rows[0].Status | Should -Be 'Failed'
            $rows[0].Detail | Should -Be 'Clock synchronization canceled (UAC prompt declined).'
        }

        It 'Sync-LabComputerDate -PassThru emits AdminComputer Failed row when NtpTime is missing' {
            Mock Get-Module -ModuleName SchoolLab -ParameterFilter { $ListAvailable -and $Name -eq 'NtpTime' } { $null }

            $rows = @(Sync-LabComputerDate -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 1
            $rows[0].ComputerName | Should -Be 'AdminComputer'
            $rows[0].Status | Should -Be 'Failed'
            $rows[0].ErrorId | Should -Be 'ModuleNotFound'
        }

        It '<Command> -PassThru emits structured rows without Write-Terminal' -ForEach @(
            @{ Command = 'New-LabUser';       Options = @{ Name = 'Student' } }
            @{ Command = 'Remove-LabUser';    Options = @{ Name = 'Student' } }
            @{ Command = 'Set-LabUser';       Options = @{ Name = 'Student'; AccountType = 'StandardUser' } }
            @{ Command = 'Invoke-LabCommand'; Options = @{ ScriptBlock = { hostname }; Summary = $true } }
        ) {
            Mock Invoke-Command -ModuleName SchoolLab {
                [pscustomobject]@{ PSComputerName = 'PC03'; Status = 'OK'; Detail = 'Done.' }
            }

            $rows = @(& $Command @Options -PassThru)
            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
            $rows.Count | Should -Be 3
            $rows[0].ComputerName | Should -Be 'PC03'
            $rows[0].Status | Should -Be 'OK'
            $rows[0].Detail | Should -Be 'Done.'
            $rows[1].ComputerName | Should -Be 'desk.lab.test'
            $rows[1].Status | Should -Be 'No response'
            $rows[2].ComputerName | Should -Be 'PC02'
            $rows[2].Status | Should -Be 'No response'
        }

        It 'Lab Management -PassThru emits structured objects for CRUD and listing without Write-Terminal' {
            Remove-Item -LiteralPath $configFile -Force
            Import-Module $manifest -Force
            Mock Write-Terminal -ModuleName SchoolLab { throw "Unexpected Write-Terminal call: $($Text -join ' | ')" }

            $missingShow = Show-Lab -PassThru
            $missingShow.Status | Should -Be 'Failed'
            $missingShow.ErrorId | Should -Be 'LabNotFound'

            $missingPc = Show-LabComputer -PassThru
            $missingPc.Status | Should -Be 'Failed'
            $missingPc.ErrorId | Should -Be 'LabNotFound'

            $missingProbe = Test-LabComputerWinRm -PassThru
            $missingProbe.ComputerName | Should -BeNullOrEmpty
            $missingProbe.Status | Should -Be 'Failed'
            $missingProbe.ErrorId | Should -Be 'LabNotFound'

            $created = New-Lab -Name 'Lab A' -ComputerName 'PC01', 'PC02' -PassThru
            $created.LabName | Should -Be 'Lab A'
            $created.Status | Should -Be 'OK'
            $created.ErrorId | Should -BeNullOrEmpty

            $dup = New-Lab -Name 'Lab A' -ComputerName 'PC03' -PassThru
            $dup.Status | Should -Be 'Failed'
            $dup.ErrorId | Should -Be 'LabAlreadyExists'

            $null = New-Lab -Name 'Lab B' -ComputerName 'PC10' -PassThru
            $labs = @(Show-Lab -PassThru)
            $labs.Count | Should -Be 2
            $labs[0].Name | Should -Be 'Lab A'
            $labs[0].IsSelected | Should -BeTrue
            $labs[0].ComputerCount | Should -Be 2
            $labs[1].Name | Should -Be 'Lab B'
            $labs[1].IsSelected | Should -BeFalse
            $labs[1].ComputerCount | Should -Be 1

            $pcs = @(Show-LabComputer -PassThru)
            $pcs.Count | Should -Be 2
            $pcs[0].LabName | Should -Be 'Lab A'
            $pcs[0].ComputerName | Should -Be 'PC01'
            $pcs[0].MacAddress | Should -BeNullOrEmpty

            $badSet = Set-Lab -Name 'Lab A' -ComputerName ' , ' -PassThru
            $badSet.Status | Should -Be 'Failed'
            $badSet.ErrorId | Should -Be 'InvalidComputerName'

            $okSet = Set-Lab -Name 'Lab A' -ComputerName 'PC03, pc03, PC04' -Confirm:$false -PassThru
            $okSet.Status | Should -Be 'OK'
            $okSet.LabName | Should -Be 'Lab A'

            $badSel = Select-Lab -Name 'Nope' -PassThru
            $badSel.Status | Should -Be 'Failed'
            $badSel.ErrorId | Should -Be 'LabNotFound'

            $okSel = Select-Lab -Name 'Lab B' -PassThru
            $okSel.Status | Should -Be 'OK'
            $okSel.LabName | Should -Be 'Lab B'

            $badRm = Remove-Lab -Name 'Lab B' -PassThru
            $badRm.Status | Should -Be 'Failed'
            $badRm.ErrorId | Should -Be 'CurrentLabCannotBeRemoved'

            $okRm = Remove-Lab -Name 'Lab A' -PassThru
            $okRm.Status | Should -Be 'OK'
            $okRm.LabName | Should -Be 'Lab A'

            Should -Invoke Write-Terminal -ModuleName SchoolLab -Exactly -Times 0
        }
    }
}
