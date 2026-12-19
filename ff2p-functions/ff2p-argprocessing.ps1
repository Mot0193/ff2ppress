function Repair-SplitColonTokens {
    param([string[]]$Tokens)

    $fixed = [System.Collections.Generic.List[string]]::new()

    $i = 0
    while ($i -lt $Tokens.Count) {
        $tok = $Tokens[$i]
        
        if ($tok -match '^-[\w]+:$' -and ($i + 1) -lt $Tokens.Count) {
            $fixed.Add($tok + $Tokens[$i + 1])
            $i += 2
        } else {
            $fixed.Add($tok)
            $i += 1
        }
    }
    return $fixed.ToArray()
}

function Convert-MergeableAliases {
    param(
        [Parameter(Mandatory)]
        [System.Collections.Generic.List[string]]$ArgList,
        [Parameter(Mandatory)]
        [hashtable]$AliasMap
    )

    for ($i = 0; $i -lt $ArgList.Count; $i++) {
        if ($AliasMap.ContainsKey($ArgList[$i])) {
            $ArgList[$i] = $AliasMap[$ArgList[$i]]
        }
    }
}

function Merge-FfmpegDuplicateArgs {
    param(
        [Parameter(Mandatory)]
        [System.Collections.Generic.List[string]]$ArgList,
        [Parameter(Mandatory)]
        [string[]]$MergeableArgs,
        [string[]]$Separator = ","
    )

    $MergedArgList = [System.Collections.Generic.List[string]]::new()

    $FoundMergeableArgs = @{}

    for ($i = 0; $i -lt $ArgList.Count; $i++) {

        if ($MergeableArgs -contains $ArgList[$i]){

            if ($FoundMergeableArgs.ContainsKey($ArgList[$i])){
                $FoundMergeableArgs[$ArgList[$i]] += $ArgList[$i+1]
            }
            else {
                $FoundMergeableArgs.Add($ArgList[$i], @($ArgList[$i+1]))
            }
        }
    }

    $EmittedArg = @{}
    for ($i = 0; $i -lt $ArgList.Count; $i++) {

        if ($MergeableArgs -contains $ArgList[$i]){
            if (-not $EmittedArg.ContainsKey($ArgList[$i])) {
                $MergedArgList.Add($ArgList[$i])
                $MergedArgList.Add(($FoundMergeableArgs[$ArgList[$i]] -join "$Separator"))
                $EmittedArg[$ArgList[$i]] = $true
            }
            $i++
        }
        else {
            $MergedArgList.Add($ArgList[$i])
        }
    }

    $ArgList.Clear()
    $ArgList.AddRange($MergedArgList)
}