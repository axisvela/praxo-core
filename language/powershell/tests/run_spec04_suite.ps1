$ErrorActionPreference = 'Stop'

& (Join-Path $PSScriptRoot 'spec04_governance.ps1')
& (Join-Path $PSScriptRoot 'spec04_config.ps1')
& (Join-Path $PSScriptRoot 'spec04_mcp_transport.ps1')
& (Join-Path $PSScriptRoot 'spec04_delegation.ps1')
