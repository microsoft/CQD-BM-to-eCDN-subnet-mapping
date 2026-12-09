# Project

Use this script to convert a Microsoft CQD building mapping exported file (TSV, CSV, etc.) to a Microsoft eCDN management console supported subnet mapping format.

## Project files

- Convert-BuildingMappingToEcdnSubnetMapping.ps1
- country_codes.ps1

## Usage

``` PowerShell
.\Convert-BuildingMappingToEcdnSubnetMapping.ps1 .\cqd_file-original.tsv -CountryCodesMapping (.\country_codes.ps1) -OutFilePath .\subnet-mapping.csv
```

Where `cqd_file-original.tsv` is your exported building mapping file, and `subnet-mapping.csv` is the Microsoft eCDN compatible subnet mapping file.

The source BM file is read only. Omitting `-OutFilePath` returns objects to the PowerShell pipeline instead of writing a CSV file. Use a different output path from the source file.

### Input format

Headerless CQD exports use this column order. Keep empty fields in place so later values stay in the correct columns:

```text
NetworkIP,NetworkName,NtworkRange,BuildingName,OwnershipType,BuildingType,BuildingOfficeType,City,ZipCode,Country,State,Region,InsideCorp,ExpressRoute,VPN
```

Country is column 10, State is column 11, Region is column 12, and VPN is column 15.

Files with headers can use reordered columns. Header detection is case-insensitive and requires `NetworkIP`, `NetworkName`, `NtworkRange`, `BuildingName`, `InsideCorp`, and `ExpressRoute`. Note the spelling `NtworkRange`: this is the name currently expected by the script for the network prefix length. Recognized incomplete headers and generic `Column1,Column2,...` headers are rejected.

The delimiter is auto-detected from the first line. Use `-Delimiter` to specify a comma, tab, semicolon, colon, or pipe explicitly.

### Output and cleanup

The output columns are `GroupId,Subnets,P2P,WAN,Label,Country,City`:

| Output | Source or behavior |
| --- | --- |
| GroupId | NetworkName, with quotes, backslashes, literal `\n`/`\r`/`\t` sequences, and whitespace runs replaced with a single space, then trimmed |
| Subnets | NetworkIP/prefix length, with literal `\uFEFF` sequences and actual U+FEFF characters removed |
| P2P | `p2p-off` when the BM VPN flag is `true`, `yes`, `on`, or `1` (case-insensitive); otherwise `p2p-on`, unless overridden by the switch below |
| WAN | Always `wan-off` |
| Label | BuildingName |
| Country | Country, translated through `-CountryCodesMapping` when a matching name exists; otherwise passed through |
| City | City |

Cleanup changes are displayed as `INFO:` messages. Empty GroupIds after cleanup are excluded by default. Country mappings do not populate an empty Country unless the Region fallback is enabled.

### Optional behavior

| Parameter or switch | Behavior |
| --- | --- |
| `-IncludeEmptyGroupIds` | Retains rows with empty GroupIds, assigning `-- NO NAME--` by default |
| `-EmptyGroupIdValue 'Unassigned'` | Customizes that placeholder when used with `-IncludeEmptyGroupIds`; the value undergoes the same cleanup and must remain nonempty |
| `-UseRegionAsCountryFallback` | Uses Region only when Country is empty or whitespace and Region matches a key or value in the supplied country mapping; matching ignores case and surrounding Region whitespace |
| `-RemoveIPv6` | Excludes IPv6 subnets |
| `-DisableP2PForVpnGroupIds` | Sets `p2p-off` for rows whose final cleaned GroupId contains `VPN`, case-insensitively; Label text is not checked |

For example:

```PowerShell
.\Convert-BuildingMappingToEcdnSubnetMapping.ps1 -BMFilePath .\building-mapping.csv -OutFilePath .\subnet-mapping.csv -CountryCodesMapping (.\country_codes.ps1) -UseRegionAsCountryFallback -IncludeEmptyGroupIds -EmptyGroupIdValue 'Unassigned' -DisableP2PForVpnGroupIds
```

The script warns about included/excluded empty GroupIds, retained IPv6 subnets, nonempty Country values whose length is not two, and Region fallback use. Without the relevant switches, it suggests the Region fallback when eligible rows exist and the VPN GroupId override when GroupIds contain `VPN`.

After cleanup, filtering, and the optional VPN override, it also warns when rows sharing a GroupId have conflicting `p2p-on` and `p2p-off` values. This check is case-insensitive, reports conflicts without resolving them, and does not stop CSV creation. Review these warnings before importing the output into eCDN.

## Contributing

This project welcomes contributions and suggestions.  Most contributions require you to agree to a Contributor License Agreement (CLA) declaring that you have the right to, and actually do, grant us the rights to use your contribution. For details, visit https://cla.opensource.microsoft.com.

When you submit a pull request, a CLA bot will automatically determine whether you need to provide a CLA and decorate the PR appropriately (e.g., status check, comment). Simply follow the instructions provided by the bot. You will only need to do this once across all repos using our CLA.

This project has adopted the [Microsoft Open Source Code of Conduct](https://opensource.microsoft.com/codeofconduct/). For more information see the [Code of Conduct FAQ](https://opensource.microsoft.com/codeofconduct/faq/) or contact [opencode@microsoft.com](mailto:opencode@microsoft.com) with any additional questions or comments.

## Trademarks

This project may contain trademarks or logos for projects, products, or services. Authorized use of Microsoft trademarks or logos is subject to and must follow [Microsoft's Trademark & Brand Guidelines](https://www.microsoft.com/legal/intellectualproperty/trademarks/usage/general). Use of Microsoft trademarks or logos in modified versions of this project must not cause confusion or imply Microsoft sponsorship. Any use of third-party trademarks or logos are subject to those third-party's policies.
