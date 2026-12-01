<#
.SYNOPSIS
  Builds the Windows installer and update packages with Velopack.

.EXAMPLE
  ./scripts/pack.ps1 -Version 0.3.0                 # x64 and arm64 into ./releases
  ./scripts/pack.ps1 -Version 0.3.0 -Arch arm64
  ./scripts/pack.ps1 -Version 0.3.0 -FromGitHub     # fetch the previous release first, so delta updates are built

.NOTES
  Output per architecture (channel win-x64 / win-arm64):
    QueBit-win-<arch>-Setup.exe     one-click per-user installer (no admin); installs the .NET 10 Desktop Runtime if missing
    QueBit-<ver>-win-<arch>-full.nupkg (+ -delta.nupkg when a previous release is present)
    releases.win-<arch>.json        the update feed the app reads
  Signing: set SIGN_PARAMS to signtool arguments (e.g. '/fd sha256 /tr http://timestamp.digicert.com /td sha256 /f cert.pfx /p ...'),
  or AZURE_TRUSTED_SIGNING_METADATA to a metadata.json path for Azure Trusted Signing. Without either the files are unsigned.
#>
param(
    [Parameter(Mandatory)] [string] $Version,
    [ValidateSet('x64', 'arm64', 'all')] [string] $Arch = 'all',
    [string] $Out = 'releases',
    [switch] $FromGitHub,
    # Sign with a self-signed code-signing certificate from the current user's store (created on first use).
    # Proves the files weren't altered and names the publisher on PCs that trust the certificate
    # (scripts/trust-selfsigned.ps1); Windows SmartScreen still warns elsewhere.
    [switch] $SelfSign
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
$repo = 'https://github.com/bruno-ntmr/quebit'
$vpkVersion = '1.2.161'

if (-not (Get-Command vpk -ErrorAction SilentlyContinue)) {
    dotnet tool install -g vpk --version $vpkVersion | Out-Host
    $env:PATH += ";$env:USERPROFILE\.dotnet\tools"
}

if ($SelfSign -and -not $env:SIGN_PARAMS) {
    $subject = 'CN=QueBit (self-signed)'
    $cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Where-Object { $_.Subject -eq $subject -and $_.NotAfter -gt (Get-Date).AddDays(30) } |
        Sort-Object NotAfter -Descending | Select-Object -First 1
    if (-not $cert) {
        $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $subject -FriendlyName 'QueBit code signing (self-signed)' `
            -CertStoreLocation Cert:\CurrentUser\My -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(5)
        Write-Host "Created $subject, thumbprint $($cert.Thumbprint)"
    }
    # The public part, for PCs that should trust it.
    New-Item -ItemType Directory -Force -Path $Out | Out-Null
    Export-Certificate -Cert $cert -FilePath (Join-Path $Out 'QueBit-selfsigned.cer') | Out-Null
    $env:SIGN_PARAMS = "/fd sha256 /sha1 $($cert.Thumbprint) /s My /tr http://timestamp.digicert.com /td sha256"
}

$arches = if ($Arch -eq 'all') { @('x64', 'arm64') } else { @($Arch) }
foreach ($a in $arches) {
    $channel = "win-$a"
    $publish = Join-Path 'publish' $a
    Write-Host "== QueBit $Version $channel"

    if (Test-Path $publish) { Remove-Item $publish -Recurse -Force }
    dotnet publish src/QueBit.App -c Release -r "win-$a" --self-contained false `
        -p:Version=$Version -p:PublishReadyToRun=true -o $publish --nologo -v q
    if ($LASTEXITCODE) { throw "publish failed" }

    if ($FromGitHub) {
        # Previous release → delta packages. The first release has none; that is fine.
        vpk download github --repoUrl $repo --channel $channel --outputDir $Out
    }

    $pack = @('pack', '--packId', 'QueBit', '--packVersion', $Version, '--packDir', $publish, '--mainExe', 'QueBit.exe',
              '--packTitle', 'QueBit', '--packAuthors', 'QueBit', '--icon', 'src/QueBit.App/Assets/app.ico',
              '--channel', $channel, '--framework', "net10.0-$a-desktop", '--runtime', "win-$a", '--outputDir', $Out)
    if ($env:SIGN_PARAMS) { $pack += @('--signParams', $env:SIGN_PARAMS) }
    elseif ($env:AZURE_TRUSTED_SIGNING_METADATA) { $pack += @('--azureTrustedSignFile', $env:AZURE_TRUSTED_SIGNING_METADATA) }
    vpk @pack
    if ($LASTEXITCODE) { throw "vpk pack failed" }
}
Get-ChildItem $Out | Select-Object Name, @{ n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } } | Format-Table -AutoSize
