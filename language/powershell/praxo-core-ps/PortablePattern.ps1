function ConvertTo-PraxoPatternEscape {
    param([string]$Pattern, [int]$Index, [bool]$InClass)
    if ($Index + 1 -ge $Pattern.Length) {
        throw [System.ArgumentException]::new('trailing backslash')
    }
    $next = $Pattern[$Index + 1]
    $wordChars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_'
    $spaceChars = ' ' + [char]9 + [char]10 + [char]12 + [char]13
    switch -CaseSensitive ($next) {
        'd' {
            return @{
                Text = $(if ($InClass) { '0-9' } else { '[0-9]' })
                Next = $Index + 2
                Charset = (New-PraxoPatternCharSetPredicate '0123456789' $false)
                Code = -1
            }
        }
        'D' {
            if ($InClass) {
                throw [System.ArgumentException]::new('unsupported negated shorthand inside class')
            }
            return @{
                Text = '[^0-9]'
                Next = $Index + 2
                Charset = (New-PraxoPatternCharSetPredicate '0123456789' $true)
                Code = -1
            }
        }
        'w' {
            return @{
                Text = $(if ($InClass) { 'A-Za-z0-9_' } else { '[A-Za-z0-9_]' })
                Next = $Index + 2
                Charset = (New-PraxoPatternCharSetPredicate $wordChars $false)
                Code = -1
            }
        }
        'W' {
            if ($InClass) {
                throw [System.ArgumentException]::new('unsupported negated shorthand inside class')
            }
            return @{
                Text = '[^A-Za-z0-9_]'
                Next = $Index + 2
                Charset = (New-PraxoPatternCharSetPredicate $wordChars $true)
                Code = -1
            }
        }
        's' {
            return @{
                Text = $(if ($InClass) { ' \t\n\f\r' } else { '[ \t\n\f\r]' })
                Next = $Index + 2
                Charset = (New-PraxoPatternCharSetPredicate $spaceChars $false)
                Code = -1
            }
        }
        'S' {
            if ($InClass) {
                throw [System.ArgumentException]::new('unsupported negated shorthand inside class')
            }
            return @{
                Text = '[^ \t\n\f\r]'
                Next = $Index + 2
                Charset = (New-PraxoPatternCharSetPredicate $spaceChars $true)
                Code = -1
            }
        }
        { $_ -eq 'b' -or $_ -eq 'B' } {
            if ($InClass) {
                throw [System.ArgumentException]::new('unsupported word boundary inside character class')
            }
            $boundary = if ($next -ceq 'b') {
                '(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))'
            } else {
                '(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))'
            }
            return @{
                Text = $boundary
                Next = $Index + 2
                Charset = (New-PraxoPatternCharSetEmpty)
                Code = -1
            }
        }
        'n' {
            return @{ Text = '\n'; Next = $Index + 2; Charset = (New-PraxoPatternCharSetSingle 10); Code = 10 }
        }
        'r' {
            return @{ Text = '\r'; Next = $Index + 2; Charset = (New-PraxoPatternCharSetSingle 13); Code = 13 }
        }
        't' {
            return @{ Text = '\t'; Next = $Index + 2; Charset = (New-PraxoPatternCharSetSingle 9); Code = 9 }
        }
        'f' {
            return @{ Text = '\f'; Next = $Index + 2; Charset = (New-PraxoPatternCharSetSingle 12); Code = 12 }
        }
        'x' {
            if ($Index + 4 -gt $Pattern.Length) {
                throw [System.ArgumentException]::new('invalid hex escape')
            }
            $hex = $Pattern.Substring($Index + 2, 2)
            foreach ($digit in $hex.ToCharArray()) {
                if (-not [System.Uri]::IsHexDigit($digit)) {
                    throw [System.ArgumentException]::new('invalid hex escape')
                }
            }
            $value = [Convert]::ToInt32($hex, 16)
            return @{ Text = ('\x' + $hex); Next = $Index + 4; Charset = (New-PraxoPatternCharSetSingle $value); Code = $value }
        }
        default {
            if ([char]::IsLetterOrDigit($next) -or $next -eq '_') {
                throw [System.ArgumentException]::new("unsupported regex escape \$next")
            }
            if ($InClass) {
                if ('[]\^-'.IndexOf($next) -ge 0) {
                    return @{ Text = ('\' + $next); Next = $Index + 2; Charset = (New-PraxoPatternCharSetSingle ([int]$next)); Code = [int]$next }
                }
                return @{ Text = [string]$next; Next = $Index + 2; Charset = (New-PraxoPatternCharSetSingle ([int]$next)); Code = [int]$next }
            }
            if ('.[]{}()*+?^$|\'.IndexOf($next) -ge 0) {
                return @{ Text = ('\' + $next); Next = $Index + 2; Charset = (New-PraxoPatternCharSetSingle ([int]$next)); Code = [int]$next }
            }
            return @{ Text = [string]$next; Next = $Index + 2; Charset = (New-PraxoPatternCharSetSingle ([int]$next)); Code = [int]$next }
        }
    }
}

function ConvertTo-PraxoPatternClass {
    param([string]$Pattern, [int]$Start)
    $output = [System.Text.StringBuilder]::new()
    [void]$output.Append('[')
    $index = $Start + 1
    $negated = $index -lt $Pattern.Length -and $Pattern[$index] -eq '^'
    if ($negated) {
        [void]$output.Append('^')
        $index += 1
    }
    $content = $false
    $accumulated = New-PraxoPatternCharSetEmpty
    $previous = $null
    while ($index -lt $Pattern.Length) {
        $ch = $Pattern[$index]
        if ($ch -eq ']') {
            if (-not $content) {
                throw [System.ArgumentException]::new("empty character class or unescaped ']'")
            }
            [void]$output.Append(']')
            if ($negated) {
                for ($code = 0; $code -lt 256; $code++) {
                    $accumulated.Bits[$code] = -not $accumulated.Bits[$code]
                }
                $accumulated.NonAscii = $true
            }
            return @{ Text = $output.ToString(); Next = $index + 1; Charset = $accumulated; Code = -1 }
        }
        if ($ch -eq '-' -and $null -ne $previous -and $index + 1 -lt $Pattern.Length -and $Pattern[$index + 1] -ne ']') {
            $nextCh = $Pattern[$index + 1]
            if ($nextCh -eq '\') {
                $highAtom = ConvertTo-PraxoPatternEscape $Pattern ($index + 1) $true
                $high = [int]$highAtom.Code
                $highText = [string]$highAtom.Text
                $index = [int]$highAtom.Next
            } else {
                $high = [int][char]$nextCh
                $highText = [string]$nextCh
                $index += 2
            }
            $low = [int]$previous.Code
            if ($low -lt 0 -or $high -lt 0) {
                throw [System.ArgumentException]::new('unsupported character class range')
            }
            if ($high -lt $low) {
                throw [System.ArgumentException]::new('invalid character class range')
            }
            [void]$output.Append('-').Append($highText)
            Add-PraxoPatternCharSetRange $accumulated $low $high
            $previous = $null
            $content = $true
            continue
        }
        if ($ch -eq '\') {
            $atom = ConvertTo-PraxoPatternEscape $Pattern $index $true
            [void]$output.Append([string]$atom.Text)
            $index = [int]$atom.Next
        } elseif ($ch -eq '[') {
            [void]$output.Append('\[')
            $atom = @{ Text = '\['; Next = $index + 1; Charset = (New-PraxoPatternCharSetSingle ([int][char]'[')); Code = [int][char]'[' }
            $index += 1
        } else {
            [void]$output.Append($ch)
            $atom = @{ Text = [string]$ch; Next = $index + 1; Charset = (New-PraxoPatternCharSetSingle ([int][char]$ch)); Code = [int][char]$ch }
            $index += 1
        }
        Add-PraxoPatternCharSetUnion $accumulated $atom.Charset
        $previous = $atom
        $content = $true
    }
    throw [System.ArgumentException]::new('unterminated character class')
}

function ConvertTo-PraxoPatternQuantifier {
    param([string]$Pattern, [int]$Index)
    $cursor = $Index + 1
    $startMin = $cursor
    while ($cursor -lt $Pattern.Length -and $Pattern[$cursor] -ge '0' -and $Pattern[$cursor] -le '9') {
        $cursor += 1
    }
    if ($cursor -eq $startMin) {
        throw [System.ArgumentException]::new("invalid '{' quantifier")
    }
    [long]$minimum = 0
    if (-not [long]::TryParse($Pattern.Substring($startMin, $cursor - $startMin), [ref]$minimum)) {
        throw [System.ArgumentException]::new('invalid repeat count')
    }
    [long]$maximum = $minimum
    $hasMaximum = $true
    if ($cursor -lt $Pattern.Length -and $Pattern[$cursor] -eq ',') {
        $cursor += 1
        $startMax = $cursor
        while ($cursor -lt $Pattern.Length -and $Pattern[$cursor] -ge '0' -and $Pattern[$cursor] -le '9') {
            $cursor += 1
        }
        if ($cursor -gt $startMax) {
            if (-not [long]::TryParse($Pattern.Substring($startMax, $cursor - $startMax), [ref]$maximum)) {
                throw [System.ArgumentException]::new('invalid repeat count')
            }
        } else {
            $hasMaximum = $false
        }
    }
    if ($cursor -ge $Pattern.Length -or $Pattern[$cursor] -ne '}') {
        throw [System.ArgumentException]::new("unterminated '{' quantifier")
    }
    if ($minimum -gt 1000 -or ($hasMaximum -and $maximum -gt 1000)) {
        throw [System.ArgumentException]::new('repeat count exceeds 1000')
    }
    if ($hasMaximum -and $maximum -lt $minimum) {
        throw [System.ArgumentException]::new('invalid repeat range')
    }
    return @{
        Text = $Pattern.Substring($Index, $cursor + 1 - $Index)
        Next = $cursor + 1
        Minimum = $minimum
        Maximum = $maximum
        HasMaximum = $hasMaximum
    }
}

function ConvertTo-PraxoTranslatedPattern {
    param([string]$Pattern)
    $output = [System.Text.StringBuilder]::new()
    $stack = [System.Collections.Generic.List[object]]::new()
    $stack.Add((New-PraxoPatternGroupState))
    $lastAtom = $null
    $index = 0
    while ($index -lt $Pattern.Length) {
        $ch = $Pattern[$index]
        if ($ch -eq '\') {
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            $escapedNext = $Pattern[$index + 1]
            $escaped = ConvertTo-PraxoPatternEscape $Pattern $index $false
            [void]$output.Append([string]$escaped.Text)
            $index = [int]$escaped.Next
            $atom = New-PraxoPatternLiteralAtom $escaped.Charset ([int]$escaped.Code)
            if ($escapedNext -ceq 'b' -or $escapedNext -ceq 'B') {
                $atom.Nullable = $true
            }
            $lastAtom = $atom
        } elseif ($ch -eq '[') {
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            $translated = ConvertTo-PraxoPatternClass $Pattern $index
            [void]$output.Append([string]$translated.Text)
            $index = [int]$translated.Next
            $lastAtom = New-PraxoPatternLiteralAtom $translated.Charset -1
        } elseif ($ch -eq '(') {
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            if ($stack.Count -ge 32) {
                throw [System.ArgumentException]::new('group nesting exceeds 32')
            }
            if ($Pattern.Substring($index).StartsWith('(?:', [System.StringComparison]::Ordinal)) {
                [void]$output.Append('(?:')
                $index += 3
            } elseif ($index + 1 -lt $Pattern.Length -and $Pattern[$index + 1] -eq '?') {
                throw [System.ArgumentException]::new("unsupported regex syntax: '(?' construct")
            } else {
                [void]$output.Append('(')
                $index += 1
            }
            $stack.Add((New-PraxoPatternGroupState))
        } elseif ($ch -eq ')') {
            if ($stack.Count -eq 1) {
                throw [System.ArgumentException]::new("unbalanced ')'")
            }
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            $finished = Complete-PraxoPatternGroup $stack[$stack.Count - 1]
            $stack.RemoveAt($stack.Count - 1)
            [void]$output.Append(')')
            $index += 1
            $lastAtom = $finished
        } elseif ($ch -eq '|') {
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            $group = $stack[$stack.Count - 1]
            Complete-PraxoPatternBranch $group
            $group.HasAlternation = $true
            if ($group.Nullable) {
                $group.Ambiguous = $true
            }
            $group.BranchFirst = New-PraxoPatternCharSetEmpty
            $group.Nullable = $true
            $group.Active = New-PraxoPatternCharSetEmpty
            $group.OverlapCount = 0
            [void]$output.Append('|')
            $index += 1
        } elseif ($ch -eq '*' -or $ch -eq '+' -or $ch -eq '?') {
            if ($null -eq $lastAtom) {
                throw [System.ArgumentException]::new('quantifier has no target')
            }
            [void]$output.Append($ch)
            $index += 1
            if ($index -lt $Pattern.Length -and $Pattern[$index] -eq '?') {
                [void]$output.Append('?')
                $index += 1
            } elseif ($index -lt $Pattern.Length -and $Pattern[$index] -eq '+') {
                throw [System.ArgumentException]::new('possessive quantifiers are unsupported')
            }
            if ($ch -eq '?') {
                $lastAtom.Nullable = $true
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
            } else {
                $nullable = $ch -eq '*'
                Add-PraxoPatternGroupVariable $stack[$stack.Count - 1] $lastAtom $nullable
            }
            $lastAtom = $null
        } elseif ($ch -eq '{') {
            if ($null -eq $lastAtom) {
                throw [System.ArgumentException]::new('quantifier has no target')
            }
            $quantifier = ConvertTo-PraxoPatternQuantifier $Pattern $index
            [void]$output.Append([string]$quantifier.Text)
            $index = [int]$quantifier.Next
            if ($index -lt $Pattern.Length -and $Pattern[$index] -eq '?') {
                [void]$output.Append('?')
                $index += 1
            } elseif ($index -lt $Pattern.Length -and $Pattern[$index] -eq '+') {
                throw [System.ArgumentException]::new('possessive quantifiers are unsupported')
            }
            if ($quantifier.HasMaximum -and $quantifier.Maximum -le 1) {
                if ($quantifier.Minimum -eq 0) {
                    $lastAtom.Nullable = $true
                }
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
            } else {
                $nullable = $quantifier.Minimum -eq 0
                Add-PraxoPatternGroupVariable $stack[$stack.Count - 1] $lastAtom $nullable
            }
            $lastAtom = $null
        } elseif ($ch -eq '^') {
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            [void]$output.Append('^')
            $index += 1
        } elseif ($ch -eq '$') {
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            [void]$output.Append('\z')
            $index += 1
        } elseif ($ch -eq '.') {
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            [void]$output.Append('(?:[^\n\uD800-\uDFFF]|[\uD800-\uDBFF][\uDC00-\uDFFF])')
            $index += 1
            $lastAtom = New-PraxoPatternLiteralAtom (New-PraxoPatternCharSetDot) -1
        } elseif ($ch -eq ']') {
            throw [System.ArgumentException]::new("unmatched ']'")
        } else {
            if ($null -ne $lastAtom) {
                Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
                $lastAtom = $null
            }
            [void]$output.Append($ch)
            $index += 1
            $lastAtom = New-PraxoPatternLiteralAtom (New-PraxoPatternCharSetSingle ([int][char]$ch)) ([int][char]$ch)
        }
    }
    if ($null -ne $lastAtom) {
        Add-PraxoPatternGroupUnquantified $stack[$stack.Count - 1] $lastAtom
        $lastAtom = $null
    }
    if ($stack.Count -ne 1) {
        throw [System.ArgumentException]::new("unbalanced '('")
    }
    return $output.ToString()
}

function Test-PraxoPortablePatternMatch {
    param([string]$Pattern, [string]$Text)
    try {
        $translated = ConvertTo-PraxoTranslatedPattern $Pattern
        $regex = [System.Text.RegularExpressions.Regex]::new(
            $translated,
            [System.Text.RegularExpressions.RegexOptions]::None
        )
        return @{ Valid = $true; Matched = $regex.IsMatch($Text); Message = '' }
    } catch {
        $error = $_.Exception.GetBaseException()
        return @{ Valid = $false; Matched = $false; Message = $error.Message }
    }
}
