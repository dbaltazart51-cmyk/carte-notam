# Controle la page en ligne, comme la verra le telephone.
# -Cible : heure prevue de la mise a jour (UTC). -Attente : secondes a laisser passer apres cette heure.
param([Parameter(Mandatory)][string]$Page, [Parameter(Mandatory)][string]$Cible, [int]$Attente = 300, [switch]$Dernier)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$utc = [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
try { $paris = [TimeZoneInfo]::FindSystemTimeZoneById('Europe/Paris') } catch { $paris = [TimeZoneInfo]::FindSystemTimeZoneById('Romance Standard Time') }
$c = [datetime]::Parse($Cible, $inv, $utc)
$reste = ($c.AddSeconds($Attente) - [datetime]::UtcNow).TotalSeconds
if ($reste -gt 0) { Start-Sleep -Seconds ([int][Math]::Ceiling($reste)) }

function Get-Texte([string]$fichier) {
    $r = Invoke-WebRequest ($Page + $fichier + '?t=' + [guid]::NewGuid().ToString('N')) -UseBasicParsing -TimeoutSec 60
    $m = New-Object IO.MemoryStream
    $r.RawContentStream.Position = 0; $r.RawContentStream.CopyTo($m)
    return [Text.Encoding]::UTF8.GetString($m.ToArray())
}
function Get-Defauts {
    $l = @()
    try { foreach ($f in 'index.html', 'sup.js') { if ((Get-Texte $f).Length -lt 5000) { $l += "$f incomplet" } } } catch { $l += "application inaccessible : $($_.Exception.Message)" }
    try { $t = Get-Texte 'donnees/jour.json'; $j = $t | ConvertFrom-Json } catch { return $l + "fichier du jour illisible : $($_.Exception.Message)" }
    # Dates lues dans le texte : ConvertFrom-Json les transforme differemment selon la version de PowerShell
    $g = if ($t -match '"genere":"([^"]+)"') { [datetime]::Parse($Matches[1], $inv, $utc) } else { [datetime]::MinValue }
    $jour = if ($t -match '"jour":"(\d{4}-\d\d-\d\d)"') { $Matches[1] } else { '' }
    $local = [TimeZoneInfo]::ConvertTimeFromUtc($g, $paris)
    $attendu = if ($local.Hour -ge 16) { $local.AddDays(1) } else { $local }
    if ($g -lt $c) { $l += "donnees trop anciennes : $($local.ToString('dd/MM/yyyy HH:mm', $inv))" }
    if ($jour -ne $attendu.ToString('yyyy-MM-dd', $inv)) { $l += "mauvais jour : $jour" }
    if ($j.complet -ne $true) { $l += 'chargement incomplet' }
    if (@($j.notams).Count -lt 400) { $l += "seulement $(@($j.notams).Count) elements" }
    if (@($j.fixes.zones).Count -lt 1000) { $l += "seulement $(@($j.fixes.zones).Count) zones permanentes" }
    foreach ($m in $j.messages) { if ($m[0] -eq 'erreur' -and $m[1] -match 'lus sur|RTBA|non charg') { $l += $m[1] } }
    Write-Host "En ligne : jour $jour, charge a $($local.ToString('HH:mm', $inv)) (Paris), $(@($j.notams).Count) elements, $(@($j.fixes.zones).Count) zones permanentes."
    return $l
}

# La diffusion d'une nouvelle version peut prendre un instant : trois lectures avant de conclure
for ($n = 1; $n -le 3; $n++) {
    $defauts = @(Get-Defauts)
    if (-not $defauts.Count) { break }
    if ($n -lt 3) { Start-Sleep 20 }
}
$ok = if ($defauts.Count) { 'non' } else { 'oui' }
if ($env:GITHUB_OUTPUT) { Add-Content -Path $env:GITHUB_OUTPUT -Value "ok=$ok" }
if ($ok -eq 'oui') { Write-Host 'Controle reussi.'; exit 0 }
Write-Host ('Controle en echec : ' + ($defauts -join ' ; '))
if ($Dernier) { exit 1 }
exit 0
