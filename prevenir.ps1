# Previent le proprietaire du depot apres la mise a jour de 08h00 : un commentaire GitHub qui le mentionne,
# donc un e-mail ou une notification de l'application GitHub. Une seule fois par jour, rien pour 09h00.
param([Parameter(Mandatory)][string]$Page, [Parameter(Mandatory)][string]$Cible, [string]$Depot = $env:GITHUB_REPOSITORY, [string]$Controle, [switch]$Essai, [switch]$Afficher)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$utc = [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
try { $paris = [TimeZoneInfo]::FindSystemTimeZoneById('Europe/Paris') } catch { $paris = [TimeZoneInfo]::FindSystemTimeZoneById('Romance Standard Time') }
$local = [TimeZoneInfo]::ConvertTimeFromUtc([datetime]::Parse($Cible, $inv, $utc), $paris)
if ($local.Hour -ne 8 -and -not $Essai) { Write-Host 'Pas la mise a jour de 08h00 : aucun message.'; exit 0 }

$jour = $local.ToString('dd/MM/yyyy', $inv)
$ok = $Controle -eq 'oui'
$heure = ''
if ($ok) {
    $t = (Invoke-WebRequest ($Page + 'donnees/jour.json?t=' + [guid]::NewGuid().ToString('N')) -UseBasicParsing -TimeoutSec 60).Content
    if ($t -match '"genere":"([^"]+)"') { $heure = [TimeZoneInfo]::ConvertTimeFromUtc([datetime]::Parse($Matches[1], $inv, $utc), $paris).ToString("HH'h'mm", $inv) }
}
# Caracteres accentues ecrits par leur code, pour rester lisibles quelle que soit la version de PowerShell
$e = [char]233; $a = [char]224
$proprio = $Depot.Split('/')[0]
$repere = "<!-- $($local.ToString('yyyy-MM-dd', $inv)) $(if ($ok) { 'ok' } else { 'echec' })$(if ($Essai) { ' essai' }) -->"
$corps = if ($ok) { "@$proprio **Carte NOTAM $a jour pour le $jour**`n`nDonn${e}es charg${e}es $a $heure, contr$([char]244)le r${e}ussi.`n`n$Page" }
         else { "@$proprio **Carte NOTAM : la mise $a jour du $jour a ${e}chou${e}**`n`nConsultez SOFIA avant de voler.`n`n$Page" }
if ($Essai) { $corps = $corps -replace '\*\*Carte', '**[Essai] Carte' }
$corps += "`n`n$repere"
if ($Afficher) { Write-Host $corps; exit 0 }

$titre = 'Notifications de 08h00'
$num = gh issue list --repo $Depot --state open --limit 100 --json number,title,author | ConvertFrom-Json | Where-Object { $_.title -eq $titre -and $_.author.login -match 'github-actions' } | Select-Object -First 1 -ExpandProperty number
if ($LASTEXITCODE) { throw 'Lecture des sujets impossible' }
$fichier = [IO.Path]::GetTempFileName()
[IO.File]::WriteAllText($fichier, $corps, (New-Object Text.UTF8Encoding($false)))
if (-not $num) {
    gh issue create --repo $Depot --title $titre --body-file $fichier
} else {
    $depuis = [datetime]::UtcNow.AddHours(-20).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", $inv)
    $deja = gh api "repos/$Depot/issues/$num/comments?since=$depuis&per_page=100" --jq '.[].body'
    if ($LASTEXITCODE) { throw 'Lecture des messages impossible' }
    if (($deja -join "`n").Contains($repere) -and -not $Essai) { Write-Host 'Message deja envoye aujourd''hui.'; exit 0 }
    gh issue comment $num --repo $Depot --body-file $fichier
}
if ($LASTEXITCODE) { throw 'Envoi du message impossible' }
Write-Host 'Message envoye.'
