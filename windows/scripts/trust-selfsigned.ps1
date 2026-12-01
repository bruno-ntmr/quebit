<#
.SYNOPSIS
  Trusts QueBit's self-signed code-signing certificate for the current user, so signed QueBit files show
  "QueBit (self-signed)" as a verified publisher. Only for your own or test PCs.
.EXAMPLE
  ./scripts/trust-selfsigned.ps1 -Cer releases/QueBit-selfsigned.cer
  ./scripts/trust-selfsigned.ps1 -Cer releases/QueBit-selfsigned.cer -Remove
#>
param([Parameter(Mandatory)] [string] $Cer, [switch] $Remove)
$ErrorActionPreference = 'Stop'
$cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 (Resolve-Path $Cer)
foreach ($store in 'Root', 'TrustedPublisher') {
    $s = New-Object System.Security.Cryptography.X509Certificates.X509Store $store, 'CurrentUser'
    $s.Open('ReadWrite')
    if ($Remove) { $s.Remove($cert) } else { $s.Add($cert) }   # adding to Root asks for confirmation once
    $s.Close()
}
Write-Host ($(if ($Remove) { 'Removed' } else { 'Trusted' }) + " $($cert.Subject) ($($cert.Thumbprint))")
