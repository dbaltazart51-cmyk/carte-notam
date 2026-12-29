# Choisit la mise a jour a faire : 08h00, 12h00, ou 16h00 et 18h00 pour le lendemain (RTBA parus vers 17h00). Heure de Paris, ete comme hiver.
# GitHub demarre souvent en retard : on le lance en avance, puis on attend l'heure exacte.
param([string]$Page, [string]$Maintenant, [string]$DernierChargement, [switch]$Manuel, [switch]$SansAttendre)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$utc = [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
try { $paris = [TimeZoneInfo]::FindSystemTimeZoneById('Europe/Paris') } catch { $paris = [TimeZoneInfo]::FindSystemTimeZoneById('Romance Standard Time') }
$t = if ($Maintenant) { [datetime]::Parse($Maintenant, $inv, $utc) } else { [datetime]::UtcNow }

function Write-Choix([string]$faire, $cible) {
    $c = if ($cible) { $cible.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", $inv) } else { '' }
    Write-Host "faire=$faire cible=$c"
    if ($env:GITHUB_OUTPUT) { Add-Content -Path $env:GITHUB_OUTPUT -Value "faire=$faire"; Add-Content -Path $env:GITHUB_OUTPUT -Value "cible=$c" }
}

if ($Manuel) { Write-Choix 'oui' $t; exit 0 }

# Heure du dernier chargement visible en ligne. Illisible : on considere que rien n'est fait.
$dernier = [datetime]::MinValue
if (-not $DernierChargement -and $Page) {
    try {
        $r = Invoke-WebRequest ($Page + 'donnees/jour.json?t=' + [guid]::NewGuid().ToString('N')) -UseBasicParsing -TimeoutSec 60
        if ($r.Content -match '"genere":"([^"]+)"') { $DernierChargement = $Matches[1] }
    } catch { Write-Host "Page en ligne illisible : $($_.Exception.Message)" }
}
if ($DernierChargement) { $dernier = [datetime]::Parse($DernierChargement, $inv, $utc) }

$local = [TimeZoneInfo]::ConvertTimeFromUtc($t, $paris)
foreach ($h in 8, 12, 16, 18) {
    $cible = [TimeZoneInfo]::ConvertTimeToUtc([datetime]::SpecifyKind($local.Date.AddHours($h), 'Unspecified'), $paris)
    if ($dernier -ge $cible) { continue }                       # deja fait
    $attente = ($cible - $t).TotalSeconds
    if ($attente -gt 130 * 60) { break }                         # trop tot : le prochain demarrage s'en charge
    if ($h -lt 12 -and $local.Hour -ge 12) { continue }         # la matinee est passee
    Write-Host ("Mise a jour de {0:00}h00, attente de {1} s." -f $h, [Math]::Max(0, [int]$attente))
    if ($attente -gt 0 -and -not $SansAttendre) { Start-Sleep -Seconds ([int][Math]::Ceiling($attente)) }
    Write-Choix 'oui' $cible
    exit 0
}
Write-Choix 'non' $null
