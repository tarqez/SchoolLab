function Write-Terminal {
    <#
    .SYNOPSIS
        [Private] multicolor line writing to terminal
    .PARAMETER ProgressLine
        Append text to the temporary progress line. Call without text to clear it.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Position = 0, ValueFromPipeline = $true)]
        [string[]]$Text,

        [Parameter(Position = 1)]
        [ValidateSet('Black', 'DarkBlue', 'DarkGreen', 'DarkCyan', 'DarkRed', 'DarkMagenta', 'DarkYellow', 'Gray', 'DarkGray', 'Blue', 'Green', 'Cyan', 'Red', 'Magenta', 'Yellow', 'White')]
        [string[]]$ForegroundColor,

        [Parameter(Position = 2)]
        [ValidateSet('Black', 'DarkBlue', 'DarkGreen', 'DarkCyan', 'DarkRed', 'DarkMagenta', 'DarkYellow', 'Gray', 'DarkGray', 'Blue', 'Green', 'Cyan', 'Red', 'Magenta', 'Yellow', 'White')]
        [string[]]$BackgroundColor,

        [switch]$Italic,
        [switch]$Underline,
        
        [switch]$NoWrap,
        [switch]$ProgressLine
    )

    begin {
        $esc = [char]27
        $fgMap = @{
            'Black' = '30'; 'DarkRed' = '31'; 'DarkGreen' = '32'; 'DarkYellow' = '33'
            'DarkBlue' = '34'; 'DarkMagenta' = '35'; 'DarkCyan' = '36'; 'Gray' = '37'
            'DarkGray' = '90'; 'Red' = '91'; 'Green' = '92'; 'Yellow' = '93'
            'Blue' = '94'; 'Magenta' = '95'; 'Cyan' = '96'; 'White' = '97'
        }
        $bgMap = @{
            'Black' = '40'; 'DarkRed' = '41'; 'DarkGreen' = '42'; 'DarkYellow' = '43'
            'DarkBlue' = '44'; 'DarkMagenta' = '45'; 'DarkCyan' = '46'; 'Gray' = '47'
            'DarkGray' = '100'; 'Red' = '101'; 'Green' = '102'; 'Yellow' = '103'
            'Blue' = '104'; 'Magenta' = '105'; 'Cyan' = '106'; 'White' = '107'
        }
    }

    process {
        if ($ProgressLine -and (-not $Host.UI.SupportsVirtualTerminal -or
                ($Host.Name -eq 'ConsoleHost' -and [Console]::IsOutputRedirected))) { return }

        if ($null -eq $Text -or $Text.Count -eq 0 -or ($Text.Count -eq 1 -and $Text[0] -eq '')) {
            if ($ProgressLine) { Write-Host "`r$esc[2K" -NoNewline }
            else { Write-Host '' }
            return
        }

        $outputString = ""
        $styleCodes = @()
        if ($Italic) { $styleCodes += '3' }
        if ($Underline) { $styleCodes += '4' }

        for ($i = 0; $i -lt $Text.Count; $i++) {
            $ansiCodes = @($styleCodes)

            if ($ForegroundColor -and $ForegroundColor.Count -gt 0) {
                $fgName = $ForegroundColor[$i % $ForegroundColor.Count]
                $ansiCodes += $fgMap[$fgName]
            }

            if ($BackgroundColor -and $BackgroundColor.Count -gt 0) {
                $bgName = $BackgroundColor[$i % $BackgroundColor.Count]
                $ansiCodes += $bgMap[$bgName]
            }

            $sequence = ""
            if ($ansiCodes.Count -gt 0) {
                $joinedCodes = $ansiCodes -join ';'
                $sequence = "$esc[$($joinedCodes)m"
            }

            $reset = "$esc[0m"

            # Add space separator for multiple array elements
            if ($i -gt 0) { 
                $outputString += " "
            }

            $outputString += "${sequence}$($Text[$i])${reset}"
        }

        # Handle -NoWrap (Truncation)
        $prefix = if ($NoWrap -or $ProgressLine) { "$esc[?7l" } else { "" }
        $suffix = if ($NoWrap -or $ProgressLine) { "$esc[?7h" } else { "" }

        # Print final string
        Write-Host "${prefix}${outputString}${suffix}" -NoNewline:$ProgressLine
    }
}
