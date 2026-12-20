function New-PraxoPatternCharSetEmpty {
    return @{ Bits = [bool[]]::new(256); NonAscii = $false }
}

function Copy-PraxoPatternCharSet {
    param($Set)
    $copy = @{ Bits = [bool[]]::new(256); NonAscii = [bool]$Set.NonAscii }
    [Array]::Copy($Set.Bits, $copy.Bits, 256)
    return $copy
}

function New-PraxoPatternCharSetSingle {
    param([int]$Code)
    $set = New-PraxoPatternCharSetEmpty
    if ($Code -ge 0 -and $Code -lt 256) {
        $set.Bits[$Code] = $true
    } else {
        $set.NonAscii = $true
    }
    return $set
}

function New-PraxoPatternCharSetPredicate {
    param([string]$Chars, [bool]$Negated)
    $set = New-PraxoPatternCharSetEmpty
    foreach ($ch in $Chars.ToCharArray()) {
        $set.Bits[[int]$ch] = $true
    }
    if ($Negated) {
        for ($index = 0; $index -lt 256; $index++) {
            $set.Bits[$index] = -not $set.Bits[$index]
        }
        $set.NonAscii = $true
    }
    return $set
}

function New-PraxoPatternCharSetDot {
    $set = New-PraxoPatternCharSetEmpty
    for ($index = 0; $index -lt 256; $index++) {
        $set.Bits[$index] = $index -ne 10
    }
    $set.NonAscii = $true
    return $set
}

function Add-PraxoPatternCharSetUnion {
    param($Target, $Source)
    if ($Source.NonAscii) {
        $Target.NonAscii = $true
    }
    for ($index = 0; $index -lt 256; $index++) {
        if ($Source.Bits[$index]) {
            $Target.Bits[$index] = $true
        }
    }
}

function Test-PraxoPatternCharSetOverlap {
    param($Left, $Right)
    if ($Left.NonAscii -and $Right.NonAscii) {
        return $true
    }
    for ($index = 0; $index -lt 256; $index++) {
        if ($Left.Bits[$index] -and $Right.Bits[$index]) {
            return $true
        }
    }
    return $false
}

function Test-PraxoPatternCharSetEmpty {
    param($Set)
    if ($Set.NonAscii) {
        return $false
    }
    for ($index = 0; $index -lt 256; $index++) {
        if ($Set.Bits[$index]) {
            return $false
        }
    }
    return $true
}

function Add-PraxoPatternCharSetRange {
    param($Set, [int]$Low, [int]$High)
    if ($High -lt $Low) {
        throw [System.ArgumentException]::new('invalid character class range')
    }
    $limit = [Math]::Min($High, 255)
    for ($code = $Low; $code -le $limit; $code++) {
        if ($code -ge 0) {
            $Set.Bits[$code] = $true
        }
    }
    if ($High -ge 256) {
        $Set.NonAscii = $true
    }
}

function New-PraxoPatternGroupState {
    return @{
        First = New-PraxoPatternCharSetEmpty
        BranchFirst = New-PraxoPatternCharSetEmpty
        AllChars = New-PraxoPatternCharSetEmpty
        VariableChars = New-PraxoPatternCharSetEmpty
        Nullable = $true
        AnyNullable = $false
        HasAlternation = $false
        Ambiguous = $false
        HasVariable = $false
        InnerOverlap = $false
        Active = New-PraxoPatternCharSetEmpty
        OverlapCount = 0
    }
}

function Add-PraxoPatternBranchFirst {
    param($Group, $Chars)
    if (-not $Group.Nullable) {
        return
    }
    if ($Group.HasAlternation -and (Test-PraxoPatternCharSetOverlap $Group.First $Chars)) {
        $Group.Ambiguous = $true
    }
    Add-PraxoPatternCharSetUnion $Group.BranchFirst $Chars
}

function Complete-PraxoPatternBranch {
    param($Group)
    if ($Group.Nullable) {
        $Group.AnyNullable = $true
    }
    Add-PraxoPatternCharSetUnion $Group.First $Group.BranchFirst
}

function Add-PraxoPatternGroupUnquantified {
    param($Group, $Atom)
    Add-PraxoPatternBranchFirst $Group $Atom.First
    Add-PraxoPatternCharSetUnion $Group.AllChars $Atom.Charset
    if ($Atom.HasVariable) {
        $Group.HasVariable = $true
        if ($null -ne $Atom.VariableChars) {
            Add-PraxoPatternCharSetUnion $Group.VariableChars $Atom.VariableChars
        }
    }
    if ($null -ne $Atom.Active) {
        if (-not $Atom.Nullable -and -not (Test-PraxoPatternCharSetOverlap $Group.Active $Atom.First)) {
            $Group.Active = Copy-PraxoPatternCharSet $Atom.Active
            $Group.OverlapCount = $Atom.OverlapCount
        } elseif (Test-PraxoPatternCharSetOverlap $Group.Active $Atom.Active) {
            Add-PraxoPatternCharSetUnion $Group.Active $Atom.Active
            if ($Atom.OverlapCount -gt $Group.OverlapCount) {
                $Group.OverlapCount = $Atom.OverlapCount
            }
        } elseif (-not (Test-PraxoPatternCharSetEmpty $Atom.Active)) {
            $Group.Active = Copy-PraxoPatternCharSet $Atom.Active
            $Group.OverlapCount = $Atom.OverlapCount
        }
        if ($Group.OverlapCount -gt 3) {
            throw [System.ArgumentException]::new('excessive overlapping variable quantifiers')
        }
    } elseif (-not $Atom.Nullable -and -not (Test-PraxoPatternCharSetOverlap $Group.Active $Atom.First)) {
        $Group.Active = New-PraxoPatternCharSetEmpty
        $Group.OverlapCount = 0
    }
    $Group.Nullable = $Group.Nullable -and $Atom.Nullable
}

function Add-PraxoPatternGroupVariable {
    param($Group, $Atom, [bool]$Nullable)
    if ($Atom.Group) {
        if ($Atom.Nullable) {
            throw [System.ArgumentException]::new('quantified group can match empty')
        }
        if ($Atom.HasVariable -and $Atom.InnerOverlap) {
            throw [System.ArgumentException]::new('nested overlapping variable quantifiers are unsupported')
        }
        if ($Atom.Ambiguous) {
            throw [System.ArgumentException]::new('ambiguous quantified alternation is unsupported')
        }
    }
    $chars = if ($Atom.Group -and $Atom.HasVariable) { $Atom.First } else { $Atom.Charset }
    Add-PraxoPatternBranchFirst $Group $chars
    Add-PraxoPatternCharSetUnion $Group.AllChars $Atom.Charset
    $Group.HasVariable = $true
    Add-PraxoPatternCharSetUnion $Group.VariableChars $chars
    if ($Atom.Group -and $Atom.HasVariable) {
        Add-PraxoPatternCharSetUnion $Group.VariableChars $Atom.VariableChars
    }
    if ($Atom.Group -and $Atom.HasVariable -and -not (Test-PraxoPatternCharSetOverlap $Group.Active $chars)) {
        $Group.Active = New-PraxoPatternCharSetEmpty
        $Group.OverlapCount = 0
    }
    if (Test-PraxoPatternCharSetOverlap $Group.Active $chars) {
        Add-PraxoPatternCharSetUnion $Group.Active $chars
        $Group.OverlapCount += 1
    } else {
        $Group.Active = Copy-PraxoPatternCharSet $chars
        $Group.OverlapCount = 1
    }
    if ($Group.OverlapCount -gt 3) {
        throw [System.ArgumentException]::new('excessive overlapping variable quantifiers')
    }
    $Group.Nullable = $Group.Nullable -and $Nullable
}

function Complete-PraxoPatternGroup {
    param($Group)
    Complete-PraxoPatternBranch $Group
    $innerOverlap = $Group.InnerOverlap -or (Test-PraxoPatternCharSetOverlap $Group.VariableChars $Group.First)
    return @{
        Charset = $Group.AllChars
        First = $Group.First
        Nullable = $Group.AnyNullable
        HasVariable = $Group.HasVariable
        InnerOverlap = $innerOverlap
        Ambiguous = $Group.Ambiguous
        Active = (Copy-PraxoPatternCharSet $Group.Active)
        OverlapCount = $Group.OverlapCount
        Group = $true
        VariableChars = (Copy-PraxoPatternCharSet $Group.VariableChars)
    }
}

function New-PraxoPatternLiteralAtom {
    param($Charset, [int]$Code)
    $variableChars = New-PraxoPatternCharSetEmpty
    return @{
        Charset = $Charset
        First = $Charset
        Nullable = $false
        HasVariable = $false
        InnerOverlap = $false
        Ambiguous = $false
        Active = $null
        OverlapCount = 0
        Group = $false
        VariableChars = $variableChars
    }
}

