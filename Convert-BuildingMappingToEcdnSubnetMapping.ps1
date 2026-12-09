<#
.SYNOPSIS
    Convert a CQD building mapping file to a subnet mapping format.
.DESCRIPTION
    Script to convert a CQD building mapping file to an eCDN subnet mapping format.
    Headerless building mapping files use the following positional columns.
    Preserve empty fields so subsequent values remain in the correct positions:
        NetworkIP            # ! REQUIRED
        NetworkName          # ! REQUIRED
        NtworkRange          # ! REQUIRED
        BuildingName         # ! REQUIRED
        OwnershipType        # Optional
        BuildingType         # Optional
        BuildingOfficeType   # Optional
        City                 # Recommended
        ZipCode              # Recommended
        Country              # Recommended
        State                # Recommended
        Region               # Recommended
        InsideCorp           # ! REQUIRED
        ExpressRoute         # ! REQUIRED
        VPN                  # Optional

    The eCDN subnet mapping output will be formatted with the following properties or "columns":
        GroupId
        Subnets
        P2P
        WAN
        Label
        Country
        City

    Headered files may reorder columns, but must include the six required names:
    NetworkIP, NetworkName, NtworkRange, BuildingName, InsideCorp, and ExpressRoute.
    Header matching is case-insensitive. NtworkRange is the spelling currently expected by this script.

    Without -OutFilePath, the script returns eCDN subnet mapping objects to the pipeline.
    Provide -OutFilePath to save the converted data to a CSV file. Use a path different from the source.
    The script reads the source BM file without modifying it.
    Double quotation marks, backslashes, escaped newlines/tabs, and whitespace runs in GroupId values
    are replaced with a single space, then leading and trailing whitespace is trimmed.
    Literal \uFEFF sequences and Unicode byte-order marks are removed from Subnets values.
    Cleanup changes are displayed as INFO: messages.
    Rows with empty GroupId values are excluded by default.
    P2P is p2p-off when the source VPN flag is true, yes, on, or 1 (case-insensitive);
    otherwise it is p2p-on. Label text is not used to determine P2P. WAN is always wan-off.
    Conflicting P2P values for the same final GroupId produce warnings without stopping output
    or automatically resolving conflicts. GroupId conflict comparisons are case-insensitive.
.PARAMETER BMFilePath
    The path to the CQD building mapping file.
.PARAMETER OutFilePath
    The path to the output CSV file. A .csv extension is appended if absent. Existing output is overwritten.
.PARAMETER Delimiter
    The delimiter used in the building mapping file. (Default: will be auto-detected)
.PARAMETER CountryCodesMapping
    Provide a hashtable mapping country names to their corresponding two-letter ISO country codes. (Optional)
    Note that Microsoft eCDN expects two-letter ISO country codes in the Country column.
    Use -CountryCodesMapping (.\country_codes.ps1) to load the supplied mapping.
    Unmatched Country values are passed through unchanged.
.PARAMETER UseRegionAsCountryFallback
    When Country is empty or whitespace, use Region if it matches a key or value in CountryCodesMapping.
    Matching ignores case and surrounding Region whitespace. Populated Country values take precedence.
    Warns with the number of input rows using this fallback. Requires -CountryCodesMapping to recognize values.
    Without this switch, eligible rows produce a warning suggesting it.
.PARAMETER IncludeEmptyGroupIds
    Include rows where the GroupId is empty.
.PARAMETER EmptyGroupIdValue
    The GroupId value assigned to included rows whose GroupId is empty. (Default: -- NO NAME--)
    Used with -IncludeEmptyGroupIds. The value undergoes GroupId cleanup and must remain nonempty.
.PARAMETER RemoveIPv6
    Remove rows where the Subnets column contains IPv6 addresses.
.PARAMETER DisableP2PForVpnGroupIds
    Set P2P to p2p-off for output rows whose cleaned GroupId contains VPN (case-insensitive).
    Without this switch, matching GroupIds produce a warning without changing P2P.
.EXAMPLE
    .\Convert-BuildingMappingToEcdnSubnetMapping.ps1 -BMFilePath .\building-mapping.tsv
    Returns the converted eCDN subnet mapping objects to the pipeline.
.EXAMPLE
    .\Convert-BuildingMappingToEcdnSubnetMapping.ps1 -BMFilePath .\building-mapping.tsv -OutFilePath .\subnet-mapping.csv
    This example will save the converted data to a CSV file.
.EXAMPLE
    .\Convert-BuildingMappingToEcdnSubnetMapping.ps1 -BMFilePath .\building-mapping.tsv -IncludeEmptyGroupIds
    This example will include rows with empty GroupId values and assign the default GroupId value "-- NO NAME--".
.EXAMPLE
    .\Convert-BuildingMappingToEcdnSubnetMapping.ps1 -BMFilePath .\building-mapping.csv -OutFilePath .\subnet-mapping.csv -CountryCodesMapping (.\country_codes.ps1) -UseRegionAsCountryFallback -IncludeEmptyGroupIds -EmptyGroupIdValue 'Unassigned' -DisableP2PForVpnGroupIds
    Uses recognized Region values for empty Country fields, includes unnamed groups with a custom
    placeholder, and disables P2P for GroupIds containing VPN.
.OUTPUTS
    An array of eCDN subnet mapping objects containing the following properties:
        GroupId
        Subnets
        P2P
        WAN
        Label
        Country
        City
    
    When -OutFilePath is supplied, writes CSV instead of returning mapping objects.
.NOTES
    Headerless files must follow the positional order below; Country is column 10,
    State is column 11, Region is column 12, and VPN is column 15:
        NetworkIP,NetworkName,NtworkRange,BuildingName,OwnershipType,BuildingType,BuildingOfficeType,City,ZipCode,Country,State,Region,InsideCorp,ExpressRoute,VPN
    Headered files are recognized by the required column names, not CSV parsing warnings.
    Recognized incomplete headers and generic Column1,Column2,... headers are rejected.
    Rows with an empty NetworkName after cleanup are excluded unless -IncludeEmptyGroupIds is specified.
    Warnings also identify retained IPv6 subnets and nonempty Country values whose length is not two.
    P2P conflict checks run after cleanup, filtering, and the optional VPN GroupId override.

    Author: Diego Reategui
    Alias: v-dreategui

    Copyright (c) Microsoft Corporation.
    Licensed under the MIT License.
#>
[cmdletbinding()]
param(
    [Parameter(Mandatory=$true,Position=0)]
    [ValidatePattern(".*\.(csv|tsv|psv|ssv)")]
    [string]
    $BMFilePath,
    [Parameter(Mandatory=$false,Position=1)]
    [string]
    $OutFilePath,
    [ValidateSet(',', "`t", ';', ':', '|')]
    [string]
    $Delimiter,
    [hashtable]
    $CountryCodesMapping,
    [switch]
    $UseRegionAsCountryFallback,
    [switch]
    $IncludeEmptyGroupIds,
    [ValidateNotNullOrEmpty()]
    [string]
    $EmptyGroupIdValue = "-- NO NAME--",
    [switch]
    $RemoveIPv6,
    [switch]
    $DisableP2PForVpnGroupIds
)

if (-not (Test-Path $BMFilePath)) {
    Write-Error "File not found: $BMFilePath"
    return
}

if ($OutFilePath -and !(Test-Path $OutFilePath -IsValid)) {
    Write-Error "Invalid out file path: $OutFilePath"
    return
}

function Detect-Delimiter {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )

    $delimiterNames = @{
        "," = "comma"
        "`t" = "tab"
        "|" = "pipe"
        ";" = "semicolon"
        ":" = "colon"
    }

    # Read the first line of the file
    $firstLine = Get-Content $FilePath -TotalCount 1

    # Count the number of occurrences of each possible delimiter
    $commaCount     = ($firstLine -split ",").Count - 1
    $tabCount       = ($firstLine -split "`t").Count - 1
    $pipeCount      = ($firstLine -split "\|").Count - 1
    $semicolonCount = ($firstLine -split ";").Count - 1
    $colonCount     = ($firstLine -split ":").Count - 1

    # Choose the delimiter with the highest count
    $delimiterCounts = @{
        "," = $commaCount
        "`t" = $tabCount
        "|" = $pipeCount
        ";" = $semicolonCount
        ":" = $colonCount
    }
    $mostCommonDelimiter = ($delimiterCounts.GetEnumerator() | Sort-Object Value -Descending)[0].Key

    Write-Verbose "The detected delimiter is a $($delimiterNames[$mostCommonDelimiter])"

    # Output the chosen delimiter
    return $mostCommonDelimiter
}

if (-not $Delimiter) {
    $Delimiter = Detect-Delimiter -FilePath $BMFilePath
}

$headers =  "NetworkIP",            # ! REQUIRED
            "NetworkName",          # ! REQUIRED
            "NtworkRange",          # ! REQUIRED
            "BuildingName",         # ! REQUIRED
            "OwnershipType",        # Optional
            "BuildingType",         # Optional
            "BuildingOfficeType",   # Optional
            "City",                 # Recommended
            "ZipCode",              # Recommended
            "Country",              # Recommended
            "State",                # Recommended
            "Region",               # Recommended
            "InsideCorp",           # ! REQUIRED
            "ExpressRoute",         # ! REQUIRED
            "VPN"                   # Optional

# Replacing '\"' with '\""' so PS's conversion doesn't strip away some quotes.
$raw = @((Get-Content $BMFilePath) -replace '\\"', '\""')

$requiredProperties = $headers[0..3] + $headers[12..13]
if (-not $raw) {
    Write-Error "Building mapping file is empty: $BMFilePath"
    return
}

try {
    # Positional names let CSV parsing read header values without interpreting them as property names.
    $firstRow = $raw[0] | ConvertFrom-Csv -Delimiter $Delimiter -Header (0..($raw[0].Split([char]$Delimiter).Count - 1)) -ErrorAction Stop
    $firstRowValues = @($firstRow.PSObject.Properties.Value)
    $missingHeaders = @($requiredProperties | Where-Object {$_ -notin $firstRowValues})

    if ($missingHeaders.Count -eq 0) {
        Write-Verbose "Detected a header row containing all required column names."
        $building_mapping_data = ConvertFrom-Csv $raw -Delimiter $Delimiter -WarningAction Stop -ErrorAction Stop
    }
    elseif (@($firstRowValues | Where-Object {$_ -in $requiredProperties}).Count -gt 0 -or
            @($firstRowValues | Where-Object {$_ -notmatch '^Column\d+$'}).Count -eq 0) {
        Write-Error "Unrecognized or incomplete header row. Missing required columns: $($missingHeaders -join ', ')"
        return
    }
    else {
        Write-Verbose "No header row detected. Using the standard building mapping column order."
        $building_mapping_data = ConvertFrom-Csv $raw -Delimiter $Delimiter -Header $headers -ErrorAction Stop
    }
}
catch {
    Write-Error "Failed to import file: $BMFilePath. $($_.Exception.Message)"
    return
}

# Check for required columns
$objectProperties = $building_mapping_data | Get-Member -MemberType NoteProperty,Property | Select-Object -ExpandProperty Name
$missingProperties = $requiredProperties | Where-Object {$_ -notin $objectProperties}
if ($missingProperties) {
    $missingProperties = "`nMissing required properties:  $($missingProperties -join ', ')"
    Write-Error $missingProperties
    return
}

$regionCountryFallbackRows = @($building_mapping_data | Where-Object {
    [string]::IsNullOrWhiteSpace($_.Country) -and
    -not [string]::IsNullOrWhiteSpace($_.Region) -and
    $CountryCodesMapping -and
    ($CountryCodesMapping.ContainsKey($_.Region.Trim()) -or $_.Region.Trim() -in $CountryCodesMapping.Values)
})
if ($regionCountryFallbackRows.Count -gt 0) {
    if ($UseRegionAsCountryFallback) {
        foreach ($row in $regionCountryFallbackRows) {
            $region = $row.Region.Trim()
            $row.Country = if ($CountryCodesMapping.ContainsKey($region)) {
                $CountryCodesMapping[$region]
            }
            else {
                @($CountryCodesMapping.Values | Where-Object {$_ -eq $region})[0]
            }
        }
        Write-Warning "Used Region as Country for $($regionCountryFallbackRows.Count) input row(s) with empty Country values."
    }
    else {
        Write-Warning "Found $($regionCountryFallbackRows.Count) input row(s) with empty Country values and Region values recognized by -CountryCodesMapping. Use -UseRegionAsCountryFallback to populate Country from Region."
    }
}

$stringTrueValues = @("true","yes","on","1")

$outputProperties = @(
    @{label='GroupId' ; expression={$_.NetworkName}},
    @{label='Subnets' ; expression={$_.NetworkIP + '/' + $_.NtworkRange}},
    @{label='P2P'     ; expression={if ($_.VPN -in $stringTrueValues) {"p2p-off"} else {"p2p-on"}}},
    @{label='WAN'     ; expression={"wan-off"}},
    @{label='Label'   ; expression={$_.BuildingName}},
    @{label='Country' ; expression={if ($CountryCodesMapping[$_.Country]) {$CountryCodesMapping[$_.Country]} else {$_.Country}}},
    @{label='City'    ; expression={$_.City}}
)

$subnet_mapping = $building_mapping_data | Select-Object $outputProperties

foreach ($row in $subnet_mapping) {
    $cleanedSubnet = $row.Subnets -replace '\\uFEFF|\uFEFF', ''
    if ($cleanedSubnet -cne $row.Subnets) {
        $row.Subnets = $cleanedSubnet
        Write-Host "INFO: Removed U+FEFF character(s) or literal \uFEFF sequence(s) from Subnets; cleaned value: '$cleanedSubnet'."
    }
}

$groupIdCleanupPattern = '(?:\\+[nrt]|["\\\s])+'
foreach ($row in $subnet_mapping) {
    $originalGroupId = [string]$row.GroupId
    $cleanedGroupId = ($originalGroupId -replace $groupIdCleanupPattern, ' ').Trim()
    if ($cleanedGroupId -cne $originalGroupId) {
        $row.GroupId = $cleanedGroupId
        Write-Host "INFO: Cleaned GroupId from '$originalGroupId' to '$cleanedGroupId'."
    }
}

$emptyGroupIdRows = @($subnet_mapping.Where({[string]::IsNullOrWhiteSpace($_.GroupId)}))
if ($emptyGroupIdRows.Count -gt 0) {
    if ($IncludeEmptyGroupIds) {
        $cleanedEmptyGroupIdValue = ($EmptyGroupIdValue -replace $groupIdCleanupPattern, ' ').Trim()
        if ([string]::IsNullOrWhiteSpace($cleanedEmptyGroupIdValue)) {
            Write-Error "-EmptyGroupIdValue must contain a nonempty GroupId after cleanup."
            return
        }

        foreach ($row in $emptyGroupIdRows) {
            $row.GroupId = $cleanedEmptyGroupIdValue
            if ($cleanedEmptyGroupIdValue -cne $EmptyGroupIdValue) {
                Write-Host "INFO: Cleaned GroupId from '$EmptyGroupIdValue' to '$cleanedEmptyGroupIdValue'."
            }
        }
        Write-Warning "Included $($emptyGroupIdRows.Count) row(s) with empty GroupId values using '$cleanedEmptyGroupIdValue' as the GroupId. Use -EmptyGroupIdValue to customize this GroupId."
    }
    else {
        $subnet_mapping = $subnet_mapping.Where({-not [string]::IsNullOrWhiteSpace($_.GroupId)})
        Write-Warning "Excluded $($emptyGroupIdRows.Count) row(s) with empty GroupId values. Use the -IncludeEmptyGroupIds switch to include them."
    }
}

if ($RemoveIPv6) {
    $subnet_mapping = $subnet_mapping.Where({$_.Subnets -notmatch "\d*:"})
}
else {
    if ($subnet_mapping.Where({$_.Subnets -match "\d*:"})) {
        Write-Warning "There are rows with IPv6 addresses in the Subnets column. Use the -RemoveIPv6 switch to remove these rows."
    }
}

$vpnGroupIdRows = @($subnet_mapping | Where-Object {$_.GroupId -match 'VPN'})
if ($vpnGroupIdRows.Count -gt 0) {
    if ($DisableP2PForVpnGroupIds) {
        foreach ($row in $vpnGroupIdRows) {
            $row.P2P = 'p2p-off'
        }
    }
    else {
        Write-Warning "Found $($vpnGroupIdRows.Count) row(s) whose GroupId contains VPN. Use -DisableP2PForVpnGroupIds to set these rows to p2p-off."
    }
}

foreach ($group in ($subnet_mapping | Group-Object -Property GroupId)) {
    if (@($group.Group.P2P | Select-Object -Unique).Count -gt 1) {
        Write-Warning "GroupId '$($group.Name)' has conflicting p2p-on and p2p-off settings. All rows with the same GroupId should use the same P2P setting."
    }
}

if ($subnet_mapping.Where({$_.Country.Length -notin @(0,2)})) {
    Write-Warning "There are rows with invalid Country values. Use the -CountryCodesMapping parameter to provide a hashmap of map country names to their corresponding two-letter ISO country codes."
}

if (-not $OutFilePath) {
    return $subnet_mapping
}

if ($OutFilePath -notmatch "\.csv$") {
    $OutFilePath += ".csv"
}

# Getting around PowerShell's issues converting to CSV with quotes.
$csv_data = if ($PSVersionTable.PSVersion.Major -lt 6) {
    $subnet_mapping | ConvertTo-Csv -NoTypeInformation -ErrorAction Stop
}
else {
    $subnet_mapping | ConvertTo-Csv -ErrorAction Stop
}
Set-Content -Value ($csv_data -replace '\\""', '\"') -Path $OutFilePath