function Update-PraxoPatternSchemaSanitizer {
    param($Node, [int]$Depth)
    if ($Depth -gt 64) {
        throw [System.ArgumentException]::new('schema nesting exceeds capacity')
    }
    if ($Node -isnot [System.Text.Json.Nodes.JsonObject]) {
        return
    }
    if ($Node.ContainsKey('pattern')) {
        $patternNode = $Node['pattern']
        if ($patternNode -is [System.Text.Json.Nodes.JsonValue] -and
            $patternNode.GetValueKind() -eq [System.Text.Json.JsonValueKind]::String) {
            $Node['pattern'] = [System.Text.Json.Nodes.JsonValue]::Create('(')
        }
    }
    $properties = $Node['properties']
    if ($properties -is [System.Text.Json.Nodes.JsonObject]) {
        $keys = @()
        foreach ($pair in $properties) {
            $keys += $pair.Key
        }
        foreach ($key in $keys) {
            $child = $properties[$key]
            if ($child -is [System.Text.Json.Nodes.JsonObject]) {
                Update-PraxoPatternSchemaSanitizer $child ($Depth + 1)
            }
        }
    }
    $items = $Node['items']
    if ($items -is [System.Text.Json.Nodes.JsonObject]) {
        Update-PraxoPatternSchemaSanitizer $items ($Depth + 1)
    }
}

function Get-PraxoPatternSanitizedSchema {
    param($Schema)
    if ($Schema -isnot [System.Text.Json.Nodes.JsonObject]) {
        return ,$Schema
    }
    $copy = $Schema.DeepClone()
    Update-PraxoPatternSchemaSanitizer $copy 0
    return ,$copy
}

function Get-PraxoPatternResults {
    param($Schema, $Data, [string]$Path, $Results)
    if ($Schema -isnot [System.Text.Json.Nodes.JsonObject]) {
        return
    }
    $kind = ''
    if ($Schema.ContainsKey('type')) {
        $typeNode = $Schema['type']
        if ($typeNode -is [System.Text.Json.Nodes.JsonValue] -and
            $typeNode.GetValueKind() -eq [System.Text.Json.JsonValueKind]::String) {
            $kind = $typeNode.GetValue[string]()
        }
    }
    if ($null -eq $Data) {
        return
    }
    if ($kind -eq 'object') {
        if ($Data -isnot [System.Text.Json.Nodes.JsonObject]) {
            return
        }
        $properties = $Schema['properties']
        if ($properties -is [System.Text.Json.Nodes.JsonObject]) {
            foreach ($pair in $properties) {
                $key = $pair.Key
                if (-not $Data.ContainsKey($key)) {
                    continue
                }
                $child = $pair.Value
                if ($child -is [System.Text.Json.Nodes.JsonObject]) {
                    Get-PraxoPatternResults $child $Data[$key] "$Path.$key" $Results
                }
            }
        }
        return
    }
    if ($kind -eq 'array') {
        if ($Data -isnot [System.Text.Json.Nodes.JsonArray]) {
            return
        }
        $items = $Schema['items']
        if ($items -is [System.Text.Json.Nodes.JsonObject]) {
            for ($index = 0; $index -lt $Data.Count; $index++) {
                Get-PraxoPatternResults $items $Data[$index] "$Path[$index]" $Results
            }
        }
        return
    }
    if ($kind -eq 'string') {
        if ($Data -isnot [System.Text.Json.Nodes.JsonValue] -or
            $Data.GetValueKind() -ne [System.Text.Json.JsonValueKind]::String) {
            return
        }
        if (-not $Schema.ContainsKey('pattern')) {
            return
        }
        $patternNode = $Schema['pattern']
        if ($patternNode -is [System.Text.Json.Nodes.JsonValue] -and
            $patternNode.GetValueKind() -eq [System.Text.Json.JsonValueKind]::String) {
            $pattern = $patternNode.GetValue[string]()
            $text = $Data.GetValue[string]()
            $Results[$Path] = @{
                Pattern = $pattern
                Outcome = (Test-PraxoPortablePatternMatch $pattern $text)
            }
        }
    }
}

function ConvertTo-PraxoJsonNode {
    param($Value)
    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [System.Text.Json.Nodes.JsonNode]) {
        return ,$Value
    }
    if ($Value -is [string] -or $Value -is [char]) {
        return ,[System.Text.Json.Nodes.JsonValue]::Create([string]$Value)
    }
    if ($Value -is [bool]) {
        return ,[System.Text.Json.Nodes.JsonValue]::Create([bool]$Value)
    }
    if ($Value -is [byte] -or $Value -is [sbyte] -or $Value -is [int16] -or
        $Value -is [uint16] -or $Value -is [int32] -or $Value -is [uint32] -or
        $Value -is [int64] -or $Value -is [uint64] -or $Value -is [single] -or
        $Value -is [double] -or $Value -is [decimal]) {
        return ,[System.Text.Json.Nodes.JsonValue]::Create([double]$Value)
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $object = [System.Text.Json.Nodes.JsonObject]::new()
        foreach ($key in $Value.Keys) {
            $object[[string]$key] = ConvertTo-PraxoJsonNode $Value[$key]
        }
        return ,$object
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $array = [System.Text.Json.Nodes.JsonArray]::new()
        foreach ($item in $Value) {
            $array.Add((ConvertTo-PraxoJsonNode $item))
        }
        return ,$array
    }
    return ,$Value
}

function Invoke-PraxoJsonSchemaValidation {
    param($Schema, $Data)
    Import-PraxoCoreAssembly
    $Data = ConvertTo-PraxoJsonNode $Data
    $sanitized = Get-PraxoPatternSanitizedSchema $Schema
    $errors = [Praxo.Core.JsonSchema]::Validate($sanitized, $Data)
    $results = @{}
    if ($Schema -is [System.Text.Json.Nodes.JsonObject]) {
        Get-PraxoPatternResults $Schema $Data '$' $results
    }
    if ($results.Count -eq 0) {
        return $errors
    }
    $combined = [System.Collections.Generic.List[Praxo.Core.ValidationError]]::new()
    foreach ($error in $errors) {
        if ($results.ContainsKey($error.Path) -and
            $error.Message.StartsWith("invalid pattern '('", [System.StringComparison]::Ordinal)) {
            $entry = $results[$error.Path]
            if ($entry.Outcome.Valid) {
                if (-not $entry.Outcome.Matched) {
                    $combined.Add([Praxo.Core.ValidationError]::new(
                        $error.Path,
                        "pattern '$($entry.Pattern)' not matched"
                    ))
                }
            } else {
                $combined.Add([Praxo.Core.ValidationError]::new(
                    $error.Path,
                    "invalid pattern '$($entry.Pattern)': $($entry.Outcome.Message)"
                ))
            }
        } else {
            $combined.Add($error)
        }
    }
    return $combined
}
