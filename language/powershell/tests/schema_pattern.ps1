$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1') -Force

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw "assertion failed: $Message"
    }
}

function ConvertTo-JsonString {
    param([string]$Value)
    [System.Text.Json.JsonSerializer]::Serialize(
        [string]$Value,
        [System.Text.Json.JsonSerializerOptions]::new()
    )
}

function New-JsonText {
    param([string]$Value)
    ConvertFrom-PraxoJson (ConvertTo-JsonString $Value)
}

function New-PatternSchema {
    param([string]$Pattern)
    ConvertFrom-PraxoJson ('{"type":"string","pattern":' + (ConvertTo-JsonString $Pattern) + '}')
}

function Test-PatternAccept {
    param([string]$Pattern, [string]$Value)
    $errors = @(Test-PraxoJsonSchema -Schema (New-PatternSchema $Pattern) -Data (New-JsonText $Value))
    Assert-True ($errors.Count -eq 0) "pattern '$Pattern' rejected '$Value': $(($errors | ForEach-Object Message) -join '; ')"
}

function Test-PatternReject {
    param([string]$Pattern, [string]$Value)
    $errors = @(Test-PraxoJsonSchema -Schema (New-PatternSchema $Pattern) -Data (New-JsonText $Value))
    Assert-True ($errors.Count -eq 1) "pattern '$Pattern' accept count for '$Value': $($errors.Count)"
    Assert-True ($errors[0].Path -eq '$') "pattern '$Pattern' mismatch path"
    Assert-True ($errors[0].Message -eq "pattern '$Pattern' not matched") "pattern '$Pattern' mismatch message: $($errors[0].Message)"
}

function Assert-InvalidPattern {
    param([string]$Pattern)
    $errors = @(Test-PraxoJsonSchema -Schema (New-PatternSchema $Pattern) -Data (New-JsonText 'aaaa'))
    Assert-True ($errors.Count -eq 1) "invalid pattern '$Pattern' error count: $($errors.Count)"
    Assert-True ($errors[0].Path -eq '$') "invalid pattern '$Pattern' path: $($errors[0].Path)"
    Assert-True ($errors[0].Message.StartsWith("invalid pattern '$Pattern'")) "invalid pattern '$Pattern' message: $($errors[0].Message)"
}

$parsedString = ConvertFrom-PraxoJson '"aaa"'
Assert-True ($parsedString -is [System.Text.Json.Nodes.JsonValue]) 'json string wrapper type'
Assert-True ($parsedString.GetValueKind() -eq [System.Text.Json.JsonValueKind]::String) 'json string wrapper kind'
$parsedNumber = ConvertFrom-PraxoJson '42'
Assert-True ($parsedNumber -is [System.Text.Json.Nodes.JsonValue]) 'json number wrapper type'
$parsedBoolean = ConvertFrom-PraxoJson 'true'
Assert-True ($parsedBoolean -is [System.Text.Json.Nodes.JsonValue]) 'json boolean wrapper type'
Assert-True ($null -eq (ConvertFrom-PraxoJson 'null')) 'json null wrapper'
Assert-True ((ConvertFrom-PraxoJson '{"a":1}') -is [System.Text.Json.Nodes.JsonObject]) 'json object wrapper type'
Assert-True ((ConvertFrom-PraxoJson '[1,2]') -is [System.Text.Json.Nodes.JsonArray]) 'json array wrapper type'
Assert-True (@(Test-PraxoJsonSchema -Schema (New-PatternSchema '^a+$') -Data (ConvertFrom-PraxoJson '"aaa"')).Count -eq 0) 'scalar json schema accept'
Assert-True (@(Test-PraxoJsonSchema -Schema (New-PatternSchema '^a+$') -Data (ConvertFrom-PraxoJson '"bbb"')).Count -eq 1) 'scalar json schema reject'
Assert-True (@(Test-PraxoJsonSchema -Schema (New-PatternSchema '^a+$') -Data 'aaa').Count -eq 0) 'native string schema accept'
$nativeErrors = @(Test-PraxoJsonSchema -Schema (New-PatternSchema '^a+$') -Data 'bbb')
Assert-True ($nativeErrors.Count -eq 1 -and $nativeErrors[0].Message -eq "pattern '^a+$' not matched") 'native string schema reject'
$nativeInteger = ConvertFrom-PraxoJson '{"type":"integer"}'
Assert-True (@(Test-PraxoJsonSchema -Schema $nativeInteger -Data 2).Count -eq 0) 'native integer accept'
Assert-True (@(Test-PraxoJsonSchema -Schema $nativeInteger -Data 2.5).Count -eq 1) 'native integer fraction reject'
$nativeBoolean = ConvertFrom-PraxoJson '{"type":"boolean"}'
Assert-True (@(Test-PraxoJsonSchema -Schema $nativeBoolean -Data $true).Count -eq 0) 'native boolean accept'
$nativeObjectSchema = ConvertFrom-PraxoJson '{"type":"object","properties":{"name":{"type":"string","pattern":"^[a-z]+$"}}}'
Assert-True (@(Test-PraxoJsonSchema -Schema $nativeObjectSchema -Data ([ordered]@{ name = 'bad' })).Count -eq 0) 'native dictionary schema accept'
$nativeObjectErrors = @(Test-PraxoJsonSchema -Schema $nativeObjectSchema -Data ([ordered]@{ name = 'Bad' }))
Assert-True ($nativeObjectErrors.Count -eq 1 -and $nativeObjectErrors[0].Path -eq '$.name') 'native dictionary pattern reject'

$validCases = @(
    @('^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$', 'user.name+tag@example.com'),
    @('^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$', '123e4567-e89b-12d3-a456-426614174000'),
    @('^\d{4}-\d{2}-\d{2}$', '2026-12-20'),
    @('^https?://[^\s]+$', 'https://example.com/a'),
    @('^v?\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$', 'v1.2.3-beta.1'),
    @('^(?:DEBUG|INFO|WARN|ERROR)$', 'WARN'),
    @('^[A-Za-z_][A-Za-z0-9_]*$', 'user_name'),
    @('^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$', 'com.example.echo.v1'),
    @('^[0-9]+\.[0-9]+\.[0-9]+$', '1.2.3'),
    @('^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$', '192.168.0.1'),
    @('^(?:ab|cd)+$', 'abcdab'),
    @('^(?:ab?)+$', 'abab'),
    @('^(?:ab+)+$', 'abbb'),
    @('^(ab+c)+$', 'abbcabc'),
    @('^(?:https?://)?[a-z0-9.-]+$', 'https://example.com'),
    @('^a+a+a+[^a]a+a+a+$', 'aaabaaa')
)
foreach ($case in $validCases) {
    Test-PatternAccept $case[0] $case[1]
}

$invalidCases = @(
    @('^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$', 'user@example'),
    @('^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$', '123e4567-e89b-12d3-a456-42661417400'),
    @('^\d{4}-\d{2}-\d{2}$', '2026-2-20'),
    @('^https?://[^\s]+$', 'https://example.com/a b'),
    @('^(?:DEBUG|INFO|WARN|ERROR)$', 'TRACE'),
    @('^[A-Za-z_][A-Za-z0-9_]*$', '1user'),
    @('^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$', '192.168.0'),
    @('^(?:ab|cd)+$', 'abce')
)
foreach ($case in $invalidCases) {
    Test-PatternReject $case[0] $case[1]
}

Test-PatternAccept '^a+$' 'aaa'
Test-PatternReject '^a+$' "aaa`n"
Test-PatternReject '^a+$' 'baaa'
Test-PatternReject '^a+$' 'aaab'
Test-PatternReject 'a$' ("a" + [char]10)
Test-PatternAccept '^a\.b$' 'a.b'
Test-PatternReject '^a\.b$' 'axb'

$emoji = [char]::ConvertFromUtf32(0x1F600)
Test-PatternAccept '^.$' $emoji
Test-PatternReject '^.$' ($emoji + $emoji)
Test-PatternReject '^.$' ([string][char]10)
Test-PatternAccept '^.$' ([string][char]13)
Test-PatternAccept '^..$' ($emoji + $emoji)

Test-PatternAccept '^(?:ab|cd)+$' 'abcdab'
Test-PatternReject '^(?:ab|cd)+$' 'abce'
Test-PatternAccept '^(a|b)+$' 'abba'
Test-PatternReject '^(a|b)+$' 'abbc'

Test-PatternAccept '^a+?b$' 'aaab'
Test-PatternAccept '^a*?b$' 'aaab'
Test-PatternAccept '^a{2,3}$' 'aa'
Test-PatternAccept '^a{2,3}$' 'aaa'
Test-PatternReject '^a{2,3}$' 'a'
Test-PatternReject '^a{2,3}$' 'aaaa'
Test-PatternAccept '^a{2,}$' 'aaa'
Test-PatternReject '^a{2,}$' 'a'
Test-PatternAccept '^a{0}$' ''
Test-PatternReject '^a{0}$' 'a'
Test-PatternAccept '^a{1,3}?$' 'aa'
Test-PatternAccept ('^a{1000}$') ('a' * 1000)
Test-PatternAccept (('(' * 31) + 'a' + (')' * 31)) 'a'

$arabicDigit = [string][char]0x0663
$accentedWord = [string][char]0x00E9
$nbsp = [string][char]0x00A0
$verticalTab = [string][char]11
$whitespace = -join @([char]32, [char]9, [char]10, [char]12, [char]13)
Test-PatternAccept '^\d+$' '123'
Test-PatternReject '^\d+$' $arabicDigit
Test-PatternAccept '^\w+$' 'abc_1'
Test-PatternReject '^\w+$' $accentedWord
Test-PatternAccept '^\s+$' $whitespace
Test-PatternReject '^\s+$' $nbsp
Test-PatternReject '^\s+$' $verticalTab
Test-PatternAccept '^\D+$' 'abc'
Test-PatternReject '^\D+$' '1'
Test-PatternAccept '^\W+$' '!@'
Test-PatternReject '^\W+$' 'a'
Test-PatternAccept '^\S+$' 'abc'
Test-PatternReject '^\S+$' ' '
Test-PatternAccept '^[\d]+$' '123'
Test-PatternReject '^[\d]+$' 'abc'
Test-PatternAccept '^[\w-]+$' 'abc-1'
Test-PatternReject '^[\w-]+$' 'a b'
Test-PatternAccept '^[\s]+$' $whitespace
Test-PatternReject '^[\s]+$' 'a'
Test-PatternAccept '^[^\n\r]+$' 'abc'
Test-PatternReject '^[^\n\r]+$' ("a" + [char]10 + 'b')

Test-PatternAccept '\bword\b' 'a word b'
Test-PatternReject '\bword\b' 'xword'
Test-PatternAccept '\Bcat\B' 'scatter'
Test-PatternReject '\Bcat\B' 'cat'

$escapedText = -join @([char]9, [char]10, [char]13, [char]12, 'A')
Test-PatternAccept '^\t\n\r\f\x41$' $escapedText
Test-PatternReject '^\t\n\r\f\x41$' (-join @([char]9, [char]10, [char]13, [char]12, 'B'))
Test-PatternAccept '^[\n\r\t\f\x41]+$' $escapedText
Test-PatternAccept '^[a-c\x41-\x43]+$' 'abcABC'
Test-PatternAccept '^[\]\-]+$' ']-'
Test-PatternAccept '^[\^\\]+$' '^\'

$greekStart = [char]0x03B1
$greekEnd = [char]0x03C9
$greekPattern = '^[' + $greekStart + '-' + $greekEnd + ']+$'
$greekValue = -join @($greekStart, [char]0x03B2, $greekEnd)
Test-PatternAccept $greekPattern $greekValue
Test-PatternReject $greekPattern ([string][char]0x0391)
$literalPattern = '^' + [char]0x4F60 + [char]0x597D + '+$'
Test-PatternAccept $literalPattern (-join @([char]0x4F60, [char]0x597D))
Test-PatternReject $literalPattern 'hello'

$pathological = @(
    '(a+)+$', '(a+)*', '(a*)*', '(a*)+', '((a+))+', '(a+b)+$', '(\w+\d)+$', '(?:\d{2}-\d{2})+$',
    '(a?)+', '(?:)+', '(?:a|)+$', '(a{0,2})+', '(?:a*b?)+',
    '(a|a)+$', '(a|aa)+$', '(?:ab|a)+$', '(?:\d|\w)+$', '(?:a|b|a)+$',
    'a+a+a+a+b', '^a+a+a+a+$', '\d+\d+\d+\d+', '^a+a+a+[^a]a+a+a+a+$',
    (('(' * 32) + 'a' + (')' * 32)),
    (('(' * 40) + 'a' + (')' * 40)),
    'a{1001}', 'a{2,1001}', 'a{0,1001}'
)
foreach ($pattern in $pathological) {
    Assert-InvalidPattern $pattern
}

$unsupported = @(
    'a(?=b)', 'a(?!b)', '(?<=a)b', '(?<!a)b',
    '(a)\1', '\1', '(a)\2', '\0', '\8',
    '(?i)a', '(?m)^a', '(?s).', '(?x)a',
    '(?<name>a)', "(?'name'a)", '(?P<name>a)',
    '[[:alpha:]]', '[[:digit:]]',
    '\p{L}', '\P{L}', '\A', 'a\z', 'a\Z',
    'a*+', 'a++', 'a?+', 'a{1}+', 'a{1,2}+',
    '\q', '\v', '\a', '\e', '\h', '\R', '\u0041', '\cA', '\x{41}', '\x4', '\xGG', 'a\',
    '(?:a', 'a)', '(a', '(a|', '[abc', 'a]', '[a',
    '[]', '[^]',
    '*a', '+a', '?a', '{2}a', 'a{}', 'a{,2}', 'a{2,1}', 'a{1,2', 'a**', 'a??*', 'a{1}*', '^*', '$+', '|*', 'a{1,2,3}', 'a{', 'a{1,x}',
    '[z-a]', '[a-\d]', '[\d-a]', '[a-', '[\D]', '[\W]', '[\S]', '[\b]', '[\B]'
)
foreach ($pattern in $unsupported) {
    Assert-InvalidPattern $pattern
}

$requiredSchema = ConvertFrom-PraxoJson '{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}'
$errors = @(Test-PraxoJsonSchema -Schema $requiredSchema -Data (ConvertFrom-PraxoJson '{}'))
Assert-True ($errors.Count -eq 1 -and $errors[0].Path -eq '$.name') 'schema required path'
Assert-True (@(Test-PraxoJsonSchema -Schema $requiredSchema -Data (ConvertFrom-PraxoJson '{"name":"ok"}')).Count -eq 0) 'schema required valid'

$nestedSchema = ConvertFrom-PraxoJson '{"type":"object","properties":{"name":{"type":"string","pattern":"^[a-z]+$"}},"required":["name"]}'
$errors = @(Test-PraxoJsonSchema -Schema $nestedSchema -Data (ConvertFrom-PraxoJson '{"name":"Bad"}'))
Assert-True ($errors.Count -eq 1 -and $errors[0].Path -eq '$.name') 'nested pattern path'
Assert-True ($errors[0].Message -eq "pattern '^[a-z]+$' not matched") 'nested pattern message'
$errors = @(Test-PraxoJsonSchema -Schema $nestedSchema -Data (ConvertFrom-PraxoJson '{}'))
Assert-True ($errors.Count -eq 1 -and $errors[0].Message -eq 'required field missing') 'nested required preserved'
$arraySchema = ConvertFrom-PraxoJson '{"type":"array","items":{"type":"string","pattern":"^[0-9]+$"}}'
$errors = @(Test-PraxoJsonSchema -Schema $arraySchema -Data (ConvertFrom-PraxoJson '["x","1"]'))
Assert-True ($errors.Count -eq 1 -and $errors[0].Path -eq '$[0]') 'array pattern path'
$errors = @(Test-PraxoJsonSchema -Schema (New-PatternSchema '^a+$') -Data (ConvertFrom-PraxoJson '1'))
Assert-True ($errors.Count -eq 1 -and $errors[0].Message -eq 'expected string') 'pattern skipped for non-string data'

$malformed = @(
    '"schema"', '[]', '{"type":42}', '{"pattern":42}', '{"description":42}',
    '{"required":true}', '{"required":[1]}', '{"required":["ok",1]}',
    '{"properties":[]}', '{"items":false}',
    '{"minimum":"x"}', '{"minimum":true}', '{"maximum":[1]}',
    '{"minLength":1.5}', '{"minLength":true}', '{"maxLength":"2"}',
    '{"enum":{}}', '{"enum":"a"}',
    '{"properties":{"absent":{"type":42}}}'
)
foreach ($raw in $malformed) {
    $thrown = $false
    try {
        Test-PraxoJsonSchema -Schema (ConvertFrom-PraxoJson $raw) -Data $null | Out-Null
    } catch {
        $thrown = $true
        Assert-True ($_.Exception.GetBaseException() -is [System.ArgumentException]) "malformed schema exception type: $raw"
    }
    Assert-True $thrown "malformed schema accepted: $raw"
}

$maximumZero = ConvertFrom-PraxoJson '{"type":"number","maximum":0}'
Assert-True (@(Test-PraxoJsonSchema -Schema $maximumZero -Data (ConvertFrom-PraxoJson '5')).Count -eq 0) 'maximum zero unset'
$minimumZero = ConvertFrom-PraxoJson '{"type":"number","minimum":0}'
Assert-True (@(Test-PraxoJsonSchema -Schema $minimumZero -Data (ConvertFrom-PraxoJson '-5')).Count -eq 0) 'minimum zero unset'
$maximumTwo = ConvertFrom-PraxoJson '{"type":"number","maximum":2}'
Assert-True (@(Test-PraxoJsonSchema -Schema $maximumTwo -Data (ConvertFrom-PraxoJson '2')).Count -eq 0) 'maximum bound inclusive'
Assert-True (@(Test-PraxoJsonSchema -Schema $maximumTwo -Data (ConvertFrom-PraxoJson '3')).Count -eq 1) 'maximum bound rejects'

$untypedEnum = ConvertFrom-PraxoJson '{"enum":["a",null,{"x":1},[1],true]}'
Assert-True (@(Test-PraxoJsonSchema -Schema $untypedEnum -Data (ConvertFrom-PraxoJson '"a"')).Count -eq 0) 'bare enum string'
Assert-True (@(Test-PraxoJsonSchema -Schema $untypedEnum -Data $null).Count -eq 0) 'bare enum null'
Assert-True (@(Test-PraxoJsonSchema -Schema $untypedEnum -Data (ConvertFrom-PraxoJson '{"x":1.0}')).Count -eq 0) 'bare enum object numeric equality'
Assert-True (@(Test-PraxoJsonSchema -Schema $untypedEnum -Data (ConvertFrom-PraxoJson '[1.0]')).Count -eq 0) 'bare enum array numeric equality'
Assert-True (@(Test-PraxoJsonSchema -Schema $untypedEnum -Data (ConvertFrom-PraxoJson 'true')).Count -eq 0) 'bare enum boolean'
Assert-True (@(Test-PraxoJsonSchema -Schema $untypedEnum -Data (ConvertFrom-PraxoJson '"b"')).Count -eq 1) 'bare enum reject string'
Assert-True (@(Test-PraxoJsonSchema -Schema $untypedEnum -Data (ConvertFrom-PraxoJson 'false')).Count -eq 1) 'bare enum reject boolean'
$emptyEnum = ConvertFrom-PraxoJson '{"enum":[]}'
Assert-True (@(Test-PraxoJsonSchema -Schema $emptyEnum -Data (ConvertFrom-PraxoJson '"b"')).Count -eq 0) 'empty enum unset'
$numberEnum = ConvertFrom-PraxoJson '{"type":"number","enum":[1]}'
Assert-True (@(Test-PraxoJsonSchema -Schema $numberEnum -Data (ConvertFrom-PraxoJson '1.0')).Count -eq 0) 'numeric enum equality'
Assert-True (@(Test-PraxoJsonSchema -Schema $numberEnum -Data (ConvertFrom-PraxoJson 'true')).Count -eq 1) 'numeric enum boolean reject'
$integerSchema = ConvertFrom-PraxoJson '{"type":"integer"}'
Assert-True (@(Test-PraxoJsonSchema -Schema $integerSchema -Data (ConvertFrom-PraxoJson '2.0')).Count -eq 0) 'integer numeric equality'
Assert-True (@(Test-PraxoJsonSchema -Schema $integerSchema -Data (ConvertFrom-PraxoJson '2.5')).Count -eq 1) 'integer fraction reject'
$objectEnum = ConvertFrom-PraxoJson '{"type":"object","enum":[{"x":1}]}'
Assert-True (@(Test-PraxoJsonSchema -Schema $objectEnum -Data (ConvertFrom-PraxoJson '{"x":1.0}')).Count -eq 0) 'object enum numeric equality'
$fractionalMinimum = ConvertFrom-PraxoJson '{"type":"number","minimum":1.5}'
Assert-True (@(Test-PraxoJsonSchema -Schema $fractionalMinimum -Data (ConvertFrom-PraxoJson '1')).Count -eq 1) 'fractional minimum rejects'
$fractionalMaximum = ConvertFrom-PraxoJson '{"type":"number","maximum":2.5}'
Assert-True (@(Test-PraxoJsonSchema -Schema $fractionalMaximum -Data (ConvertFrom-PraxoJson '3')).Count -eq 1) 'fractional maximum rejects'

$unicodeLength = ConvertFrom-PraxoJson '{"type":"string","minLength":2,"maxLength":2}'
Assert-True (@(Test-PraxoJsonSchema -Schema $unicodeLength -Data (New-JsonText ($emoji + $emoji))).Count -eq 0) 'unicode length two'
Assert-True (@(Test-PraxoJsonSchema -Schema $unicodeLength -Data (New-JsonText $emoji)).Count -eq 1) 'unicode length one'
$unicodeMixed = ConvertFrom-PraxoJson '{"type":"string","minLength":3,"maxLength":3}'
Assert-True (@(Test-PraxoJsonSchema -Schema $unicodeMixed -Data (New-JsonText ('a' + $emoji + 'b'))).Count -eq 0) 'unicode length mixed'
Assert-True (@(Test-PraxoJsonSchema -Schema $unicodeMixed -Data (New-JsonText ('a' + $emoji))).Count -eq 1) 'unicode length mixed reject'

Write-Output 'PowerShell JSON Schema pattern tests passed'
